# Input: active rule files. Output: the managed CLAUDE.md block (project-wide rules only), or nothing.
FNR == 1 { id = FILENAME; sub(/.*\//, "", id); sub(/\.rule$/, "", id); addid(id) }
{ loadline(id, $0) }
END {
  ng = 0; ns = 0
  for (i = 1; i <= NIDS; i++) { if (isglobal(IDS[i]) && get(IDS[i], "status") != "stale") G[++ng] = IDS[i]; else if (!isglobal(IDS[i])) ns++ }
  if (!ng && !ns) exit
  print BEGINM
  print "## Agreed in this project"
  for (i = 1; i <= ng; i++) {
    id = G[i]
    l = "- " dec(get(id, "text"))
    if (get(id, "why") != "") l = l " — " dec(get(id, "why"))
    meta = get(id, "by")
    if (get(id, "at") != "") meta = meta (meta ? ", " : "") substr(get(id, "at"), 1, 10)
    u = untillabel(id)
    if (u != "") meta = meta (meta ? "; " : "") "until " dec(u)
    meta = meta (meta ? "; " : "") id
    print l " _(" meta ")_"
  }
  if (ns) printf "- _%s%d rule%s only to certain folders, commands or topics, shown when work gets there (`.claude/memory/rules/`)._\n", (ng ? "Plus " : ""), ns, (ns > 1 ? "s that apply" : " that applies")
  print "<!-- never-say-it-twice:end -->"
}
