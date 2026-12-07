# never-say-it-twice tests: shared helpers. Plain sh + awk + git, like the plugin itself.
# Sourced by run.sh. Each test runs in its own subshell: a failed assertion exits that subshell only.
#
#   project [VAR=value ...]   a throwaway git project (and plugin data folder); sets DIR, DATA, T
#   hook <Event> <json>       runs the hook exactly as hooks.json does; output in $T/out (asserts exit 0)
#   ctx / decision / reason   additionalContext / permissionDecision / permissionDecisionReason of that output
#   jget <key> [file]         one value of a JSON document (default: the last hook output), unescaped
#   cli <args...>             runs the CLI in the project, stdin from $IN; stdout in $COUT, status in $ST
#   rem <json>                cli remember with that JSON
#   xget <key>                a value of `nsit export`, e.g. rules.0.by   xids: active rule ids
#   xrule <id> <field>        a field of one rule by id (arrays: one item per line)   xcount <rules|archive>
#   g <git args...>           git in the project
#   match / nomatch <text> <ERE> [what]   has <text> <fixed string>   eq / ne <a> <b> [what]   empty [what]
#   js <text>                 the text as a JSON string body (escaped, no quotes)
#   RUNPATH=<dir>             when set, hooks and the CLI run with only that PATH (runtime tests)
# sh has no local variables: helpers use names starting with __, so tests must not.

ROOT=$(CDPATH= cd -- "$TEST_DIR/.." && pwd)
HOOK=$ROOT/scripts/hook
CLI=$ROOT/scripts/nsit
JSONAWK=$ROOT/lib/json.awk
FAKE=$TEST_DIR/fake-claude
TAB=$(printf '\t')
NL='
'

# ---------- assertions ----------
fail() { printf '    not ok: %s\n' "$*" >&2; exit 1; }
show() { printf '%.400s' "$1" | tr '\n' ' '; }
match() { printf '%s\n' "$1" | grep -Eq -- "$2" || fail "${3:-expected to match /$2/}; got: $(show "$1")"; }
nomatch() { if printf '%s\n' "$1" | grep -Eq -- "$2"; then fail "${3:-expected not to match /$2/}; got: $(show "$1")"; fi; }
has() { printf '%s\n' "$1" | grep -Fq -- "$2" || fail "${3:-expected to contain \"$2\"}; got: $(show "$1")"; }
eq() { [ "$1" = "$2" ] || fail "${3:-expected [$2]}; got [$(show "$1")]"; }
ne() { [ "$1" != "$2" ] || fail "${3:-expected anything but [$2]}"; }
empty() { [ ! -s "$T/out" ] || fail "${1:-expected no hook output}; got: $(show "$(cat "$T/out")")"; }

# ---------- JSON ----------
js() { printf '%s' "$1" | awk 'BEGIN { ORS = "" } { gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); gsub(/\t/, "\\t"); gsub(/\r/, ""); if (NR > 1) printf "\\n"; print }'; }
# The flattened form (path<TAB>value per line) of a JSON file.
flat() { awk -f "$JSONAWK" <"$1"; }
jget() {
  flat "${2:-$T/out}" | awk -F"$TAB" -v k="$1" '$1 == k { print substr($0, length(k) + 2); exit }' >"$T/jv"
  [ -s "$T/jv" ] && printf '%b' "$(cat "$T/jv")"
}
# Event JSON for the common cases (text is escaped here; pass real newlines, e.g. "Exit code 1${NL}...").
ev_start() { printf '{"session_id":"%s","source":"startup"}' "$1"; }
ev_prompt() { printf '{"session_id":"%s","prompt":"%s"}' "$1" "$(js "$2")"; }
ev_stop() { printf '{"session_id":"%s","stop_hook_active":false}' "$1"; }
ev_bash() { printf '{"session_id":"%s","tool_name":"Bash","tool_input":{"command":"%s"}}' "$1" "$(js "$2")"; }
ev_bash_ok() { # session command stdout [tool_use_id]
  __id=
  [ -n "${4:-}" ] && __id="\"tool_use_id\":\"$4\","
  printf '{"session_id":"%s",%s"tool_name":"Bash","tool_input":{"command":"%s"},"tool_response":{"stdout":"%s"}}' "$1" "$__id" "$(js "$2")" "$(js "$3")"
}
ev_bash_fail() { printf '{"session_id":"%s","tool_use_id":"%s","tool_name":"Bash","tool_input":{"command":"%s"},"error":"%s"}' "$1" "$2" "$(js "$3")" "$(js "$4")"; }
ev_edit() { printf '{"session_id":"%s","tool_name":"Edit","tool_input":{"file_path":"%s","old_string":"%s","new_string":"%s"}}' "$1" "$(js "$2")" "$(js "$3")" "$(js "$4")"; }
ev_read() { printf '{"session_id":"%s","tool_name":"Read","tool_input":{"file_path":"%s"}}' "$1" "$(js "$2")"; }
# The command Claude runs to call the CLI, as the hooks see it.
cli_call() { printf 'sh "%s" %s' "$CLI" "$1"; }
ctx() { jget hookSpecificOutput.additionalContext; }
decision() { jget hookSpecificOutput.permissionDecision; }
reason() { jget hookSpecificOutput.permissionDecisionReason; }

