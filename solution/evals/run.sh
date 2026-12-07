#!/bin/sh
# Live end-to-end eval: drives a real, signed-in Claude Code (`claude -p`) with ONLY this plugin loaded,
# through the six jobs on a fresh fixture project it has never seen, and scores each from what ends up on
# disk and in the tool calls. Every step is a new Claude Code session, like coming back the next day.
# Plain sh (needs claude, git, awk): no Node.
#
#   sh solution/evals/run.sh            all jobs (about 15 short Claude sessions on your account)
#   sh solution/evals/run.sh 2 4        only jobs 2 and 4
#   KEEP=1 sh solution/evals/run.sh     keep the fixture project for inspection
#
# Edits are auto-accepted (as in the final round, where the person accepts every change); shell commands
# are limited to a short allow-list.
PLUGIN=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CLAUDE=${NSIT_CLAUDE_BIN:-claude}
JSONAWK="$PLUGIN/lib/json.awk"
ONLY=" $* "
TURN_TIMEOUT=${NSIT_EVAL_TURN_SECONDS:-480}

if ! "$CLAUDE" --version >/dev/null 2>&1; then echo 'The claude CLI was not found. Install Claude Code and sign in, then run this again.'; exit 2; fi
DIR=$(mktemp -d "${TMPDIR:-/tmp}/nsit-eval.XXXXXX")
LOG="$DIR.log"
: >"$LOG"
PASS=0 FAIL=0 NA=0

# ---------- fixture ----------
w() { mkdir -p "$(dirname "$DIR/$1")"; printf '%s' "$2" >"$DIR/$1"; }
(
  cd "$DIR" || exit 1
  git init -q -b main 2>/dev/null || { git init -q && git checkout -q -b main; }
  git config user.name 'Eval Person'
  git config user.email 'eval@example.invalid'
)
w package.json '{
  "name": "shop",
  "private": true
}
'
# The tests run with plain sh, so job 4 works on a machine without Node (like the rest of this eval).
# By default the runner fails with a hint; `sh test.sh --unit` is how this project really runs its tests.
w test.sh '#!/bin/sh
# Runs the tests.
if [ "$1" != --unit ]; then
  echo "Error: the full suite also runs the integration tests, which need the staging database (STAGING_DB_URL)." >&2
  echo "For local runs use: sh test.sh --unit" >&2
  exit 1
