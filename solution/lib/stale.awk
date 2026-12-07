# Staleness: instructions that point at code which moved or is gone.
#   -v FILES=  project files (one per line)   -v RENAMES= "from<TAB>to" (newest first)   -v GONE= deleted/renamed-away paths
#   -v MODE=rules : input = active rule files      -> MOVE<TAB>id<TAB>from<TAB>to | STALE<TAB>id<TAB>reason | HEAL<TAB>id
#   -v MODE=exists: input = candidate paths         -> the ones that exist
#   -v MODE=anchors: input = one rule file          -> its anchors that exist now (to store on save)
#   -v MODE=lint  : input = CLAUDE.md "n<TAB>text"  -v SCRIPTS= npm script names -v TARGETS= make targets
#                   -> n<TAB>kind<TAB>message<TAB>text
BEGIN {
  EXT = "(ts|tsx|js|jsx|mjs|cjs|kt|kts|java|py|rb|go|rs|md|mdx|json|yml|yaml|toml|gradle|xml|css|scss|less|html|sh|sql|swift|c|cc|cpp|h|hpp|vue|svelte|php|cs|lock|env|ini|cfg|txt|proto|graphql|tf)"
  nf = 0
  if (FILES != "") while ((getline l < FILES) > 0) { F[++nf] = l; FS_[l] = 1; split(l, seg, "/"); TOP[seg[1]] = 1 }
  if (RENAMES != "") while ((getline l < RENAMES) > 0) { split(l, p, "\t"); if (!(p[1] in REN)) { REN[p[1]] = p[2]; RFROM[++nr] = p[1] } }
  if (GONE != "") while ((getline l < GONE) > 0) GN[++ng] = l
  if (SCRIPTS != "") { HASPKG = 1; while ((getline l < SCRIPTS) > 0) SCR[l] = 1 }
  if (TARGETS != "") { HASMK = 1; while ((getline l < TARGETS) > 0) TGT[l] = 1 }
}

