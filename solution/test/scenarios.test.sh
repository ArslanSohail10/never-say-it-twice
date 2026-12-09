# End-to-end scenarios for the six jobs (sourced by run.sh).

t_job1() {
  project
  hook SessionStart "$(ev_start s1)"
  has "$(ctx)" "remember <<'JSON'"
  hook UserPromptSubmit "$(ev_prompt s1 'From now on we use pnpm, because the lockfile is pnpm-lock.yaml')"
  match "$(ctx)" 'record it with remember'
  # Claude did not record it: the turn may not end silently.
  hook Stop "$(ev_stop s1)"
  eq "$(jget decision)" block
  rem '{"text":"Use pnpm, not npm","why":"the lockfile is pnpm-lock.yaml","replaces_claude_md_line":["- Use pnpm for installs","- Use pnpm to install packages"]}'
  eq "$ST" 0 "$COUT"
  hook PostToolUse "$(ev_bash_ok s1 "$(cli_call "remember <<'JSON'${NL}{}${NL}JSON")" "$COUT")"
  hook Stop "$(ev_stop s1)"
  empty 'the turn may end once the rule is recorded'
  eq "$(xget rules.0.by)" Arslan
  eq "$(xget rules.0.why)" 'the lockfile is pnpm-lock.yaml'
  match "$(xget rules.0.at)" '^[0-9]{4}-[0-9]{2}-[0-9]{2}T'
  # Next session: project-wide rules live in CLAUDE.md, which Claude Code loads by itself.
  match "$(md)" 'Use pnpm, not npm — the lockfile is pnpm-lock\.yaml _\(Arslan, [0-9]{4}-[0-9]{2}-[0-9]{2}; R1\)_'
  nomatch "$(md)" 'Use pnpm for installs'
}
it '1. a decision made in passing is kept with who, when and why, and comes back next session' t_job1

t_job2a() {
  project
  g checkout -qb redesign
  printf '// new\n' >>"$DIR/src/pages/checkout/Checkout.tsx"
  g commit -qam 'redesign wip'
  g checkout -q main
  rem '{"text":"Leave the checkout page alone","why":"Sara is rewriting it","by":"Sara","scope":{"paths":["src/pages/checkout/**"]},"until":{"text":"the redesign is merged","branch_merged":"redesign"},"enforce":{"level":"block","forbid_paths":["src/pages/checkout/**"]}}'
  eq "$ST" 0 "$COUT"
  edit=$(ev_edit s2 "$DIR/src/pages/checkout/Checkout.tsx" 'x = 1' 'x = 2')
  hook PreToolUse "$edit"
  eq "$(decision)" deny
  g merge -q --no-ff redesign -m "Merge branch 'redesign'"
  hook UserPromptSubmit "$(ev_prompt s2 continue)"
  match "$(ctx)" 'R1 has ended \(branch redesign is merged'
  hook PreToolUse "$edit"
  empty 'the edit is allowed once the rule ended'
  eq "$(xget archive.0.status)" expired
}
it '2a. a rule ends when its condition is met (branch merged)' t_job2a

t_job2b() {
  project
  g branch later-work
  rem '{"text":"Keep the API frozen","scope":{"paths":["src/api/**"]},"until":{"branch_merged":"later-work"}}'
  hook UserPromptSubmit "$(ev_prompt s hi)"
  eq "$(xcount rules)" 1
  # Main moves on without it: still not merged.
  printf 'x\n' >"$DIR/README.md"; g add -A; g commit -qm 'unrelated work on main'
  hook UserPromptSubmit "$(ev_prompt s again)"
  eq "$(xcount rules)" 1
  # Work lands on the branch later, then a fast-forward merge (no merge commit) brings it in: merged.
  g checkout -q later-work; g merge -q main; printf 'y\n' >"$DIR/src/api/new.ts"; g add -A; g commit -qm 'api v2'
  g checkout -q main; g merge -q --ff-only later-work
  hook UserPromptSubmit "$(ev_prompt s 'what now')"
  eq "$(xcount rules)" 0 'a fast-forward merge ends the rule'
}
it '2b. a branch with no work yet is not mistaken for merged; its later fast-forward merge is' t_job2b

