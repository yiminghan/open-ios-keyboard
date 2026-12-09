# OpenKeyboard

A native iOS keyboard: a custom keyboard extension written in Swift and UIKit,
built around a language model so that more languages and keyboard types can be
added. It ships with US English on QWERTY and Simplified Chinese typed as
pinyin on a 9-key pad (九宫格).

## Layout

| Path | What it is |
| --- | --- |
| `App/` | The host app. It carries the extension, explains how to turn the keyboard on, and has a field to try it in. |
| `Keyboard/` | The keyboard extension: drawing keys and the candidate bar, and tracking touches. |
| `Packages/KeyboardCore/` | Languages, input methods, key layouts and key geometry. Plain Swift with no UIKit, so its tests run on a Mac. |
| `Tools/pinyin/` | The script that builds the pinyin dictionary, and the word list it is built from. |

## Languages and input methods

- A `Language` (English, Simplified Chinese) offers one or more `KeyboardType`s
  (QWERTY; pinyin on a 9-key pad, and later pinyin on QWERTY). A language and
  keyboard type pair is an input mode, which is what the user switches between.
- Each keyboard type creates an `InputMethod`. It takes events (key presses,
  picked candidates) and returns the text edits to commit, and its
  `InputMethodState` says what to draw: the keys as a `KeyboardLayout`, the
  text being composed, the candidates, and a second list of alternatives
  (the ways to read a syllable, for pinyin), which is drawn where the layout
  leaves room for it with `alternativesFrame`.
- `KeyboardSession` owns the one active input method, switches between the
  enabled modes, and turns the composition into marked text in the host.
- `InputModeRegistry.standard` lists the languages the keyboard ships with.

A key press flows like this: `KeyboardView` works out which key a touch landed
on, `KeyboardViewController` passes it to `KeyboardSession` with the text
before the cursor, the session hands it to the active input method, and the
edits that come back are applied to the host app's text. Then the views are
redrawn from the session's state. The candidate bar above the keys takes no
room unless the input method has something to show in it.

When more than one input mode is enabled, the bottom row gains a key that
switches to the next one, labeled with the mode it leads to. The enabled modes
and the last one used are saved in the extension's own `UserDefaults`; the
host app cannot see them, since sharing them would need an App Group.

## What works

- Letters, numbers and symbols pages
- Shift, caps lock (double-tap shift) and auto-capitalization
- Double-space to type a period
- Hold backspace to keep deleting
- Return key that takes its label from the text field ("search", "send", ...)
- Globe key on devices where the system does not show its own
- Composing input methods: marked text, a scrolling candidate bar, and partial
  commits
