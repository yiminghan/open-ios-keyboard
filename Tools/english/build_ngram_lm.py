#!/usr/bin/env python3
"""Builds Packages/KeyboardCore/Sources/KeyboardCore/Resources/en_lm.bin.

Usage:
  python3 Tools/english/build_ngram_lm.py --download --eval

Sources (filtered strictly to Packages/KeyboardCore/Sources/KeyboardCore/Resources/en.txt):
  - Leipzig Corpora Collection (eng_web_2014_1M, eng_web_2012_1M), CC BY 4.0
  - Tatoeba English (eng_sentences.tsv.bz2), CC BY 2.0 FR
  - OPUS OpenSubtitles 2018 English conversational dialogue (first 5M lines)

Binary format (`OKLM` v1, little-endian, 4-byte aligned sections; read by EnglishLanguageModel.swift):
  Header (32B):
    magic(4s="OKLM") version(u16=1) flags(u16=0) vocabCount(u32) vocabHash(u64)
    sectionCount(u16) reserved(u16=0) quantScale(f32) backoffScale(f32)
  Section Table (sectionCount * 12B):
    [tag(4s) offset(u32) length(u32)]*
  UGRV ((vocabCount + 1) * 4B):
    Per wordID 0..<vocabCount and BOS=vocabCount:
      negLog10Prob(u16) backoffAlpha(u16)
  BROW ((vocabCount + 2) * 4B):
    CSR row offsets (u32 element indices into BVAL) for 0...vocabCount (including BOS).
  BVAL (numBigrams * 4B):
    Within each row w1, sorted by w2 ascending:
      w2(u16) negLog10Prob(u16)
  BTIX (numHighDegreeRows * 8B):
    Sorted by w1 ascending for rows with deg(w1) > 32:
      w1(u16) count(u16) btopOffset(u32)
  BTOP (sum(count) * 4B):
    Precomputed top-24 followers per high-degree row, sorted best-first (lowest negLog10Prob):
      w2(u16) negLog10Prob(u16)
  TCTX (numTrigramContexts * 8B):
    Sorted by packedW1W2 = (w1 << 16) | w2 ascending:
      packedW1W2(u32)
      packedMeta(u32): (tvalOffset << 14) | (qBackoff3 << 5) | count
        - count: 5 bits (0..31, max 24 followers per context)
        - qBackoff3: 9 bits (0..511), -log10(alpha3) = qBackoff3 / 128.0
        - tvalOffset: 18 bits (0..262,143)
  TVAL (numTrigrams * 4B):
    Within each context (w1, w2), sorted best-first (lowest negLog10Prob):
      w3(u16) negLog10Prob(u16)
"""

from __future__ import annotations

import argparse
import bz2
import gzip
import math
import os
import re
import struct
import sys
import tarfile
import time
import urllib.request
import zlib
from collections import defaultdict
from pathlib import Path
from typing import Dict, Iterable, Iterator, List, Optional, Sequence, Tuple

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent
DEFAULT_VOCAB = REPO / "Packages/KeyboardCore/Sources/KeyboardCore/Resources/en.txt"
DEFAULT_OUTPUT = REPO / "Packages/KeyboardCore/Sources/KeyboardCore/Resources/en_lm.bin"
DEFAULT_CACHE_DIR = Path("/tmp/openkeyboard-english-lm-cache")

MAGIC = b"OKLM"
VERSION = 1
FLAGS = 0
HEADER_SIZE = 32
SECTION_ENTRY_SIZE = 12
SECTION_ALIGNMENT = 4
QUANT_SCALE = 4096.0
BACKOFF_SCALE = 4096.0
TRIGRAM_BACKOFF_SCALE = 128.0
BTOP_MIN_DEGREE = 32
BTOP_LIMIT = 24
TRIGRAM_MAX_PER_CONTEXT = 24

LEIPZIG_URLS = [
    ("eng_web_2014_1M.tar.gz", "https://downloads.wortschatz-leipzig.de/corpora/eng_web_2014_1M.tar.gz", 1.0),
    ("eng_web_2012_1M.tar.gz", "https://downloads.wortschatz-leipzig.de/corpora/eng_web_2012_1M.tar.gz", 1.0),
]
TATOEBA_SPEC = (
    "tatoeba_eng_sentences.tsv.bz2",
    "https://downloads.tatoeba.org/exports/per_language/eng/eng_sentences.tsv.bz2",
    0.5,
)
OPENSUBTITLES_URL = "https://object.pouta.csc.fi/OPUS-OpenSubtitles/v2018/mono/en.txt.gz"
OPENSUBTITLES_WEIGHT = 1.5
TATOEBA_PLACEHOLDER_RE = re.compile(r"\b(?:Tom|Mary|Tom's|Mary's)\b")

