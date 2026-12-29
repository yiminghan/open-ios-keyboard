# OpenKeyboard

A native iOS keyboard: a custom keyboard extension written in Swift and UIKit,
built around a language model so that more languages and keyboard types can be
added. It ships with US English on QWERTY and Simplified Chinese typed as
pinyin on a 9-key pad (九宫格).

## Layout

| Path | What it is |
| --- | --- |
| `App/` | The host app. It carries the extension, walks through setup, configures typing/look/sound settings and Sticker Studio, and has a field to try the keyboard in. |
| `Keyboard/` | The keyboard extension: drawing keys, the suggestion and candidate bars, emoji/text-emoji/sticker pickers, one-handed controls, and tracking touches. |
| `Packages/KeyboardCore/` | Languages, input methods, word suggestions and corrections, emoji/text-emoji/sticker catalogs, key layouts and key geometry. Plain Swift with no UIKit, so its tests run on a Mac. |
| `Tools/make_word_list.py` | The script that builds the English word list. |
| `Tools/pinyin/` | The script that builds the pinyin dictionary, and the word list it is built from. |
| `Tools/link-t3-project` | Shows a QR code that links a T3 Code project to Quick Actions on your iPhone. |
| `Tools/emoji/` | The script that builds the Unicode emoji catalog and English / Simplified Chinese search keywords. |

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
redrawn from the session's state.

English is typed with `LatinInputMethod`, which the session hands the
`Autocomplete` word list once it has loaded. After each change, `Autocomplete`
suggests words for the bar above the keys, picks the correction to make if the
word is finished as it stands, and says how likely each letter is to come next,
which `KeyboardView` uses to decide which key a touch between two letters was
meant for. The method reports these in its `InputMethodState` as
`wordSuggestions` and `characterWeights`.

The bar above the keys shows the suggestion bar, or a composing method's
candidates while it has some. It takes no room for an input method with nothing
to show in it.

The globe key switches to the next enabled input mode on tap, and opens a menu
of modes and "Next Keyboard" on hold. The enabled modes and the last one used
are saved in the extension's own `UserDefaults`, as are the words the user adds.
The settings in the host app are shared with the extension through an App Group
(`KeyboardSettings`), which needs Allow Full Access.

## What works

- Letters, numbers and symbols pages
- Shift, caps lock (double-tap shift) and optional auto-capitalization (off by
  default, with a separate setting in the host app to skip all automatic
  capitalization including autocorrect casing)
- Double-space to type a period
- Suggestions that complete the word being typed, from the 50,000 most common
  English words (American spelling)