- Simplified Chinese, pinyin on a 9-key pad:
  - The digits typed are shown as their likeliest pinyin ("ni'hao" for 64426)
    and the candidates are ranked by how common they are: text for
    everything typed first (one word, or several words for a longer phrase),
    then words and single characters for the first syllables. The last
    syllable need not be finished.
  - Words can be typed by the first letters of their syllables: 64 (n h)
    offers 你好, 2579 (b k s y) 不可思议. zh, ch and sh count as initials with
    one letter or two, and initials mix with whole syllables (ni h, zh guo,
    b j huan ying ni). A word typed this way ranks as a tenth as likely as
    the same word typed in full, so what the keys spell as whole syllables
    stays first and the words by initials follow it.
  - Picking a candidate that covers only the first syllables commits it and
    keeps composing the rest. Space picks the first candidate, return commits
    the pinyin letters, backspace takes back a digit, and 重输 starts over.
  - While composing, the left column lists the ways to read the next syllable
    (ni, mi, ...), then the initials it could be (n, m). Picking one holds
    the candidates to it.
  - The 1 key separates syllables (xi'an) while composing, and otherwise
    offers punctuation. Chinese punctuation is also on the left column and on
    the 符 page; 123 opens a number pad.
- Portrait and landscape

Not built yet: key popups, long-press alternates (accents), autocorrect and
suggestions, key click sounds and haptics, and an iPad-specific layout. For
Chinese: pinyin on QWERTY, learning from what the user picks, suggestions for
the next word, and a way to see more than one row of candidates at once.

## Build and run

Open `OpenKeyboard.xcodeproj` in Xcode 16 or later and run the `OpenKeyboard`
scheme. To run on a device, set your team under Signing & Capabilities for both
targets and change the `org.openkeyboard` bundle identifiers to your own.

Then turn the keyboard on: Settings > General > Keyboard > Keyboards >
Add New Keyboard > OpenKeyboard. In any text field, hold the globe key and pick
OpenKeyboard.

## Tests

```sh
cd Packages/KeyboardCore && swift test
```

### What the Chinese keyboard recommends

Three files in `Packages/KeyboardCore/Tests/KeyboardCoreTests/Resources/` list
what a Mandarin typist expects, as cases of "type this, and this text should
be near the front of the candidates": 600 each in the first two and 195 in
the third.

- `NineKeyRecommendationCases.json` is what the 9-key keyboard is tested on.
  The input of each case is the digit keys pressed on the pad (`64426`), with
  the pinyin beside it for the reader.
- `PinyinRecommendationCases.json` holds the cases with the input written as
  pinyin (`ni hao`). It does not depend on the layout: today the test types
  it on the 9-key pad, and it can be reused as it is for pinyin on QWERTY.
- `NineKeyInitialsCases.json` is about typing by initials on the 9-key pad:
  the digit keys, what they stand for (`n h`, `ni h`, `zh g`) and the pinyin
  of the expected text in full. It also holds cases that typing in full must
  still win.

`PinyinRecommendationTests.swift` decodes them, types each case key by key
into the real input method with the shipped dictionary and looks at the
candidates it shows: `NineKeyRecommendationTests` for the digits,
`PinyinRecommendationTests` for the pinyin and
`NineKeyInitialsRecommendationTests` for the initials. They run as part of
`swift test` and together add a few seconds.

Each file is a list of groups, in the order the summary shows them, each
with its cases, one to a line. With digit keys:

```json
{
  "about": ["..."],
  "groups": [
    {
      "name": "Two-character words",
      "note": "Optional: what the group is about.",
      "cases": [
        {"input": "64426", "pinyin": "ni hao", "expected": "你好", "rank": "top1"},
        {"input": "7445426", "pinyin": "shi jian", "expected": "事件", "rank": "top3"},
        {"input": "94126", "pinyin": "xi'an", "expected": "先", "rank": "absent"},
        {"input": "64426744543 [你好]", "pinyin": "ni hao shi jie [你好]", "expected": "世界", "rank": "top1"},
        {"input": "64 (mi)", "expected": "米", "rank": "top1", "note": "Optional, for the reader."},
        {"input": "94394364", "pinyin": "xie xie ni", "expected": "谢谢你", "rank": "top1", "known": {"cause": "ranking", "reason": "put together as 这些你"}}
      ]
    }
  ]
}
```

and the same cases written as pinyin, where there is no `pinyin` field:

```json
        {"input": "ni hao", "expected": "你好", "rank": "top1"},
        {"input": "xi'an", "expected": "先", "rank": "absent"},
        {"input": "ni hao shi jie [你好]", "expected": "世界", "rank": "top1"},
```

To add a case, add a line to the `cases` of the group it belongs to (mind the
comma on the line before). A case that is about pinyin rather than about the
pad belongs in both files.

- `input` is what the user does, in the order it happens.
  - In the digit file: the keys `2` to `9`, and `1` for the syllable
    separator. The last syllable may be cut short (`946644` for "zhong g").
  - In the pinyin file: pinyin with a space between syllables, which the test
    turns into keys, and `'` for the separator. Write ü as `v` or `ü`. Digits
    can be written as they are when they are the point.
  - In both: `<` is backspace, `[你好]` picks a candidate and `(mi)` picks a
    reading from the list beside the keys.
- `pinyin`, in the digit file only, is the input written the way the pinyin
  file writes it. It is for the reader, but the test checks that it is typed
  with exactly the keys of `input`. So do not work digits out by hand: write
  the pinyin, put anything in `input`, and the failing run names the digits
  (`the pinyin "ni hao" is typed "64426", which is not the input`).
- `initials` is for a case that types less than the whole pinyin: the
  initials (`n h`) or a mix (`ni h`), with the same `<`, `[你好]` and `(mi)`.
  It is then `initials` that must be typed with exactly the keys of `input`,
  and `pinyin` is the reading of the expected text in full. Every case of
  `NineKeyInitialsCases.json` has both, and its `pinyin` must be one whole
  syllable for each character of `expected`; the digit file may use
  `initials` too.
- `expected` is the text to look for among the candidates afterwards. The
  same digits can have several cases with different texts.
- `rank` is `top1`, `top3` or `top8` (about what the bar shows without
  scrolling; any `topN` works), or `absent` for text that must not be offered.
- `known` is only for a case that fails today, and has a `cause` and a
  `reason`. The cause is `missing` (the word is not in the dictionary),
  `ranking` (offered too far down, or other words are put together for the
  input) or `bug`. A known failure does not fail the run, but it fails as soon
  as it starts passing, so the marker gets removed.
- Write what a typist expects, not what the keyboard does today. If a case
  fails and the expectation is right, mark it `known` rather than change it.

Each file's `about` says the same in brief. A case with a missing or misspelt
field, pinyin that is not a syllable, pinyin that does not match its digits,
or the same keys and text as another case in the file fails the run with a
message naming its group and input.

For the numbers:

```sh
cd Packages/KeyboardCore && swift test --filter Recommendation 2>/dev/null | sed -n '/^9-key recommendations/,/^ALL/p'
```

prints a table for each file, one row per group and one for all cases (leave
the `sed` out to also get every known failure with what the keyboard showed
instead):

```
9-key recommendations, cases written as digit keys (NineKeyRecommendationCases.json)
...
group                             cases      top 1      top 3      top 8  as wanted  known failures
Two-character words                 103    97  94%   103 100%   103 100%   102  99%      1
```

`top 1`, `top 3` and `top 8` say how often the expected text came first, in
the first three and in the first eight, whatever rank the case asks for.
These are the numbers to watch when the ranking or the dictionary changes:
`top 1` is the strictest. `as wanted` counts the cases that got the rank they
ask for, and `known failures` the ones marked as failing.

## The pinyin dictionary

The Chinese keyboard reads `Packages/KeyboardCore/Sources/KeyboardCore/Resources/pinyin.dict`,
a 2.1 MB binary file with 65,100 words and characters and their frequencies.
It is a resource of the `KeyboardCore` package, so it ends up inside the
keyboard extension and is found through `Bundle.module`. The input method maps
it into memory when it is switched to and looks words up by binary search in
the file itself; nothing is parsed or copied at launch, and only the active
input method holds the mapping.

The file is checked in. To rebuild it after changing the word list, the
corrections or the script (Python 3.8 or later, no packages needed):

```sh
python3 Tools/pinyin/build_dictionary.py
```

- `Tools/pinyin/sources/aosp-pinyinime/rawdict_utf16_65105_freq.txt` is the
  word list, unmodified: one word per line with its frequency and pinyin.
- `Tools/pinyin/overrides.txt` removes or adds single readings, for the ones
  the word list gets wrong.
- `Tools/pinyin/build_dictionary.py` documents the file format at its top and
  says how to merge in another word list or add an index for another
  keyboard type. Rare characters (outside GB2312) are kept, ranked low.

The same inputs always give the same file. The tests in
`Packages/KeyboardCore` run against the checked-in file, so rebuild it and run
them after any change.

The word list comes from the Android Open Source Project's PinyinIME and is
licensed under the Apache License, Version 2.0; see `NOTICE` and
`Tools/pinyin/sources/aosp-pinyinime/NOTICE`. If you distribute the keyboard,
include the attribution in `NOTICE`.

## Adding a language

1. Write the input method in `Packages/KeyboardCore/Sources/KeyboardCore/`.
   For a language typed letter by letter in a Latin alphabet, reuse
   `LatinInputMethod` and only declare a `LatinLayout`, as `English.swift`
   does. Otherwise add a type conforming to `InputMethod`; build its keys with
   `KeyboardLayout(rows:)` for rows of keys, or `KeyboardLayout(columns:rows:keys:)`
   to place keys freely on a grid.
2. Add a type conforming to `Language` that lists its `KeyboardType`s, each
   with a closure that creates its input method.
3. Add the language to `InputModeRegistry.standard` in `Language.swift`.

Nothing in `Keyboard/` needs to change. Only the active input method is kept
alive, so a method should load its data (a dictionary, say) when it is created
or first used, and hold it in the instance rather than in static storage.
`FakeComposingInputMethod` in the tests is a small example of a composing
method, and `PinyinNineKeyInputMethod` a full one.

Another way to type pinyin, such as on QWERTY, is one more `KeyboardType` in
`SimplifiedChinese.swift`. `PinyinEngine` and `PinyinDictionary` do not know
about the 9-key pad: they work in the codes of a `PinyinKeyCoding`, and the
dictionary holds one index per coding. So add a coding that maps each letter
to itself, add its index to `INDEXES` in the build script, and write an input
method that feeds letters to the engine.
