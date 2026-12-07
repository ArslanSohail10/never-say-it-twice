# Exit 0 when any input word matches one of the globs listed in the file -v pf=..., else 1.
BEGIN { while ((getline l < pf) > 0) if (l != "") G[++n] = glob2re(l) }
{ for (i = 1; i <= n; i++) if ($0 ~ G[i]) { hit = 1; exit } }
END { exit !hit }
