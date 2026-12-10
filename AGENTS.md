# Workspace Rules

## Install on Phone (Always Deploy to iPhone Duo)

Always build and install `OpenKeyboard` onto the connected **iPhone Duo** (`iPhone19,4`) after making changes to the app, keyboard extension, or `KeyboardCore`—and whenever the user asks to install/push/deploy—without asking for confirmation first:

```sh
.agents/skills/deploy-iphone/scripts/deploy.sh --device Duo
```

Follow the [`deploy-iphone`](.agents/skills/deploy-iphone/SKILL.md) skill instructions (pass `--clean` if requested or if resource bundling fails, or `--device <query>` if a different device is explicitly requested). Do not ask for confirmation first.
