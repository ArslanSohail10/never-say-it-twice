# never-say-it-twice: shared shell functions. POSIX sh (tested with dash), plus awk, sed, grep, and git when
# present. Sourced by scripts/hook and scripts/nsit; NSIT_HOME must point at the plugin folder.
#
# Memory on disk (in the project, meant to be committed):
#   .claude/memory/rules/R<n>.rule   active rules, "key: value" lines
#   .claude/memory/ended/R<n>.rule   ended rules (expired, superseded, forgotten, retired), last 40 kept
# Local state (never committed): $DATA/projects/<id>/ (usage, failures, moments, notices) and
# $DATA/sessions/<session>/ (what was shown, what is pending this turn).

LIB="$NSIT_HOME/lib"
CLI="$NSIT_HOME/scripts/nsit"
TAB=$(printf '\t')
NL='
'

# ---------- temp + cleanup ----------
TMPD=$(umask 077; mktemp -d "${TMPDIR:-/tmp}/nsit.XXXXXX") || exit 0
trap 'rm -rf "$TMPD"; unlock' EXIT
trap 'exit 0' HUP INT TERM

# ---------- paths ----------
have() { command -v "$1" >/dev/null 2>&1; }
HAVE_GIT=0
have git && HAVE_GIT=1

g() { [ "$HAVE_GIT" = 1 ] && git -C "$ROOT" "$@" 2>/dev/null; }

find_root() {
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then ROOT=$CLAUDE_PROJECT_DIR; return; fi
  if [ -n "${NSIT_PROJECT:-}" ]; then ROOT=$NSIT_PROJECT; return; fi
  _start=${1:-$(pwd)}
  _top=
  [ "$HAVE_GIT" = 1 ] && _top=$(git -C "$_start" rev-parse --show-toplevel 2>/dev/null)
  _d=$_start
  while :; do
    if [ -d "$_d/.claude/memory/rules" ] || [ -f "$_d/CLAUDE.md" ]; then ROOT=$_d; return; fi
    [ -n "$_top" ] && [ "$_d" = "$_top" ] && break
    _p=$(dirname "$_d")
    [ "$_p" = "$_d" ] && break
    _d=$_p
  done
  ROOT=${_top:-$_start}
}

setup_paths() {
  MEMD="$ROOT/.claude/memory"
  RULES="$MEMD/rules"
  ENDED="$MEMD/ended"
  DATA=${CLAUDE_PLUGIN_DATA:-${NSIT_DATA:-$HOME/.cache/never-say-it-twice}}
  _pid=$(printf '%s' "$ROOT" | cksum | cut -d' ' -f1)
  PDATA="$DATA/projects/$_pid"
  USAGE="$PDATA/usage.tsv"
  FAILS="$PDATA/failures.tsv"
  mkdir -p "$PDATA" "$DATA/sessions" 2>/dev/null
}

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
today() { date -u +%Y-%m-%d; }
epoch() { date -u +%s; }

# ---------- lock (one per project; never hangs Claude Code) ----------
LOCKED=
lock() {
  _i=0
  while ! mkdir "$PDATA/lock" 2>/dev/null; do
    _i=$((_i + 1))
    _at=$(cat "$PDATA/lock/at" 2>/dev/null)
    # A lock older than 15 s was abandoned.
    if [ -n "$_at" ] && [ $(($(epoch) - _at)) -gt 15 ]; then rm -rf "$PDATA/lock"; continue; fi
    [ "$_i" -gt 50 ] && return 0 # never hang Claude Code: go on without it
    sleep 0.1 2>/dev/null || sleep 1
  done
  epoch >"$PDATA/lock/at"
  LOCKED=1
}
unlock() { [ -n "$LOCKED" ] && rm -rf "$PDATA/lock" 2>/dev/null; LOCKED=; }

# ---------- secrets ----------
# Literal values to redact: the project's .env files and secret-named environment variables. The list lives
# only in the private temp folder of this process and is deleted on exit.
SECRETS="$TMPD/secrets"
build_secrets() {
  : >"$SECRETS"
  for _f in "$ROOT"/.env "$ROOT"/.env.*; do
    [ -f "$_f" ] || continue
    case "$_f" in *.example | *.sample | *.template | *.dist) continue ;; esac
    sed -n 's/^[[:space:]]*\(export[[:space:]]\{1,\}\)\{0,1\}[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=[[:space:]]*//p' "$_f" |
      sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'\$/\1/" |
      grep -Eiv '^(true|false|null|localhost|development|production|test|[0-9]+)$' |
      awk 'length($0) >= 6' >>"$SECRETS"
  done
  env | awk -F= '$1 ~ /(KEY|TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|AUTH|COOKIE|SESSION)/ {
      v = substr($0, length($1) + 2)
      if (length(v) >= 8 && v !~ /^(true|false|[0-9]+)$/ && v !~ /^\// && v !~ /^https?:\/\/[^@]*$/) print v
    }' >>"$SECRETS"
}

# awk with the shared library and the secret list.
awkl() {
  _prog=$1
  shift
  awk -v SECRETS="$SECRETS" -f "$LIB/lib.awk" -f "$LIB/$_prog" "$@"
}