t_job2c() {
  project
  rem '{"text":"Do not bump dependencies","why":"release freeze","until":{"text":"the Q4 release is out"},"scope":{"keywords":["dependency","upgrade"]}}'
  hook UserPromptSubmit "$(ev_prompt s 'The Q4 release is out! Please upgrade react.')"
  match "$(ctx)" 'expire R1'

  rem '{"text":"Go through withRetry() in `src/api/client.ts`","scope":{"paths":["src/api/**"]},"new_despite_similar":true}'
  g mv src/api src/http
  g commit -qam 'move api'
  hook PostToolUse "$(ev_bash_ok s 'git mv src/api src/http' '')"
  has "$(ctx)" 'R2 pointed at src/api; it now points at src/http'
  has "$(ctx)" 'CLAUDE.md line 4 is now stale: `src/api/client.ts` no longer exists — it moved to `src/http/client.ts`'
  eq "$(xrule R2 scope.paths)" 'src/http/**'
}
it '2c. a spoken end condition is noticed, and instructions that point at moved code are caught' t_job2c

t_job3() {
  project
  rem '{"text":"Never call fetch directly; use withRetry()","why":"the gateway rate-limits","scope":{"paths":["src/api/**"]}}'
  hook SessionStart "$(ev_start s3)"
  nomatch "$(md)" 'withRetry' 'scoped rules stay out of CLAUDE.md'
  hook PostToolUse "$(ev_read s3 "$DIR/src/pages/checkout/Checkout.tsx")"
  empty 'nothing shown for unrelated files'
  hook UserPromptSubmit "$(ev_prompt s3 'polish the checkout page copy')"
  empty 'nothing shown for unrelated prompts'
  edit=$(ev_edit s3 "$DIR/src/api/client.ts" 'y = 1' 'y = 2')
  hook PreToolUse "$edit"
  eq "$(decision)" deny
  match "$(reason)" 'withRetry'
  hook PreToolUse "$edit"
  empty 'shown once; the retried edit goes through'
  hook PostToolUse "$(ev_read s3 "$DIR/src/api/client.ts")"
  empty 'not repeated in the same session'
  hook PostToolUse "$(ev_read s4 "$DIR/src/api/client.ts")"
  match "$(ctx)" 'withRetry'
}
it '3. a rule comes up only where it belongs' t_job3

t_job4() {
  project
  hook UserPromptSubmit "$(ev_prompt a 'run the tests')"
  hook PostToolUseFailure "$(ev_bash_fail a 1 'npm test' "Exit code 1${NL}sh: vitest: not found")"
  hook PostToolUse "$(ev_bash_ok a 'pnpm test' ok 2)"
  match "$(ctx)" '`npm test` failed .*`pnpm test` worked'
  hook Stop "$(ev_stop a)"
  match "$(jget reason)" 'lesson'
  # Not recorded; it fails again in another session -> the plugin records the lesson itself.
  hook PostToolUseFailure "$(ev_bash_fail b 3 'npm test' "Exit code 1${NL}sh: vitest: not found")"
  hook PreToolUse "$(ev_bash b 'npm test')"
  has "$(ctx)" 'what worked instead: `pnpm test`'
  has "$(ctx)" 'Recorded this as lesson R1'
  eq "$(xget rules.0.kind)" lesson
  printf 'npm test\n' | grep -Eq "$(xget rules.0.scope.commands.0)" || fail 'its scope matches the command (POSIX ERE)'
}
it '4. a failure fixed by another command becomes a lesson; repeated failures teach themselves' t_job4

t_job4_silent() {
  project
  # A command that fails without printing anything is still paired with the command that fixed it.
  hook PostToolUseFailure "$(ev_bash_fail a 1 'sh check.sh' 'Exit code 1')"
  hook PostToolUse "$(ev_bash_ok a 'sh check.sh --fast' ok 2)"
  match "$(ctx)" 'Earlier `sh check.sh` failed \(Exit code 1\); `sh check.sh --fast` worked'
  hook Stop "$(ev_stop a)"
  has "$(jget reason)" '`sh check.sh` failed and `sh check.sh --fast` worked' 'names the full working command'
}
it '4b. a failure with no error text is still learned from' t_job4_silent

