# OpenKeyboard

A native iOS keyboard: a custom keyboard extension written in Swift and UIKit,
with a basic US English QWERTY layout.

## Layout

| Path | What it is |
| --- | --- |
| `App/` | The host app. It carries the extension, explains how to turn the keyboard on, and has a field to try it in. |
| `Keyboard/` | The keyboard extension: drawing keys and the suggestion bar, and tracking touches. |
| `Packages/KeyboardCore/` | The typing rules, word suggestions, key layouts and key geometry. Plain Swift with no UIKit, so its tests run on a Mac. |

A key press flows like this: `KeyboardView` works out which key a touch landed
on, `KeyboardViewController` passes it to `KeyboardEngine` with the text before
the cursor, and the engine returns the edits to apply to the host app's text.
After each change, `Autocomplete` suggests words for the bar above the keys.

## What works

- Letters, numbers and symbols pages
- Shift, caps lock (double-tap shift) and auto-capitalization
- Double-space to type a period
- Suggestions that complete the word being typed, from the 50,000 most common
  English words (American spelling)
- Your own words: finish a word the keyboard does not know and the bar offers
  to add it. Type an added word again to get the offer to remove it.
- Hold backspace to keep deleting
- Return key that takes its label from the text field ("search", "send", ...)
- Globe key on devices where the system does not show its own
- Portrait and landscape

Not built yet: key popups, long-press alternates (accents), autocorrect,
next-word prediction, key click sounds and haptics, and an iPad-specific layout.

Debug builds show "open ios keyboard" in the bar above the keys whenever there
is nothing to suggest, so a development build is easy to tell apart.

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

## Benchmark

To time the word lookups the keyboard makes on each key press:

```sh
cd Packages/KeyboardCore && swift run -c release LookupBenchmark
```

It types a passage one key at a time, looks up every one- and two-letter
prefix, and repeats the one-letter lookups with 10, 100 and 1,000 of the
user's own words. The times are for the Mac it runs on, so use them to compare
cases and to check a change, not as what a phone will take.

## Adding a layout

Add a `KeyboardLayout` next to `KeyboardLayout.english` in
`Packages/KeyboardCore/Sources/KeyboardCore/KeyboardLayout.swift`. A layout
lists the keys on each page row by row; the bottom row is added for you.

## The word list

Suggestions come from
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
extension's own `UserDefaults`, and are suggested ahead of it.