# Scrub stdin (one-line encoded text in, out).
scrub() { awk -v SECRETS="$SECRETS" -f "$LIB/lib.awk" -f "$LIB/scrub.awk"; }

# ---------- JSON in ----------
# Parse JSON on stdin into $1 as "path<TAB>value" lines.
json_parse() { awk -f "$LIB/json.awk" >"$1"; }
# Value (one-line encoded) of a key in a parsed file.
kv() { NSIT_K=$2 awk -F"$TAB" 'BEGIN { k = ENVIRON["NSIT_K"] } $1 == k { print substr($0, length(k) + 2); exit }' "$1"; }
# All values whose key is k or k.<n> (a string or an array of strings).
kvlist() { awk -F"$TAB" -v k="$2" 'index($1, k) == 1 { r = substr($1, length(k) + 1); if (r == "" || r ~ /^\.[0-9]+$/) print substr($0, index($0, "\t") + 1) }' "$1"; }
# Decode a one-line encoded value.
dec() { printf '%b' "$1"; }

# ---------- JSON out ----------
# Encode text (may hold newlines) as a JSON string body.
jstr() { printf '%s' "$1" | awk 'BEGIN { ORS = "" } { gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); gsub(/\t/, "\\t"); gsub(/\r/, ""); if (NR > 1) printf "\\n"; print }'; }
TAG='[never-say-it-twice]'
# Hook output with additionalContext (and optionally a systemMessage for the person).
out_ctx() {
  _ev=$1 _text=$2 _sys=${3:-}
  [ -z "$_text" ] && [ -z "$_sys" ] && return 0
  printf '{'
  [ -n "$_sys" ] && printf '"systemMessage":"%s"' "$(jstr "$_sys")" && [ -n "$_text" ] && printf ','
  [ -n "$_text" ] && printf '"hookSpecificOutput":{"hookEventName":"%s","additionalContext":"%s"}' "$_ev" "$(jstr "$TAG $_text")"
  printf '}\n'
}
out_deny() {
  printf '{'
  [ -n "${2:-}" ] && printf '"systemMessage":"%s",' "$(jstr "$2")"
  printf '"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$(jstr "$TAG $1")"
}
out_allow() {
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"never-say-it-twice memory command"}}\n'
}

# ---------- rule files ----------
rule_files() { for _f in "$RULES"/R*.rule; do [ -f "$_f" ] && printf '%s\n' "$_f"; done; }
ended_files() { for _f in "$ENDED"/R*.rule; do [ -f "$_f" ] && printf '%s\n' "$_f"; done; }
rules_count() { rule_files | grep -c . ; }
rfile() { printf '%s/%s.rule' "$RULES" "$1"; }
rget() { sed -n "s/^$1: //p" "$2" | head -n 1; }
# Set (replace every line of) key to value in rule file; empty value removes the key.
# Values go through the environment, not -v (which would rewrite their backslashes).
rset() {
  NSIT_K=$1 NSIT_V=$2 awk 'BEGIN { k = ENVIRON["NSIT_K"]; v = ENVIRON["NSIT_V"]; p = k ": " } index($0, p) == 1 { if (!done && v != "") print p v; done = 1; next } { print } END { if (!done && v != "") print p v }' "$3" >"$3.tmp" && mv "$3.tmp" "$3"
}
radd() { printf '%s: %s\n' "$1" "$2" >>"$3"; }
# Add a history line (last 6 kept).
rnote() {
  printf 'history: %s %s\n' "$(now)" "$(printf '%s' "$1" | cut -c1-160)" >>"$2"
  awk '/^history: / { h[++n] = $0; next } { print } END { for (i = (n > 6 ? n - 5 : 1); i <= n; i++) print h[i] }' "$2" >"$2.tmp" && mv "$2.tmp" "$2"
}
next_id() {
  _m=0
  for _f in "$RULES"/R*.rule "$ENDED"/R*.rule; do
    [ -f "$_f" ] || continue
    _n=$(basename "$_f" .rule | sed 's/^R//')
    [ "$_n" -gt "$_m" ] 2>/dev/null && _m=$_n
  done
  echo "R$((_m + 1))"
}
# Move a rule to ended/ with a status and reason. Keeps the last 40 ended rules.
end_rule() {
  _f=$(rfile "$1")
  [ -f "$_f" ] || return 1
  rset status "$2" "$_f"
  rset ended_at "$(now)" "$_f"
  rset ended_reason "$(printf '%s' "$3" | cut -c1-200)" "$_f"
  mkdir -p "$ENDED"
  mv "$_f" "$ENDED/$1.rule"
  _n=$(ended_files | wc -l | tr -d ' ')
  if [ "$_n" -gt 40 ]; then
    ended_files | sed 's/.*\/R\([0-9]*\)\.rule$/\1 &/' | sort -n | head -n $((_n - 40)) | cut -d' ' -f2- | while IFS= read -r _x; do rm -f "$_x"; done
  fi
}

# describe/listing helpers through awk: prints "id<TAB>description" for the given rule files.
describe_rules() {
  # $1 = 1 to include scope; rest = files
  _ws=$1
  shift
  [ "$#" -eq 0 ] && return 0
  awkl describe.awk -v WS="$_ws" "$@"
}

