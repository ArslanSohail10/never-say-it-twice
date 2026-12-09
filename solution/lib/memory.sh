# never-say-it-twice: operations on the memory shared by the CLI and the hooks.
# Needs lib/common.sh sourced first, ROOT set and setup_paths run.

ESCALATE_AT=2 # a rule broken this many times is blocked from then on

# ---------- project facts for staleness ----------
stale_inputs() {
  [ -f "$TMPD/files" ] && return 0
  if [ "$HAVE_GIT" = 1 ] && g rev-parse --is-inside-work-tree >/dev/null; then
    g ls-files -co --exclude-standard >"$TMPD/files"
    g log -M --diff-filter=R --name-status --format= -n 400 | awk -F'\t' '$1 ~ /^R/ && $2 != "" && $3 != "" { print $2 "\t" $3 }' >"$TMPD/renames"
    g log --diff-filter=DR --name-status --format= -n 2000 | awk -F'\t' '($1 ~ /^D/ || $1 ~ /^R/) && $2 != "" { print $2 }' >"$TMPD/gone"
  else
    (cd "$ROOT" && find . \( -name node_modules -o -name .git -o -name build -o -name dist -o -name target -o -name .gradle -o -name vendor \) -prune -o -type f -print 2>/dev/null | sed 's#^\./##' | head -n 20000) >"$TMPD/files"
    : >"$TMPD/renames"
    : >"$TMPD/gone"
  fi
}
stale_awk() { stale_inputs; awkl stale.awk -v FILES="$TMPD/files" -v RENAMES="$TMPD/renames" -v GONE="$TMPD/gone" "$@"; }

# Store which of a rule's paths exist now, so a rule about a folder still to be created is not "stale" later.
store_anchors() {
  _f=$1
  stale_awk -v MODE=anchors "$_f" >"$TMPD/anch"
  awk '!/^anchor: /' "$_f" >"$_f.tmp" && mv "$_f.tmp" "$_f"
  while IFS= read -r _a; do [ -n "$_a" ] && radd anchor "$_a" "$_f"; done <"$TMPD/anch"
}

# Follow file moves, mark rules that point at missing code, heal ones that point at code again.
# Prints: MOVED<TAB>id<TAB>from<TAB>to | STALE<TAB>id<TAB>reason | HEALED<TAB>id
refresh_rules() {
  _files=$(rule_files)
  [ -z "$_files" ] && return 0
  # shellcheck disable=SC2086
  stale_awk -v MODE=rules $_files >"$TMPD/st1"
  while IFS="$TAB" read -r _k _id _a _b; do
    [ "$_k" = MOVE ] || continue
    _f=$(rfile "$_id")
    _fe=$(printf '%s' "$_a" | sed 's/[][\.*^$/]/\\&/g')
    _te=$(printf '%s' "$_b" | sed 's/[&/\]/\\&/g')
    for _key in path forbid_path text why anchor; do
      sed "/^$_key: /s/$_fe/$_te/g" "$_f" >"$_f.tmp" && mv "$_f.tmp" "$_f"
    done
    rnote "path moved: $_a -> $_b" "$_f"
    printf 'MOVED\t%s\t%s\t%s\n' "$_id" "$_a" "$_b"
  done <"$TMPD/st1"
  _files=$(rule_files)
  # shellcheck disable=SC2086
  stale_awk -v MODE=rules $_files >"$TMPD/st2"
  while IFS="$TAB" read -r _k _id _a; do
    _f=$(rfile "$_id")
    case "$_k" in
      STALE)
        rset status stale "$_f"
        rset stale "$_a" "$_f"
        rnote "marked stale: $_a" "$_f"
        printf 'STALE\t%s\t%s\n' "$_id" "$_a"
        ;;
      HEAL)
        rset status active "$_f"
        rset stale "" "$_f"
        rnote "no longer stale" "$_f"
        printf 'HEALED\t%s\n' "$_id"
        ;;
    esac
  done <"$TMPD/st2"
}

