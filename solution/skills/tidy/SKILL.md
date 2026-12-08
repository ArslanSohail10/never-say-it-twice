---
name: tidy
description: Clean up the project's instructions - end rules whose condition is met, fix lines that point at code that moved, merge duplicates, resolve contradictions, retire rules that never matter, and back important rules with a real check. Use when the person asks to clean up CLAUDE.md or the memory, or when the session start reported issues.
---

# Tidy the instructions

1. Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/nsit" check`. It ends rules whose condition is met, follows renamed paths, marks rules that point at missing code, and lints CLAUDE.md (dead paths, missing npm scripts / make targets, duplicates, contradictions, length).
2. For each CLAUDE.md issue, propose an edit to that exact line: fix the path or script name, or delete the duplicate. Edit in place; never add a new line that contradicts an old one. Keep CLAUDE.md short.
3. For each possibly outdated rule: look at the code, then `update` it to the new truth or `forget` it.
4. Rules the plugin retired as unused (shown in `list --all`): mention them; `restore R3` if the person still wants one.
5. Only if the person asks whether a rule really matters: `replay R3 "<the task>"` checks whether it changes what Claude does, and keeps it only if it does. It makes 2 to 6 extra model calls, so never run it on your own.
6. For rules that keep getting broken or matter a lot: make sure they have a `forbid_*` check, run `backcheck` (adds `.claude/memory/verify.sh` and a git pre-commit hook), and propose the native lint rule or test it suggests. Once that is in place, `update R3 {"backed_by":["<tool and rule>"]}`.
7. Summarise what changed in a few lines.