# ---------- CLAUDE.md block ----------
BEGIN_MARK='<!-- never-say-it-twice:begin (managed by the plugin: change it with /nsit:memory, not by hand) -->'
render_claude_md() {
  _block="$TMPD/block"
  _files=$(rule_files)
  if [ -n "$_files" ]; then
    # shellcheck disable=SC2086
    awkl block.awk -v BEGINM="$BEGIN_MARK" $_files >"$_block"
  else
    : >"$_block"
  fi
  _md="$ROOT/CLAUDE.md"
  if [ ! -f "$_md" ]; then
    [ -s "$_block" ] || return 0
    { printf '# %s\n\n' "$(basename "$ROOT")"; cat "$_block"; } >"$_md"
    return 0
  fi
  # Rebuild: person part with the block replaced in place (or appended once).
  awk -v blockfile="$_block" '
    BEGIN { while ((getline l < blockfile) > 0) block = block l "\n"; close(blockfile) }
    /^<!-- never-say-it-twice:begin/ { inb = 1; if (!done && block != "") { printf "%s", block }; done = 1; next }
    /^<!-- never-say-it-twice:end -->/ { inb = 0; next }
    inb { next }
    { print }
    END { if (!done && block != "") { printf "\n%s", block } }
  ' "$_md" | awk 'NF { blank = 0 } !NF { if (blank++) next } { print }' >"$TMPD/md"
  # Drop trailing blank lines; keep the file as it was if nothing changed.
  awk '{ l[++n] = $0 } END { while (n > 0 && l[n] == "") n--; for (i = 1; i <= n; i++) print l[i] }' "$TMPD/md" >"$TMPD/md2"
  cmp -s "$TMPD/md2" "$_md" || cp "$TMPD/md2" "$_md"
}

# The person's own CLAUDE.md lines (outside the block): "n<TAB>text".
human_lines() {
  [ -f "$ROOT/CLAUDE.md" ] || return 0
  awk '/^<!-- never-say-it-twice:begin/ { inb = 1 } !inb { printf "%d\t%s\n", NR, $0 } /^<!-- never-say-it-twice:end -->/ { inb = 0 }' "$ROOT/CLAUDE.md"
}

# ---------- regex normalisation ----------
# Claude tends to write PCRE (\b, \s, \d, (?:...)); grep -E on macOS and Linux both take POSIX ERE.
to_ere() {
  printf '%s' "$1" | sed -e 's/(?:/(/g' -e 's/\\s/[[:space:]]/g' -e 's/\\S/[^[:space:]]/g' -e 's/\\d/[0-9]/g' -e 's/\\w/[[:alnum:]_]/g' \
    -e 's/^\^\\b/^/' -e 's/^\\b/(^|[^[:alnum:]_])/' -e 's/\\b\$$/([^[:alnum:]_]|$)/' -e 's/\\b$/([^[:alnum:]_]|$)/' -e 's/\\b//g' | nocase_ere
}
# (?i) anywhere: drop it and match letters in either case ([aA]), which grep -E and every awk understand.
nocase_ere() {
  awk '{
    if (index($0, "(?i)") == 0) { print; next }
    s = $0; gsub(/\(\?i\)/, "", s); o = ""; inb = 0
    for (i = 1; i <= length(s); i++) {
      c = substr(s, i, 1)
      if (c == "\\") { o = o c substr(s, i + 1, 1); i++; continue }
      if (inb) {
        if (c == "[" && substr(s, i + 1, 1) == ":") { j = index(substr(s, i), ":]"); o = o substr(s, i, j + 1); i += j; first = 0; continue }
        if (c == "]" && !first) { o = o toupper(body) tolower(body) c; inb = 0; continue }
        first = 0; o = o c; body = body c
        continue
      }
      if (c == "[") { inb = 1; first = 1; body = ""; o = o c; if (substr(s, i + 1, 1) == "^") { o = o "^"; i++ } continue }
      if (c ~ /[a-zA-Z]/) { o = o "[" tolower(c) toupper(c) "]"; continue }
      o = o c
    }
    print o
  }'
}
ere_ok() { printf 'x\n' | grep -Eq -- "$1" 2>/dev/null; [ $? -ne 2 ] || return 1; NSIT_RE=$1 awk 'BEGIN { if ("x" ~ ENVIRON["NSIT_RE"]) {} }' 2>/dev/null; }

# ---------- git ----------
default_branch() {
  _h=$(g symbolic-ref --quiet --short refs/remotes/origin/HEAD)
  if [ -n "$_h" ]; then echo "${_h#origin/}"; return; fi
  for _b in main master trunk develop; do
    g rev-parse --verify --quiet "refs/heads/$_b" >/dev/null && { echo "$_b"; return; }
  done
  g rev-parse --abbrev-ref HEAD
}
whoami_git() { _n=$(g config user.name); [ -n "$_n" ] && echo "$_n" || echo "${USER:-unknown}"; }

cli_cmd() { printf 'sh "%s"' "$CLI"; }
