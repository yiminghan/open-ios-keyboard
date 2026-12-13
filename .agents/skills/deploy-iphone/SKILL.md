---
name: deploy-iphone
description: >-
  Build and install OpenKeyboard onto a connected physical iPhone (including over Wi-Fi or USB),
  verifying that KeyboardCore resources such as pinyin.dict are present inside Keyboard.appex.
  Use when the user asks to deploy, install, rebuild on their iPhone (e.g., iPhone Duo), or push
  the latest keyboard build to their device after making changes.
---

# Deploy OpenKeyboard to iPhone

Builds the `OpenKeyboard` scheme for a connected physical iOS device and installs the resulting `.app` (including `Keyboard.appex`) with `xcrun devicectl`.

## Usage

Run the helper script from the repository root:

```sh
.agents/skills/deploy-iphone/scripts/deploy.sh
```

### Options

- `--device <query>`: Match a specific physical device by UDID, name, or product type (e.g. `--device iPhone19,4` for iPhone Duo). When omitted, uses the sole connected physical iOS device (or prefers `iPhone19,4` if multiple are connected).
- `--clean`: Run `xcodebuild clean build` instead of an incremental build.

## What the script verifies

1. Resolves a `connected` physical iOS device via `xcrun devicectl list devices`.
2. Builds `OpenKeyboard.xcodeproj` (`OpenKeyboard` scheme) for that device UDID with `-allowProvisioningUpdates`.
3. Checks that `OpenKeyboard.app/PlugIns/Keyboard.appex/KeyboardCore_KeyboardCore.bundle` includes up-to-date `pinyin.dict`, `en.txt`, `Emoji/*.json`, and `KeySounds` matching the freshly built `KeyboardCore_KeyboardCore.bundle`. If Xcode's incremental build left missing or stale resources inside `Keyboard.appex`, it automatically re-runs with `clean build` once.
4. Installs `OpenKeyboard.app` onto the device with `xcrun devicectl device install app`.

## Troubleshooting

- **No connected physical device**: Ensure the iPhone is unlocked, on the same network (or connected via USB), and paired in Xcode Devices & Simulators.
- **Code signing error**: Confirm `DEVELOPMENT_TEAM` is set for both `OpenKeyboard` and `Keyboard` targets in `OpenKeyboard.xcodeproj`.
- **Keyboard changes not visible on device**: Dismiss and reopen the keyboard, or switch away and back via the globe key so iOS reloads `Keyboard.appex`.
