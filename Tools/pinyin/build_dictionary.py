#!/usr/bin/env python3
"""Builds the pinyin dictionary the keyboard maps into memory.

    python3 Tools/pinyin/build_dictionary.py

reads the word lists under Tools/pinyin/sources, applies
Tools/pinyin/overrides.txt, and writes
Packages/KeyboardCore/Sources/KeyboardCore/Resources/pinyin.dict.
The output depends only on those inputs, so a rebuild without changes gives
the same bytes. Needs Python 3.8 or later and nothing else.

To merge in another word list, add a function like `read_aosp` that yields
`Row`s and list it in `SOURCES` with a factor that brings its frequencies onto
the AOSP scale.

File format (version 2, little-endian; PinyinDictionary.swift reads it).
Version 2 added the "IN9K" section; nothing else changed.

    header
        0   4   magic "OKPD"
        4   2   version
        6   2   section count
        8   8   total weight of all entries (float64)
        16  12 per section: tag (4 ASCII bytes), offset (u32), length (u32)

    section "SYLL": the syllables in alphabetical order, 12 bytes each. A
    syllable's id is its position.
        0   6   letters, ASCII, zero padded ("v" stands for ü)
        6   1   letter count
        7   1   flags: 1 = has no vowel ("n", "ng", "hng")
        8   4   weight: summed weight of its single characters (float32)

    section "ENTR": the words. An entry of n characters is n syllable ids
    (u16 each) followed by its n UTF-16 code units. Entries are found through
    an index, which also holds n.

    section "IX9K": one 12-byte record per entry, sorted by the entry's key on
    a 9-key pad (its letters as the digits 2 to 9, syllables run together),
    then by weight, heaviest first. So the entries for a digit string are one
    run found by binary search, already ranked, and the entries starting with
    a digit string are one run too.
        0   4   offset of the entry in "ENTR"
        4   4   weight (float32)
        8   1   syllable count
        9   1   key length (letters in all syllables)
        10  1   where the last syllable starts in the key
        11  1   flags: 1 = has a syllable with no vowel, 2 = rare character

    section "IN9K": for typing by initials ("64" or "n h" for 你好). One
    12-byte record per entry, sorted by the entry's initials key on a 9-key
    pad (the digit of the first letter of each syllable), then by weight,
    heaviest first. So the words with given initials are one run found by
    binary search, already ranked, and within the entries that share their
    first initials those with no further syllable come first. Entries with a
    syllable that has no vowel are left out. Single characters are in it too:
    the run for one digit is the characters that start with it.
        0   4   offset of the entry in "ENTR"
        4   4   weight (float32)
        8   4   u32: syllable count in bits 0-7, the id of the first syllable
                in bits 8-19 and of the second in bits 20-31 (0 if there is
                none), so that two-character words are checked without
                looking the entry up

    Another key coding (plain letters, for a QWERTY pinyin keyboard) is one
    more pair of sections with the same records in another order; see
    `INDEXES`.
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
# Rare and traditional single characters stay reachable but rank below the
# common ones.
RARE_WEIGHT_FACTOR = 0.1
# 嗯 as "n" or "ng" and the like: the list gives each reading the character's
# whole frequency, which on a 9-key pad would put 嗯 right behind 你 for "64".
NO_VOWEL_WEIGHT_FACTOR = 0.05
VOWELS = set("aeiouv")

FLAG_NO_VOWEL = 1
FLAG_RARE = 2


class Row(NamedTuple):
    word: str
    syllables: Tuple[str, ...]
    frequency: float
    rare: bool


def read_aosp(path: Path) -> Iterator[Row]:
    """AOSP PinyinIME rawdict: `word frequency gbk_flag syllable...` in UTF-16."""
    for line in path.read_text(encoding="utf-16").split("\n"):
        fields = line.split()
        if not fields:
            continue
        word, frequency, flag, syllables = fields[0], float(fields[1]), fields[2], tuple(fields[3:])
        rare = flag == "1"
        # The flag marks characters outside GB2312. The few words carrying it
        # are dropped; the characters are kept as rare.
        if rare and len(word) > 1:
            continue
        yield Row(word, syllables, frequency, rare)


# (reader, path, factor applied to its frequencies)
SOURCES: List[Tuple[Callable[[Path], Iterator[Row]], Path, float]] = [
    (read_aosp, ROOT / "sources/aosp-pinyinime/rawdict_utf16_65105_freq.txt", 1.0),
]

NINE_KEY = {letter: digit for digit, letters in {
    "2": "abc", "3": "def", "4": "ghi", "5": "jkl", "6": "mno", "7": "pqrs", "8": "tuv", "9": "wxyz",
}.items() for letter in letters}

# (index tag, initials index tag) -> the code each letter is typed with.
INDEXES: Dict[Tuple[str, str], Callable[[str], str]] = {
    ("IX9K", "IN9K"): lambda letter: NINE_KEY[letter],
    # ("IXAZ", "INAZ"): lambda letter: letter,   # for pinyin on QWERTY
}


def is_valid(row: Row) -> bool:
    return (
        len(row.word) == len(row.syllables)
        and 0 < len(row.word) <= 255
        and all(ord(c) <= 0xFFFF for c in row.word)
        and all(0 < len(s) <= 6 and s.isascii() and s.isalpha() and s.islower() for s in row.syllables)
        and row.frequency > 0
    )


def merged_rows() -> Dict[Tuple[str, Tuple[str, ...]], Row]:
    rows: Dict[Tuple[str, Tuple[str, ...]], Row] = {}
    for reader, path, factor in SOURCES:
        for row in reader(path):
            row = row._replace(frequency=row.frequency * factor)
            if not is_valid(row):
                sys.exit(f"{path.name}: unusable row {row}")
            key = (row.word, row.syllables)
            known = rows.get(key)
            if known is None or row.frequency > known.frequency:
                # Common in any source wins over rare in another.
                rows[key] = row._replace(rare=row.rare and (known is None or known.rare))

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


def build() -> bytes:
    rows = merged_rows()
    syllables = sorted({s for row in rows.values() for s in row.syllables})
    syllable_id = {s: i for i, s in enumerate(syllables)}
    no_vowel = {s for s in syllables if not VOWELS & set(s)}

    entries = []  # (row, weight, offset)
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
        entries.append((row, weight, len(blob)))
        blob += struct.pack(f"<{len(row.syllables)}H", *(syllable_id[s] for s in row.syllables))
        blob += row.word.encode("utf-16-le")
    total_weight = sum(weight for _, weight, _ in entries)

    sections: List[Tuple[str, bytes]] = []
    sections.append(("SYLL", b"".join(
        struct.pack("<6sBBf", s.encode("ascii"), len(s), FLAG_NO_VOWEL if s in no_vowel else 0, syllable_weight[s])
        for s in syllables
    )))
    sections.append(("ENTR", bytes(blob)))
    if len(syllables) > 0xFFF:
        sys.exit("too many syllables for the initials index")
    for (tag, initials_tag), code in INDEXES.items():
        def sort_key(entry):
            row, weight, _ = entry
            return ("".join(code(c) for s in row.syllables for c in s), -weight, row.word)
        records = bytearray()
        for row, weight, offset in sorted(entries, key=sort_key):
            key_length = sum(len(s) for s in row.syllables)
            if key_length > 255:
                sys.exit(f"key too long: {row}")
            flags = (FLAG_NO_VOWEL if no_vowel & set(row.syllables) else 0) | (FLAG_RARE if row.rare else 0)
            records += struct.pack(
                "<IfBBBB", offset, weight, len(row.syllables), key_length, key_length - len(row.syllables[-1]), flags
            )
        sections.append((tag, bytes(records)))

        def initials_key(entry):
            row, weight, _ = entry
            return ("".join(code(s[0]) for s in row.syllables), -weight, row.word)
        records = bytearray()
        for row, weight, offset in sorted(entries, key=initials_key):
            if no_vowel & set(row.syllables):
                continue
            ids = [syllable_id[s] for s in row.syllables]
            second = ids[1] if len(ids) > 1 else 0
            records += struct.pack("<IfI", offset, weight, len(ids) | ids[0] << 8 | second << 20)
        sections.append((initials_tag, bytes(records)))

    header_size = 16 + 12 * len(sections)
    table = bytearray()
    body = bytearray()
    for tag, data in sections:
        while (header_size + len(body)) % 4:
            body += b"\0"
        table += struct.pack("<4sII", tag.encode("ascii"), header_size + len(body), len(data))
        body += data
    header = b"OKPD" + struct.pack("<HHd", VERSION, len(sections), total_weight)

    print(f"{len(entries)} entries ({sum(1 for r, _, _ in entries if len(r.word) == 1)} single characters, "
          f"{sum(1 for r, _, _ in entries if r.rare)} rare), {len(syllables)} syllables")
    return bytes(header + table + body)


if __name__ == "__main__":
    data = build()
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_bytes(data)
    print(f"wrote {OUTPUT.relative_to(REPO)}: {len(data)} bytes")
