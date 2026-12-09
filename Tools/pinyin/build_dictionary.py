#!/usr/bin/env python3
"""Builds Packages/KeyboardCore/Sources/KeyboardCore/Resources/pinyin.dict.

Usage: python3 Tools/pinyin/build_dictionary.py

Binary format (v2, little-endian, 4-byte aligned sections; read by PinyinDictionary.swift):
  Header: "OKPD"(4) version(u16) section_count(u16) total_weight(f64) [tag(4) offset(u32) length(u32)]*
  SYLL (12B/syllable, sorted ASCII; id = index): letters(6s, 'v'=ü) len(u8) flags(u8: 1=no_vowel) single_char_weight(f32)
  ENTR: per entry of n chars: n syllable_ids(u16) + n UTF-16LE code units
  IX9K (12B, sorted by 9-key digits, -weight, word): entr_offset(u32) weight(f32) syll_count(u8) key_len(u8) last_syll_offset(u8) flags(u8: 1=no_vowel, 2=rare)
  IN9K (12B, excludes no-vowel, sorted by initials digits, -weight, word): entr_offset(u32) weight(f32) packed(u32: count[0:8] | syll0[8:20] | syll1[20:32])
"""

import struct
import sys
from pathlib import Path
from typing import Callable, Dict, Iterator, List, NamedTuple, Tuple

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent
OUTPUT = REPO / "Packages/KeyboardCore/Sources/KeyboardCore/Resources/pinyin.dict"
OVERRIDES = ROOT / "overrides.txt"

VERSION = 2
RARE_WEIGHT_FACTOR = 0.1
# AOSP gives vowel-less readings (e.g. 嗯 "n"/"ng") the full char frequency.
NO_VOWEL_WEIGHT_FACTOR = 0.05
VOWELS = set("aeiouv")

FLAG_NO_VOWEL = 1
FLAG_RARE = 2

MAX_SYLLABLE_LENGTH = 6
MAX_UINT8 = 255
MAX_BMP_CODEPOINT = 0xFFFF
MAX_INITIALS_SYLLABLE_ID = 0xFFF
HEADER_FIXED_SIZE = 16
SECTION_ENTRY_SIZE = 12
SECTION_ALIGNMENT = 4


class Row(NamedTuple):
    word: str
    syllables: Tuple[str, ...]
    frequency: float
    rare: bool


class Source(NamedTuple):
    reader: Callable[[Path], Iterator[Row]]
    path: Path
    frequency_scale: float


class IndexSpec(NamedTuple):
    full_tag: str
    initials_tag: str
    encode_letter: Callable[[str], str]


class EncodedEntry(NamedTuple):
    row: Row
    weight: float
    offset: int


def read_aosp(path: Path) -> Iterator[Row]:
    """AOSP PinyinIME rawdict: `word frequency gbk_flag syllable...` in UTF-16."""
    for line in path.read_text(encoding="utf-16").split("\n"):
        fields = line.split()
        if not fields:
            continue
        word, frequency, flag, syllables = fields[0], float(fields[1]), fields[2], tuple(fields[3:])
        outside_gb2312 = flag == "1"
        if outside_gb2312 and len(word) > 1:
            continue
        yield Row(word, syllables, frequency, rare=outside_gb2312)


SOURCES: List[Source] = [
    Source(read_aosp, ROOT / "sources/aosp-pinyinime/rawdict_utf16_65105_freq.txt", 1.0),
]

NINE_KEY = {letter: digit for digit, letters in {
    "2": "abc", "3": "def", "4": "ghi", "5": "jkl", "6": "mno", "7": "pqrs", "8": "tuv", "9": "wxyz",
}.items() for letter in letters}

INDEXES: List[IndexSpec] = [
    IndexSpec("IX9K", "IN9K", NINE_KEY.__getitem__),
]


def is_valid(row: Row) -> bool:
    return (
        len(row.word) == len(row.syllables)
        and 0 < len(row.word) <= MAX_UINT8
        and all(ord(c) <= MAX_BMP_CODEPOINT for c in row.word)
        and all(0 < len(s) <= MAX_SYLLABLE_LENGTH and s.isascii() and s.isalpha() and s.islower() for s in row.syllables)
        and row.frequency > 0
    )


def merged_rows() -> Dict[Tuple[str, Tuple[str, ...]], Row]:
    rows: Dict[Tuple[str, Tuple[str, ...]], Row] = {}
    for source in SOURCES:
        for row in source.reader(source.path):
            row = row._replace(frequency=row.frequency * source.frequency_scale)
            if not is_valid(row):
                sys.exit(f"{source.path.name}: unusable row {row}")
            key = (row.word, row.syllables)
            known = rows.get(key)
            if known is None or row.frequency > known.frequency:
                rare_in_all_sources = row.rare and (known is None or known.rare)
                rows[key] = row._replace(rare=rare_in_all_sources)

    for number, line in enumerate(OVERRIDES.read_text(encoding="utf-8").split("\n"), start=1):
        fields = line.split("#")[0].split()
        if not fields:
            continue
        if fields[0] == "remove" and len(fields) >= 3:
            key = (fields[1], tuple(fields[2:]))
            if key not in rows:
                sys.exit(f"overrides.txt:{number}: nothing to remove for {line!r}")
            del rows[key]
        elif fields[0] == "set" and len(fields) >= 4:
            row = Row(fields[1], tuple(fields[3:]), float(fields[2]), False)
            if not is_valid(row):
                sys.exit(f"overrides.txt:{number}: unusable row {line!r}")
            rows[(row.word, row.syllables)] = row
        else:
            sys.exit(f"overrides.txt:{number}: cannot read {line!r}")
    return rows