# Matches word tokens (letters + optional internal straight/curly apostrophe), hard sentence breaks,
# clause boundaries, or non-word tokens (numbers/symbols) that break n-grams.
TOKEN_RE = re.compile(
    r"[A-Za-z]+(?:['’][A-Za-z]+)*"
    r"|[.!?\n]+"
    r"|[,;:—–()\[\]{}]"
    r"|[0-9]+(?:[.,:/-][0-9]+)*"
)


def normalize_key(word: str) -> str:
    return word.lower().replace("’", "'")


def fnv1a_64(keys: Sequence[str]) -> int:
    """FNV-1a 64-bit hash of normalized vocabulary keys in rank order, separated by '\\n'."""
    h = 14695981039346656037
    prime = 1099511628211
    mask = 0xFFFFFFFFFFFFFFFF
    for key in keys:
        for b in key.encode("utf-8"):
            h ^= b
            h = (h * prime) & mask
        h ^= 0x0A
        h = (h * prime) & mask
    return h


def load_vocab(path: Path) -> Tuple[List[str], List[str], Dict[str, int], int]:
    words = [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    keys = [normalize_key(w) for w in words]
    word_to_id: Dict[str, int] = {}
    for rank, key in enumerate(keys):
        if key not in word_to_id:
            word_to_id[key] = rank
    if len(word_to_id) != len(words):
        print(f"Warning: {len(words) - len(word_to_id)} duplicate normalized keys in {path}", file=sys.stderr)
    return words, keys, word_to_id, fnv1a_64(keys)


def download_file(url: str, dest: Path) -> Path:
    if dest.exists() and dest.stat().st_size > 0:
        print(f"  [cache] {dest.name} ({dest.stat().st_size / (1024 * 1024):.1f} MB)")
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    print(f"  [download] {url} -> {dest.name}")
    req = urllib.request.Request(url, headers={"User-Agent": "OpenKeyboard-LM-Builder/1.0"})
    with urllib.request.urlopen(req, timeout=60) as resp, open(tmp, "wb") as out:
        total = 0
        while True:
            chunk = resp.read(256 * 1024)
            if not chunk:
                break
            out.write(chunk)
            total += len(chunk)
    tmp.replace(dest)
    print(f"  [done] {dest.name} ({total / (1024 * 1024):.1f} MB)")
    return dest


def download_opensubtitles_prefix(url: str, dest: Path, max_lines: int) -> Path:
    if dest.exists() and dest.stat().st_size > 0:
        print(f"  [cache] {dest.name} ({dest.stat().st_size / (1024 * 1024):.1f} MB)")
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    print(f"  [stream] {url} (first {max_lines:,} lines) -> {dest.name}")
    req = urllib.request.Request(url, headers={"User-Agent": "OpenKeyboard-LM-Builder/1.0"})
    decomp = zlib.decompressobj(16 + zlib.MAX_WBITS)
    lines_written = 0
    buf = b""
    with urllib.request.urlopen(req, timeout=60) as resp, gzip.open(tmp, "wb", compresslevel=5) as out:
        while lines_written < max_lines:
            chunk = resp.read(256 * 1024)
            if not chunk:
                break
            data = decomp.decompress(chunk)
            if not data:
                continue
            buf += data
            parts = buf.split(b"\n")
            buf = parts.pop()
            if lines_written + len(parts) > max_lines:
                parts = parts[: max_lines - lines_written]
            if parts:
                out.write(b"\n".join(parts) + b"\n")
                lines_written += len(parts)
    tmp.replace(dest)
    print(f"  [done] {dest.name} ({lines_written:,} lines, {dest.stat().st_size / (1024 * 1024):.1f} MB)")
    return dest


def iter_leipzig_sentences(tar_path: Path) -> Iterator[str]:
    with tarfile.open(tar_path, "r:gz") as tf:
        target = None
        for member in tf.getmembers():
            if member.name.endswith("-sentences.txt"):
                target = member
                break
        if target is None:
            raise ValueError(f"No *-sentences.txt found inside {tar_path}")
        f = tf.extractfile(target)
        assert f is not None
        for raw in f:
            line = raw.decode("utf-8", errors="ignore")
            tab = line.find("\t")
            yield line[tab + 1 :] if tab >= 0 else line


def iter_tatoeba_sentences(bz2_path: Path) -> Iterator[str]:
    with bz2.open(bz2_path, "rt", encoding="utf-8", errors="ignore") as f:
        for line in f:
            parts = line.split("\t", 2)
            if len(parts) == 3:
                sentence = parts[2]
                # Tatoeba English contains ~400K repetitive "Tom"/"Mary" template sentences.
                if TATOEBA_PLACEHOLDER_RE.search(sentence):
                    continue
                yield sentence


def iter_plain_gz_sentences(gz_path: Path, max_lines: Optional[int] = None) -> Iterator[str]:
    # Cap exact repeated long lines (e.g. subtitle credits/boilerplate) while keeping short conversational lines.
    seen_long: Dict[str, int] = defaultdict(int)
    with gzip.open(gz_path, "rt", encoding="utf-8", errors="ignore") as f:
        for idx, line in enumerate(f):
            if max_lines is not None and idx >= max_lines:
                break
            if len(line) > 28:
                key = line.strip().lower()
                c = seen_long[key]
                if c >= 5:
                    continue
                seen_long[key] = c + 1
            yield line


def iter_plain_txt_sentences(path: Path) -> Iterator[str]:
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            yield line


def tokenize_line(line: str, word_to_id: Dict[str, int], bos_id: int) -> List[Optional[int]]:
    """Returns a token stream where `bos_id` starts a sentence and `None` marks a clause/OOV break."""
    tokens: List[Optional[int]] = [bos_id]
    for match in TOKEN_RE.finditer(line):
        tok = match.group(0)
        ch0 = tok[0]
        if ch0.isalpha():
            key = tok.lower()
            if "’" in key:
                key = key.replace("’", "'")
            wid = word_to_id.get(key)
            if wid is not None:
                tokens.append(wid)
            else:
                if tokens[-1] is not None and tokens[-1] != bos_id:
                    tokens.append(None)
        elif ch0 in ".!?\n":
            if tokens[-1] != bos_id:
                tokens.append(bos_id)
        else:
            # Clause punctuation or numeric/symbol token breaks n-gram continuity.
            if tokens[-1] is not None and tokens[-1] != bos_id:
                tokens.append(None)
    return tokens


def quantize(val: float, scale: float) -> int:
    q = int(round(max(0.0, val) * scale))
    return min(65535, max(0, q))


def align4(data: bytearray) -> None:
    rem = len(data) % SECTION_ALIGNMENT
    if rem:
        data.extend(b"\x00" * (SECTION_ALIGNMENT - rem))


def build_model(
    vocab_path: Path,
    output_path: Path,
    sources: Sequence[Tuple[str, Path, float]],
    max_bigrams: int,
    max_trigrams: int,
    max_trigram_contexts: int,
    subs_lines: int,
) -> Dict[str, float]:
    t0 = time.time()
    words, keys, word_to_id, vocab_hash = load_vocab(vocab_path)
    vocab_count = len(words)
    bos_id = vocab_count
    print(f"Loaded vocabulary: {vocab_count:,} words, vocabHash=0x{vocab_hash:016x}")

    def iter_source(kind: str, path: Path) -> Iterator[str]:
        if kind == "leipzig":
            return iter_leipzig_sentences(path)
        if kind == "tatoeba":
            return iter_tatoeba_sentences(path)
        if kind == "gz":
            return iter_plain_gz_sentences(path, max_lines=subs_lines)
        return iter_plain_txt_sentences(path)

    # ---- PASS 1: Unigrams & Bigrams ----
    print("Pass 1: counting unigrams and bigrams...")
    uni_counts = [0.0] * (vocab_count + 1)
    bi_counts: Dict[int, float] = defaultdict(float)  # packed (w1 << 16) | w2 -> weighted count
    total_tokens = 0
    total_lines = 0

    for kind, path, weight in sources:
        src_lines = 0
        src_tokens = 0
        for line in iter_source(kind, path):
            src_lines += 1
            stream = tokenize_line(line, word_to_id, bos_id)
            prev: Optional[int] = None
            for tok in stream:
                if tok is None:
                    prev = None
                    continue
                if tok == bos_id:
                    prev = bos_id
                    continue
                uni_counts[tok] += weight
                src_tokens += 1
                if prev is not None:
                    if prev == bos_id:
                        uni_counts[bos_id] += weight
                        bi_counts[(bos_id << 16) | tok] += weight
                    elif prev != tok:
                        bi_counts[(prev << 16) | tok] += weight
                prev = tok
        total_lines += src_lines
        total_tokens += src_tokens
        print(f"  {path.name} (w={weight}): {src_lines:,} lines, {src_tokens:,} in-vocab tokens")

    print(f"Pass 1 complete in {time.time() - t0:.1f}s: {total_tokens:,} tokens, {len(bi_counts):,} raw bigrams")

    # ---- Unigram probabilities with tiny rank-based smoothing floor ----
    # Guarantees every en.txt word has a sane non-zero unigram probability.
    uni_smoothed = [uni_counts[i] + 10.0 / (i + 10.0) for i in range(vocab_count)]
    total_uni = sum(uni_smoothed)
    uni_probs = [c / total_uni for c in uni_smoothed]
    uni_neg_log10 = [-math.log10(p) for p in uni_probs]

    # ---- Bigram probabilities (Interpolated Absolute Discounting) & Entropy Pruning ----
    print("Computing bigram probabilities and entropy-pruning...")
    row_totals = [0.0] * (vocab_count + 1)
    row_distinct = [0] * (vocab_count + 1)
    discount_bi = 0.75

    # Drop ultra-rare singletons before full scoring to save memory/time.
    for packed, cnt in bi_counts.items():
        w1 = packed >> 16
        row_totals[w1] += cnt
        row_distinct[w1] += 1

    # Compute lambda(w1) = D * N1+(w1, *) / c(w1)
    row_lambda = [1.0] * (vocab_count + 1)
    for w1 in range(vocab_count + 1):
        tot = row_totals[w1]
        if tot > 0.0:
            lam = (discount_bi * row_distinct[w1]) / tot
            row_lambda[w1] = min(0.9999, max(1e-6, lam))

    # Score candidate bigrams by Stolcke relative-entropy gain.
    # Keep count >= 2.0 (or >= 1.5 for weighted single-sentence-weighted sources? Require >= 2.0).
    total_bi_mass = sum(row_totals)
    scored_bigrams: List[Tuple[float, int, int, float, float]] = []  # (gain, w1, w2, p_bi, cnt)
    bos_bigrams: List[Tuple[float, int, int, float, float]] = []

    for packed, cnt in bi_counts.items():
        if cnt < 2.0:
            continue
        w1 = packed >> 16
        w2 = packed & 0xFFFF
        tot = row_totals[w1]
        lam = row_lambda[w1]
        p_uni_w2 = uni_probs[w2]
        p_backoff = lam * p_uni_w2
        p_bi = max(cnt - discount_bi, 0.0) / tot + p_backoff
        if p_bi <= p_backoff * 1.01:
            continue
        gain = (cnt / total_bi_mass) * (math.log10(p_bi) - math.log10(p_backoff))
        item = (gain, w1, w2, p_bi, cnt)
        if w1 == bos_id:
            bos_bigrams.append(item)
        else:
            scored_bigrams.append(item)

    # Free raw bi_counts dict before Pass 2? Wait: we want kept bigrams first!
    del bi_counts

    # Always keep top 1,000 BOS starters + top remaining bigrams up to max_bigrams.
    bos_bigrams.sort(key=lambda x: (-x[0], x[2]))
    kept_bos = bos_bigrams[:1000]
    remaining_budget = max(0, max_bigrams - len(kept_bos))
    scored_bigrams.sort(key=lambda x: (-x[0], x[1], x[2]))
    kept_bigrams_list = kept_bos + scored_bigrams[:remaining_budget]
    del scored_bigrams
    del bos_bigrams

    # Organize kept bigrams by w1 and compute post-pruning backoff alpha(w1).
    kept_bi_rows: List[List[Tuple[int, float]]] = [[] for _ in range(vocab_count + 1)]
    kept_bi_prob: Dict[int, float] = {}
    kept_bi_count: Dict[int, float] = {}

    for _gain, w1, w2, p_bi, cnt in kept_bigrams_list:
        kept_bi_rows[w1].append((w2, p_bi))
        packed = (w1 << 16) | w2
        kept_bi_prob[packed] = p_bi
        kept_bi_count[packed] = cnt

    del kept_bigrams_list

    # Re-normalize backoff alpha(w1) after pruning so unkept mass stays calibrated.
    backoff_neg_log10 = [0.0] * (vocab_count + 1)
    for w1 in range(vocab_count + 1):
        row = kept_bi_rows[w1]
        if not row:
            backoff_neg_log10[w1] = 0.0  # alpha = 1.0 -> pure unigram backoff
            continue
        sum_p_bi = sum(p for _, p in row)
        sum_p_uni = sum(uni_probs[w2] for w2, _ in row)
        num = max(1e-6, 1.0 - sum_p_bi)
        den = max(1e-6, 1.0 - sum_p_uni)
        alpha = min(0.9999, max(1e-6, num / den))
        backoff_neg_log10[w1] = -math.log10(alpha)

    # Select top ~180,000 bigram contexts (by count) eligible for trigram Pass 2.
    eligible_tri_ctx = set(
        packed for packed, _ in sorted(kept_bi_count.items(), key=lambda kv: (-kv[1], kv[0]))[:180_000]
    )
    print(
        f"Kept {len(kept_bi_prob):,} bigrams; tracking {len(eligible_tri_ctx):,} bigram contexts for Pass 2 trigrams"
    )

    # ---- PASS 2: Trigrams ----
    t2 = time.time()
    print("Pass 2: counting trigrams for eligible bigram contexts...")
    tri_counts: Dict[int, Dict[int, float]] = defaultdict(lambda: defaultdict(float))

    for kind, path, weight in sources:
        for line in iter_source(kind, path):
            stream = tokenize_line(line, word_to_id, bos_id)
            w1: Optional[int] = None
            w2: Optional[int] = None
            for tok in stream:
                if tok is None:
                    w1 = None
                    w2 = None
                    continue
                if tok == bos_id:
                    w1 = None
                    w2 = bos_id
                    continue
                if w1 is not None and w2 is not None and w2 != tok:
                    ctx = (w1 << 16) | w2
                    if ctx in eligible_tri_ctx:
                        tri_counts[ctx][tok] += weight
                w1 = w2
                w2 = tok

    print(f"Pass 2 complete in {time.time() - t2:.1f}s: {len(tri_counts):,} active trigram contexts")

    # ---- Trigram Probabilities & Entropy Pruning ----
    print("Scoring and pruning high-gain trigrams...")
    discount_tri = 0.75
    min_tri_count = 4.0
    min_log10_divergence = 0.18

    def get_bi_prob(w1_id: int, w2_id: int) -> float:
        p = kept_bi_prob.get((w1_id << 16) | w2_id)
        if p is not None:
            return p
        return (10.0 ** (-backoff_neg_log10[w1_id])) * uni_probs[w2_id]

    scored_trigrams: List[Tuple[float, int, int, float]] = []  # (gain, ctx, w3, p_tri)
    for ctx, followers in tri_counts.items():
        w2 = ctx & 0xFFFF
        ctx_total = kept_bi_count.get(ctx, 0.0)
        if ctx_total < min_tri_count:
            continue
        distinct_w3 = len(followers)
        lam3 = min(0.9999, max(1e-6, (discount_tri * distinct_w3) / ctx_total))
        for w3, cnt in followers.items():
            if cnt < min_tri_count:
                continue
            p_bi = get_bi_prob(w2, w3)
            p_tri = max(cnt - discount_tri, 0.0) / ctx_total + lam3 * p_bi
            log_diff = abs(math.log10(p_tri) - math.log10(p_bi))
            if log_diff < min_log10_divergence:
                continue
            gain = (cnt / total_bi_mass) * log_diff
            scored_trigrams.append((gain, ctx, w3, p_tri))

    del tri_counts
    del kept_bi_count

    scored_trigrams.sort(key=lambda x: (-x[0], x[1], x[2]))
    kept_tri_by_ctx: Dict[int, List[Tuple[int, float]]] = defaultdict(list)
    total_kept_trigrams = 0
    for _gain, ctx, w3, p_tri in scored_trigrams:
        if total_kept_trigrams >= max_trigrams:
            break
        bucket = kept_tri_by_ctx.get(ctx)
        if bucket is None:
            if len(kept_tri_by_ctx) >= max_trigram_contexts:
                continue
            bucket = []
            kept_tri_by_ctx[ctx] = bucket
        if len(bucket) >= TRIGRAM_MAX_PER_CONTEXT:
            continue
        bucket.append((w3, p_tri))
        total_kept_trigrams += 1

    del scored_trigrams
    print(f"Kept {total_kept_trigrams:,} trigrams across {len(kept_tri_by_ctx):,} contexts")

    # ---- Serialize OKLM v1 Binary ----
    print(f"Serializing OKLM v1 binary to {output_path}...")

    # 1. UGRV: (vocabCount + 1) * 4B
    ugrv = bytearray()
    for w in range(vocab_count):
        ugrv.extend(
            struct.pack(
                "<HH",
                quantize(uni_neg_log10[w], QUANT_SCALE),
                quantize(backoff_neg_log10[w], BACKOFF_SCALE),
            )
        )
    # BOS entry at index vocab_count
    ugrv.extend(struct.pack("<HH", 0, quantize(backoff_neg_log10[bos_id], BACKOFF_SCALE)))

    # 2. BROW + BVAL + BTIX + BTOP
    brow = bytearray()
    bval = bytearray()
    btix = bytearray()
    btop = bytearray()

    bval_elem_offset = 0
    btop_elem_offset = 0
    high_degree_rows = 0

    for w1 in range(vocab_count + 1):
        brow.extend(struct.pack("<I", bval_elem_offset))
        row = kept_bi_rows[w1]
        if not row:
            continue
        # BVAL sorted by w2 ascending for binary search.
        row_by_w2 = sorted(row, key=lambda x: x[0])
        for w2, p_bi in row_by_w2:
            bval.extend(struct.pack("<HH", w2, quantize(-math.log10(p_bi), QUANT_SCALE)))
        bval_elem_offset += len(row_by_w2)

        # BTOP precomputed top-24 followers for high-degree rows (deg > 32).
        if len(row) > BTOP_MIN_DEGREE:
            top = sorted(row, key=lambda x: (quantize(-math.log10(x[1]), QUANT_SCALE), x[0]))[:BTOP_LIMIT]
            btix.extend(struct.pack("<HHI", w1, len(top), btop_elem_offset))
            for w2, p_bi in top:
                btop.extend(struct.pack("<HH", w2, quantize(-math.log10(p_bi), QUANT_SCALE)))
            btop_elem_offset += len(top)
            high_degree_rows += 1

    brow.extend(struct.pack("<I", bval_elem_offset))  # Sentinel end offset

    # 3. TCTX + TVAL (with 9-bit trigram backoff weight alpha3 packed into TCTX metadata)
    tctx = bytearray()
    tval = bytearray()
    tval_elem_offset = 0
    for ctx in sorted(kept_tri_by_ctx.keys()):
        w2 = ctx & 0xFFFF
        followers = kept_tri_by_ctx[ctx]
        # Sort best-first (lowest quantized negLog10Prob, tie-break w3 asc).
        followers_sorted = sorted(
            followers, key=lambda x: (quantize(-math.log10(x[1]), QUANT_SCALE), x[0])
        )
        count = len(followers_sorted)
        assert count <= 31 and tval_elem_offset < (1 << 18)
        sum_p_tri = sum(p for _, p in followers_sorted)
        sum_p_bi = sum(get_bi_prob(w2, w3) for w3, _ in followers_sorted)
        num = max(1e-4, 1.0 - sum_p_tri)
        den = max(1e-4, 1.0 - sum_p_bi)
        alpha3 = min(1.0, max(10.0 ** -3.9, num / den))
        q_backoff3 = min(511, max(0, int(round(-math.log10(alpha3) * TRIGRAM_BACKOFF_SCALE))))
        packed_meta = (tval_elem_offset << 14) | (q_backoff3 << 5) | count
        tctx.extend(struct.pack("<II", ctx, packed_meta))
        for w3, p_tri in followers_sorted:
            tval.extend(struct.pack("<HH", w3, quantize(-math.log10(p_tri), QUANT_SCALE)))
        tval_elem_offset += count

    sections: List[Tuple[bytes, bytearray]] = [
        (b"UGRV", ugrv),
        (b"BROW", brow),
        (b"BVAL", bval),
        (b"BTIX", btix),
        (b"BTOP", btop),
        (b"TCTX", tctx),
        (b"TVAL", tval),
    ]

    for _, payload in sections:
        align4(payload)

    table_offset = HEADER_SIZE
    data_offset = table_offset + len(sections) * SECTION_ENTRY_SIZE
    if data_offset % SECTION_ALIGNMENT:
        data_offset += SECTION_ALIGNMENT - (data_offset % SECTION_ALIGNMENT)

    header = struct.pack(
        "<4sHHIQHHff",
        MAGIC,
        VERSION,
        FLAGS,
        vocab_count,
        vocab_hash,
        len(sections),
        0,
        QUANT_SCALE,
        BACKOFF_SCALE,
    )
    assert len(header) == HEADER_SIZE

    section_table = bytearray()
    cursor = data_offset
    for tag, payload in sections:
        section_table.extend(struct.pack("<4sII", tag, cursor, len(payload)))
        cursor += len(payload)

    out = bytearray(header)
    out.extend(section_table)
    align4(out)
    assert len(out) == data_offset
    for _, payload in sections:
        out.extend(payload)

    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_bytes(out)

    total_bytes = len(out)
    print(f"Wrote {output_path} ({total_bytes:,} bytes = {total_bytes / (1024 * 1024):.2f} MB)")
    for tag, payload in sections:
        print(f"  {tag.decode('ascii')}: {len(payload):>9,} bytes")
    print(
        f"  Summary: bigrams={bval_elem_offset:,}, highDegreeRows={high_degree_rows:,}, "
        f"trigramContexts={len(kept_tri_by_ctx):,}, trigrams={tval_elem_offset:,}, "
        f"elapsed={time.time() - t0:.1f}s"
    )
    return {
        "bytes": float(total_bytes),
        "bigrams": float(bval_elem_offset),
        "trigram_contexts": float(len(kept_tri_by_ctx)),
        "trigrams": float(tval_elem_offset),
    }


def evaluate_binary(bin_path: Path, vocab_path: Path) -> None:
    """Quick Python sanity check of the serialized OKLM v1 binary."""
    words, keys, word_to_id, expected_hash = load_vocab(vocab_path)
    data = bin_path.read_bytes()
    magic, version, flags, vocab_count, vocab_hash, sec_count, _res, q_scale, b_scale = struct.unpack_from(
        "<4sHHIQHHff", data, 0
    )
    assert magic == MAGIC and version == VERSION and vocab_count == len(words)
    assert vocab_hash == expected_hash, f"Hash mismatch: {vocab_hash:#x} != {expected_hash:#x}"
    bos_id = vocab_count

    sections: Dict[str, Tuple[int, int]] = {}
    for i in range(sec_count):
        tag_b, off, length = struct.unpack_from("<4sII", data, HEADER_SIZE + i * SECTION_ENTRY_SIZE)
        sections[tag_b.decode("ascii")] = (off, length)

    ugrv_off, _ = sections["UGRV"]
    brow_off, _ = sections["BROW"]
    bval_off, _ = sections["BVAL"]
    btix_off, btix_len = sections["BTIX"]
    btop_off, _ = sections["BTOP"]
    tctx_off, tctx_len = sections["TCTX"]
    tval_off, _ = sections["TVAL"]

    def ugrv(w: int) -> Tuple[float, float]:
        p_q, a_q = struct.unpack_from("<HH", data, ugrv_off + w * 4)
        return p_q / q_scale, a_q / b_scale

    def brow_range(w1: int) -> Tuple[int, int]:
        s, e = struct.unpack_from("<II", data, brow_off + w1 * 4)
        return s, e

    def bigram_nlp(w1: int, w2: int) -> float:
        lo, hi = brow_range(w1)
        while lo < hi:
            mid = (lo + hi) // 2
            mw2, mp = struct.unpack_from("<HH", data, bval_off + mid * 4)
            if mw2 == w2:
                return mp / q_scale
            if mw2 < w2:
                lo = mid + 1
            else:
                hi = mid
        _, alpha = ugrv(w1)
        uni_p, _ = ugrv(w2)
        return alpha + uni_p

    def trigram_entry(w1: int, w2: int) -> Tuple[List[Tuple[int, float]], float]:
        target = (w1 << 16) | w2
        lo, hi = 0, tctx_len // 8
        while lo < hi:
            mid = (lo + hi) // 2
            packed, meta = struct.unpack_from("<II", data, tctx_off + mid * 8)
            if packed == target:
                off = meta >> 14
                q_b3 = (meta >> 5) & 0x1FF
                cnt = meta & 0x1F
                return (
                    [
                        (w3, pq / q_scale)
                        for w3, pq in (
                            struct.unpack_from("<HH", data, tval_off + (off + k) * 4) for k in range(cnt)
                        )
                    ],
                    q_b3 / TRIGRAM_BACKOFF_SCALE,
                )
            if packed < target:
                lo = mid + 1
            else:
                hi = mid
        return [], 0.0

    def cond_nlp(w: int, w1: Optional[int], w2: Optional[int]) -> float:
        if w2 is None:
            return ugrv(w)[0]
        backoff3 = 0.0
        if w1 is not None:
            tri_rows, backoff3 = trigram_entry(w1, w2)
            for tw3, tnlp in tri_rows:
                if tw3 == w:
                    return tnlp
        return backoff3 + bigram_nlp(w2, w)

    def top_followers(w1: Optional[int], w2: int, limit: int = 5) -> List[Tuple[str, float]]:
        merged: Dict[int, float] = {}
        backoff3 = 0.0
        if w1 is not None:
            tri_rows, backoff3 = trigram_entry(w1, w2)
            for w3, nlp in tri_rows:
                merged[w3] = nlp
        # Check BTIX first
        found_btix = False
        lo, hi = 0, btix_len // 8
        while lo < hi:
            mid = (lo + hi) // 2
            mw1, cnt, off = struct.unpack_from("<HHI", data, btix_off + mid * 8)
            if mw1 == w2:
                found_btix = True
                for k in range(cnt):
                    fw2, pq = struct.unpack_from("<HH", data, btop_off + (off + k) * 4)
                    if fw2 not in merged:
                        merged[fw2] = backoff3 + pq / q_scale
                break
            if mw1 < w2:
                lo = mid + 1
            else:
                hi = mid
        if not found_btix:
            s, e = brow_range(w2)
            for idx in range(s, e):
                fw2, pq = struct.unpack_from("<HH", data, bval_off + idx * 4)
                if fw2 not in merged:
                    merged[fw2] = backoff3 + pq / q_scale
        ranked = sorted(merged.items(), key=lambda x: (x[1], x[0]))[:limit]
        return [(words[wid], nlp) for wid, nlp in ranked]

    print("\n--- Sanity Evaluation ---")
    prompts = [
        ("<s>", None, bos_id),
        ("let me", word_to_id["let"], word_to_id["me"]),
        ("on my", word_to_id["on"], word_to_id["my"]),
        ("I don't", word_to_id["i"], word_to_id["don't"]),
        ("going to", word_to_id["going"], word_to_id["to"]),
        ("a lot", word_to_id["a"], word_to_id["lot"]),
        ("thank", bos_id, word_to_id["thank"]),
        ("sounds", bos_id, word_to_id["sounds"]),
        ("see you", word_to_id["see"], word_to_id["you"]),
        ("how are", word_to_id["how"], word_to_id["are"]),
        ("based", None, word_to_id["based"]),
        ("I am", word_to_id["i"], word_to_id["am"]),
    ]
    for label, w1, w2 in prompts:
        preds = ", ".join(f"{w} ({nlp:.2f})" for w, nlp in top_followers(w1, w2, 5))
        print(f"  {label:12s} -> {preds}")

    print("\n--- Contextual deltaLM Checks (lambda=0.35, clamp [-0.55, +0.25]) ---")
    pairs = [
        ("based", None, word_to_id["based"], "on", "in"),
        ("going", None, word_to_id["going"], "to", "do"),
        ("let me", word_to_id["let"], word_to_id["me"], "know", "now"),
        ("I have", word_to_id["i"], word_to_id["have"], "done", "some"),
        ("I want", word_to_id["i"], word_to_id["want"], "some", "done"),
        ("on my", word_to_id["on"], word_to_id["my"], "way", "day"),
        ("at", None, word_to_id["at"], "home", "come"),
    ]
    for label, w1, w2, good, bad in pairs:
        for cand in (good, bad):
            wid = word_to_id[cand]
            raw = 0.35 * (cond_nlp(wid, w1, w2) - ugrv(wid)[0])
            delta = max(-0.55, min(0.25, raw))
            print(f"  {label:10s} + {cand:6s}: deltaLM={delta:+.3f} (raw={raw:+.3f})")


def main() -> None:
    parser = argparse.ArgumentParser(description="Build OpenKeyboard English n-gram LM (OKLM v1).")
    parser.add_argument("--vocab", type=Path, default=DEFAULT_VOCAB, help="Path to en.txt")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT, help="Output path for en_lm.bin")
    parser.add_argument("--cache-dir", type=Path, default=DEFAULT_CACHE_DIR, help="Directory for downloaded corpora")
    parser.add_argument("--download", action="store_true", help="Download default corpora if not cached")
    parser.add_argument("--leipzig", type=Path, action="append", default=[], help="Extra Leipzig .tar.gz corpus")
    parser.add_argument("--tatoeba", type=Path, action="append", default=[], help="Extra Tatoeba .tsv.bz2 corpus")
    parser.add_argument("--text", type=Path, action="append", default=[], help="Extra plain UTF-8 text corpus")
    parser.add_argument("--subs-lines", type=int, default=5_000_000, help="Lines to stream from OPUS OpenSubtitles")
    parser.add_argument("--no-subs", action="store_true", help="Skip OPUS OpenSubtitles conversational corpus")
    parser.add_argument("--max-bigrams", type=int, default=500_000, help="Maximum bigrams to retain")
    parser.add_argument("--max-trigrams", type=int, default=140_000, help="Maximum trigrams to retain")
    parser.add_argument("--max-trigram-contexts", type=int, default=40_000, help="Maximum trigram contexts")
    parser.add_argument("--eval", action="store_true", help="Run sanity evaluation after building")
    args = parser.parse_args()

    sources: List[Tuple[str, Path, float]] = []
    if args.download:
        print(f"Preparing corpora in {args.cache_dir}...")
        for fname, url, weight in LEIPZIG_URLS:
            sources.append(("leipzig", download_file(url, args.cache_dir / fname), weight))
        t_name, t_url, t_weight = TATOEBA_SPEC
        sources.append(("tatoeba", download_file(t_url, args.cache_dir / t_name), t_weight))
        if not args.no_subs and args.subs_lines > 0:
            subs_name = f"opensubtitles_2018_en_{args.subs_lines}.txt.gz"
            sources.append(
                (
                    "gz",
                    download_opensubtitles_prefix(OPENSUBTITLES_URL, args.cache_dir / subs_name, args.subs_lines),
                    OPENSUBTITLES_WEIGHT,
                )
            )

    for p in args.leipzig:
        sources.append(("leipzig", p, 1.0))
    for p in args.tatoeba:
        sources.append(("tatoeba", p, 1.5))
    for p in args.text:
        sources.append(("txt", p, 1.0))

    if not sources:
        sys.exit("No corpus sources specified. Pass --download or --leipzig/--tatoeba/--text.")

    build_model(
        vocab_path=args.vocab,
        output_path=args.output,
        sources=sources,
        max_bigrams=args.max_bigrams,
        max_trigrams=args.max_trigrams,
        max_trigram_contexts=args.max_trigram_contexts,
        subs_lines=args.subs_lines,
    )
    if args.eval:
        evaluate_binary(args.output, args.vocab)


if __name__ == "__main__":
    main()
