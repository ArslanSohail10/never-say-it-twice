# Input: active rule files. Output (one-line encoded): the "list" view, project-wide rules first.
FNR == 1 { id = FILENAME; sub(/.*\//, "", id); sub(/\.rule$/, "", id); addid(id) }
{ loadline(id, $0) }
function stats(id,    b, l, s) {
  b = ""
  if (USAGE != "") { while ((getline l < USAGE) > 0) { split(l, p, "\t"); if (p[1] == id) s = p[2] + 0 } close(USAGE) }
  if (s) b = "shown " s "x"
  if (get(id, "violations") + 0) b = b (b ? ", " : "") "broken " get(id, "violations") "x"
  if (get(id, "replay") != "") b = b (b ? ", " : "") "replay: " get(id, "replay")
  return b ? " {" b "}" : ""
}
END {
  ng = 0; ns = 0
  for (i = 1; i <= NIDS; i++) if (isglobal(IDS[i])) G[++ng] = IDS[i]; else S[++ns] = IDS[i]
  if (ng) { print "Everywhere (" ng ", also in CLAUDE.md):"; for (i = 1; i <= ng; i++) print "  " describe(G[i], 1) stats(G[i]) }
  if (ns) { print "Only where they apply (" ns ", shown at the moment they matter):"; for (i = 1; i <= ns; i++) print "  " describe(S[i], 1) stats(S[i]) }
}
