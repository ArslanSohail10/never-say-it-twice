---
name: tidy
description: Clean up the project's instructions - end rules whose condition is met, fix lines that point at code that moved, merge duplicates, resolve contradictions, retire rules that never matter, and back important rules with a real check. Use when the person asks to clean up CLAUDE.md or the memory, or when the session start reported issues.
---

# Tidy the instructions

1. Run `node "${CLAUDE_PLUGIN_ROOT}/scripts/nsit.js" check`. It ends rules whose condition is met, follows renamed paths, marks rules that point at missing code, and lints CLAUDE.md (dead paths, missing npm scripts / make targets, duplicates, contradictions, length).
2. For each CLAUDE.md issue, propose an edit to that exact line: fix the path or script name, or delete the duplicate. Edit in place; never add a new line that contradicts an old one. Keep CLAUDE.md short.
3. For each possibly outdated rule: look at the code, then `update` it to the new truth or `forget` it.
4. Rules reported as never needed: ask the person, then `forget` the ones they agree to drop.
5. For rules that keep getting broken or matter a lot, suggest backing them with a check the project already runs (a lint rule, a test, a pre-commit hook), and add a `forbid_*` check to the rule so the plugin blocks it in the meantime.
6. Summarise what changed in a few lines.