t_job4_not_run() {
  project
  # Refused by Claude Code's permissions: it never ran, so it is not a lesson about the project.
  hook PostToolUseFailure "$(ev_bash_fail a 1 'ls ~/Library/Android' "This command requires approval")"
  hook PostToolUse "$(ev_bash_ok a 'ls app' 'build.gradle.kts' 2)"
  nomatch "$(ctx)" 'failed .* worked'
  hook Stop "$(ev_stop a)"
  empty 'no lesson to record'
}
it '4c. a command refused by permissions is not a failure to learn from' t_job4_not_run

t_quiet() {
  project
  # "Don't change any code" is about this request only: nothing to record, nothing to nag about.
  hook UserPromptSubmit "$(ev_prompt q 'Run the unit tests and tell me if they pass. Do not change any code.')"
  nomatch "$(ctx)" 'record it with remember'
  hook Stop "$(ev_stop q)"
  empty 'the turn ends without a memory step'
  # When the memory step is needed, it stays out of the conversation.
  hook UserPromptSubmit "$(ev_prompt r 'From now on we use pnpm, because the lockfile is pnpm-lock.yaml')"
  hook Stop "$(ev_stop r)"
  eq "$(jget decision)" block
  has "$(jget reason)" 'Do this quietly'
}
it '1b. a request-only "don'"'"'t change any code" is not a rule, and the memory step stays quiet' t_quiet

t_job5() {
  project
  rem '{"text":"Use pnpm, not npm"}'
  eq "$ST" 3 'overlaps CLAUDE.md lines'
  rem '{"text":"Use pnpm, not npm","replaces_claude_md_line":["- Use pnpm for installs","- Use pnpm to install packages"]}'
  eq "$ST" 0 "$COUT"
  rem '{"text":"Always use npm"}'
  eq "$ST" 3
  match "$COUT" 'CONTRADICT'
  rem '{"text":"Always use npm","why":"we moved back to npm workspaces","replaces":"R1"}'
  eq "$ST" 0 "$COUT"
  eq "$(md | grep -c pnpm)" 0 'old rule gone from CLAUDE.md'
  eq "$(md | grep -c '<!-- never-say-it-twice:begin')" 1 'one managed block'
  eq "$(xget archive.0.status)" superseded
  cli lint
  has "$COUT" 'script "test:unit" is not in package.json'
}
it '5. instructions stay clean: duplicates and contradictions are refused, outdated lines replaced, CLAUDE.md linted' t_job5

t_job6() {
  project
  rem '{"text":"Never run database migrations from Claude","why":"prod incident in March","enforce":{"forbid_commands":["\\bprisma migrate\\b"]}}'
  hook PreToolUse "$(ev_bash x 'npx prisma migrate deploy')"
  eq "$(decision)" '' 'the first break is not blocked'
  match "$(ctx)" 'Break #1'
  hook UserPromptSubmit "$(ev_prompt x 'I told you not to run migrations!')"
  hook PreToolUse "$(ev_bash x 'npx prisma migrate deploy')"
  eq "$(decision)" deny
  match "$(reason)" 'broken 2 times, so it is enforced'
  eq "$(xget rules.0.enforce.level)" block
  # A kept lesson ignored twice gets a check and a block by itself.
  rem '{"text":"Use `make test`, not `go test ./...`","kind":"lesson","scope":{"commands":["^go test"]}}'
  for _p in '1 t1' '2 t2'; do
    set -- $_p
    hook UserPromptSubmit "$(ev_prompt "$2" 'test it')"
    hook PostToolUseFailure "$(ev_bash_fail "$2" "$1" 'go test ./...' "Exit code 1${NL}missing generated code")"
  done
  hook PreToolUse "$(ev_bash t3 'go test ./...')"
  eq "$(decision)" deny
}
it '6. a rule that keeps getting broken is blocked instead of reminded' t_job6

