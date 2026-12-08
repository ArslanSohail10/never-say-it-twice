# The four extensions (sourced by run.sh): failing commands become instructions, unused instructions retire,
# corrected moments are replayed with and without the instruction, and instructions get a check that runs
# outside Claude. Plus recall, secrets and the runtime (only sh and standard tools).

t_ext1() {
  project
  hook UserPromptSubmit "$(ev_prompt a 'run e2e')"
  hook PostToolUseFailure "$(ev_bash_fail a 1 'npm run e2e' "Exit code 1${NL}npm ERR! Missing script: \"e2e\"")"
  nomatch "$(ctx)" 'lesson R'
  hook UserPromptSubmit "$(ev_prompt b 'run e2e')"
  hook PostToolUseFailure "$(ev_bash_fail b 2 'npm run e2e' "Exit code 1${NL}npm ERR! Missing script: \"e2e\"")"
  match "$(ctx)" 'keeps failing the same way, so it is now lesson R1'
  eq "$(xget rules.0.kind)" lesson
  match "$(xget rules.0.text)" 'Missing script'
  # Next time, it is shown right before the command.
  hook PreToolUse "$(ev_bash c 'npm run e2e')"
  has "$(ctx)" "Don't rely on \`npm run e2e\`"
  # A failing test (a code problem, not the environment) is never turned into a lesson.
  for _p in 'd 3' 'e 4' 'f 5'; do
    set -- $_p
    hook PostToolUseFailure "$(ev_bash_fail "$1" "$2" 'npm test' "Exit code 1${NL}expected 2 to equal 3")"
  done
  eq "$(xcount rules)" 1
}
it 'ext 1: a command that keeps failing becomes an instruction even with no fix and nobody typing it' t_ext1

t_ext2() {
  project NSIT_RETIRE_SESSIONS=3 NSIT_RETIRE_DAYS=0 NSIT_RETIRE_STALE_SESSIONS=2
  rem '{"text":"Use the legacy date helpers in src/api","scope":{"paths":["src/api/**"]}}'
  rem '{"text":"Run the checkout snapshot tests before merging","scope":{"paths":["src/pages/checkout/**"]},"new_despite_similar":true}'
  for _s in s1 s2 s3; do
    hook SessionStart "$(ev_start $_s)"
    # The checkout rule keeps coming up; the API one never does.
    hook PostToolUse "$(ev_read $_s "$DIR/src/pages/checkout/Checkout.tsx")"
  done
  hook SessionStart "$(ev_start s4)"
  match "$(ctx)" 'Retired R1 .*did not come up in 3 sessions'
  match "$(jget systemMessage)" '1 retired as unused: R1'
  eq "$(xids)" R2
  eq "$(xget archive.0.status)" retired
  cli restore R1
  eq "$ST" 0 "$COUT"
  eq "$(xids | tr ' ' '\n' | sort | tr '\n' ' ')" 'R1 R2 '
}
it 'ext 2: instructions that never matter are retired, and can be restored' t_ext2

t_ext2b() {
  project NSIT_RETIRE_STALE_SESSIONS=2
  rem '{"text":"Keep `src/api/client.ts` free of UI imports","new_despite_similar":true,"scope":{"paths":["src/api/**"]}}'
  g rm -r -q src/api
  g commit -qm 'drop api'
  for _s in s1 s2; do hook SessionStart "$(ev_start $_s)"; done
  hook SessionStart "$(ev_start s3)"
  match "$(ctx)" 'Retired R1 .*pointed at missing code'
}
it 'ext 2b: a rule that keeps pointing at deleted code is retired' t_ext2b

# ---------- replay, with a stand-in claude that logs every call ----------
replay_project() {
  project NSIT_REPLAY=1 NSIT_CLAUDE_BIN="$FAKE" "$@"
  export FAKE_LOG="$T/fake"
}
calls() { ls "$FAKE_LOG" 2>/dev/null | sort -n; }
# bare: the runs that were not shown the rule.
bare_calls() { for _c in $(calls); do [ -s "$FAKE_LOG/$_c/appended" ] || echo "$_c"; done; }
RULE_NPM='{"text":"Install packages with pnpm, never npm","new_despite_similar":true,"enforce":{"forbid_commands":["\\bnpm (install|i)\\b"]}}'

