---
name: install
description: "Set SCV up in this project in one run: workflow files, settings, language, tool check. Use whenever SCV is not set up here yet, or the user asks to set it up — not only when they type /scv:install."
argument-hint: "[--lang <language>]"
allowed-tools:
  - "Bash(${CLAUDE_PLUGIN_ROOT}/scripts/install.sh:*)"
  - "AskUserQuestion"
---