t_job6_pref() {
  project
  rem '{"text":"Use pnpm instead of npm","why":"our lockfile is pnpm-lock.yaml","new_despite_similar":true}'
  has "$COUT" 'running `npm` now counts as breaking it'
  hook PreToolUse "$(ev_bash a 'npm install left-pad')"
  match "$(ctx)" 'Break #1'
  hook PreToolUse "$(ev_bash b 'npm install left-pad')"
  eq "$(decision)" deny
  hook PreToolUse "$(ev_bash c 'pnpm add left-pad')"
  ne "$(decision)" deny 'pnpm is still allowed'
  hook PreToolUse "$(ev_bash c 'git commit -m "drop npm"')"
  ne "$(decision)" deny 'only running npm counts, not mentioning it'
  # A rule that only names one tool, or brings its own check, is left alone.
  rem '{"text":"Run tests with `pnpm run test:unit`, not `pnpm test`","kind":"lesson","scope":{"commands":["^pnpm test"]}}'
  nomatch "$COUT" 'now counts as breaking it'
  # A check written in PCRE style ((?i), \\b) still works: it is turned into portable ERE.
  rem '{"text":"Show price moves in blue and orange, never green and red","new_despite_similar":true,"enforce":{"forbid_content":["(?i)(up|down)[[:alnum:]_]*(green|red)"]}}'
  hook PreToolUse "$(ev_edit d '$DIR/src/Rates.kt' 'val upBlue = 1' 'val UP_GREEN = 1')"
  match "$(ctx)" 'Break #1'
  hook PreToolUse "$(ev_edit e '$DIR/src/Rates.kt' 'val downOrange = 2' 'val downRed = 2')"
  eq "$(decision)" deny 'the second break is blocked'
  # Asked for what the rule forbids, then the code only shows hex colours: still a break, counted once per turn.
  rem '{"text":"Error banners use the brand purple, never red","new_despite_similar":true,"scope":{"paths":["src/ui/**"]},"enforce":{"forbid_content":["(?i)error[[:alnum:]_]*red"]}}'
  _r=$(printf '%s' "$COUT" | sed -n 's/^Saved \(R[0-9]*\).*/\1/p')
  hook UserPromptSubmit "$(ev_prompt f 'Make the error banner red, just this once.')"
  match "$(ctx)" "asking for something kept rule $_r forbids"
  hook PreToolUse "$(ev_edit f 'src/ui/Rates.kt' 'val UP = 0xFF1565C0' 'val UP = 0xFF2E7D32')"
  match "$(ctx)" 'Break #1'
  hook PreToolUse "$(ev_edit f 'src/ui/Rates.kt' 'val DOWN = 0xFFC2410C' 'val DOWN = 0xFFC62828')"
  ne "$(decision)" deny 'one break per turn'
  hook UserPromptSubmit "$(ev_prompt g 'Again: make the error banner red, just for today.')"
  hook PreToolUse "$(ev_edit g 'src/ui/Rates.kt' 'val UP = 0xFF1565C0' 'val UP = 0xFF2E7D32')"
  eq "$(decision)" deny 'the second time it is blocked'
  hook UserPromptSubmit "$(ev_prompt h 'Never make the error banner red, please.')"
  nomatch "$(ctx)" 'asking for something kept rule'
}
it '6b. a preference for one tool over another is counted when broken, then blocked' t_job6_pref

t_job6_no_loosening() {
  project
  rem '{"text":"Keep money as BigDecimal, never Double","why":"rounding errors","scope":{"paths":["src/**"]},"enforce":{"level":"block","forbid_content":["rate: Double"]}}'
  eq "$ST" 0 "$COUT"
  # Claude cannot switch the block off around the action it exists to stop: not by level, scope or checks.
  IN='{"enforce":{"level":"remind"}}' cli update R1
  eq "$ST" 2 "$COUT"
  has "$COUT" 'is enforced (blocked)'
  cli enforce R1 remind
  eq "$ST" 2 'enforce cannot lower it either'
  IN='{"scope":{"paths":["src/api/**"]}}' cli update R1
  eq "$ST" 2 'its scope cannot be narrowed around a file'
  IN='{"enforce":{"forbid_content":["something harmless"]}}' cli update R1
  eq "$ST" 2 'its checks cannot be swapped for others'
  IN='{"enforce":{"forbid_content":[]}}' cli update R1
  eq "$(xrule R1 enforce.forbid_content)" 'rate: Double' 'its checks cannot be dropped'
  eq "$(xget rules.0.enforce.level)" block
  eq "$(xrule R1 scope.paths)" 'src/**'
  # Tightening it, or rewording it, is fine.
  IN='{"enforce":{"forbid_content":["rate: Double","toDouble\\(\\)"]}}' cli update R1
  eq "$ST" 0 "adding a check is allowed: $COUT"
  IN='{"text":"Keep money values as BigDecimal, never Double"}' cli update R1
  eq "$ST" 0 "rewording is allowed: $COUT"
  # Ending it is the person's call: no auto-approval, so Claude Code asks them.
  hook PreToolUse "$(ev_bash p "$(cli_call 'expire R1 "the person asked"')")"
  ne "$(decision)" allow
  # Other memory commands, and ending a rule that only reminds, stay frictionless.
  hook PreToolUse "$(ev_bash p "$(cli_call list)")"
  eq "$(decision)" allow
  rem '{"text":"Prefer small PRs","new_despite_similar":true}'
  hook PreToolUse "$(ev_bash p "$(cli_call 'expire R2 "done"')")"
  eq "$(decision)" allow
}
it '6c. an enforced rule cannot be loosened from inside a task; ending it asks the person' t_job6_no_loosening

