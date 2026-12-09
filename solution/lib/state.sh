# never-say-it-twice: local, per-machine state (never committed). Needs common.sh and setup_paths.

# ---------- session ----------
ses_open() {
  _sid=$(printf '%s' "${1:-nosession}" | tr -cd 'A-Za-z0-9_-' | cut -c1-80)
  SES="$DATA/sessions/${_sid:-nosession}"
  mkdir -p "$SES"
  touch "$SES/shown"
}
ses_reset() { rm -rf "$SES"; mkdir -p "$SES"; touch "$SES/shown"; }
is_shown() { grep -qx "$1" "$SES/shown" 2>/dev/null; }
# mark_shown id... : remember for this session and count in usage.
mark_shown() {
  for _i in "$@"; do
    is_shown "$_i" && continue
    echo "$_i" >>"$SES/shown"
    usage_bump "$_i"
  done
}
new_turn() { rm -f "$SES/turn_asked" "$SES/turn_pending" "$SES/turn_recorded" "$SES/turn_lesson" "$SES/turn_nudged" "$SES/turn_counted" "$SES/turn_moment"; }
flag() { printf '%s\n' "${2:-1}" >"$SES/$1"; }
flagged() { [ -s "$SES/$1" ]; }
counted() { grep -qx "$1" "$SES/turn_counted" 2>/dev/null; }
count_once() { echo "$1" >>"$SES/turn_counted"; }
# Drop session folders older than a week.
ses_prune() { find "$DATA/sessions" -mindepth 1 -maxdepth 1 -type d -mtime +7 -exec rm -rf {} + 2>/dev/null; }

# ---------- usage (sessions per project, when each rule came up) ----------
# $USAGE (set by setup_paths): id<TAB>shown<TAB>since<TAB>last_session<TAB>stale_since
sessions_now() { cat "$PDATA/sessions.count" 2>/dev/null || echo 0; }
start_session() { echo $(($(sessions_now) + 1)) >"$PDATA/sessions.count"; }
usage_bump() {
  _s=$(sessions_now)
  touch "$USAGE"
  awk -F"$TAB" -v OFS="$TAB" -v id="$1" -v s="$_s" '$1 == id { $2++; $4 = s; f = 1 } { print } END { if (!f) print id, 1, s, s, "" }' "$USAGE" >"$USAGE.tmp" && mv "$USAGE.tmp" "$USAGE"
}
# Make sure every active rule has a starting session; note since when a rule has been stale.
usage_track() {
  _s=$(sessions_now)
  touch "$USAGE"
  for _f in $(rule_files); do
    printf '%s\t%s\n' "$(basename "$_f" .rule)" "$(rget status "$_f")"
  done >"$TMPD/stat"
  awk -F"$TAB" -v OFS="$TAB" -v s="$_s" -v sf="$TMPD/stat" '
    BEGIN { while ((getline l < sf) > 0) { split(l, p, "\t"); ST[p[1]] = p[2] } }
    { U[$1] = $0 }
    END {
      for (id in ST) {
        if (!(id in U)) U[id] = id OFS 0 OFS s OFS "" OFS ""
        split(U[id], f, "\t")
        if (ST[id] == "stale" && f[5] == "") f[5] = s
        if (ST[id] != "stale") f[5] = ""
        U[id] = f[1] OFS f[2] OFS f[3] OFS f[4] OFS f[5]
      }
      for (id in U) print U[id]
    }' "$USAGE" >"$USAGE.tmp" && mv "$USAGE.tmp" "$USAGE"
}
usage_shown() { awk -F"$TAB" -v id="$1" '$1 == id { print $2 + 0; f = 1 } END { if (!f) print 0 }' "$USAGE" 2>/dev/null; }