def float32(value: float) -> float:
    return struct.unpack("<f", struct.pack("<f", value))[0]


def pack_initials_meta(syllable_ids: List[int]) -> int:
    second_id = syllable_ids[1] if len(syllable_ids) > 1 else 0
    return len(syllable_ids) | (syllable_ids[0] << 8) | (second_id << 20)


def full_index_sort_key(encode_letter: Callable[[str], str], entry: EncodedEntry) -> Tuple[str, float, str]:
    digits = "".join(encode_letter(c) for s in entry.row.syllables for c in s)
    return (digits, -entry.weight, entry.row.word)


def initials_index_sort_key(encode_letter: Callable[[str], str], entry: EncodedEntry) -> Tuple[str, float, str]:
    initials = "".join(encode_letter(s[0]) for s in entry.row.syllables)
    return (initials, -entry.weight, entry.row.word)


def build() -> bytes:
    rows = merged_rows()
    syllables = sorted({s for row in rows.values() for s in row.syllables})
    syllable_id = {s: i for i, s in enumerate(syllables)}
    no_vowel = {s for s in syllables if not VOWELS & set(s)}

    entries: List[EncodedEntry] = []
    blob = bytearray()
    syllable_weight = dict.fromkeys(syllables, 0.0)
    for key in sorted(rows):
        row = rows[key]
        weight = row.frequency
        if row.rare:
            weight *= RARE_WEIGHT_FACTOR
        if no_vowel & set(row.syllables):
            weight *= NO_VOWEL_WEIGHT_FACTOR
        weight = float32(weight)
        if len(row.word) == 1:
            syllable_weight[row.syllables[0]] += weight
        entries.append(EncodedEntry(row, weight, len(blob)))
        blob += struct.pack(f"<{len(row.syllables)}H", *(syllable_id[s] for s in row.syllables))
        blob += row.word.encode("utf-16-le")
    total_weight = sum(entry.weight for entry in entries)

    sections: List[Tuple[str, bytes]] = []
    sections.append(("SYLL", b"".join(
        struct.pack("<6sBBf", s.encode("ascii"), len(s), FLAG_NO_VOWEL if s in no_vowel else 0, syllable_weight[s])
        for s in syllables
    )))
    sections.append(("ENTR", bytes(blob)))
    if len(syllables) > MAX_INITIALS_SYLLABLE_ID:
        sys.exit("too many syllables for the initials index")
    for spec in INDEXES:
        records = bytearray()
        for entry in sorted(entries, key=lambda e: full_index_sort_key(spec.encode_letter, e)):
            key_length = sum(len(s) for s in entry.row.syllables)
            if key_length > MAX_UINT8:
                sys.exit(f"key too long: {entry.row}")
            flags = (
                (FLAG_NO_VOWEL if no_vowel & set(entry.row.syllables) else 0)
                | (FLAG_RARE if entry.row.rare else 0)
            )
            records += struct.pack(
                "<IfBBBB",
                entry.offset,
                entry.weight,
                len(entry.row.syllables),
                key_length,
                key_length - len(entry.row.syllables[-1]),
                flags,
            )
        sections.append((spec.full_tag, bytes(records)))

        records = bytearray()
        for entry in sorted(entries, key=lambda e: initials_index_sort_key(spec.encode_letter, e)):
            if no_vowel & set(entry.row.syllables):
                continue
            ids = [syllable_id[s] for s in entry.row.syllables]
            records += struct.pack("<IfI", entry.offset, entry.weight, pack_initials_meta(ids))
        sections.append((spec.initials_tag, bytes(records)))

    header_size = HEADER_FIXED_SIZE + SECTION_ENTRY_SIZE * len(sections)
    table = bytearray()
    body = bytearray()
    for tag, data in sections:
        while (header_size + len(body)) % SECTION_ALIGNMENT:
            body += b"\0"
        table += struct.pack("<4sII", tag.encode("ascii"), header_size + len(body), len(data))
        body += data
    header = b"OKPD" + struct.pack("<HHd", VERSION, len(sections), total_weight)

    print(f"{len(entries)} entries ({sum(1 for e in entries if len(e.row.word) == 1)} single characters, "
          f"{sum(1 for e in entries if e.row.rare)} rare), {len(syllables)} syllables")
    return bytes(header + table + body)


if __name__ == "__main__":
    data = build()
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_bytes(data)
    print(f"wrote {OUTPUT.relative_to(REPO)}: {len(data)} bytes")