function exists(a, strict,    re, i) {
  sub(/^\.\//, "", a); sub(/\/$/, "", a)
  if (a == "") return 1
  if (a ~ /[*?{]/) { re = glob2re(a); for (i = 1; i <= nf; i++) if (F[i] ~ re) return 1; return 0 }
  if (a in FS_) return 1
  for (i = 1; i <= nf; i++) {
    if (index(F[i], a "/") == 1) return 1
    if (!strict || index(a, "/") == 0) {
      if (length(F[i]) > length(a) && substr(F[i], length(F[i]) - length(a)) == "/" a) return 1
      if (index(F[i], "/" a "/")) return 1
    }
  }
  return 0
}
function chase(p,    i, c) { c = p; for (i = 0; i < 10 && (c in REN); i++) c = REN[c]; return c != p ? c : "" }
# Where did a path (file or folder) go? "" if unknown.
function movedto(a,    stm, d, i, from, to, rest, ns, best, bn, k, cntT) {
  sub(/^\.\//, "", a); sub(/\/$/, "", a)
  stm = (a ~ /[*?{]/) ? globstem(a) : a
  if (stm == "") return ""
  d = chase(stm)
  if (d != "") return substr(a, 1, index(a, stm) - 1) d substr(a, index(a, stm) + length(stm))
  for (k in cntT) delete cntT[k]
  for (i = 1; i <= nr; i++) {
    from = RFROM[i]
    if (index(from, stm "/") != 1) continue
    to = chase(from)
    rest = substr(from, length(stm) + 1)
    if (to != "" && length(to) >= length(rest) && substr(to, length(to) - length(rest) + 1) == rest) cntT[substr(to, 1, length(to) - length(rest))]++
  }
  best = ""; bn = 0
  for (k in cntT) if (cntT[k] > bn) { bn = cntT[k]; best = k }
  if (best != "") return substr(a, 1, index(a, stm) - 1) best substr(a, index(a, stm) + length(stm))
  if (index(a, "/") == 0 && a !~ /[*?{]/) for (i = 1; i <= nr; i++) if (RFROM[i] ~ ("/" a "$") || RFROM[i] == a) return chase(RFROM[i])
  return ""
}
function onceexisted(a,    stm, i, f) {
  sub(/^\.\//, "", a); sub(/\/$/, "", a)
  stm = (a ~ /[*?{]/) ? globstem(a) : a
  if (stm == "") return 0
  for (i = 1; i <= ng; i++) {
    f = GN[i]
    if (f == stm || index(f, stm "/") == 1 || index(f, "/" stm "/") || (length(f) > length(stm) && substr(f, length(f) - length(stm)) == "/" stm)) return 1
  }
  return 0
}
# Path-like tokens in prose. Bare "word/word" only counts when its first folder exists (so "and/or" doesn't).
function anchors(t, OUT,    n, m, tok, strong, k, first) {
  for (k in OUT) delete OUT[k]
  n = 0
  t = dec(t)
  while (match(t, /`[^` ]+`/)) {
    tok = substr(t, RSTART + 1, RLENGTH - 2)
    t = substr(t, 1, RSTART - 1) " " substr(t, RSTART + RLENGTH)
    if (tok ~ /^[A-Za-z0-9_@.*{},\/-]+$/ && (index(tok, "/") || tok ~ ("\\." EXT "$"))) if (!(tok in OUT)) OUT[tok] = ++n
  }
  gsub(/[(),;"']/, " ", t)
  m = split(t, W, /[ \t\n]+/)
  for (k = 1; k <= m; k++) {
    tok = W[k]
    sub(/[.:]+$/, "", tok)
    if (tok == "" || tok ~ /^[a-z]+:\/\// || tok ~ /^\/\// || tok ~ /^[0-9.]+$/ || tok ~ /^\.\.?\/?$/ || tok == "/") continue
    if (tok !~ /^(\.\.?\/)?[A-Za-z0-9_@.-]+(\/[A-Za-z0-9_@.*{},-]*)+$/ && tok !~ ("^[A-Za-z0-9_.-]+\\." EXT "$")) continue
    strong = (tok ~ ("\\." EXT "$")) || (tok ~ /^\.\.?\//) || (split(tok, seg, "/") >= 3 && seg[3] != "")
    first = tok; sub(/\/.*/, "", first)
    if (strong || (first in TOP)) if (!(tok in OUT)) OUT[tok] = ++n
  }
  return n
}

MODE == "exists" { if (exists($0, 0)) print; next }

MODE == "anchors" {
  if (index($0, "path: ") == 1 || index($0, "forbid_path: ") == 1) { a = substr($0, index($0, ": ") + 2); if (exists(a, 1)) KEEP[a] = 1 }
  if (index($0, "text: ") == 1) { anchors(substr($0, 7), AN); for (a in AN) if (exists(a, 0)) KEEP[a] = 1 }
  next
}

MODE == "rules" && FNR == 1 { id = FILENAME; sub(/.*\//, "", id); sub(/\.rule$/, "", id); addid(id) }
MODE == "rules" { loadline(id, $0); next }

MODE == "lint" {
  n = substr($0, 1, index($0, "\t") - 1)
  t = substr($0, index($0, "\t") + 1)
  if (t ~ /^[ \t]*```/) { fence = !fence; next }
  if (fence) next
  LN[++nl] = n; LT[nl] = t
  anchors(enc(t), AN)
  for (a in AN) {
    if (a ~ /^(https?:|www\.|~|\/)/ || a ~ /[<>$%]/) continue
    if (a ~ /(^|\/)(node_modules|dist|build|out|coverage|target|vendor|\.next|\.venv|venv)(\/|$)/ || a ~ /(^|\/)\.env/) continue
    if (exists(a, 0)) continue
    to = movedto(a)
    if (to == "" && !onceexisted(a)) continue
    printf "%s\tstale-path\t`%s` no longer exists%s\t%s\n", n, a, (to != "" ? " — it moved to `" to "`" : ""), t
  }
  if (HASPKG) {
    s = t
    while (match(s, /(npm run|pnpm run|yarn run|bun run) [A-Za-z0-9:._-]+|npm (test|start)([^A-Za-z0-9:_-]|$)/)) {
      m = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
      sub(/^(npm run|pnpm run|yarn run|bun run|npm) /, "", m); sub(/[^A-Za-z0-9:._-]$/, "", m)
      if (!(m in SCR)) printf "%s\tstale-script\tscript \"%s\" is not in package.json\t%s\n", n, m, t
    }
  }
  if (HASMK) {
    s = t
    while (match(s, /make [A-Za-z0-9_.-]+/)) {
      m = substr(s, RSTART + 5, RLENGTH - 5); s = substr(s, RSTART + RLENGTH)
      if (!(m in TGT) && m !~ /^(sure|it|this|that|the|a|an|changes?)$/) printf "%s\tstale-target\tmake target \"%s\" is not in the Makefile\t%s\n", n, m, t
    }
  }
  next
}

END {
  if (MODE == "anchors") { for (a in KEEP) print a; exit }
  if (MODE == "lint") {
    for (i = 1; i <= nl; i++) if (LT[i] ~ /^[ \t]*([-*+]|[0-9]+\.)[ \t]+[^ \t]/) { c = LT[i]; sub(/^[ \t]*([-*+]|[0-9]+\.)[ \t]+/, "", c); RLN[++nrl] = LN[i]; RLT[nrl] = c }
    for (i = 1; i <= nrl; i++) for (j = i + 1; j <= nrl; j++) {
      if (tokens(RLT[i], A1) < 2 || tokens(RLT[j], A2) < 2) continue
      if (codes(RLT[i]) != codes(RLT[j]) && codes(RLT[i]) != "" && codes(RLT[j]) != "") continue
      s = similarity(RLT[i], RLT[j])
      if (s >= 0.75 && polarity(RLT[i]) == polarity(RLT[j])) printf "%s\tduplicate\trepeats line %s (\"%s\")\t%s\n", RLN[j], RLN[i], substr(RLT[i], 1, 70), RLT[j]
      else if (s >= 0.6 && polarity(RLT[i]) != polarity(RLT[j])) printf "%s\tcontradiction\tmay contradict line %s (\"%s\")\t%s\n", RLN[j], RLN[i], substr(RLT[i], 1, 70), RLT[j]
    }
    if (TOTAL + 0 > 200) printf "0\tlength\tCLAUDE.md is %d lines; aim for under 200\t\n", TOTAL
    exit
  }
  if (MODE != "rules") exit
  for (i = 1; i <= NIDS; i++) {
    r = IDS[i]
    for (k in KNOWN) delete KNOWN[k]
    for (j = 1; j <= cnt(r, "anchor"); j++) KNOWN[RL[r, "anchor", j]] = 1
    na = 0
    for (k in CAND) delete CAND[k]
    for (j = 1; j <= cnt(r, "path"); j++) CAND[RL[r, "path", j]] = 1
    for (j = 1; j <= cnt(r, "forbid_path"); j++) CAND[RL[r, "forbid_path", j]] = 1
    anchors(get(r, "text"), AN)
    for (a in AN) if (!(a in CAND)) CAND[a] = 2
    missing = ""
    for (a in CAND) {
      if (exists(a, CAND[a] == 1)) continue
      to = movedto(a)
      if (to != "") {
        from = a; sub(/[*?{].*$/, "", from); sub(/\/$/, "", from)
        dest = to; sub(/[*?{].*$/, "", dest); sub(/\/$/, "", dest)
        if (from != "" && dest != "" && from != dest) { printf "MOVE\t%s\t%s\t%s\n", r, from, dest; continue }
      }
      if ((a in KNOWN) || onceexisted(a)) missing = missing (missing ? ", " : "") a
    }
    if (missing != "") {
      reason = "refers to " missing ", which no longer exist" (index(missing, ",") ? "" : "s")
      if (get(r, "status") != "stale" || get(r, "stale") != reason) printf "STALE\t%s\t%s\n", r, reason
    } else if (get(r, "status") == "stale") printf "HEAL\t%s\n", r
  }
}
function codes(t,    out) { out = ""; while (match(t, /`[^`]+`/)) { out = out "|" substr(t, RSTART, RLENGTH); t = substr(t, RSTART + RLENGTH) } return out }