# Lint the person's CLAUDE.md lines: n<TAB>kind<TAB>message<TAB>text
lint_md() {
  [ -f "$ROOT/CLAUDE.md" ] || return 0
  human_lines >"$TMPD/human"
  _sc= _tg=
  if [ -f "$ROOT/package.json" ]; then
    json_parse "$TMPD/pkg" <"$ROOT/package.json"
    awk -F"$TAB" 'index($1, "scripts.") == 1 { print substr($1, 9) }' "$TMPD/pkg" >"$TMPD/scripts"
    _sc="$TMPD/scripts"
  fi
  if [ -f "$ROOT/Makefile" ]; then
    awk '/^[A-Za-z0-9_.-]+[ \t]*:/ && $0 !~ /^[^:]*:=/ { t = $0; sub(/[ \t]*:.*/, "", t); print t }' "$ROOT/Makefile" >"$TMPD/targets"
    _tg="$TMPD/targets"
  fi
  _ignored="$TMPD/ignored"
  stale_awk -v MODE=lint -v SCRIPTS="$_sc" -v TARGETS="$_tg" -v TOTAL="$(wc -l <"$ROOT/CLAUDE.md" | tr -d ' ')" "$TMPD/human" >"$TMPD/lint0"
  # Paths git ignores (generated or local files) are expected to be missing.
  while IFS="$TAB" read -r _n _kind _msg _text; do
    if [ "$_kind" = stale-path ] && [ "$HAVE_GIT" = 1 ]; then
      _p=$(printf '%s' "$_msg" | sed -n 's/^`\([^`]*\)`.*/\1/p')
      g check-ignore -q --no-index "$_p" && continue
    fi
    printf '%s\t%s\t%s\t%s\n' "$_n" "$_kind" "$_msg" "$_text"
  done <"$TMPD/lint0"
}

# ---------- end conditions ----------
in_ref() { g merge-base --is-ancestor "$1" "$2"; }
tip_of() { g rev-parse --verify --quiet "$1^{commit}" || g rev-parse --verify --quiet "origin/$1^{commit}"; }

# Prints why a rule's "until" condition is met, or nothing.
condition_met() {
  _f=$1
  _d=$(rget until_date "$_f")
  if [ -n "$_d" ] && awk -v a="$(today)" -v b="$(printf '%s' "$_d" | cut -c1-10)" 'BEGIN { exit !(a >= b) }'; then echo "the date $_d has passed"; return; fi
  _p=$(rget until_exists "$_f")
  if [ -n "$_p" ] && [ -e "$ROOT/$_p" ]; then echo "$_p now exists"; return; fi
  _p=$(rget until_missing "$_f")
  if [ -n "$_p" ] && [ ! -e "$ROOT/$_p" ]; then echo "$_p no longer exists"; return; fi
  [ "$HAVE_GIT" = 1 ] || return 0
  _at=$(rget at "$_f") # the full time: a bare date means "that day, from the current time of day" to git
  _br=$(rget until_branch "$_f")
  if [ -n "$_br" ]; then
    _base=$(rget until_base "$_f")
    [ -z "$_base" ] && _base=$(default_branch)
    if [ -n "$_base" ] && [ "$_base" != "$_br" ]; then
      for _ref in "$_base" "origin/$_base"; do
        g rev-parse --verify --quiet "$_ref" >/dev/null || continue
        # 1) The work the branch had when the rule was made is now in the default branch.
        _tip=$(rget until_tip "$_f")
        if [ -n "$_tip" ] && in_ref "$_tip" "$_ref"; then echo "branch $_br is merged into $_ref"; return; fi
        # 2) The branch had no work yet: a merge commit brought in its current tip.
        _cur=$(tip_of "$_br")
        if [ -n "$_cur" ] && [ "$_cur" != "$(rget until_start_tip "$_f")" ]; then
          # A fast-forward merge leaves no merge commit: the branch's new tip is simply in the default branch.
          if in_ref "$_cur" "$_ref"; then echo "branch $_br is merged into $_ref"; return; fi
          if g log "$_ref" --merges --since="${_at:-1970-01-01}" --format=%P -n 200 | awk -v t="$_cur" '{ for (i = 2; i <= NF; i++) if ($i == t) { f = 1 } } END { exit !f }'; then
            echo "branch $_br is merged into $_ref"; return
          fi
        fi
        # 3) Squash or rebase merges: a commit since the rule names the branch.
        _hit=$(g log "$_ref" --since="${_at:-1970-01-01}" -i -F --grep="$_br" --format='%h %s' -n 1)
        if [ -n "$_hit" ]; then echo "default branch has \"$(printf '%s' "$_hit" | cut -c1-80)\""; return; fi
      done
    fi
  fi
  _cg=$(rget until_commit "$_f")
  if [ -n "$_cg" ]; then
    _base=$(default_branch)
    _hit=$(g log "$_base" --since="${_at:-1970-01-01}" -i -F --grep="$_cg" --format='%h %s' -n 1)
    [ -n "$_hit" ] && echo "commit \"$(printf '%s' "$_hit" | cut -c1-80)\" landed"
  fi
}