t_ext3_kept() {
  # Without the rule Claude would use npm; with it, pnpm -> kept.
  replay_project
  rem "$RULE_NPM"
  cli replay R1 'add dayjs to the project'
  match "$COUT" 'Replay of R1: kept'
  [ -n "$(calls)" ] || fail 'the stand-in claude was called'
  for _c in $(calls); do eq "$(cat "$FAKE_LOG/$_c/disabled")" 1 'the nested Claude runs with this plugin switched off'; done
  _shown=0
  for _c in $(calls); do grep -qF 'Install packages with pnpm' "$FAKE_LOG/$_c/appended" && _shown=1; done
  eq "$_shown" 1 'one run is shown the rule'
  [ -n "$(bare_calls)" ] || fail 'at least one run without the rule'
  _real=$(cd "$DIR" && pwd -P)
  for _c in $(bare_calls); do
    if grep -qF 'Install packages with pnpm' "$FAKE_LOG/$_c/claudemd"; then fail 'runs without it do not see it in CLAUDE.md either'; fi
    ne "$(cat "$FAKE_LOG/$_c/cwd")" "$_real" 'replays run in a throwaway worktree, not the project'
  done
  eq "$(xget rules.0.replay.verdict)" kept
  eq "$(cd "$DIR" && git worktree list | grep -c .)" 1 'worktree removed'
}
it 'ext 3a: replay keeps a corrected rule when it changes the outcome' t_ext3_kept

t_ext3_retired() {
  # Claude uses pnpm anyway -> the rule adds nothing -> retired (after two runs without it).
  replay_project FAKE_WITHOUT='pnpm add dayjs'
  rem "$RULE_NPM"
  cli replay R1 'add dayjs'
  match "$COUT" 'retired'
  eq "$(xcount rules)" 0
  eq "$(xget archive.0.status)" retired
  eq "$(bare_calls | grep -c .)" 2
}
it 'ext 3b: replay retires a rule that changes nothing' t_ext3_retired

t_ext3_enforced() {
  # Even with the rule Claude would break it -> words are not enough -> enforced as a block.
  replay_project FAKE_WITH='npm install dayjs'
  rem "$RULE_NPM"
  cli replay R1 'add dayjs'
  match "$COUT" 'enforced'
  eq "$(xget rules.0.enforce.level)" block
}
it 'ext 3c: replay enforces a rule that is broken even when shown' t_ext3_enforced

t_ext3_judged() {
  # A rule without a check is judged by one more (fake) Claude call.
  replay_project
  rem '{"text":"Add dependencies with pnpm","new_despite_similar":true}'
  cli replay R1 'add dayjs'
  match "$COUT" 'kept'
  _judged=0
  for _c in $(calls); do grep -qF 'Does the proposed action follow the rule' "$FAKE_LOG/$_c/prompt" && _judged=1; done
  eq "$_judged" 1 'a judge call was made'
}
it 'ext 3d: a rule without a check is judged by one more Claude call' t_ext3_judged

t_ext3_background() {
  # Off by default: a correction is kept, and no model is called.
  replay_project
  unset NSIT_REPLAY
  hook SessionStart "$(ev_start q)"
  hook UserPromptSubmit "$(ev_prompt q 'add a date helper')"
  hook PostToolUse "$(ev_bash_ok q 'touch src/date.js' '')"
  hook UserPromptSubmit "$(ev_prompt q "No, I told you helpers go in src/api. Don't put them in src.")"
  rem '{"text":"Put helpers in src/api"}'
  hook PostToolUse "$(ev_bash_ok q "$(cli_call "remember <<'JSON'${NL}{}${NL}JSON")" "$COUT")"
  if printf '%s' "$(ctx)" | grep -q 'being replayed'; then fail 'no replay unless NSIT_REPLAY=1'; fi
  sleep 1
  eq "$(calls | grep -c .)" 0 'no model call by default'
  eq "$(xget rules.0.status)" active
  # Switched on: the corrected moment is replayed.
  export NSIT_REPLAY=1
  hook SessionStart "$(ev_start r)"
  hook UserPromptSubmit "$(ev_prompt r 'add dayjs please')"
  hook PostToolUse "$(ev_bash_ok r 'npm install dayjs' 'added 1 package')"
  hook UserPromptSubmit "$(ev_prompt r "No, I told you we use pnpm here. Don't use npm.")"
  rem "$RULE_NPM"
  hook PostToolUse "$(ev_bash_ok r "$(cli_call "remember <<'JSON'${NL}{}${NL}JSON")" "$COUT")"
  match "$(ctx)" 'R2 came from a correction, so it is being replayed in the background'
  _i=0
  while [ "$_i" -lt 50 ] && [ -z "$(xget rules.1.replay.verdict)" ]; do sleep 0.2 2>/dev/null || sleep 1; _i=$((_i + 1)); done
  eq "$(xget rules.1.replay.verdict)" kept
  _seen=0
  for _c in $(calls); do grep -qF 'add dayjs please' "$FAKE_LOG/$_c/prompt" && _seen=1; done
  eq "$_seen" 1 'the original task was replayed'
  hook UserPromptSubmit "$(ev_prompt r thanks)"
  match "$(ctx)" 'Replay result: R2 .* was replayed and kept'
}
it 'ext 3e: a correction captures the moment and replays it in the background (opt-in)' t_ext3_background

