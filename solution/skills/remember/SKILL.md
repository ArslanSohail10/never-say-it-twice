---
name: remember
description: Record a decision, convention, constraint, temporary rule or lesson in the project memory so later sessions know it. Use when the person says "remember", "from now on", "until ...", "we decided", or explains why the project does something.
argument-hint: "<what to remember>"
---

# Remember this

Turn $ARGUMENTS (or what the person just said) into one rule per fact and save it with
`node "${CLAUDE_PLUGIN_ROOT}/scripts/nsit.js" remember <<'JSON' ... JSON`.

How to fill it in:

- `text`: one short imperative line ("Use pnpm, not npm"). Paths in backticks.
- `why`: the reason as the person gave it. If they gave none and it matters, ask once; otherwise leave it out. Never invent one.
- `by`: only when someone other than the person you are talking to decided it ("Sara decided ...").
- `kind`: decision | convention | constraint | lesson | temporary.
- `scope`: as narrow as the person meant. `paths` (globs) for a folder or file, `commands` (regex on shell commands) for a tool, `keywords` for a topic. No scope = project-wide; only those go into CLAUDE.md.
- `until`: for anything temporary. Prefer something the plugin can check by itself: `branch_merged`, `date` (YYYY-MM-DD), `path_exists`, `path_missing`, `commit_grep`; always add `text` with the condition in the person's words.
- `enforce`: when something is forbidden outright, add a check and `"level":"block"`: `forbid_paths` (files that must not be edited), `forbid_commands` (regex), `forbid_content` (regex for code that must not be written in the scope). Otherwise leave `level` at `remind`: repeated breaks escalate to a block automatically.

If the command answers "Not saved: this overlaps ...", do what it says: supersede the old rule (`"replaces":"R2"`), update it, replace the outdated CLAUDE.md line (`"replaces_claude_md_line"`), or mark it genuinely new. Never leave two lines that say the same thing or contradict each other.

Never include secrets (keys, tokens, passwords, values from .env). Confirm in one line what was saved and where it applies.
