# Input: rule files (active, then ended). Output: {"rules":[...],"ended":[...]} JSON, for tools and tests.
FNR == 1 { id = FILENAME; sub(/.*\//, "", id); sub(/\.rule$/, "", id); addid(id); ENDED_[id] = (FILENAME ~ /\/ended\//) }
{ loadline(id, $0) }
function js(v) { return "\"" jenc(v) "\"" }
# Regexes are stored as written (not one-line encoded), so their backslashes need encoding first.
function arr(id, k,    i, o, v) { o = ""; for (i = 1; i <= cnt(id, k); i++) { v = RL[id, k, i]; if (k ~ /^(command|forbid_command|forbid_content)$/) v = enc(v); o = o (i > 1 ? "," : "") js(v) } return "[" o "]" }
function one(id,    o, u, k, keys, n, i) {
  o = "{\"id\":" js(id) ",\"text\":" js(get(id, "text")) ",\"why\":" js(get(id, "why")) ",\"by\":" js(get(id, "by")) ",\"at\":" js(get(id, "at"))
  o = o ",\"kind\":" js(get(id, "kind")) ",\"status\":" js(get(id, "status"))
  o = o ",\"scope\":{\"paths\":" arr(id, "path") ",\"commands\":" arr(id, "command") ",\"keywords\":" arr(id, "keyword") "}"
  u = ""
  n = split("until:text until_branch:branch_merged until_date:date until_exists:path_exists until_missing:path_missing until_commit:commit_grep until_tip:_tip until_start_tip:_start_tip until_base:_base", keys, " ")
  for (i = 1; i <= n; i++) { split(keys[i], kk, ":"); if (get(id, kk[1]) != "") u = u (u ? "," : "") js(kk[2]) ":" js(get(id, kk[1])) }
  o = o ",\"until\":" (u ? "{" u "}" : "null")
  o = o ",\"enforce\":{\"level\":" js(get(id, "level") ? get(id, "level") : "remind") ",\"forbid_paths\":" arr(id, "forbid_path") ",\"forbid_commands\":" arr(id, "forbid_command") ",\"forbid_content\":" arr(id, "forbid_content") "}"
  o = o ",\"stats\":{\"violations\":" (get(id, "violations") + 0) "}"
  o = o ",\"backed_by\":" arr(id, "backed_by") ",\"anchors\":" arr(id, "anchor")
  if (get(id, "replay") != "") { split(get(id, "replay"), rp, ": "); o = o ",\"replay\":{\"verdict\":" js(rp[1]) ",\"detail\":" js(substr(get(id, "replay"), length(rp[1]) + 3)) "}" }
  if (get(id, "stale") != "") o = o ",\"stale_reason\":" js(get(id, "stale"))
  if (get(id, "ended_reason") != "") o = o ",\"ended_reason\":" js(get(id, "ended_reason")) ",\"ended_at\":" js(get(id, "ended_at"))
  return o "}"
}
END {
  a = ""; e = ""
  for (i = 1; i <= NIDS; i++) if (ENDED_[IDS[i]]) e = e (e ? "," : "") one(IDS[i]); else a = a (a ? "," : "") one(IDS[i])
  print "{\"rules\":[" a "],\"archive\":[" e "]}"
}