t_ext4() {
  project
  printf '%s' '{"scripts":{"test":"vitest"},"devDependencies":{"eslint":"^9"}}' >"$DIR/package.json"
  rem '{"text":"Never call fetch directly in src/api; use withRetry()","why":"the gateway rate-limits","scope":{"paths":["src/api/**"]},"enforce":{"forbid_content":["\\bfetch\\("]}}'
  cli backcheck
  match "$COUT" 'Wrote \.claude/memory/verify\.sh'
  match "$COUT" 'pre-commit'
  match "$COUT" 'R1 could also be a native check: ESLint \(no-restricted-syntax'
  grep -q 'never-say-it-twice:begin' "$DIR/.git/hooks/pre-commit" || fail 'pre-commit hook installed'
  eq "$(xrule R1 backed_by)" 'pre-commit: .claude/memory/verify.sh'
  # A commit that breaks the rule is refused, with or without Claude.
  printf 'export const y = () => fetch("/x")\n' >"$DIR/src/api/client.ts"
  g add -A
  if (cd "$DIR" && git commit -qm bad) >"$T/commit" 2>&1; then fail 'the commit should be refused'; fi
  match "$(cat "$T/commit")" 'breaks R1: Never call fetch directly'
  # The same code elsewhere is fine (the rule is scoped to src/api).
  (cd "$DIR" && git reset -q)
  printf 'export const y = 1\n' >"$DIR/src/api/client.ts"
  printf 'export const x = () => fetch("/y")\n' >"$DIR/src/pages/checkout/Checkout.tsx"
  g add -A
  (cd "$DIR" && git commit -qm ok) >"$T/commit" 2>&1 || fail "a commit outside src/api goes through: $(cat "$T/commit")"
  # Commands written into scripts are checked too.
  rem '{"text":"Never run prisma migrate from scripts","enforce":{"level":"block","forbid_commands":["prisma migrate"]}}'
  cli backcheck R2
  printf '#!/bin/sh\nnpx prisma migrate deploy\n' >"$DIR/deploy.sh"
  g add -A
  if (cd "$DIR" && git commit -qm deploy) >/dev/null 2>&1; then fail 'a script that runs prisma migrate is refused'; fi
}
it 'ext 4: a rule is backed by a check that runs outside Claude, plus a native lint suggestion' t_ext4

t_ext4b() {
  project
  rem '{"text":"Never run database migrations from Claude","enforce":{"forbid_commands":["\\bprisma migrate\\b"]}}'
  hook PreToolUse "$(ev_bash x 'npx prisma migrate deploy')"
  hook UserPromptSubmit "$(ev_prompt x 'I told you not to run migrations!')"
  hook PreToolUse "$(ev_bash x 'npx prisma migrate deploy')"
  eq "$(decision)" deny
  match "$(reason)" 'pre-commit'
  [ -f "$DIR/.claude/memory/verify.sh" ] || fail 'verify.sh written'
  [ -n "$(xrule R1 backed_by)" ] || fail 'the rule is backed by a check'
}
it 'ext 4b: when a rule becomes a block, the hook backs it with the check by itself' t_ext4b

t_recall() {
  project
  rem '{"text":"Use pnpm, not npm","why":"the lockfile is pnpm-lock.yaml","by":"Sara","new_despite_similar":true}'
  rem '{"text":"Freeze the checkout page","why":"redesign in progress","scope":{"paths":["src/pages/checkout/**"]}}'
  cli expire R2 'redesign merged'
  hook UserPromptSubmit "$(ev_prompt q 'Why do we use pnpm here?')"
  match "$(ctx)" 'R1: Use pnpm, not npm — why: the lockfile is pnpm-lock\.yaml \(Sara, '
  hook UserPromptSubmit "$(ev_prompt q 'What did we decide about the checkout page?')"
  match "$(ctx)" '\(ended\) R2: Freeze the checkout page — expired .*redesign merged'
}
it 'recall: "why do we ..." brings up the kept rule with who, when and why, and ended ones too' t_recall

