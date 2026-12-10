# Workspace Rules

## Install on Phone

When the user says "install on my phone" (or asks to install/push/deploy the build to their phone or iPhone), immediately build and install `OpenKeyboard` onto the connected physical iPhone by running:

```sh
.agents/skills/deploy-iphone/scripts/deploy.sh
```

Follow the [`deploy-iphone`](.agents/skills/deploy-iphone/SKILL.md) skill instructions (pass `--clean` if requested or if resource bundling fails, and `--device <query>` if a specific device is named). Do not ask for confirmation first.
