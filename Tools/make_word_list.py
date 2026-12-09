#!/usr/bin/env python3
"""Builds the keyboard's English word list.

Filters wordfreq against SCOWL Hunspell (.dic/.aff: https://github.com/en-wl/wordlist/releases).
Usage: Tools/make_word_list.py --dic en_US.dic --aff en_US.aff --output en.txt
"""

import argparse
import re
from collections import defaultdict
from typing import Dict, Iterator, List, NamedTuple, Optional, Pattern, Set, Tuple

OFFENSIVE_FLAG = "!"
# Hunspell lists every single letter; keep only real words.
ONE_LETTER_WORDS = {"a": "a", "i": "I"}
WORD = re.compile(r"[a-z]+(?:'[a-z]+)*")


class AffixEntry(NamedTuple):
    strip: str
    add: str
    condition: Pattern[str]


class AffixRuleSet(NamedTuple):
    kind: str
    combines: bool
    entries: List[AffixEntry]


class Dictionary(NamedTuple):
    spellings: Dict[str, Set[str]]
    offensive: Set[str]


def read_affix_rules(path: str) -> Dict[str, AffixRuleSet]:
    rules: Dict[str, AffixRuleSet] = {}
    with open(path, encoding="utf-8") as file:
        for line in file:
            fields = line.split("#")[0].split()
            if len(fields) < 4 or fields[0] not in ("PFX", "SFX"):
                continue
            kind, flag = fields[0], fields[1]
            if flag not in rules:
                # Hunspell .aff header: PFX/SFX <flag> <Y|N combines> <count>
                rules[flag] = AffixRuleSet(kind, fields[2] == "Y", [])
                continue
            strip = "" if fields[2] == "0" else fields[2]
            add = "" if fields[3] == "0" else fields[3]
            condition = fields[4] if len(fields) > 4 else "."
            pattern = re.compile(f"^{condition}" if kind == "PFX" else f"{condition}$")
            rules[flag].entries.append(AffixEntry(strip, add, pattern))
    return rules


def apply(rule_set: AffixRuleSet, word: str) -> Iterator[str]:
    for entry in rule_set.entries:
        if not entry.condition.search(word):
            continue
        if rule_set.kind == "PFX":
            yield entry.add + word[len(entry.strip):]
        else:
            yield word[: len(word) - len(entry.strip)] + entry.add


def read_dictionary(dic_path: str, aff_path: str) -> Dictionary:
    rules = read_affix_rules(aff_path)
    spellings: Dict[str, Set[str]] = defaultdict(set)
    offensive: Set[str] = set()
    with open(dic_path, encoding="utf-8") as file:
        next(file)  # Hunspell .dic line 1 is the entry count.
        for line in file:
            stem, _, raw_flags = line.split()[0].partition("/")
            if any(character.isdigit() for character in stem):
                continue
            active_rules = [rules[flag] for flag in raw_flags if flag in rules]
            prefixes = [rule for rule in active_rules if rule.kind == "PFX"]
            suffixes = [rule for rule in active_rules if rule.kind == "SFX"]

            forms = {stem}
            suffixed = {(form, rule.combines) for rule in suffixes for form in apply(rule, stem)}
            forms.update(form for form, _ in suffixed)
            for prefix in prefixes:
                forms.update(apply(prefix, stem))
                if prefix.combines:
                    forms.update(
                        prefixed
                        for form, combines in suffixed if combines
                        for prefixed in apply(prefix, form)
                    )

            for form in forms:
                spellings[form.lower()].add(form)
            if OFFENSIVE_FLAG in raw_flags:
                offensive.update(form.lower() for form in forms)
    return Dictionary(spellings, offensive)


def prefer_title_case(form: str) -> Tuple[bool, str]:
    return (form != form.capitalize(), form)


def spelling(word: str, spellings: Dict[str, Set[str]]) -> Optional[str]:
    if len(word) == 1:
        return ONE_LETTER_WORDS.get(word)
    known = spellings.get(word)
    if not known:
        return None
    if word in known:
        return word
    return min(known, key=prefer_title_case)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--dic", required=True, help="SCOWL Hunspell en_US.dic")
    parser.add_argument("--aff", required=True, help="SCOWL Hunspell en_US.aff")
    parser.add_argument("--output", required=True)
    parser.add_argument("--count", type=int, default=50_000, help="how many words to keep")
    parser.add_argument("--report", help="write the dropped words here, most common first")
    arguments = parser.parse_args()

    from wordfreq import iter_wordlist

    spellings, offensive = read_dictionary(arguments.dic, arguments.aff)
    words = []
    seen = set()
    dropped = []
    for word in iter_wordlist("en", "large"):
        if len(words) == arguments.count:
            break
        spelled = spelling(word, spellings) if WORD.fullmatch(word) else None
        if spelled is None or word in offensive:
            dropped.append(word)
        elif spelled not in seen:
            seen.add(spelled)
            words.append(spelled)

    with open(arguments.output, "w", encoding="utf-8") as file:
        file.write("\n".join(words) + "\n")
    if arguments.report:
        with open(arguments.report, "w", encoding="utf-8") as file:
            file.write("\n".join(dropped) + "\n")
    print(f"kept {len(words)} words, dropped {len(dropped)} more common than the last one kept")


if __name__ == "__main__":
    main()