- Autocorrect: a mistyped word is replaced when you finish it with a space,
  return or punctuation, so "thays" becomes "that's" and "teh" becomes "the".
  See [Autocorrect](#autocorrect).
- Touch targets that follow what you are typing: after "tha", a touch that
  lands on the near edge of "y" types "t". See [Touch targets](#touch-targets).
- Your own words: finish a word the keyboard does not know and the bar offers
  to add it. Type an added word again to get the offer to remove it.
- Hold backspace to keep deleting
- Return key that takes its label from the text field ("search", "send", ...)
- One globe key for languages and keyboards: tap for the next language, hold
  for a menu of languages and "Next Keyboard"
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
- Emoji keyboard: official Unicode emoji browser with English and Simplified
  Chinese search, text emojis (kaomoji), and custom stickers managed in the host
  app's Sticker Studio
- Portrait, landscape, and wide-screen one-handed positioning (left or right
  docking)
- Quick Actions: tap the bolt and say or type "remind me to call the dentist
  tomorrow at nine". See [Quick Actions](#quick-actions).
- Liquid Glass styling and Look & Sound: preview switch sounds, set volume, or
  turn on mechanical keycaps

Not built yet: key popups, long-press alternates (accents), next-word
prediction, haptics, and an iPad-specific layout. For
Chinese: pinyin on QWERTY, learning from what the user picks, suggestions for
the next word, and a way to see more than one row of candidates at once.

Debug builds show "open ios keyboard" in the bar above the keys whenever there
is nothing to suggest, so a development build is easy to tell apart.

## Quick Actions

The bolt at the left of the bar above the keys turns what you say, or type
after tapping Type Instead, into an action. Every action shows a card to check
first, and nothing you say or type there reaches the app you are in. The
built-in actions are only switched on or off, under Quick Actions in the app.

| Action | Where it runs |
| --- | --- |
| Text Someone | Finds the person in Contacts on the iPhone, then opens OpenKeyboard with the message ready. You tap Send. |
| Reminder | In the keyboard, with Undo. The first one opens OpenKeyboard to ask for access. |
| Timer | Opens OpenKeyboard to start it, because AlarmKit does not work in extensions. The countdown shows in the app, in the Dynamic Island and on the Lock Screen, with pause and cancel. iOS does not let other apps add timers to the Clock app. |
| Start T3 Thread | In the keyboard. Sends an idea to a [T3 Code](https://t3.codes) project. Without a connection the idea is saved and sent the next time the keyboard opens. |
| Your shortcuts | Opens the Shortcuts app to run it, with any extra words as its input. Add it under Quick Actions by its exact name, since iOS does not let apps list your shortcuts. |

It needs Allow Full Access. Working out the action uses OpenAI when voice
dictation is set to Cloud and has a key, otherwise Apple's on-device model, and
simple rules when neither is available. The model only copies words out of the
command: dates, times and contacts are always worked out on the iPhone, and the
contact list is never sent.

### Linking a T3 Code project

1. In T3 Code, add a scheduled task to the project with a webhook trigger and a
   new thread per run. Put `{{body.idea}}` in its prompt where the idea should
   go; without it the thread starts empty. Set the replay key to `{{body.id}}`
   so a retry cannot start a second thread.
2. Copy the webhook address, run `Tools/link-t3-project <project name>`, scan
   the code with the iPhone's Camera, and tap Link. Or paste the address under
   Quick Actions > Link a Project.

The address works like a password: anyone who has it can start threads on your
Mac. The app keeps it in the Keychain and the script never writes it down. To
turn it off, pause or delete the task in T3 Code.

## Build and run

Open `OpenKeyboard.xcodeproj` in Xcode 16 or later and run the `OpenKeyboard`
scheme. To run on a device, set your team under Signing & Capabilities for all three
targets and change the `org.openkeyboard` bundle identifiers and matching
`group.org.openkeyboard.OpenKeyboard` App Group identifier to your own.

Then turn the keyboard on: Settings > General > Keyboard > Keyboards >
Add New Keyboard > OpenKeyboard, and enable Allow Full Access so the keyboard
extension can read settings from the host app. In any text field, hold the globe
key and pick OpenKeyboard.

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

## Benchmark

To time the word lookups the keyboard makes on each key press:

```sh
cd Packages/KeyboardCore && swift run -c release LookupBenchmark
```

It types a passage one key at a time, once as written and once full of typing
mistakes, looks up every one- and two-letter prefix, corrects mistyped and
made-up words, and repeats the lookups with 10, 100 and 1,000 of the user's own
words. The times are for the Mac it runs on, so use them to compare cases and
to check a change, not as what a phone will take.

## Autocorrect

While a word that will be corrected is being typed, the bar above the keys
shows it in quotes on the left and the correction, marked out, in the middle.
Finishing the word with a space, return or punctuation makes the correction.
To keep the word as typed, tap it in the bar, or press backspace straight after
the correction: that puts the word back and saves it as one of your own words
(unless you keep editing the reverted word), so it is not corrected again.
A text field that turns autocorrection off gets none of this.

`Autocomplete.autocorrection(for:)` decides what is corrected:

- A word in the list, or one you added, is left alone. The exceptions are a
  word typed without the capitals it is always listed with ("i", "monday"), and
  a word that is far more often the contraction it spells ("cant", "wont", but
  not "well", "ill" or "its").
- A contraction typed without its apostrophe gets it: "dont", "im", "youre".
- Any other word of three letters or more is compared with the known words one
  typing mistake away: two letters swapped ("teh"), a letter missing ("tht") or
  too many ("untill"), or a wrong letter ("thay"). If there are none, and the
  word could not be the start of a known one, some pairs of mistakes are tried
  ("thsys"). Each candidate is scored by how easy its mistakes are to make,
  where hitting the key next to the right one costs less than one across the
  keyboard, plus how rare the word is. The best one replaces the word if its
  score is low enough for the word's length.
- A word is left alone if it is likelier the start of a longer word ("hel",
  "tomor"), or has a capital the keyboard did not put there, which marks a
  name. So is a word that is not near enough to anything, such as "blorp",
  which you can then add as your own.

The costs are in `Autocomplete.Cost`, and the distances between keys are
measured on the English QWERTY layout itself.

## Touch targets

Each key has a touch frame, and the frames tile the keyboard. On the letters
page, `Autocomplete.nextCharacterWeights(for:)` weighs each letter by how common
the words are that it would continue, and `KeyboardGeometry.keyIndex(at:in:characterWeights:)`
lets a likely letter take touches that land up to 0.28 of a key outside its
frame. After "tha", the area that types "t" is more than twice the area that
types "y". Nothing is drawn differently, the middle of every key still types
that key, and shift, backspace, space and the other keys that are not
characters keep their whole frame.

## The word list

Suggestions and corrections come from
`Packages/KeyboardCore/Sources/KeyboardCore/Resources/en.txt`: one word per
line, most common first. A word keeps the capitals it is listed with.

The list is built by `Tools/make_word_list.py`. The words and their order come
from [wordfreq](https://github.com/rspeer/wordfreq) by Robyn Speer. The
[SCOWL](https://wordlist.aspell.net) Hunspell dictionary by Kevin Atkinson
decides which of them are kept and how they are capitalized, which drops typos,
foreign words, British spellings and words the dictionary marks as offensive.
To rebuild it:

```sh
pip install wordfreq
# en_US.dic and en_US.aff are in hunspell-en_US-<version>.zip from
# https://github.com/en-wl/wordlist/releases
Tools/make_word_list.py --dic en_US.dic --aff en_US.aff \
    --output Packages/KeyboardCore/Sources/KeyboardCore/Resources/en.txt
```

`en.txt` is licensed under CC BY-SA 4.0, separately from the code. Its sources,
credits and the changes made to them are in `en-LICENSE.md` next to it, which
ships inside the app along with the list. The host app credits them too.

Words added from the keyboard are kept apart from that list, in the keyboard
extension's own `UserDefaults`. They are suggested ahead of it and are never
corrected.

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

## Emoji data

The emoji keyboard reads `catalog.json`, `keywords-en.json` and
`keywords-zh-Hans.json` from
`Packages/KeyboardCore/Sources/KeyboardCore/Resources/Emoji/`. They are built
from Unicode Emoji and CLDR annotations (Unicode License v3; see `NOTICE`) and
checked in. To rebuild them:

```sh
python3 Tools/emoji/build_emoji_data.py
```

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

Nothing in `Keyboard/` needs to change, unless the language should suggest and
correct words: then load its `Autocomplete` in `KeyboardViewController` and pass
it to `KeyboardSession.setAutocomplete(_:forLanguage:)`, as is done for English,
and `LatinInputMethod` uses it. Only the active input method is kept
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