# Facts needed later to tell "merged" from "never started" (called when a rule with a branch is saved).
prepare_until() {
  _f=$1
  _br=$(rget until_branch "$_f")
  [ -n "$_br" ] && [ "$HAVE_GIT" = 1 ] || return 0
  _base=$(default_branch)
  [ -n "$_base" ] && rset until_base "$_base" "$_f"
  _tip=$(tip_of "$_br")
  [ -n "$_tip" ] || return 0
  if [ -n "$_base" ] && ! in_ref "$_tip" "$_base"; then rset until_tip "$_tip" "$_f"; else rset until_start_tip "$_tip" "$_f"; fi
}

# End every rule whose condition is met. Prints id<TAB>reason<TAB>text for each.
run_expiry() {
  for _f in $(rule_files); do
    grep -q '^until' "$_f" || continue
    _why=$(condition_met "$_f")
    [ -n "$_why" ] || continue
    _id=$(basename "$_f" .rule)
    _t=$(rget text "$_f")
    end_rule "$_id" expired "$_why"
    printf '%s\t%s\t%s\n' "$_id" "$_why" "$_t"
  done
}

# ---------- add / change ----------
# A rule that prefers one tool over a related one ("Use pnpm instead of npm", "vitest, not jest", "poetry
# rather than pip") is broken by running the other one. Without a check nothing could count those breaks,
# so they never escalate. Prints the rejected tools, one per line (none when the rule has its own check).
infer_forbid_tools() { # rule-lines file
  grep -q '^forbid_command: ' "$1" && return 0
  sed -n 's/^text: //p' "$1" | head -n 1 | NSIT_FAM=$TOOL_FAMILIES awk '
    BEGIN { nf = split(ENVIRON["NSIT_FAM"], F, "|"); for (i = 1; i <= nf; i++) { m = split(F[i], T, " "); for (j = 1; j <= m; j++) FAM[T[j]] = i } }
    {
      # Clause ends (; : ! ? and the full stop of a sentence) become a "|" word, which a list of tools never crosses.
      s = tolower($0); gsub(/[;:!?]|\.([ \t]|$)/, " | ", s); gsub(/[`"'\''(),*]/, " ", s)
      n = split(s, w, /[ \t]+/)
      for (i = 1; i <= n; i++) {
        c = 0
        if ((w[i] == "instead" && w[i + 1] == "of") || (w[i] == "rather" && w[i + 1] == "than")) c = i + 2
        else if (w[i] == "not" || w[i] == "over" || w[i] == "never") c = i + 1
        if (!c) continue
        # The rejected tools: the list right after the connector ("npm", "use npm or yarn"), each with a
        # preferred tool of its family elsewhere in the text.
        found = 0
        for (k = c; k <= n && w[k] != "|"; k++) {
          y = w[k]
          if (!(y in FAM)) { if (found ? (y != "or" && y != "and" && y != "nor") : (k >= c + 2)) break; continue }
          found = 1
          if (y in DONE) continue
          for (x = 1; x <= n; x++) if (x != k && w[x] != y && (w[x] in FAM) && FAM[w[x]] == FAM[y]) { DONE[y] = 1; print y; break }
        }
      }
    }'
}
# The check for one rejected tool: it run as a command (start, or after ; & | or "("), not merely mentioned.
tool_forbid_regex() { printf '(^|[;&|(])[[:space:]]*(sudo[[:space:]]+)?%s([[:space:]]|$)' "$(printf '%s' "$1" | sed 's/[][\.*^$(){}?+|/]/\\&/g')"; }

# remember <json file> : prints the outcome. Exit 2 = bad input, 3 = overlaps something already written.
remember() {
  json_parse "$TMPD/in.kv" <"$1"
  awkl input.awk "$TMPD/in.kv" >"$TMPD/in.rule"
  _new=$(grep '^text: ' "$TMPD/in.rule" | head -n 1 | cut -c7-)
  _replaces=$(sed -n 's/^@replaces: //p' "$TMPD/in.rule" | tr '\n' ' ')
  for _r in $_replaces; do [ -f "$(rfile "$_r")" ] || { echo "replaces: no active rule $_r (see \"list\")"; return 2; }; done
  # A replacement is a new version of the same fact: what it does not restate is carried over.
  _prev=$(printf '%s' "$_replaces" | awk '{ print $1 }')
  if [ -n "$_prev" ]; then
    for _k in why kind path command keyword until until_branch until_date until_exists until_missing until_commit level forbid_path forbid_command forbid_content violations; do
      grep -q "^@set: $_k\$" "$TMPD/in.rule" && continue
      case "$_k" in path | command | keyword) grep -Eq '^@set: (path|command|keyword)$' "$TMPD/in.rule" && continue ;; esac
      grep "^$_k: " "$(rfile "$_prev")" >>"$TMPD/in.rule"
    done
  fi
  [ -z "$_new" ] && _new=$(grep '^text: ' "$TMPD/in.rule" | head -n 1 | cut -c7-)
  if [ -z "$_new" ]; then echo '"text" is required: one short imperative line, e.g. "Use pnpm, not npm".'; return 2; fi
  check_rule_input "$TMPD/in.rule" || return 2
  # Overlaps: refuse until Claude says what this replaces, or that it is new.
  if ! grep -q '^@new: 1' "$TMPD/in.rule"; then
    if [ -n "${IGNORE_MD:-}" ]; then : >"$TMPD/human"; else human_lines >"$TMPD/human"; fi
    sed -n 's/^@replace_line: //p' "$TMPD/in.rule" >"$TMPD/repl"
    _files=$(rule_files)
    # shellcheck disable=SC2086
    NSIT_NEW=$_new awkl sim.awk -v SKIP="$_replaces" -v HUMAN="$TMPD/human" ${_files:-/dev/null} >"$TMPD/sim0"
    # Lines being replaced do not count.
    awk -F"$TAB" -v rf="$TMPD/repl" 'BEGIN { while ((getline l < rf) > 0) { gsub(/^[-*][ \t]+/, "", l); R[l] = 1 } }
      { if ($1 == "L") { t = $4; gsub(/^[ \t]*[-*][ \t]+/, "", t); if (t in R) next } print }' "$TMPD/sim0" >"$TMPD/sim"
    if [ -s "$TMPD/sim" ]; then
      echo 'Not saved: this overlaps with what is already written. Keep one line per fact:'
      awk -F"$TAB" '$1 == "R" && ++r <= 3 { printf "  - existing rule %s%s\n", $5, ($4 == 1 ? " (and seems to CONTRADICT it)" : "") }
        $1 == "L" && ++l <= 3 { printf "  - CLAUDE.md line %s: %s\n", $2, $4 }' "$TMPD/sim"
      echo 'Then do ONE of these and run remember again:'
      _top=$(awk -F"$TAB" '$1 == "R" { print $2; exit }' "$TMPD/sim")
      if [ -n "$_top" ]; then
        echo "  - the new rule supersedes it: add \"replaces\": \"$_top\" (the old one is archived)"
        echo "  - it only adds detail: run update $_top with the merged text instead"
      fi
      if grep -q '^L' "$TMPD/sim"; then
        printf '  - it updates the CLAUDE.md line(s): add "replaces_claude_md_line": ['
        { cat "$TMPD/repl"; awk -F"$TAB" '$1 == "L" { print $4 }' "$TMPD/sim"; } | awk 'BEGIN { ORS = "" } NF { gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); printf "%s\"%s\"", (n++ ? ", " : ""), $0 }'
        echo '] (they are removed and the rule takes their place)'
      fi
      echo '  - it is genuinely a different fact: add "new_despite_similar": true'
      awk -F"$TAB" '$1 == "R" && $3 + 0 >= 0.85 && $4 == 0 { printf "(Looks like an exact duplicate of %s: probably nothing to do.)\n", $2; exit }' "$TMPD/sim"
      return 3
    fi
  fi
  _id=$(next_id)
  mkdir -p "$RULES"
  _f=$(rfile "$_id")
  {
    echo "id: $_id"
    grep -v '^@' "$TMPD/in.rule" | awk '!seen[$0]++'
    grep -q '^by: ' "$TMPD/in.rule" || echo "by: $(whoami_git | scrub)"
    echo "at: $(now)"
    grep -q '^kind: ' "$TMPD/in.rule" || { grep -q '^until' "$TMPD/in.rule" && echo "kind: temporary" || echo "kind: decision"; }
    grep -q '^level: ' "$TMPD/in.rule" || echo "level: remind"
    echo "status: active"
    [ -n "${NSIT_SESSION:-}" ] && echo "session: $(printf '%s' "$NSIT_SESSION" | cut -c1-8)"
  } >"$_f.tmp"
  # one text line only
  awk '/^text: / { if (t++) next } { print }' "$_f.tmp" >"$_f" && rm -f "$_f.tmp"
  prepare_until "$_f"
  store_anchors "$_f"
  NOTES=
  _tools=$(infer_forbid_tools "$_f")
  if [ -n "$_tools" ]; then
    for _t in $_tools; do radd forbid_command "$(tool_forbid_regex "$_t")" "$_f"; done
    NOTES="${NOTES}Note: running $(printf '%s\n' $_tools | sed 's/.*/`&`/' | paste -sd, - | sed 's/,/, /g') now counts as breaking it (reminded; blocked after $ESCALATE_AT breaks). If that is too broad, change forbid_commands with update $_id.$NL"
  fi
  for _r in $_replaces; do
    end_rule "$_r" superseded "replaced by $_id"
    rnote "replaces $_r" "$_f"
    NOTES="${NOTES}Note: $_r archived (superseded by $_id).$NL"
  done
  sed -n 's/^@replace_line: //p' "$TMPD/in.rule" >"$TMPD/repl"
  while IFS= read -r _line; do
    [ -n "$_line" ] || continue
    if remove_md_line "$_line"; then
      NOTES="${NOTES}Note: removed the CLAUDE.md line it replaces: $(printf '%s' "$_line" | cut -c1-80)$NL"
      rset origin CLAUDE.md "$_f"
    else
      NOTES="${NOTES}Note: could not find this CLAUDE.md line, so it was left alone: $(printf '%s' "$_line" | cut -c1-80)$NL"
    fi
  done <"$TMPD/repl"
  grep -q '^@secret: 1' "$TMPD/in.rule" && NOTES="${NOTES}Note: a secret-looking value was removed before saving. Memory never keeps secrets.$NL"
  if [ "$(rget level "$_f")" = block ] && ! grep -q '^forbid_' "$_f"; then
    NOTES="${NOTES}Note: level is \"block\" but there is no forbid_paths / forbid_commands / forbid_content check, so nothing can be blocked yet: add one with update.$NL"
  fi
  if grep -q '^until: ' "$_f" && ! grep -Eq '^until_(branch|date|exists|missing|commit): ' "$_f"; then
    NOTES="${NOTES}Note: the \"until\" condition can only be judged by you: when the person says it happened, run expire.$NL"
  fi
  render_claude_md
  _d=$(describe_rules 1 "$_f" | cut -f2-)
  printf 'Saved %s\n' "$(dec "$_d")"
  if grep -Eq '^(path|command|keyword): ' "$_f"; then
    printf 'It will be shown only when work touches: %s.\n' "$(dec "$(awkl describe.awk -v WS=1 "$_f" | sed -n 's/.*\[applies to \(.*\)\].*/\1/p' | head -n 1)")"
  else
    echo 'It applies everywhere, so it is in CLAUDE.md.'
  fi
  [ "$(rget level "$_f")" = block ] && grep -q '^forbid_' "$_f" && echo 'Breaking it is blocked.'
  printf '%s' "$NOTES"
  SAVED_ID=$_id
  return 0
}

# Validate dates and turn regexes into portable ERE (in place, in the given rule lines file).
check_rule_input() {
  _in=$1
  _d=$(sed -n 's/^until_date: //p' "$_in" | head -n 1)
  if [ -n "$_d" ] && ! printf '%s' "$_d" | grep -Eq '^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'; then
    echo "until.date must be YYYY-MM-DD, got \"$_d\""
    return 1
  fi
  : >"$_in.new"
  while IFS= read -r _l; do
    case "$_l" in
      "command: "* | "forbid_command: "* | "forbid_content: "*)
        _k=${_l%%: *}
        _re=$(to_ere "${_l#*: }")
        if ! ere_ok "$_re"; then
          echo "not a valid regular expression: ${_l#*: }"
          return 1
        fi
        printf '%s: %s\n' "$_k" "$_re" >>"$_in.new"
        ;;
      *) printf '%s\n' "$_l" >>"$_in.new" ;;
    esac
  done <"$_in"
  mv "$_in.new" "$_in"
}

remove_md_line() {
  _want=$(printf '%s' "$1" | sed 's/^[[:space:]]*[-*][[:space:]]*//; s/[[:space:]]*$//')
  [ -f "$ROOT/CLAUDE.md" ] || return 1
  awk -v w="$_want" '
    !done { t = $0; sub(/^[ \t]*[-*][ \t]*/, "", t); sub(/[ \t]+$/, "", t); if (t == w) { done = 1; next } }
    { print }
    END { exit !done }' "$ROOT/CLAUDE.md" >"$TMPD/md.rm" || return 1
  cp "$TMPD/md.rm" "$ROOT/CLAUDE.md"
}

# update <id> <json file>
# An enforced rule (blocking, with a check) is not changed from inside a task: lowering its level, moving its
# scope or editing its checks would switch the block off around the very action it exists to stop. Its text,
# reason and keywords can still be edited. Ending it is the person's call: expire, which they approve and see.
enforced() { [ "$(rget level "$1")" = block ] && grep -q '^forbid_' "$1"; }
guarded_lines() { grep -E '^(level|path|forbid_path|forbid_command|forbid_content): ' "$1" | sort; }
refuse_loosening() {
  echo "Not changed: $1 is enforced (blocked). Its level, scope and checks cannot be changed from inside a task."
  echo "Tell the person the action is blocked by $1 and why. A one-time exception is not a reason to change or end the rule: if the person says the rule itself is over, run expire $1 \"<why>\" (they will be asked to approve it)."
}

update_rule() {
  _id=$1
  _f=$(rfile "$_id")
  [ -f "$_f" ] || { echo "no active rule $_id"; return 2; }
  json_parse "$TMPD/up.kv" <"$2"
  awkl input.awk "$TMPD/up.kv" >"$TMPD/up.rule"
  check_rule_input "$TMPD/up.rule" || return 2
  _keys=$(sed -n 's/^@set: //p' "$TMPD/up.rule" | sort -u)
  cp "$_f" "$_f.new"
  for _k in $_keys; do
    if [ "$_k" = until_all ]; then
      awk '!/^until/' "$_f.new" >"$_f.t" && mv "$_f.t" "$_f.new"
      continue
    fi
    [ "$_k" = backed_by ] || { awk -v k="$_k: " 'index($0, k) != 1' "$_f.new" >"$_f.t" && mv "$_f.t" "$_f.new"; }
    grep "^$_k: " "$TMPD/up.rule" >>"$_f.new"
  done
  # Adding a check or a path only tightens it; removing or changing one (or the level) loosens it.
  guarded_lines "$_f" >"$TMPD/g.old"
  guarded_lines "$_f.new" >"$TMPD/g.new"
  if enforced "$_f" && [ -n "$(awk 'NR == FNR { N[$0] = 1; next } !($0 in N)' "$TMPD/g.new" "$TMPD/g.old")" ]; then
    rm -f "$_f.new"
    refuse_loosening "$_id"
    return 2
  fi
  awk '!seen[$0]++' "$_f.new" >"$_f" && rm -f "$_f.new"
  if printf '%s\n' $_keys | grep -q '^until'; then prepare_until "$_f"; fi
  if [ "$(rget status "$_f")" = stale ]; then rset status active "$_f"; rset stale "" "$_f"; fi
  rnote "updated: $(printf '%s ' $_keys)" "$_f"
  store_anchors "$_f"
  _r=$(refresh_rules | awk -F"$TAB" -v id="$_id" '$2 == id && $1 == "STALE" { print $3 }')
  render_claude_md
  printf 'Updated %s\n' "$(dec "$(describe_rules 1 "$_f" | cut -f2-)")"
  [ -n "$_r" ] && echo "Note: still points at missing paths: $_r"
  grep -q '^@secret: 1' "$TMPD/up.rule" && echo 'Note: a secret-looking value was removed before saving.'
  return 0
}

# violated <id> <what>: count a break; returns via ESCALATED=1 when it just became a block.
violated() {
  _f=$(rfile "$1")
  [ -f "$_f" ] || return 2
  _n=$(($(rget violations "$_f" | grep -E '^[0-9]+$' || echo 0) + 1))
  rset violations "$_n" "$_f"
  rset last_violation "$(now)" "$_f"
  rnote "broken: $(printf '%s' "$2" | scrub | cut -c1-120)" "$_f"
  ESCALATED=
  if [ "$(rget level "$_f")" != block ] && [ "$_n" -ge "$ESCALATE_AT" ]; then
    rset level block "$_f"
    rnote "escalated to block after $_n breaks" "$_f"
    ESCALATED=1
  fi
  VIOLATIONS=$_n
}
