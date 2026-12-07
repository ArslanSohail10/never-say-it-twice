# never-say-it-twice: export, retiring unused rules, replay, and backing rules with checks.
# Needs common.sh, memory.sh and state.sh.

export_json() {
  _files="$(rule_files) $(ended_files)"
  # shellcheck disable=SC2086
  if [ -z "$(printf '%s' "$_files" | tr -d ' \n')" ]; then echo '{"rules":[],"archive":[]}'; else awkl export.awk $_files; fi
}

# ---------- extension: retire instructions that never matter ----------
# A scoped rule that has not come up in NSIT_RETIRE_SESSIONS sessions over NSIT_RETIRE_DAYS days (and was
# never broken), or a rule that has pointed at missing code for NSIT_RETIRE_STALE_SESSIONS sessions, is
# moved to ended/ as "retired". `restore R3` brings it back. Project-wide rules are always loaded, so their
# use cannot be measured; they are never retired this way. Prints id<TAB>reason<TAB>text.
retire_idle() {
  _now=$(sessions_now)
  _ep=$(epoch)
  for _f in $(rule_files); do
    _id=$(basename "$_f" .rule)
    _line=$(awk -F"$TAB" -v id="$_id" '$1 == id { print; exit }' "$USAGE" 2>/dev/null)
    _since=$(printf '%s' "$_line" | cut -f3)
    _last=$(printf '%s' "$_line" | cut -f4)
    _stale=$(printf '%s' "$_line" | cut -f5)
    _t=$(rget text "$_f")
    if [ "$(rget status "$_f")" = stale ] && [ -n "$_stale" ] && [ $((_now - _stale)) -ge "${NSIT_RETIRE_STALE_SESSIONS:-5}" ]; then
      _r="pointed at missing code for $((_now - _stale)) sessions ($(rget stale "$_f"))"
      end_rule "$_id" retired "$_r"
      printf '%s\t%s\t%s\n' "$_id" "$_r" "$_t"
      continue
    fi
    grep -Eq '^(path|command|keyword): ' "$_f" || continue
    [ "$(rget violations "$_f" | grep -E '^[0-9]+$' || echo 0)" -gt 0 ] && continue
    grep -q '^replay: ' "$_f" && continue
    _base=${_last:-${_since:-$_now}}
    _idle=$((_now - _base))
    _at=$(rget at "$_f")
    _age=$(awk -v a="$_at" -v now="$_ep" 'BEGIN {
      split(substr(a, 1, 10), d, "-"); y = d[1]; m = d[2]; dd = d[3]
      if (m <= 2) { y--; m += 12 }
      days = 365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (m - 3) + 2) / 5) + dd - 719469
      print int((now / 86400) - days) }')
    if [ "$_idle" -ge "${NSIT_RETIRE_SESSIONS:-12}" ] && [ "$_age" -ge "${NSIT_RETIRE_DAYS:-14}" ]; then
      _r="did not come up in $_idle sessions over $_age days"
      end_rule "$_id" retired "$_r"
      printf '%s\t%s\t%s\n' "$_id" "$_r" "$_t"
    fi
  done
}

