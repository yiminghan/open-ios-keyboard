#!/usr/bin/env python3
"""Builds official Unicode Emoji catalog and per-language keyword maps for KeyboardCore.

Sources (Unicode License v3):
  - Unicode Emoji latest (18.0, superset of 17.0): canonical fully-qualified emoji order & categories
  - Unicode CLDR main annotations & annotationsDerived (en, zh): official TTS names & keywords

Outputs in Packages/KeyboardCore/Sources/KeyboardCore/Resources/Emoji/:
  - catalog.json: ordered categories -> [emoji]
  - keywords-en.json: { emoji: [primaryName, keyword1, keyword2, ...] }
  - keywords-zh-Hans.json: { emoji: [primaryName, keyword1, keyword2, ...] }

Usage:
  python3 Tools/emoji/build_emoji_data.py
"""

import json
import sys
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Dict, List, Tuple

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent
OUTPUT_DIR = REPO / "Packages/KeyboardCore/Sources/KeyboardCore/Resources/Emoji"

EMOJI_VERSION = "18.0"
CLDR_RELEASE = "main"

EMOJI_TEST_URL = "https://unicode.org/Public/emoji/latest/emoji-test.txt"
CLDR_BASE_URL = f"https://raw.githubusercontent.com/unicode-org/cldr/{CLDR_RELEASE}/common"

# Map official Unicode groups into the 8 standard iOS emoji keyboard categories.
GROUP_TO_CATEGORY = {
    "Smileys & Emotion": "smileysAndPeople",
    "People & Body": "smileysAndPeople",
    "Animals & Nature": "animalsAndNature",
    "Food & Drink": "foodAndDrink",
    "Activities": "activities",
    "Travel & Places": "travelAndPlaces",
    "Objects": "objects",
    "Symbols": "symbols",
    "Flags": "flags",
}

CATEGORY_ORDER = [
    "smileysAndPeople",
    "animalsAndNature",
    "foodAndDrink",
    "activities",
    "travelAndPlaces",
    "objects",
    "symbols",
    "flags",
]

# Language output tag -> CLDR locale code
LANGUAGES = {
    "en": "en",
    "zh-Hans": "zh",
}

SKIN_TONE_CODEPOINTS = range(0x1F3FB, 0x1F400)


def fetch_text(url: str) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": "OpenKeyboard-EmojiBuilder/1.0"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return resp.read().decode("utf-8")


def has_skin_tone(codepoints: List[int]) -> bool:
    return any(cp in SKIN_TONE_CODEPOINTS for cp in codepoints)


def parse_emoji_test(text: str) -> Tuple[Dict[str, List[str]], Dict[str, str]]:
    """Returns (category -> [emoji], emoji -> unicode_english_name)."""
    categories: Dict[str, List[str]] = {cat: [] for cat in CATEGORY_ORDER}
    fallback_names: Dict[str, str] = {}
    current_group = None

    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        if line.startswith("# group:"):
            current_group = line.split(":", 1)[1].strip()
            continue
        if line.startswith("#"):
            continue
        if current_group not in GROUP_TO_CATEGORY:
            continue

        # Format: "1F600 ; fully-qualified # 😀 E1.0 grinning face"
        if ";" not in line or "#" not in line:
            continue
        left, comment = line.split("#", 1)
        code_part, status = [part.strip() for part in left.split(";", 1)]
        if status != "fully-qualified":
            continue

        codepoints = [int(h, 16) for h in code_part.split()]
        if has_skin_tone(codepoints):
            continue

        emoji = "".join(chr(cp) for cp in codepoints)
        cat = GROUP_TO_CATEGORY[current_group]
        categories[cat].append(emoji)

        # Extract fallback English name from comment: "<emoji> E<ver> <name>"
        comment_parts = comment.strip().split(None, 2)
        if len(comment_parts) >= 3:
            fallback_names[emoji] = comment_parts[2].strip()

    return categories, fallback_names


