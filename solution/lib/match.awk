# Which rules does a moment touch?   Input: active rule files.
#   -v MODE=prompt  -v TEXT=<file with the message>      -> M<TAB>id (scoped rules it mentions)
#                                                          U<TAB>id (rules with an end condition sharing a word)
#                                                          A<TAB>id<TAB>score / E... (recall: kept and ended)
#   -v MODE=bash    -v TEXT=<file with the command>      -> V<TAB>id (forbidden command)  C<TAB>id (scoped to it)
#   -v MODE=edit    -v REL=<path> -v TEXT=<added text file> -v OLD=<old text file>
#                                                          -> V<TAB>id<TAB>what   S<TAB>id (scoped to this path)
#   -v MODE=path    -v REL=<path>                         -> S<TAB>id
FNR == 1 { id = FILENAME; sub(/.*\//, "", id); sub(/\.rule$/, "", id); addid(id); ISEND[id] = (FILENAME ~ /\/ended\//) }
{ loadline(id, $0) }
function slurp(f,    l, s) { s = ""; if (f == "") return ""; while ((getline l < f) > 0) s = s l "\n"; close(f); return s }
# How many lines of s match re (line by line, so ^ and $ work as people expect).
function count(re, s,    n, L, i, m) { m = split(s, L, "\n"); n = 0; for (i = 1; i <= m; i++) if (L[i] ~ re) n++; return n }
END {
  t = slurp(TEXT)
  if (MODE == "prompt") {
    lt = tolower(t)
    tokens(t, PT)
    for (i = 1; i <= NIDS; i++) {
      r = IDS[i]
      if (ISEND[r]) continue
      hit = 0
      if (!isglobal(r)) {
        for (j = 1; j <= cnt(r, "keyword"); j++) if (index(lt, tolower(dec(RL[r, "keyword", j])))) hit = 1
        for (j = 1; j <= cnt(r, "path"); j++) {
          st = tolower(globstem(RL[r, "path", j])); b = st; sub(/.*\//, "", b); sub(/\.[a-z0-9]+$/, "", b)
          if (st != "" && index(lt, st)) hit = 1
          if (length(b) > 3 && (b in PT)) hit = 1
          s = t
          while (match(s, /[A-Za-z0-9_.\/-]+\.[a-z0-9]+|[A-Za-z0-9_-]+\/[A-Za-z0-9_.\/-]+/)) { w = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH); if (globmatch(RL[r, "path", j], w)) hit = 1 }
        }
        if (hit) print "M\t" r
      }
      if (get(r, "until") get(r, "until_branch") get(r, "until_date") get(r, "until_exists") get(r, "until_missing") get(r, "until_commit") != "" || get(r, "kind") == "temporary") {
        tokens(dec(untillabel(r) " " get(r, "text")), UT)
        for (k in UT) if (k in PT) { print "U\t" r; break }
      }
    }
    for (i = 1; i <= NIDS; i++) {
      r = IDS[i]
      tokens(dec(get(r, "text") " " get(r, "why") " " scopelabel(r) " " untillabel(r)), RT)
      sc = 0
      for (k in RT) if (k in PT) sc++
      if (sc) printf "%s\t%s\t%d\n", (ISEND[r] ? "E" : "A"), r, sc
    }
    exit
  }
  if (MODE == "bash") {
    sub(/\n$/, "", t)
    for (i = 1; i <= NIDS; i++) {
      r = IDS[i]
      if (get(r, "status") == "stale") continue
      for (j = 1; j <= cnt(r, "forbid_command"); j++) if (t ~ RL[r, "forbid_command", j]) { print "V\t" r; break }
      for (j = 1; j <= cnt(r, "command"); j++) if (t ~ RL[r, "command", j]) { print "C\t" r; break }
    }
    exit
  }
  old = slurp(OLD)
  for (i = 1; i <= NIDS; i++) {
    r = IDS[i]
    inscope = 0
    for (j = 1; j <= cnt(r, "path"); j++) if (globmatch(RL[r, "path", j], REL)) inscope = 1
    if (inscope) print "S\t" r
    if (MODE != "edit" || get(r, "status") == "stale") continue
    for (j = 1; j <= cnt(r, "forbid_path"); j++) if (globmatch(RL[r, "forbid_path", j], REL)) { printf "V\t%s\tedited %s\n", r, REL; break }
    if (cnt(r, "path") && !inscope) continue
    for (j = 1; j <= cnt(r, "forbid_content"); j++) {
      re = RL[r, "forbid_content", j]
      if (count(re, t) > count(re, old)) { printf "V\t%s\twrote /%s/ in %s\n", r, re, REL; break }
    }
  }
}
