#!/usr/bin/env python3
"""Builds the keyboard's English word list.

The words and their order come from wordfreq: its English list, most common
first. The SCOWL Hunspell dictionary decides which of them to keep and how
they are spelled:

- A wordfreq entry that is not a dictionary word is dropped. That removes
  typos ("dont"), foreign words, numbers and other tokens that are common in
  the source text but are not words to suggest.
- A word the dictionary marks as offensive is dropped. Such a word can still
  be typed, and added on the keyboard as one of the user's own words.
- wordfreq is all lowercase, so capitals are taken from the dictionary:
  "i'm" becomes "I'm" and "monday" becomes "Monday". A word the dictionary has
  in lowercase too, such as "may" or "china", stays lowercase.

Usage:
    pip install wordfreq
    Tools/make_word_list.py --dic en_US.dic --aff en_US.aff \\
        --output Packages/KeyboardCore/Sources/KeyboardCore/Resources/en.txt

The .dic and .aff files are in hunspell-en_US-<version>.zip from
https://github.com/en-wl/wordlist/releases.
"""

import argparse
import re
from collections import defaultdict

OFFENSIVE_FLAG = "!"
# The only one-letter words worth suggesting. The dictionary lists every letter.
ONE_LETTER_WORDS = {"a": "a", "i": "I"}
WORD = re.compile(r"[a-z]+(?:'[a-z]+)*")


def read_affix_rules(path):
    """Returns {flag: (kind, combines, [(strip, add, condition)])}."""
    rules = {}
    with open(path, encoding="utf-8") as file:
        for line in file:
            fields = line.split("#")[0].split()
            if len(fields) < 4 or fields[0] not in ("PFX", "SFX"):
                continue
            kind, flag = fields[0], fields[1]
            if flag not in rules:
                # The header line: kind, flag, whether it combines, rule count.
                rules[flag] = (kind, fields[2] == "Y", [])
                continue
            strip = "" if fields[2] == "0" else fields[2]
            add = "" if fields[3] == "0" else fields[3]
            condition = fields[4] if len(fields) > 4 else "."
            pattern = re.compile(f"^{condition}" if kind == "PFX" else f"{condition}$")
            rules[flag][2].append((strip, add, pattern))
    return rules


def apply(rule_set, word):
    kind, _, rules = rule_set
    for strip, add, pattern in rules:
        if not pattern.search(word):
            continue
        if kind == "PFX":
            yield add + word[len(strip):]
        else:
            yield word[: len(word) - len(strip)] + add


def read_dictionary(dic_path, aff_path):
    """Returns ({lowercase word: {spellings}}, {offensive lowercase words})."""
    rules = read_affix_rules(aff_path)
    spellings = defaultdict(set)
    offensive = set()
    with open(dic_path, encoding="utf-8") as file:
        next(file)  # The first line is the entry count.
        for line in file:
            stem, _, flags = line.split()[0].partition("/")
            if any(character.isdigit() for character in stem):
                continue
            flags = [flag for flag in flags if flag in rules]
            prefixes = [rules[flag] for flag in flags if rules[flag][0] == "PFX"]
            suffixes = [rules[flag] for flag in flags if rules[flag][0] == "SFX"]

            forms = {stem}
            suffixed = {(form, rule[1]) for rule in suffixes for form in apply(rule, stem)}
            forms.update(form for form, _ in suffixed)
            for prefix in prefixes:
                forms.update(apply(prefix, stem))
                if prefix[1]:
                    forms.update(
                        prefixed
                        for form, combines in suffixed if combines
                        for prefixed in apply(prefix, form)
                    )

            for form in forms:
                spellings[form.lower()].add(form)
            if OFFENSIVE_FLAG in line.split()[0].partition("/")[2]:
                offensive.update(form.lower() for form in forms)
    return spellings, offensive


def spelling(word, spellings):
    """The dictionary's spelling of a lowercase word, or None if it has none."""
    if len(word) == 1:
        return ONE_LETTER_WORDS.get(word)
    known = spellings.get(word)
    if not known:
        return None
    if word in known:
        return word
    # Otherwise it is only ever capitalized. Prefer "Ed" to "ED".
    return min(known, key=lambda form: (form != form.capitalize(), form))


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