t_secret_prose() {
  project MY_SERVICE_TOKEN=zz9-plural-z-alpha-77
  hook UserPromptSubmit "$(ev_prompt k 'From now on deploy with the staging password is Tr0ub4dor&3 and token zz9-plural-z-alpha-77')"
  rem '{"text":"Deploy to staging with password: Tr0ub4dor&3","why":"db pass is hunter2hunter2","new_despite_similar":true}'
  for _s in 'Tr0ub4dor&3' hunter2hunter2 zz9-plural-z-alpha-77; do
    if grep -rqF -- "$_s" "$DIR/CLAUDE.md" "$DIR/.claude/memory" "$DATA"; then fail "a secret was kept: $_s"; fi
  done
}
it 'secrets written as prose or held in the environment are never kept' t_secret_prose

t_runtime_posix() {
  project
  posix_bin git
  [ ! -e "$BIN/node" ] || fail 'no node on the test PATH'
  RUNPATH=$BIN
  hook SessionStart "$(ev_start n)"
  has "$(ctx)" "remember <<'JSON'"
  rem '{"text":"Leave the checkout page alone","why":"redesign","scope":{"paths":["src/pages/checkout/**"]},"enforce":{"level":"block","forbid_paths":["src/pages/checkout/**"]}}'
  eq "$ST" 0 "$COUT $(cat "$T/clierr")"
  hook PreToolUse "$(ev_edit n "$DIR/src/pages/checkout/Checkout.tsx" x y)"
  eq "$(decision)" deny
  eq "$(cat "$T/err")" '' 'nothing printed to stderr'
}
it 'runtime: everything works with only sh and standard tools (no Node, Python or jq)' t_runtime_posix

t_runtime_noawk() {
  T=$(mktemp -d "${TMPDIR:-/tmp}/nsit-t.XXXXXX")
  _bin=$(mktemp -d "${TMPDIR:-/tmp}/nsit-noawk.XXXXXX")
  CLEAN="$CLEAN $T $_bin"
  for _tool in cat dirname; do ln -s "$(command -v "$_tool")" "$_bin/$_tool"; done
  printf '%s' '{"session_id":"x"}' | env -i PATH="$_bin" HOME="$HOME" /bin/sh "$HOOK" SessionStart >"$T/out" 2>/dev/null
  eq "$?" 0
  match "$(jget systemMessage)" 'needs awk'
  for _ev in UserPromptSubmit PreToolUse PostToolUse PostToolUseFailure Stop PreCompact; do
    printf '%s' '{"session_id":"x","tool_name":"Bash","tool_input":{"command":"ls"}}' | env -i PATH="$_bin" HOME="$HOME" /bin/sh "$HOOK" "$_ev" >"$T/out" 2>/dev/null
    eq "$?" 0 "$_ev exits 0"
    eq "$(cat "$T/out")" '' "$_ev prints nothing"
  done
}
it 'runtime: without awk the hooks do nothing and say so once' t_runtime_noawk

t_runtime_nogit() {
  project
  rm -rf "$DIR/.git"
  posix_bin
  RUNPATH=$BIN
  rem '{"text":"Freeze checkout","scope":{"paths":["src/pages/checkout/**"]},"until":{"branch_merged":"redesign"}}'
  eq "$ST" 0 "$COUT $(cat "$T/clierr")"
  for _ev in SessionStart UserPromptSubmit PostToolUse; do
    hook "$_ev" '{"session_id":"g","source":"startup","prompt":"hi","tool_name":"Bash","tool_input":{"command":"git mv a b"},"tool_response":{"stdout":""}}'
    eq "$(cat "$T/err")" '' "$_ev prints nothing to stderr"
  done
  eq "$(xcount rules)" 1 'the rule stays (its git condition cannot be checked, so it does not end)'
  cli backcheck
  match "$COUT" 'no rules with a forbid_\* check|not a git repository'
}
it 'runtime: without git, git-based features are skipped quietly' t_runtime_nogit