def parse_cldr_annotations(xml_text: str) -> Tuple[Dict[str, str], Dict[str, List[str]]]:
    """Parses CLDR annotation XML into (cp -> tts_name, cp -> [keywords])."""
    tts: Dict[str, str] = {}
    keywords: Dict[str, List[str]] = {}
    root = ET.fromstring(xml_text)
    for elem in root.findall(".//annotation"):
        cp = elem.attrib.get("cp")
        text = (elem.text or "").strip()
        if not cp or not text:
            continue
        if elem.attrib.get("type") == "tts":
            tts[cp] = text
        else:
            kws = [k.strip() for k in text.split("|") if k.strip()]
            if kws:
                keywords[cp] = kws
    return tts, keywords


def load_cldr_locale(locale: str) -> Tuple[Dict[str, str], Dict[str, List[str]]]:
    tts: Dict[str, str] = {}
    keywords: Dict[str, List[str]] = {}
    for folder in ("annotations", "annotationsDerived"):
        url = f"{CLDR_BASE_URL}/{folder}/{locale}.xml"
        print(f"Fetching {url} ...")
        xml_text = fetch_text(url)
        t, k = parse_cldr_annotations(xml_text)
        tts.update(t)
        keywords.update(k)
    return tts, keywords


def dedupe_preserving_order(items: List[str]) -> List[str]:
    seen = set()
    result = []
    for item in items:
        norm = item.strip()
        if not norm:
            continue
        key = norm.casefold()
        if key not in seen:
            seen.add(key)
            result.append(norm)
    return result


def lookup_cldr(emoji: str, tts: Dict[str, str], keywords: Dict[str, List[str]]) -> List[str]:
    stripped = emoji.replace("\uFE0F", "")
    # Try exact match first, then without FE0F (CLDR omits variation selector-16 on keys).
    candidates = [emoji]
    if stripped != emoji:
        candidates.append(stripped)

    found_tts = None
    found_kws: List[str] = []
    for key in candidates:
        if found_tts is None and key in tts:
            found_tts = tts[key]
        if not found_kws and key in keywords:
            found_kws = keywords[key]

    combined: List[str] = []
    if found_tts:
        combined.append(found_tts)
        # For derived names like "flag: United States" or "旗: 美国", also include the part after ":".
        for sep in (": ", "：", ":"):
            if sep in found_tts:
                tail = found_tts.split(sep, 1)[1].strip()
                if tail:
                    combined.append(tail)
                break
    combined.extend(found_kws)
    return dedupe_preserving_order(combined)


def main() -> int:
    print(f"Fetching {EMOJI_TEST_URL} ...")
    emoji_test_text = fetch_text(EMOJI_TEST_URL)
    categories, fallback_names = parse_emoji_test(emoji_test_text)

    all_emojis = [e for cat in CATEGORY_ORDER for e in categories[cat]]
    print(f"Parsed {len(all_emojis)} base fully-qualified emojis across {len(CATEGORY_ORDER)} categories:")
    for cat in CATEGORY_ORDER:
        print(f"  - {cat}: {len(categories[cat])}")

    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

    catalog = {
        "version": EMOJI_VERSION,
        "cldrRelease": CLDR_RELEASE,
        "categories": [
            {"id": cat, "emojis": categories[cat]}
            for cat in CATEGORY_ORDER
        ],
    }
    catalog_path = OUTPUT_DIR / "catalog.json"
    catalog_path.write_text(
        json.dumps(catalog, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"Wrote {catalog_path} ({catalog_path.stat().st_size:,} bytes)")

    for lang_tag, cldr_locale in LANGUAGES.items():
        tts, keywords = load_cldr_locale(cldr_locale)
        mapping: Dict[str, List[str]] = {}
        missing = 0
        for emoji in all_emojis:
            kws = lookup_cldr(emoji, tts, keywords)
            if not kws and lang_tag == "en" and emoji in fallback_names:
                kws = [fallback_names[emoji]]
            if kws:
                mapping[emoji] = kws
            else:
                missing += 1

        out_path = OUTPUT_DIR / f"keywords-{lang_tag}.json"
        out_path.write_text(
            json.dumps(mapping, ensure_ascii=False, separators=(",", ":")),
            encoding="utf-8",
        )
        print(
            f"Wrote {out_path} ({out_path.stat().st_size:,} bytes, "
            f"{len(mapping)}/{len(all_emojis)} mapped, {missing} missing)"
        )

    return 0


if __name__ == "__main__":
    sys.exit(main())
