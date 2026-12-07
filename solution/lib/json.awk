# never-say-it-twice: a small JSON reader in portable awk (POSIX; works in macOS awk, mawk, gawk, busybox).
# Reads one JSON document on stdin and prints one line per value:   path<TAB>value
#   path   dot-joined keys, array items by index:  tool_input.edits.0.new_string
#   value  strings are unescaped, then re-escaped to stay on one line: \\ for \, \n for newline, \t for tab.
#          (printf '%b' turns such a value back into the original text.) Numbers, true/false/null as written.
# Empty objects/arrays print nothing. Invalid input prints what was read before the error.

function ws() {
  while (pos <= n) {
    c = substr(s, pos, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") pos++
    else break
  }
}

function emit(path, v) {
  printf "%s\t%s\n", path, v
}

function hexval(h,    i, d, x) {
  x = 0
  h = tolower(h)
  for (i = 1; i <= length(h); i++) {
    d = index("0123456789abcdef", substr(h, i, 1)) - 1
    if (d < 0) return -1
    x = x * 16 + d
  }
  return x
}

# Parse a string starting at the opening quote. Returns the one-line escaped value.
function str(    out, rest, e, ch, code) {
  pos++ # opening quote
  out = ""
  while (pos <= n) {
    rest = substr(s, pos)
    if (!match(rest, /["\\]/)) { pos = n + 1; return out rest }
    out = out substr(rest, 1, RSTART - 1)
    pos += RSTART - 1
    ch = substr(s, pos, 1)
    if (ch == "\"") { pos++; return out }
    e = substr(s, pos + 1, 1)
    pos += 2
    if (e == "n") out = out "\\n"
    else if (e == "t") out = out "\\t"
    else if (e == "r") out = out ""
    else if (e == "\\") out = out "\\\\"
    else if (e == "\"") out = out "\""
    else if (e == "/") out = out "/"
    else if (e == "b" || e == "f") out = out ""
    else if (e == "u") {
      code = hexval(substr(s, pos, 4))
      if (code >= 32 && code < 127) out = out sprintf("%c", code)
      else if (code == 10) out = out "\\n"
      else if (code == 9) out = out "\\t"
      else if (code >= 0 && code < 32) out = out ""
      else out = out "\\\\u" substr(s, pos, 4)
      pos += 4
    } else out = out e
  }
  return out
}

function val(path,    c, k, i, start) {
  ws()
  c = substr(s, pos, 1)
  if (c == "{") {
    pos++
    ws()
    if (substr(s, pos, 1) == "}") { pos++; return }
    while (pos <= n) {
      ws()
      if (substr(s, pos, 1) != "\"") { pos = n + 1; return }
      k = str()
      ws()
      pos++ # colon
      val(path == "" ? k : path "." k)
      ws()
      c = substr(s, pos, 1)
      pos++
      if (c != ",") return
    }
    return
  }
  if (c == "[") {
    pos++
    ws()
    if (substr(s, pos, 1) == "]") { pos++; return }
    i = 0
    while (pos <= n) {
      val(path == "" ? i : path "." i)
      i++
      ws()
      c = substr(s, pos, 1)
      pos++
      if (c != ",") return
    }
    return
  }
  if (c == "\"") { emit(path, str()); return }
  start = pos
  while (pos <= n && index(",}] \t\r\n", substr(s, pos, 1)) == 0) pos++
  emit(path, substr(s, start, pos - start))
}

{ s = s $0 "\n" }

END {
  n = length(s)
  pos = 1
  val("")
}
