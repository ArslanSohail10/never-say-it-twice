# Overlap check for a new rule's text (env NSIT_NEW, one-line encoded). Inputs: active rule files, then the
# person's CLAUDE.md lines file ("n<TAB>text", given last as -v HUMAN=path). -v SKIP="R2 R5" ignores rules.
# Output lines:  R<TAB>id<TAB>sim<TAB>contradicts(0/1)<TAB>description   and   L<TAB>n<TAB>sim<TAB>text
FNR == 1 { id = FILENAME; sub(/.*\//, "", id); sub(/\.rule$/, "", id); addid(id) }
{ loadline(id, $0) }
function isrule(t) { return t ~ /^[ \t]*([-*+]|[0-9]+\.)[ \t]+[^ \t]/ }
function clean(t) { sub(/^[ \t]*([-*+]|[0-9]+\.)[ \t]+/, "", t); return t }
END {
  newt = dec(ENVIRON["NSIT_NEW"])
  for (i = 1; i <= NIDS; i++) {
    r = IDS[i]
    if (index(" " SKIP " ", " " r " ")) continue
    a = similarity(newt, dec(get(r, "text")))
    b = similarity(newt, dec(get(r, "text")) " " dec(get(r, "why")))
    s = a > b ? a : b
    if (s >= 0.5) printf "R\t%s\t%.2f\t%d\t%s\n", r, s, (polarity(newt) != polarity(dec(get(r, "text")))), describe(r, 1)
  }
  if (HUMAN != "") {
    while ((getline line < HUMAN) > 0) {
      n = substr(line, 1, index(line, "\t") - 1)
      t = substr(line, index(line, "\t") + 1)
      if (!isrule(t)) continue
      s = similarity(newt, clean(t))
      if (s >= 0.5) printf "L\t%s\t%.2f\t%s\n", n, s, t
    }
  }
}