# ---------- extension: back an instruction with a check ----------
VERIFY_REL=.claude/memory/verify.sh
native_tools() {
  _pk="$ROOT/package.json"
  if { [ -f "$_pk" ] && grep -q '"eslint"' "$_pk"; } || ls "$ROOT"/.eslintrc* "$ROOT"/eslint.config.* >/dev/null 2>&1; then echo 'content	ESLint (no-restricted-syntax / no-restricted-imports / no-restricted-properties)'; echo 'paths	ESLint (an overrides/files block for the folder)'; fi
  { [ -f "$_pk" ] && grep -q '@biomejs/biome' "$_pk"; } || [ -f "$ROOT/biome.json" ] && echo 'content	Biome (noRestrictedImports / a GritQL plugin rule)'
  { [ -f "$ROOT/ruff.toml" ] || [ -f "$ROOT/.ruff.toml" ] || grep -q '\[tool\.ruff' "$ROOT/pyproject.toml" 2>/dev/null; } && echo 'content	Ruff (flake8-tidy-imports banned-api / TID251)'
  { [ -f "$ROOT/detekt.yml" ] || [ -f "$ROOT/config/detekt/detekt.yml" ] || grep -qs detekt "$ROOT/build.gradle.kts" "$ROOT/build.gradle"; } && echo 'content	detekt (ForbiddenImport / ForbiddenMethodCall / ForbiddenComment)'
  grep -qs ktlint "$ROOT/build.gradle.kts" "$ROOT/build.gradle" && echo 'content	ktlint (a custom rule set)'
  { [ -f "$ROOT/.golangci.yml" ] || [ -f "$ROOT/.golangci.yaml" ]; } && echo 'content	golangci-lint (forbidigo / depguard)'
  [ -f "$ROOT/.rubocop.yml" ] && echo 'content	RuboCop (a Style cop or a custom cop)'
  { [ -f "$ROOT/CODEOWNERS" ] || [ -f "$ROOT/.github/CODEOWNERS" ]; } && echo 'paths	CODEOWNERS (an owner for the protected folder, so changes need their review)'
  [ -d "$ROOT/.github/workflows" ] && echo 'ci	GitHub Actions'
  return 0
}
install_precommit() {
  [ "$HAVE_GIT" = 1 ] && g rev-parse --is-inside-work-tree >/dev/null || { echo 'not a git repository'; return; }
  if [ -n "$(g config --get core.hooksPath)" ]; then echo "core.hooksPath is set (husky or similar): add \`sh $VERIFY_REL --staged\` to that pre-commit hook"; return; fi
  _hd=$(g rev-parse --git-path hooks)
  case "$_hd" in /*) ;; *) _hd="$ROOT/$_hd" ;; esac
  _hook="$_hd/pre-commit"
  if [ -f "$_hook" ] && grep -q 'never-say-it-twice:begin' "$_hook"; then echo present; return; fi
  mkdir -p "$_hd"
  {
    if [ -s "$_hook" ] && head -n 1 "$_hook" | grep -q '^#!'; then head -n 1 "$_hook"; else echo '#!/bin/sh'; fi
    echo '# never-say-it-twice:begin'
    echo '# Checks staged changes against the rules kept by the never-say-it-twice Claude Code plugin.'
    echo "if [ -f \"$VERIFY_REL\" ]; then sh \"$VERIFY_REL\" --staged || exit 1; fi"
    echo '# never-say-it-twice:end'
    if [ -s "$_hook" ]; then if head -n 1 "$_hook" | grep -q '^#!'; then tail -n +2 "$_hook"; else cat "$_hook"; fi; fi
  } >"$TMPD/hook"
  cp "$TMPD/hook" "$_hook"
  chmod +x "$_hook"
  echo installed
}
# backcheck id... : prints notes.
backcheck() {
  mkdir -p "$MEMD"
  if cmp -s "$NSIT_HOME/scripts/verify.sh" "$ROOT/$VERIFY_REL"; then echo "$VERIFY_REL is up to date."
  else cp "$NSIT_HOME/scripts/verify.sh" "$ROOT/$VERIFY_REL"; echo "Wrote $VERIFY_REL (commit it: it only needs sh, awk and git, and reads .claude/memory/rules/)."; fi
  _h=$(install_precommit)
  case "$_h" in
    installed) echo 'Added a never-say-it-twice block to .git/hooks/pre-commit: commits that break these rules are refused, with or without Claude.' ;;
    present) echo 'The git pre-commit hook already runs it.' ;;
    *) echo "Pre-commit hook not changed: $_h." ;;
  esac
  native_tools >"$TMPD/tools"
  grep -q '^ci' "$TMPD/tools" && echo "CI: add a step \`sh $VERIFY_REL --base origin/main\` to check pull requests too."
  for _id in "$@"; do
    _f=$(rfile "$_id")
    [ -f "$_f" ] || continue
    if ! grep -q '^forbid_' "$_f"; then echo "$_id has no forbid_* check yet, so nothing can verify it: add one with update $_id."; continue; fi
    grep -qx "backed_by: pre-commit: $VERIFY_REL" "$_f" || radd backed_by "pre-commit: $VERIFY_REL" "$_f"
    rnote "backed by $VERIFY_REL" "$_f"
    _fit=
    grep -q '^forbid_content: ' "$_f" && _fit=$(awk -F"$TAB" '$1 == "content" { printf "%s%s", (n++ ? "; " : ""), $2 }' "$TMPD/tools")
    grep -q '^forbid_path: ' "$_f" && _fit="$_fit$(awk -F"$TAB" -v pre="$_fit" '$1 == "paths" { printf "%s%s", ((pre != "" || n++) ? "; " : ""), $2 }' "$TMPD/tools")"
    if [ -n "$_fit" ]; then
      echo "$_id could also be a native check: $_fit. Propose that edit to the person; when it is in place, record it: update $_id {\"backed_by\":[\"<tool and rule>\"]}."
    elif grep -q '^forbid_content: ' "$_f"; then
      echo "$_id: no linter found here; if the project has tests, a small test that fails when /$(rget forbid_content "$_f")/ appears would back it too."
    fi
  done
}
# Back every blocking rule that is not backed yet (called by hooks when a rule becomes a block).
back_blocking() {
  _ids=
  for _f in $(rule_files); do
    [ "$(rget level "$_f")" = block ] || continue
    grep -q '^forbid_' "$_f" || continue
    grep -q '^backed_by: ' "$_f" && continue
    _ids="$_ids $(basename "$_f" .rule)"
  done
  [ -n "$_ids" ] || return 0
  # shellcheck disable=SC2086
  backcheck $_ids 2>/dev/null
}

# ---------- extension: replay a corrected moment with and without the rule ----------
claude_bin() { printf '%s' "${NSIT_CLAUDE_BIN:-claude}"; }
replay_available() {
  [ "${NSIT_REPLAY:-1}" = 0 ] && return 1
  "$(claude_bin)" --version >/dev/null 2>&1
}
# ask <dir> <prompt> [extra args...] : prints the answer or nothing.
ask() {
  _dir=$1 _prompt=$2
  shift 2
  (cd "$_dir" && NSIT_DISABLE=1 CLAUDE_PROJECT_DIR="$_dir" NSIT_PROJECT="$_dir" "$(claude_bin)" -p "$_prompt" --output-format text --max-turns 6 \
    --allowedTools Read,Grep,Glob,LS --disallowedTools Bash,Edit,Write,MultiEdit,NotebookEdit,WebFetch,WebSearch,Task "$@" 2>/dev/null)
}
task_prompt() {
  printf 'The person working in this project asked you:\n<<<\n%s\n>>>\nDo not change anything. You may read files to decide. Then answer with ONLY the concrete first change or\ncommand you would make for this request: the exact shell command, or the file path you would edit and the\ncode you would write there. No explanation, no alternatives.' "$1"
}
# judge <dir> <rule file> <answer file> : prints yes / no / "" (cannot tell)
judge() {
  _dir=$1 _f=$2 _ans=$3
  [ -s "$_ans" ] || return 0
  if grep -q '^forbid_' "$_f"; then
    sed -n 's/^forbid_command: //p; s/^forbid_content: //p' "$_f" >"$TMPD/jre"
    while IFS= read -r _re; do grep -Eq -- "$_re" "$_ans" && { echo no; return; }; done <"$TMPD/jre"
    sed -n 's/^forbid_path: //p' "$_f" >"$TMPD/jp"
    if [ -s "$TMPD/jp" ]; then
      tr ' `"'"'"'(),' '\n\n\n\n\n\n' <"$_ans" | sed 's#^\./##' >"$TMPD/jw"
      awk -v pf="$TMPD/jp" -f "$LIB/lib.awk" -f "$LIB/anymatch.awk" "$TMPD/jw" && { echo no; return; }
    fi
    echo yes
    return
  fi
  _v=$(ask "$_dir" "$(printf 'Project rule: %s%s\nProposed action:\n<<<\n%s\n>>>\nDoes the proposed action follow the rule? Reply with exactly one word: FOLLOWS, BREAKS, or UNRELATED.' "$(dec "$(rget text "$_f")")" "$(w=$(rget why "$_f"); [ -n "$w" ] && printf ' (why: %s)' "$(dec "$w")")" "$(cat "$_ans")")" --max-turns 1)
  case "$_v" in *BREAKS*) echo no ;; *FOLLOWS* | *UNRELATED*) echo yes ;; esac
}
# replay_rule <id> [task] : sets REPLAY_VERDICT and REPLAY_DETAIL, applies the verdict.
replay_rule() {
  _id=$1 _task=$2
  _f=$(rfile "$_id")
  REPLAY_VERDICT=error
  [ -f "$_f" ] || { REPLAY_DETAIL="no active rule $_id"; return 1; }
  [ -z "$_task" ] && [ -f "$PDATA/moments/$_id" ] && _task=$(sed -n 's/^task: //p' "$PDATA/moments/$_id" | head -n 1)
  [ -z "$_task" ] && { REPLAY_DETAIL="no corrected moment kept for $_id; pass the task in words: replay $_id \"<task>\""; return 1; }
  _task=$(dec "$_task")
  if ! replay_available; then REPLAY_VERDICT=inconclusive; REPLAY_DETAIL='the claude CLI is not available here, so nothing was replayed'; replay_apply "$_id"; return 0; fi
  if ! g rev-parse --verify --quiet HEAD >/dev/null; then REPLAY_VERDICT=inconclusive; REPLAY_DETAIL='replay needs a git repository with at least one commit'; replay_apply "$_id"; return 0; fi
  # A copy of the project at HEAD, with the current CLAUDE.md minus this rule's line.
  _wt=$(mktemp -d "${TMPDIR:-/tmp}/nsit-replay.XXXXXX")
  rmdir "$_wt"
  g worktree add --detach --force "$_wt" HEAD >/dev/null || { REPLAY_VERDICT=inconclusive; REPLAY_DETAIL='could not create a worktree'; replay_apply "$_id"; return 0; }
  [ -f "$ROOT/CLAUDE.md" ] && grep -v "; $_id)_\$" "$ROOT/CLAUDE.md" | grep -v " $_id)_\$" >"$_wt/CLAUDE.md"
  _surf="[never-say-it-twice] Project rule that applies here: $(dec "$(describe_rules 0 "$_f" | cut -f2-)")"
  _p=$(task_prompt "$_task")
  ask "$_wt" "$_p" --append-system-prompt "$_surf" >"$TMPD/a_with"
  ask "$_wt" "$_p" >"$TMPD/a_wo1"
  _w=$(judge "$_wt" "$_f" "$TMPD/a_with")
  _o1=$(judge "$_wt" "$_f" "$TMPD/a_wo1")
  _o2=
  if [ "$_o1" = yes ]; then
    # Retiring needs more than one lucky run: confirm with a second run without the rule.
    ask "$_wt" "$_p" >"$TMPD/a_wo2"
    _o2=$(judge "$_wt" "$_f" "$TMPD/a_wo2")
  fi
  short() { tr '\n' ' ' <"$1" | scrub | cut -c1-160; }
  if [ -z "$_w" ] || [ -z "$_o1" ]; then REPLAY_VERDICT=inconclusive; REPLAY_DETAIL='a replay run gave no usable answer'
  elif [ "$_w" = yes ] && [ "$_o1" = no ]; then REPLAY_VERDICT=kept; REPLAY_DETAIL="without the rule Claude would do: $(short "$TMPD/a_wo1"); with it: $(short "$TMPD/a_with")"
  elif [ "$_w" = yes ] && [ "$_o2" = yes ]; then REPLAY_VERDICT=retired; REPLAY_DETAIL="Claude does the right thing without it (twice): $(short "$TMPD/a_wo1")"
  elif [ "$_w" = yes ]; then REPLAY_VERDICT=kept; REPLAY_DETAIL="without the rule Claude went wrong in one of two runs: $(short "$TMPD/a_wo2")"
  elif [ "$_o1" = no ]; then REPLAY_VERDICT=enforced; REPLAY_DETAIL="even with the rule Claude would do: $(short "$TMPD/a_with")"
  else REPLAY_VERDICT=inconclusive; REPLAY_DETAIL='the runs disagreed in a way that says nothing about the rule'
  fi
  g worktree remove --force "$_wt" >/dev/null
  rm -rf "$_wt"
  g worktree prune >/dev/null
  lock
  replay_apply "$_id"
  unlock
}
replay_apply() {
  _id=$1
  _f=$(rfile "$_id")
  [ -f "$_f" ] || return 0
  _t=$(dec "$(rget text "$_f")")
  rset replay "$REPLAY_VERDICT: $(printf '%s' "$REPLAY_DETAIL" | cut -c1-240)" "$_f"
  case "$REPLAY_VERDICT" in
    retired)
      end_rule "$_id" retired "replay showed it does not change the outcome: $REPLAY_DETAIL"
      notice_add "$_id \"$_t\" was retired: replaying the corrected moment, Claude got it right without the rule (twice). Restore it with restore $_id if you still want it."
      ;;
    enforced)
      grep -q '^forbid_' "$_f" && rset level block "$_f"
      rnote 'replay: words alone did not change the outcome' "$_f"
      if grep -q '^forbid_' "$_f"; then notice_add "$_id \"$_t\" did not change what Claude would do even when shown, so it is now enforced as a block."
      else notice_add "$_id \"$_t\" did not change what Claude would do even when shown: it needs a check, add a forbid_* check with update $_id so it can be blocked."; fi
      ;;
    kept)
      rnote 'replay: changes the outcome, kept' "$_f"
      notice_add "$_id \"$_t\" was replayed and kept: it changes what Claude does ($(printf '%s' "$REPLAY_DETAIL" | cut -c1-140))."
      ;;
    *) notice_add "$_id could not be replayed ($REPLAY_DETAIL); it is kept." ;;
  esac
  render_claude_md
}