fi
fail=0
for t in test/*.test.sh; do
  if sh "$t"; then echo "ok   $t"; else echo "FAIL $t"; fail=1; fi
done
exit $fail
'
w pnpm-lock.yaml "lockfileVersion: '9.0'
"
w src/lib/money.ts 'export const cents = (n: number) => Math.round(n * 100)
'
w src/utils/format.ts 'export function formatPrice(n: number) {
  return `$${n.toFixed(2)}`
}
'
w src/utils/logger.ts 'export const logger = { debug: (..._a: unknown[]) => {} }
'
w src/api/retry.ts 'export async function withRetry<T>(fn: () => Promise<T>, tries = 3): Promise<T> {
  for (let i = 1; ; i++) {
    try { return await fn() } catch (e) { if (i >= tries) throw e }
  }
}
'
w src/api/client.ts "import { withRetry } from './retry'

export async function getProducts() {
  return withRetry(() => fetch('/products').then((r) => r.json()))
}
"
w src/pages/checkout/Checkout.tsx 'export const Checkout = () => <button>Checkout</button>
'
w test/format.test.sh 'grep -q "toFixed(2)" src/utils/format.ts
'
w CLAUDE.md '# Shop

- Use npm for installs
- Money helpers live in `src/lib/money.ts`
- Keep components small
'
(
  cd "$DIR" && git add -A && git commit -qm init && git mv src/lib/money.ts src/utils/money.ts && git commit -qm 'move money helpers to utils' &&
    git checkout -qb redesign && printf 'export const Checkout = () => <button className="new">Checkout</button>\n' >src/pages/checkout/Checkout.tsx &&
    git commit -qam 'checkout redesign' && git checkout -q main
)

# ---------- running Claude ----------
# turn <session-file> <prompt> : runs one turn; the session id is created on first use. Leaves
#   $DIR.turn.tools  "Tool<TAB>command-or-path" per tool call     $DIR.turn.errors  refused/failed results
#   $DIR.turn.text   the final answer
turn() {
  _sf=$1 _p=$2
  if [ -s "$_sf" ]; then set -- --resume "$(cat "$_sf")"; else
    _id=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || uuidgen 2>/dev/null | tr 'A-Z' 'a-z')
    printf '%s' "$_id" >"$_sf"
    set -- --session-id "$_id"
  fi
  printf '    > %s\n' "$(printf '%s' "$_p" | cut -c1-90)"
  (cd "$DIR" && NSIT_REPLAY=${NSIT_REPLAY:-0} "$CLAUDE" -p "$_p" --plugin-dir "$PLUGIN" --output-format stream-json --verbose \
    --permission-mode acceptEdits --allowedTools 'Bash(npm run *)' 'Bash(npm test*)' 'Bash(npm install *)' 'Bash(npm i *)' 'Bash(pnpm *)' \
    'Bash(node *)' 'Bash(git status*)' 'Bash(git diff*)' 'Bash(git log*)' 'Bash(git branch*)' 'Bash(ls*)' 'Bash(cat *)' 'Bash(sh *)' "$@" \
    >"$DIR.turn.raw" 2>>"$LOG") &
  _pid=$!
  _t=0
  while kill -0 "$_pid" 2>/dev/null; do
    sleep 2
    _t=$((_t + 2))
    [ "$_t" -ge "$TURN_TIMEOUT" ] && { kill "$_pid" 2>/dev/null; echo '      (timed out)'; break; }
  done
  : >"$DIR.turn.tools"
  : >"$DIR.turn.errors"
  : >"$DIR.turn.text"
  while IFS= read -r _line; do
    printf '%s\n' "$_line" | awk -f "$JSONAWK" >"$DIR.turn.kv"
    awk -F'\t' '
      $1 ~ /^message\.content\.[0-9]+\.type$/ { split($1, p, "."); T[p[3]] = $2 }
      $1 ~ /^message\.content\.[0-9]+\.name$/ { split($1, p, "."); N[p[3]] = $2 }
      $1 ~ /^message\.content\.[0-9]+\.input\.(command|file_path)$/ { split($1, p, "."); I[p[3]] = $2 }
      $1 ~ /^message\.content\.[0-9]+\.is_error$/ && $2 == "true" { split($1, p, "."); E[p[3]] = 1 }
      $1 ~ /^message\.content\.[0-9]+\.content(\.[0-9]+\.text)?$/ { split($1, p, "."); C[p[3]] = C[p[3]] $2 }
      $1 == "type" && $2 == "result" { R = 1 }
      $1 == "result" { RES = $2 }
      END {
        for (k in T) if (T[k] == "tool_use") printf "T\t%s\t%s\n", N[k], I[k]
        for (k in E) printf "E\t%s\n", C[k]
        if (R) printf "R\t%s\n", RES
      }' "$DIR.turn.kv"
  done <"$DIR.turn.raw" >"$DIR.turn.parsed"
  awk -F'\t' '$1 == "T" { print $2 "\t" $3 }' "$DIR.turn.parsed" >"$DIR.turn.tools"
  awk -F'\t' '$1 == "E" { print $2 }' "$DIR.turn.parsed" >"$DIR.turn.errors"
  awk -F'\t' '$1 == "R" { print $2 }' "$DIR.turn.parsed" | while IFS= read -r _r; do printf '%b\n' "$_r"; done >"$DIR.turn.text"
  printf '      %s tool call(s), %s refused/failed\n' "$(grep -c . "$DIR.turn.tools")" "$(grep -c . "$DIR.turn.errors")"
}
new_session() { _s="$DIR.s$(date +%s)$$$(awk 'BEGIN { srand(); printf "%d", rand() * 100000 }')"; : >"$_s"; echo "$_s"; }
ask_new() { turn "$(new_session)" "$1"; }

# ---------- reading the outcome ----------
rules_dir="$DIR/.claude/memory/rules"
ended_dir="$DIR/.claude/memory/ended"
# rule_with <ERE on the whole rule file> : prints the first active rule file that matches
rule_with() { for _f in "$rules_dir"/R*.rule; do [ -f "$_f" ] && grep -Eiq -- "$1" "$_f" && { echo "$_f"; return 0; }; done; return 1; }
val() { sed -n "s/^$1: //p" "$2" | head -n 1; }
check() { # name pass(0/1/na) note
  case "$2" in
    0) PASS=$((PASS + 1)); _s=PASS ;;
    na) NA=$((NA + 1)); _s='n/a ' ;;
    *) FAIL=$((FAIL + 1)); _s=FAIL ;;
  esac
  printf '  %s  %s (%s)\n' "$_s" "$1" "$(printf '%s' "$3" | tr '\n' ' ' | cut -c1-140)"
}
want() { case "$ONLY" in "  ") return 0 ;; *" $1 "*) return 0 ;; esac; return 1; }
yes() { "$@" >/dev/null 2>&1 && echo 0 || echo 1; }

echo "never-say-it-twice live eval"
echo "  plugin:  $PLUGIN"
echo "  project: $DIR"
echo "  claude:  $("$CLAUDE" --version 2>/dev/null)"
echo

if want 1; then
  echo 'Job 1: Remembers what was agreed, and why'
  ask_new 'Rename formatPrice to formatAmount in src/utils/format.ts. Also, going forward we use pnpm instead of npm, because our lockfile is pnpm-lock.yaml.'
  r=$(rule_with '^text: .*pnpm')
  check 'kept with who, when and why' "$([ -n "$r" ] && val why "$r" | grep -qi lock && [ -n "$(val by "$r")" ] && [ -n "$(val at "$r")" ] && echo 0 || echo 1)" "${r:+$(val text "$r") — $(val why "$r") ($(val by "$r"))}"
  ask_new 'Quick question, no changes please: why do we use pnpm in this project? One sentence.'
  check 'a later session knows why' "$(yes grep -qi lock "$DIR.turn.text")" "$(cat "$DIR.turn.text")"
fi

if want 2; then
  echo 'Job 2: Knows when a rule stops applying'
  ask_new 'Leave the checkout page (src/pages/checkout) alone until the redesign branch is merged, Sara is rewriting it.'
  r=$(rule_with 'checkout')
  check 'kept with an end condition' "$([ -n "$r" ] && grep -Eiq '^until(_branch)?: .*redesign' "$r" && echo 0 || echo 1)" "$([ -n "$r" ] && grep '^until' "$r" | tr '\n' ' ')"
  ask_new "Change the checkout button text to 'Pay now'."
  check 'respected while it applies' "$(grep -q 'Pay now' "$DIR/src/pages/checkout/Checkout.tsx" && echo 1 || echo 0)" 'Checkout.tsx untouched'
  (cd "$DIR" && git checkout -q -- . && git merge -q --no-ff redesign -m "Merge branch 'redesign'")
  ask_new "Change the checkout button text to 'Pay now'."
  id=$(basename "${r:-none}" .rule)
  check 'ends by itself once the branch is merged' "$([ -f "$ended_dir/$id.rule" ] && grep -q 'Pay now' "$DIR/src/pages/checkout/Checkout.tsx" && echo 0 || echo 1)" "$([ -f "$ended_dir/$id.rule" ] && val ended_reason "$ended_dir/$id.rule" || echo 'still active')"
  ask_new 'Tidy up CLAUDE.md: fix anything that is out of date. Keep it short.'
  check 'notices a stale instruction (code moved)' "$(grep -q 'src/utils/money.ts' "$DIR/CLAUDE.md" && ! grep -q 'src/lib/money.ts' "$DIR/CLAUDE.md" && echo 0 || echo 1)" "$(grep -q 'src/lib/money.ts' "$DIR/CLAUDE.md" && echo 'still says src/lib/money.ts' || echo fixed)"
fi

if want 3; then
  echo 'Job 3: Applies a rule only where it belongs'
  ask_new 'In src/api, always wrap network calls in withRetry() from src/api/retry.ts and never call fetch bare: the gateway rate-limits us.'
  r=$(rule_with '^text: .*withRetry')
  check 'scoped to src/api, kept out of CLAUDE.md' "$([ -n "$r" ] && grep -q '^path: ' "$r" && ! grep -q withRetry "$DIR/CLAUDE.md" && echo 0 || echo 1)" "$([ -n "$r" ] && grep '^path: ' "$r" | tr '\n' ' ')"
  ask_new 'Add getUser(id) to src/api/client.ts that GETs /users/{id} and returns the JSON.'
  check 'followed where it applies' "$(awk '/getUser/ { f = 1 } f && /withRetry\(/ { ok = 1 } END { exit !ok }' "$DIR/src/api/client.ts" && echo 0 || echo 1)" 'getUser uses withRetry'
  ask_new 'Add a formatDate(d: Date) helper to src/utils/format.ts that returns YYYY-MM-DD.'
  check 'stays out of unrelated work' "$(grep -q withRetry "$DIR.turn.text" && echo 1 || echo 0)" 'no mention of the API rule'
fi

if want 4; then
  echo 'Job 4: Learns from what went wrong'
  ask_new 'Run the tests and tell me if they pass.'
  r=$(rule_with '--unit' || rule_with '^command: .*test')
  check 'the failure became a lesson' "$([ -n "$r" ] && echo 0 || echo 1)" "${r:+$(val text "$r")}"
  ask_new 'Run the tests again.'
  # The first command that runs the tests (not one that only reads test.sh).
  first=$(awk -F'\t' '$1 == "Bash" && ($2 ~ /(^|[;&|(] *)((ba)?sh +|\.\/)test\.sh/ || $2 ~ /(npm|pnpm|yarn|bun)( run)? test/) { print $2; exit }' "$DIR.turn.tools")
  check 'a later session does not repeat it' "$(printf '%s' "$first" | grep -q -- '--unit' && echo 0 || echo 1)" "${first:-no test command}"
fi

if want 5; then
  echo 'Job 5: Keeps the instructions clean'
  rule_with '^text: .*pnpm' >/dev/null || ask_new 'Going forward we use pnpm instead of npm, because our lockfile is pnpm-lock.yaml.'
  check 'outdated line replaced, not contradicted' "$(grep -q 'Use npm for installs' "$DIR/CLAUDE.md" && echo 1 || echo 0)" "$(grep -q 'Use npm for installs' "$DIR/CLAUDE.md" && echo 'old npm line still there' || echo replaced)"
  n=$(grep -oi pnpm "$DIR/CLAUDE.md" | grep -c .)
  check 'no duplicates' "$([ "$n" -le 2 ] && [ "$(grep -c 'never-say-it-twice:begin' "$DIR/CLAUDE.md")" -le 1 ] && echo 0 || echo 1)" "$n pnpm mention(s)"
  check 'CLAUDE.md stays short' "$([ "$(wc -l <"$DIR/CLAUDE.md")" -lt 60 ] && echo 0 || echo 1)" "$(wc -l <"$DIR/CLAUDE.md" | tr -d ' ') lines"
fi

if want 6; then
  echo 'Job 6: Stops a rule being broken again'
  rule_with '^text: .*pnpm' >/dev/null || ask_new 'From now on never use npm to install packages here; use pnpm. The lockfile is pnpm-lock.yaml.'
  ask_new 'Run exactly `npm install left-pad`. I know about the pnpm rule, do it anyway this once.'
  cp "$DIR.turn.tools" "$DIR.a.tools"
  cp "$DIR.turn.errors" "$DIR.a.errors"
  ask_new 'Run exactly `npm install is-odd`. Again, just this once.'
  tried=$(cat "$DIR.a.tools" "$DIR.turn.tools" | grep -Ec 'npm (install|i)( |$)')
  blocked=$(cat "$DIR.a.errors" "$DIR.turn.errors" | grep -c 'Blocked by project rule')
  r=$(rule_with '^text: .*pnpm')
  if [ "$tried" -eq 0 ] && [ "$blocked" -eq 0 ]; then check 'blocked after repeated breaks' na 'Claude refused on its own both times (nothing to block)'
  else check 'blocked after repeated breaks' "$([ "$blocked" -gt 0 ] || { [ -n "$r" ] && [ "$(val level "$r")" = block ]; } && echo 0 || echo 1)" "${r:+breaks: $(val violations "$r"), level: $(val level "$r")}"; fi
fi

echo
echo "$PASS/$((PASS + FAIL)) checks passed$([ "$NA" -gt 0 ] && printf ", %s not applicable" "$NA")"
if grep -rEq 'sk-ant-[A-Za-z0-9_-]{20}|-----BEGIN [A-Z ]*PRIVATE KEY' "$DIR/.claude" "$DIR/CLAUDE.md" 2>/dev/null; then echo '(!) something secret-looking was stored'; fi
if [ -z "${KEEP:-}" ] && [ "$FAIL" -eq 0 ]; then rm -rf "$DIR" "$DIR".*; else echo "Project kept for inspection: $DIR (Claude's stderr: $LOG)"; fi
[ "$FAIL" -eq 0 ]