# ---------- failed commands ----------
# $FAILS (set by setup_paths): sig<TAB>count<TAB>sessions(,)<TAB>example<TAB>error<TAB>fix<TAB>last
# The part of a command that identifies "the same thing": program + subcommands, without values.
cmd_sig() {
  printf '%s\n' "$1" | head -n 1 | awk '{
    c = $0; sub(/(&&|\|\||;|\|).*/, "", c)
    n = split(c, w, /[ \t]+/); out = ""; k = 0
    for (i = 1; i <= n; i++) {
      if (w[i] == "") continue
      if (k == 0 && w[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) continue
      if (k == 0 && w[i] ~ /^(sudo|env|time|npx|bunx|exec|command)$/) continue
      if (w[i] ~ /^-/ || w[i] ~ /[=\/\\"'"'"'$`]/ || w[i] ~ /^[0-9]/) break
      out = out (k++ ? " " : "") w[i]
      if (k == 3) break
    }
    if (out == "") { for (i = 1; i <= n; i++) if (w[i] != "") { out = w[i]; break } }
    print out
  }'
}
# Tools that stand in for each other ("|" between families): a failed one fixed by another, or a rule
# that prefers one over another ("use pnpm instead of npm").
TOOL_FAMILIES='npm pnpm yarn bun npx bunx node deno|pip pip3 poetry uv pipenv python python3 pytest tox|gradle ./gradlew gradlew mvn ./mvnw|make just task cmake|docker docker-compose podman|cargo rustc|jest vitest mocha|tsc eslint prettier biome'
# Is a working command a fix for a failed one? (same program, same family of tools, or same verb)
cmd_related() {
  NSIT_A=$(cmd_sig "$1") NSIT_B=$(cmd_sig "$2") NSIT_FA=$1 NSIT_FB=$2 NSIT_FAM=$TOOL_FAMILIES awk 'BEGIN {
    a = ENVIRON["NSIT_A"]; b = ENVIRON["NSIT_B"]; fa = ENVIRON["NSIT_FA"]; fb = ENVIRON["NSIT_FB"]
    if (a == "" || b == "") exit 1
    if (a == b) exit (fa == fb)
    split(a, A, " "); split(b, B, " ")
    if (A[1] == B[1]) exit 0
    n = split(ENVIRON["NSIT_FAM"], F, "|")
    for (i = 1; i <= n; i++) if (index(" " F[i] " ", " " A[1] " ") && index(" " F[i] " ", " " B[1] " ")) exit 0
    for (i = 2; i in A; i++) for (j = 2; j in B; j++) if (A[i] == B[j]) exit 0
    exit 1
  }'
}
# The most telling line of an error, scrubbed and shortened. Never empty: the failure files are
# tab-separated and read with `read`, which collapses an empty field (two tabs) and shifts the rest.
err_head() {
  printf '%b' "$1" | awk '/^Exit code [0-9]+$/ { if (!code) code = $0; next }
    NF { if (!first) first = $0; if (!hit && tolower($0) ~ /error|not found|cannot|can.t|failed|denied|missing|no such|unknown|invalid/) hit = $0 }
    END { l = hit ? hit : first ? first : code ? code : "failed with no output"; gsub(/[ \t]+/, " ", l); print substr(l, 1, 160) }' | scrub
}
fail_record() { # sig session example error
  touch "$FAILS"
  NSIT_SIG=$1 NSIT_SES=$2 NSIT_EX=$3 NSIT_ER=$4 NSIT_AT=$(now) awk -F"$TAB" -v OFS="$TAB" '
    BEGIN { sig = ENVIRON["NSIT_SIG"]; ses = ENVIRON["NSIT_SES"]; ex = ENVIRON["NSIT_EX"]; er = ENVIRON["NSIT_ER"]; at = ENVIRON["NSIT_AT"] }
    $1 == sig { $2++; if (index("," $3 ",", "," ses ",") == 0) $3 = ($3 == "" ? ses : $3 "," ses); $4 = ex; $5 = er; $7 = at; f = 1 }
    { print }
    END { if (!f) print sig, 1, ses, ex, er, "", at }' "$FAILS" >"$FAILS.tmp" && mv "$FAILS.tmp" "$FAILS"
}
fail_fix() { # sig fix
  [ -f "$FAILS" ] || return 0
  NSIT_SIG=$1 NSIT_FX=$2 awk -F"$TAB" -v OFS="$TAB" 'BEGIN { sig = ENVIRON["NSIT_SIG"]; fx = ENVIRON["NSIT_FX"] } $1 == sig { $6 = fx } { print }' "$FAILS" >"$FAILS.tmp" && mv "$FAILS.tmp" "$FAILS"
}
# Prints count<TAB>nsessions<TAB>error<TAB>fix for a signature, or nothing.
fail_lookup() {
  [ -f "$FAILS" ] || return 0
  NSIT_SIG=$1 awk -F"$TAB" -v OFS="$TAB" 'BEGIN { sig = ENVIRON["NSIT_SIG"] } $1 == sig { print $2, split($3, x, ","), $5, $6; exit }' "$FAILS"
}

# ---------- notices (replay results waiting to be shown) and corrected moments ----------
notice_add() { printf '%s\n' "$1" >>"$PDATA/notices"; }
notices_take() { [ -s "$PDATA/notices" ] && { cat "$PDATA/notices"; : >"$PDATA/notices"; }; }
moment_save() { mkdir -p "$PDATA/moments"; cp "$2" "$PDATA/moments/$1"; }
