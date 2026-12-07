# OpenKeyboard

A native iOS keyboard: a custom keyboard extension written in Swift and UIKit,
with a basic US English QWERTY layout.

## Layout

| Path | What it is |
| --- | --- |
| `App/` | The host app. It carries the extension, explains how to turn the keyboard on, and has a field to try it in. |
| `Keyboard/` | The keyboard extension: drawing keys and tracking touches. |
| `Packages/KeyboardCore/` | The typing rules, key layouts and key geometry. Plain Swift with no UIKit, so its tests run on a Mac. |

A key press flows like this: `KeyboardView` works out which key a touch landed
on, `KeyboardViewController` passes it to `KeyboardEngine` with the text before
the cursor, and the engine returns the edits to apply to the host app's text.

## What works

- Letters, numbers and symbols pages
- Shift, caps lock (double-tap shift) and auto-capitalization
- Double-space to type a period
- Hold backspace to keep deleting
- Return key that takes its label from the text field ("search", "send", ...)
- Globe key on devices where the system does not show its own
- Portrait and landscape

Not built yet: key popups, long-press alternates (accents), autocorrect and
suggestions, key click sounds and haptics, and an iPad-specific layout.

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

## Adding a layout

Add a `KeyboardLayout` next to `KeyboardLayout.english` in
`Packages/KeyboardCore/Sources/KeyboardCore/KeyboardLayout.swift`. A layout
lists the keys on each page row by row; the bottom row is added for you.
