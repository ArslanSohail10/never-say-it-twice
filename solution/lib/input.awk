# Turns the JSON Claude passes to `remember` / `update` (already parsed by json.awk into path<TAB>value lines)
# into rule-file lines. Text is scrubbed of secrets; regexes are kept as written (decoded) for the shell to
# check. Lines starting with "@" are instructions for the command, not rule content:
#   @replaces: R2   @replace_line: <CLAUDE.md line>   @new: 1   @secret: 1   @set: <key>  (key was given)
BEGIN {
  FS = "\t"
  M["text"] = "text"; M["why"] = "why"; M["by"] = "by"; M["kind"] = "kind"
  M["scope.paths"] = "path"; M["scope.commands"] = "command"; M["scope.keywords"] = "keyword"
  M["until.text"] = "until"; M["until.branch_merged"] = "until_branch"; M["until.date"] = "until_date"
  M["until.path_exists"] = "until_exists"; M["until.path_missing"] = "until_missing"; M["until.commit_grep"] = "until_commit"
  M["enforce.level"] = "level"; M["enforce.forbid_paths"] = "forbid_path"; M["enforce.forbid_commands"] = "forbid_command"
  M["enforce.forbid_content"] = "forbid_content"; M["backed_by"] = "backed_by"; M["source"] = "source"
  REGEX["command"] = 1; REGEX["forbid_command"] = 1; REGEX["forbid_content"] = 1
  LIMIT["text"] = 300; LIMIT["why"] = 300; LIMIT["by"] = 60; LIMIT["until"] = 200; LIMIT["backed_by"] = 120
}
{
  key = $1
  v = substr($0, length($1) + 2)
  base = key
  sub(/\.[0-9]+$/, "", base)
  if (base == "replaces") { print "@replaces: " toupper(v); next }
  if (base == "replaces_claude_md_line") { print "@replace_line: " v; next }
  if (key == "new_despite_similar") { if (v == "true") print "@new: 1"; next }
  if (key == "until" && v == "null") { print "@set: until_all"; next }
  if (!(base in M)) next
  k = M[base]
  if (v == "" || v == "null") { print "@set: " k; next }
  if (k in REGEX) { v = dec(v); gsub(/\n/, " ", v) }
  else {
    v = scrub(v)
    if (k in LIMIT) v = trunc(dec(v), LIMIT[k])
    v = enc(v)
  }
  if (k == "keyword") v = tolower(v)
  if (k == "kind" && v !~ /^(decision|convention|constraint|lesson|temporary)$/) v = "decision"
  if (k == "level" && v != "block") v = "remind"
  print "@set: " k
  print k ": " v
}
END { if (SCRUBBED) print "@secret: 1" }
