# OpenKeyboard

A native iOS keyboard: a custom keyboard extension written in Swift and UIKit,
with a basic US English QWERTY layout.

## Layout

| Path | What it is |
| --- | --- |
| `App/` | The host app. It carries the extension, explains how to turn the keyboard on, and has a field to try it in. |
| `Keyboard/` | The keyboard extension: drawing keys and the suggestion bar, and tracking touches. |
| `Packages/KeyboardCore/` | The typing rules, word suggestions and corrections, key layouts and key geometry. Plain Swift with no UIKit, so its tests run on a Mac. |

A key press flows like this: `KeyboardView` works out which key a touch landed
on, `KeyboardViewController` passes it to `KeyboardEngine` with the text before
the cursor, and the engine returns the edits to apply to the host app's text.
After each change, `Autocomplete` suggests words for the bar above the keys,
picks the correction to make if the word is finished as it stands, and says how
likely each letter is to come next, which `KeyboardView` uses to decide which
key a touch between two letters was meant for.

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
- Globe key on devices where the system does not show its own
- Portrait and landscape

Not built yet: key popups, long-press alternates (accents), next-word
prediction, key click sounds and haptics, and an iPad-specific layout.

Debug builds show "open ios keyboard" in the bar above the keys whenever there
is nothing to suggest, so a development build is easy to tell apart.

## Build and run

Open `OpenKeyboard.xcodeproj` in Xcode 16 or later and run the `OpenKeyboard`
scheme. To run on a device, set your team under Signing & Capabilities for both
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
the correction: that puts the word back, and it is not corrected a second time.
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
measured on the layout itself.

## Touch targets

Each key has a touch frame, and the frames tile the keyboard. On the letters
page, `Autocomplete.nextCharacterWeights(for:)` weighs each letter by how common
the words are that it would continue, and `KeyboardGeometry.keyIndex(at:in:characterWeights:)`
lets a likely letter take touches that land up to 0.28 of a key outside its
frame. After "tha", the area that types "t" is more than twice the area that
types "y". Nothing is drawn differently, the middle of every key still types
that key, and shift, backspace, space and the other keys that are not
characters keep their whole frame.

## Adding a layout

Add a `KeyboardLayout` next to `KeyboardLayout.english` in
`Packages/KeyboardCore/Sources/KeyboardCore/KeyboardLayout.swift`. A layout
lists the keys on each page row by row; the bottom row is added for you.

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