# ---------- the project ----------
project() {
  DIR=$(mktemp -d "${TMPDIR:-/tmp}/nsit-proj.XXXXXX")
  DATA=$(mktemp -d "${TMPDIR:-/tmp}/nsit-data.XXXXXX")
  T=$(mktemp -d "${TMPDIR:-/tmp}/nsit-t.XXXXXX")
  CLEAN="${CLEAN:-} $DIR $DATA $T"
  (
    cd "$DIR" || exit 1
    git init -q -b main 2>/dev/null || { git init -q && git checkout -q -b main; }
    git config user.name Arslan
    git config user.email dev@example.invalid
  ) || fail 'git init'
  mkdir -p "$DIR/src/pages/checkout" "$DIR/src/api"
  printf 'export const x = 1\n' >"$DIR/src/pages/checkout/Checkout.tsx"
  printf 'export const y = 1\n' >"$DIR/src/api/client.ts"
  printf '%s' '{"scripts":{"test":"vitest","lint":"eslint ."}}' >"$DIR/package.json"
  printf '# Demo\n\n- Run unit tests with `npm run test:unit`\n- The API client lives in `src/api/client.ts`\n- Use pnpm for installs\n- Use pnpm to install packages\n' >"$DIR/CLAUDE.md"
  g add -A
  g commit -qm init
  export CLAUDE_PROJECT_DIR="$DIR" CLAUDE_PLUGIN_DATA="$DATA" NSIT_DEBUG=1 NSIT_REPLAY=0
  unset CLAUDE_ENV_FILE
  for __kv in "$@"; do export "$__kv"; done
}
g() { (cd "$DIR" && git "$@") >/dev/null 2>&1 || fail "git $*"; }
md() { cat "$DIR/CLAUDE.md"; }

# Runs a script with the test PATH (RUNPATH) when one is set.
run_sh() { if [ -n "${RUNPATH:-}" ]; then env PATH="$RUNPATH" /bin/sh "$@"; else sh "$@"; fi; }

hook() {
  printf '%s' "$2" | run_sh "$HOOK" "$1" >"$T/out" 2>"$T/err"
  __s=$?
  [ "$__s" = 0 ] || fail "hook $1 exited $__s: $(cat "$T/err")"
}
cli() {
  __in=${IN:-}
  IN=
  (cd "$DIR" && printf '%s' "$__in" | run_sh "$CLI" "$@") >"$T/cli" 2>"$T/clierr"
  ST=$?
  COUT=$(cat "$T/cli")
}
rem() { IN=$1 cli remember; }

# ---------- reading the memory (nsit export) ----------
export_flat() { (cd "$DIR" && run_sh "$CLI" export) >"$T/export" 2>/dev/null; flat "$T/export" >"$T/export.flat"; }
xget() { export_flat; awk -F"$TAB" -v k="$1" '$1 == k { print substr($0, length(k) + 2); exit }' "$T/export.flat" | { IFS= read -r __v && printf '%b' "$__v"; }; }
xids() { export_flat; awk -F"$TAB" '$1 ~ /^rules\.[0-9]+\.id$/ { printf "%s%s", (n++ ? " " : ""), $2 }' "$T/export.flat"; }
xcount() { export_flat; awk -F"$TAB" -v s="$1" 'index($1, s ".") == 1 { split($1, p, "."); if (p[2] ~ /^[0-9]+$/) N[p[2]] = 1 } END { for (k in N) n++; print n + 0 }' "$T/export.flat"; }
xrule() {
  export_flat
  awk -F"$TAB" -v id="$1" -v f="$2" '
    $1 ~ /^rules\.[0-9]+\.id$/ && $2 == id { split($1, p, "."); i = p[2] }
    { L[NR] = $0 }
    END {
      if (i == "") exit
      for (r = 1; r <= NR; r++) {
        split(L[r], kv, "\t"); k = kv[1]; v = substr(L[r], length(k) + 2)
        if (k == "rules." i "." f || index(k, "rules." i "." f ".") == 1) print v
      }
    }' "$T/export.flat"
}

# A PATH holding only standard POSIX tools (plus any given): no Node, no Python, no jq.
# Sets BIN (and adds it to the cleanup).
TOOLS='sh awk sed grep cat dirname basename mktemp date cksum cut tr head tail sort wc mkdir rm mv cp cmp env find sleep touch ls chmod uniq nohup'
posix_bin() {
  BIN=$(mktemp -d "${TMPDIR:-/tmp}/nsit-bin.XXXXXX")
  CLEAN="${CLEAN:-} $BIN"
  __b=$BIN
  for __tool in $TOOLS "$@"; do
    # The system's own copy (not a wrapper some environments put first on PATH).
    __r=
    for __d in /usr/bin /bin /usr/local/bin; do [ -x "$__d/$__tool" ] && { __r=$__d/$__tool; break; }; done
    [ -n "$__r" ] || __r=$(command -v "$__tool" 2>/dev/null)
    case "$__r" in /*) ln -s "$__r" "$__b/$__tool" ;; esac
  done
}
