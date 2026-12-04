---
name: memory
description: Show and manage what never-say-it-twice keeps for this project (rules, decisions, lessons, what ended and why). Use when the person asks what Claude remembers, wants to change, end or drop a kept rule, or asks why something was blocked.
argument-hint: "[optional: what to change, e.g. 'forget R3' or 'R2 is over']"
---

# Project memory

Show the person what is kept, then do what they ask.

1. Run `node "${CLAUDE_PLUGIN_ROOT}/scripts/nsit.js" list --all` and present it briefly: project-wide rules (mirrored in CLAUDE.md), scoped rules (where each applies), what ended and why. Mention who decided each rule and when only if asked or useful.
2. If $ARGUMENTS (or the person) asks for a change, use the matching command, never a hand edit of `.claude/memory/rules.json` or the managed block in CLAUDE.md:
   - change wording, reason, scope, end condition or checks: `update R3` with a JSON patch on stdin (`<<'JSON' ... JSON`)
   - the rule's condition has been met: `expire R3 "<what happened>"`
   - the rule is wrong or no longer wanted: `forget R3 "<why>"`
   - enforce it (block, not remind) or relax it: `enforce R3 block` / `enforce R3 remind`
   - full record including history: `show R3`
3. Confirm in one line what changed.
