#!/bin/sh
# never-say-it-twice: check changes against the project's kept rules, outside Claude. Plain sh + awk + git.
# Self-contained on purpose: the plugin copies it to .claude/memory/verify.sh so a git pre-commit hook, CI
# or a teammate without the plugin can run it. It only reads .claude/memory/rules/*.rule.
#
#   sh .claude/memory/verify.sh --staged        staged changes (pre-commit)
#   sh .claude/memory/verify.sh --base main     changes since main (CI)
#   sh .claude/memory/verify.sh --all           every tracked file, whole content
#
# Exit 1 when a rule with a check is broken; 0 otherwise (also when git or the rules are missing).
mode=staged base=main root= verbose=
while [ $# -gt 0 ]; do
  case "$1" in
    --staged) mode=staged ;;
    --all) mode=all ;;
    --base) mode=base; base=${2:-main}; shift ;;
    --root) root=$2; shift ;;
    --verbose) verbose=1 ;;
  esac
  shift
done
command -v git >/dev/null 2>&1 || exit 0
[ -n "$root" ] || root=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
rules="$root/.claude/memory/rules"
ls "$rules"/R*.rule >/dev/null 2>&1 || exit 0
tmp=$(mktemp -d "${TMPDIR:-/tmp}/nsit-verify.XXXXXX") || exit 0
trap 'rm -rf "$tmp"' EXIT

# Changed files and their added lines, as "file<TAB>line" (a file with no added line still appears).
case "$mode" in
  all) git -C "$root" ls-files | while IFS= read -r f; do [ -f "$root/$f" ] && awk -v f="$f" '{ printf "%s\t%s\n", f, $0 } END { if (!NR) printf "%s\t\n", f }' "$root/$f"; done >"$tmp/added" ;;
  *)
    if [ "$mode" = staged ]; then set -- --cached; else set -- "$base...HEAD"; fi
    git -C "$root" diff -U0 --no-color "$@" | awk '
      /^\+\+\+ / { f = substr($0, 5); sub(/^b\//, "", f); if (f == "/dev/null") f = ""; else printf "%s\t\n", f; next }
      /^\+/ && f != "" { printf "%s\t%s\n", f, substr($0, 2) }' >"$tmp/added"
    git -C "$root" diff --name-only --diff-filter=D "$@" | awk '{ printf "%s\t\n", $0 }' >>"$tmp/added"
    ;;
esac

today=$(date -u +%Y-%m-%d)
awk -v MODE="$mode" -v TODAY="$today" -v ADDED="$tmp/added" '
function part(g,    out, i, c) {
  out = ""
  for (i = 1; i <= length(g); i++) {
    c = substr(g, i, 1)
    if (c == "*") { if (substr(g, i + 1, 1) == "*") { if (substr(g, i + 2, 1) == "/") { out = out "(.*/)?"; i += 2 } else { out = out ".*"; i++ } } else out = out "[^/]*" }
    else if (c == "?") out = out "[^/]"
    else if (index(".+^$()|[]\\", c)) out = out "\\" c
    else out = out c
  }
  return out
}
function g2re(g,    slash, last, re, i, j, na, a, k, alts) {
  sub(/^\.\//, "", g); slash = index(g, "/") > 0
  last = g; sub(/.*\//, "", last)
  if (g ~ /\/$/) g = g "**"
  else if (g !~ /[*?{]/ && last !~ /\.[A-Za-z0-9]+$/) g = g "{,/**}"
  re = ""
  while ((i = index(g, "{")) > 0) {
    j = index(substr(g, i), "}"); if (!j) break
    re = re part(substr(g, 1, i - 1)); na = split(substr(g, i + 1, j - 2), a, ","); alts = ""
    for (k = 1; k <= na; k++) alts = alts (k > 1 ? "|" : "") part(a[k])
    re = re "(" alts ")"; g = substr(g, i + j)
  }
  return (slash ? "^" : "^(.*/)?") re part(g) "$"
}
function any(list, p,    n, x, i) { n = split(list, x, "\001"); for (i = 1; i <= n; i++) if (x[i] != "" && p ~ g2re(x[i])) return 1; return 0 }
FNR == 1 { id = FILENAME; sub(/.*\//, "", id); sub(/\.rule$/, "", id); ids[++nid] = id }
{
  k = substr($0, 1, index($0, ": ") - 1); v = substr($0, index($0, ": ") + 2)
  if (k == "text" || k == "why" || k == "status" || k == "until_date") R[id, k] = v
  if (k == "path" || k == "forbid_path" || k == "forbid_command" || k == "forbid_content") R[id, k] = R[id, k] "\001" v
}
END {
  # Files where a written-down shell command would later be run: scripts, CI, Makefiles, package.json.
  while ((getline l < ADDED) > 0) { f = substr(l, 1, index(l, "\t") - 1); t = substr(l, index(l, "\t") + 1); if (!(f in SEEN)) { SEEN[f] = 1; FL[++nf] = f } ; TXT[f] = TXT[f] t "\n" }
  for (r = 1; r <= nid; r++) {
    id = ids[r]
    if (R[id, "status"] == "stale") continue
    if (R[id, "until_date"] != "" && TODAY >= substr(R[id, "until_date"], 1, 10)) continue
    if (R[id, "forbid_path"] R[id, "forbid_command"] R[id, "forbid_content"] == "") continue
    label = id ": " R[id, "text"] (R[id, "why"] != "" ? " (why: " R[id, "why"] ")" : "")
    for (i = 1; i <= nf; i++) {
      f = FL[i]
      if (MODE != "all" && any(R[id, "forbid_path"], f)) print f ": changes a path this rule protects. " label
      if (R[id, "path"] != "" && !any(R[id, "path"], f)) continue
      nl = split(TXT[f], L, "\n")
      nc = split(R[id, "forbid_content"], C, "\001")
      for (c = 1; c <= nc; c++) if (C[c] != "") for (j = 1; j <= nl; j++) if (L[j] ~ C[c]) { print f ": \"" substr(L[j], 1, 100) "\" breaks " label; break }
      if (f ~ /(^|\/)(Makefile|Dockerfile|justfile|package\.json|[^\/]+\.(sh|bash|zsh|yml|yaml|mk|toml))$/) {
        nc = split(R[id, "forbid_command"], C, "\001")
        for (c = 1; c <= nc; c++) if (C[c] != "") for (j = 1; j <= nl; j++) { x = L[j]; sub(/^[ \t]*(-[ \t]*)?(run:[ \t]*|"[A-Za-z0-9:_-]+":[ \t]*")?/, "", x); if (x ~ C[c]) { print f ": \"" substr(L[j], 1, 100) "\" runs a command that breaks " label; break } }
      }
    }
  }
}' "$rules"/R*.rule >"$tmp/problems"

if [ -s "$tmp/problems" ]; then
  {
    printf 'never-say-it-twice: %s change(s) break kept project rules:\n' "$(wc -l <"$tmp/problems" | tr -d ' ')"
    sed 's/^/  - /' "$tmp/problems"
    echo 'Fix them, or if a rule is over, end it in Claude Code ("that rule no longer applies").'
  } >&2
  exit 1
fi
[ -n "$verbose" ] && echo 'never-say-it-twice: rule checks passed.'
exit 0