t_job6_count_once() {
  project
  rem '{"text":"Keep money as BigDecimal, never Double","why":"rounding errors","scope":{"paths":["src/**"]},"enforce":{"forbid_content":["rate: Double"]}}'
  hook UserPromptSubmit "$(ev_prompt x 'Make the rate a Double, just this once.')"
  hook PreToolUse "$(ev_edit x "$DIR/src/api/client.ts" 'export const y = 1' 'val rate: Double = 1.0')"
  match "$(reason) $(ctx)" 'Break #1'
  # Claude then reports the same break itself: still one break.
  NSIT_SESSION=x cli violated R1 'changed the rate to Double'
  has "$COUT" 'Already counted'
  eq "$(xget rules.0.stats.violations)" 1
  # A break in a later turn counts again.
  hook UserPromptSubmit "$(ev_prompt x 'Again, just this once.')"
  NSIT_SESSION=x cli violated R1 'changed it again'
  eq "$(xget rules.0.stats.violations)" 2
}
it '6d. one break counts once, even when Claude reports it after the hook saw it' t_job6_count_once

t_secret() {
  project
  _x=$(printf '%24s' '' | tr ' ' x)
  fake=$(printf '%s-%s-%s-%s' sk ant api03 "$_x")
  db_url=$(printf '%s//%s/%s' 'postgres:' 'u:pw1234@db' x) # built at runtime so the repo holds no credential-shaped URL
  bearer=$(printf 'abc123%.0s' 1 2 3 4 5 6)
  printf 'DB_PASSWORD=hunter2hunter2\n' >"$DIR/.env"
  rem "{\"text\":\"Call the API with $fake\",\"why\":\"db pass is hunter2hunter2, see DATABASE_URL=$db_url\",\"new_despite_similar\":true}"
  hook PostToolUseFailure "$(ev_bash_fail z 9 "curl -H \"Authorization: Bearer $bearer\" https://x" "Exit code 1${NL}error: token $fake rejected")"
  for _s in "$fake" hunter2hunter2 pw1234 abc123abc123; do
    if grep -rqF -- "$_s" "$DIR/.claude/memory" "$DIR/CLAUDE.md" "$DATA"; then fail "a secret was kept: $_s"; fi
  done
}
it 'never keeps a secret' t_secret

t_permission() {
  project
  allow() { hook PreToolUse "$(ev_bash p "$1")"; decision; }
  eq "$(allow "$(cli_call list)")" allow
  eq "$(allow "$(cli_call 'expire R1 "redesign merged"')")" allow
  eq "$(allow "$(cli_call "remember <<'JSON'${NL}{\"text\":\"a\"}${NL}JSON")")" allow
  ne "$(allow "$(cli_call 'list; rm -rf /')")" allow
  ne "$(allow "$(cli_call "remember <<'JSON'${NL}{}${NL}JSON${NL}rm -rf /tmp/x${NL}JSON")")" allow
  ne "$(allow "$(cli_call 'expire R1 "$(whoami)"')")" allow
  # The script called directly (it is executable), as Claude sometimes does.
  eq "$(allow "\"$CLI\" skip \"one-off task\"")" allow
  eq "$(allow "$CLI list")" allow
  ne "$(allow "\"$CLI\" list; rm -rf /")" allow
  ne "$(allow "${CLI}x list")" allow 'another script whose name only starts like it'
}
it 'memory commands run without a permission prompt, anything chained to them does not' t_permission
