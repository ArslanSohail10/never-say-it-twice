# never-say-it-twice: shared awk functions (portable awk: macOS awk, mawk, gawk, busybox).
# Text values are kept "one-line encoded" everywhere: \\ for a backslash, \n for a newline, \t for a tab.

# ---------- encoding ----------
function dec(v) {
  gsub(/\\\\/, "\001", v)
  gsub(/\\n/, "\n", v)
  gsub(/\\t/, "\t", v)
  gsub(/\001/, "\\", v)
  return v
}
function enc(v) {
  gsub(/\\/, "\\\\", v)
  gsub(/\n/, "\\n", v)
  gsub(/\t/, "\\t", v)
  gsub(/\r/, "", v)
  return v
}
# A one-line encoded value as a JSON string body (the encodings agree; only quotes and controls differ).
function jenc(v) {
  gsub(/"/, "\\\"", v)
  gsub(/[\001-\010\013-\037]/, "", v)
  return v
}
function trunc(v, n) {
  gsub(/[ \t\n]+/, " ", v)
  sub(/^ /, "", v)
  sub(/ $/, "", v)
  return length(v) > n ? substr(v, 1, n - 1) "…" : v
}

# ---------- globs ----------
# gitignore-flavoured: ** any depth, * within a folder, ? one char, {a,b}. A pattern without "/" matches at
# any depth; a plain folder ("src/legacy") matches everything inside it.
function g2re_part(g,    out, i, c, n2) {
  out = ""
  n2 = length(g)
  for (i = 1; i <= n2; i++) {
    c = substr(g, i, 1)
    if (c == "*") {
      if (substr(g, i + 1, 1) == "*") {
        if (substr(g, i + 2, 1) == "/") { out = out "(.*/)?"; i += 2 }
        else { out = out ".*"; i++ }
      } else out = out "[^/]*"
    } else if (c == "?") out = out "[^/]"
    else if (index(".+^$()|[]\\", c)) out = out "\\" c
    else out = out c
  }
  return out
}
function glob2re(g,    magic, last, re, i, j, alts, k, na, a, slash) {
  sub(/^\.\//, "", g)
  sub(/^\//, "", g)
  slash = (index(g, "/") > 0)
  magic = (g ~ /[*?{]/)
  last = g
  sub(/.*\//, "", last)
  if (g ~ /\/$/) g = g "**"
  else if (!magic && last !~ /\.[A-Za-z0-9]+$/) g = g "{,/**}"
  re = ""
  while ((i = index(g, "{")) > 0) {
    j = index(substr(g, i), "}")
    if (j == 0) break
    re = re g2re_part(substr(g, 1, i - 1))
    na = split(substr(g, i + 1, j - 2), a, ",")
    alts = ""
    for (k = 1; k <= na; k++) alts = alts (k > 1 ? "|" : "") g2re_part(a[k])
    re = re "(" alts ")"
    g = substr(g, i + j)
  }
  re = re g2re_part(g)
  return (slash ? "^" : "^(.*/)?") re "$"
}
function globmatch(g, p) {
  if (p == "") return 0
  return p ~ glob2re(g)
}
# The literal folder part of a glob ("src/api/**" -> "src/api").
function globstem(g,    n3, parts, i, out) {
  sub(/^\.\//, "", g)
  n3 = split(g, parts, "/")
  out = ""
  for (i = 1; i <= n3; i++) {
    if (parts[i] ~ /[*?{]/) break
    out = out (out == "" ? "" : "/") parts[i]
  }
  return out
}

# ---------- words, similarity, polarity ----------
function stopinit(    w, i, n4) {
  n4 = split("the a an and or but to of in on at for with from by as is are be was were been being it its this that these those we you our your i me my they them their he she his her do does did done have has had will would should could can may might must shall not no yes all any some each every when where which who whom what why how than then there here so too very just only also into onto over under about after before again once more most other such own same via per please always make sure use using used file files code project", w, " ")
  for (i = 1; i <= n4; i++) STOP[w[i]] = 1
  STOPOK = 1
}
function stem(w) {
  if (length(w) > 5 && w ~ /ing$/) return substr(w, 1, length(w) - 3)
  if (length(w) > 4 && w ~ /ed$/) return substr(w, 1, length(w) - 2)
  if (length(w) > 3 && w ~ /es$/) return substr(w, 1, length(w) - 2)
  if (length(w) > 3 && w ~ /s$/) return substr(w, 1, length(w) - 1)
  return w
}
# Fills SET (cleared first) with the content words of t; returns how many.
function tokens(t, SET,    w, n5, i, x, k, parts, np, j) {
  if (!STOPOK) stopinit()
  for (k in SET) delete SET[k]
  t = tolower(t)
  gsub(/[`'"]/, " ", t)
  gsub(/[^a-z0-9_.@\/-]+/, " ", t)
  n5 = split(t, w, " ")
  x = 0
  for (i = 1; i <= n5; i++) {
    np = split(w[i], parts, "/")
    if (np > 1) { parts[np + 1] = w[i]; np++ }
    for (j = 1; j <= np; j++) {
      k = parts[j]
      gsub(/^[.\/-]+|[.\/-]+$/, "", k)
      if (length(k) < 2 || (k in STOP)) continue
      k = stem(k)
      if (!(k in SET)) { SET[k] = 1; x++ }
    }
  }
  return x
}
function similarity(a, b,    A, B, na2, nb, k, inter) {
  na2 = tokens(a, A)
  nb = tokens(b, B)
  if (!na2 || !nb) return 0
  inter = 0
  for (k in A) if (k in B) inter++
  return 2 * inter / (na2 + nb)
}
function polarity(t) {
  return (tolower(t) ~ /(^|[^a-z])(never|don'?t|do not|avoid|no longer|stop|not|without|instead of|forbid|forbidden|must not|shouldn'?t)([^a-z]|$)/) ? -1 : 1
}

# ---------- secrets ----------
# Literal secret values (from the project's .env files and secret-named environment variables) are passed
# in a file, one per line, via -v SECRETS=path. Everything kept goes through scrub().
function loadsecrets(    line) {
  NSEC = 0
  if (SECRETS == "") { SECOK = 1; return }
  while ((getline line < SECRETS) > 0) if (length(line) >= 6) SEC[++NSEC] = line
  close(SECRETS)
  SECOK = 1
}
function entropy(t,    i, c, cnt, h, p, k, n6) {
  n6 = length(t)
  for (k in cnt) delete cnt[k]
  for (i = 1; i <= n6; i++) cnt[substr(t, i, 1)]++
  h = 0
  for (k in cnt) { p = cnt[k] / n6; h -= p * log(p) / log(2) }
  return h
}
function randomish(t,    cl) {
  if (length(t) < 28) return 0
  if (t ~ /^[0-9a-fA-F]+$/ && length(t) <= 40) return 0
  if (t ~ /^[A-Za-z]+([-_\/.][A-Za-z]+)*$/) return 0
  cl = (t ~ /[a-z]/) + (t ~ /[A-Z]/) + (t ~ /[0-9]/)
  return cl >= 2 && entropy(t) > 3.6
}
function secretlike(v) {
  return v ~ /^["'`]/ || v ~ /[0-9!@#$%^&*_+=~-]/ || (v ~ /[a-z]/ && v ~ /[A-Z]/) || length(v) >= 16
}
function scrub(t,    i, out, p, re, m, label, val, pre, rest, w, nw, k) {
  if (!SECOK) loadsecrets()
  for (i = 1; i <= NSEC; i++) {
    while ((p = index(t, SEC[i])) > 0) {
      t = substr(t, 1, p - 1) "[secret removed]" substr(t, p + length(SEC[i]))
      SCRUBBED = 1
    }
  }
  # Private keys, known token shapes.
  t = gsubc(t, "-----BEGIN [A-Z ]*PRIVATE KEY-----.*")
  t = gsubc(t, "sk-(ant-)?" atl("[A-Za-z0-9_-]", 16))
  t = gsubc(t, "(ghp|gho|ghs|ghu|ghr)_" atl("[A-Za-z0-9]", 20))
  t = gsubc(t, "github_pat_" atl("[A-Za-z0-9_]", 20))
  t = gsubc(t, "npm_" atl("[A-Za-z0-9]", 20))
  t = gsubc(t, "(AKIA|ASIA)" atl("[0-9A-Z]", 16))
  t = gsubc(t, "xox[abprs]-" atl("[A-Za-z0-9-]", 8))
  t = gsubc(t, "AIza" atl("[0-9A-Za-z_-]", 30))
  t = gsubc(t, "eyJ" atl("[A-Za-z0-9_-]", 8) "\\." atl("[A-Za-z0-9_-]", 8) "\\." atl("[A-Za-z0-9_-]", 8))
  t = gsubc(t, "(sk|pk|rk)_(live|test)_" atl("[A-Za-z0-9]", 10))
  # Labelled values: keep the label, drop the value.
  t = labelled(t, "[a-zA-Z][a-zA-Z0-9+.-]*://[^ /@:]+:[^ /@]+@", "://", "url")
  t = labelled(t, "(Bearer|Basic|Token) +" atl("[A-Za-z0-9._~+/=-]", 12), " ", "auth")
  t = labelled(t, "[A-Za-z0-9_]*([Ss][Ee][Cc][Rr][Ee][Tt]|[Tt][Oo][Kk][Ee][Nn]|[Pp][Aa][Ss][Ss][Ww][Oo]?[Rr][Dd]|[Pp][Ww][Dd]|[Aa][Pp][Ii]_?[Kk][Ee][Yy]|[Aa][Cc][Cc][Ee][Ss][Ss]_?[Kk][Ee][Yy]|[Pp][Rr][Ii][Vv][Aa][Tt][Ee]_?[Kk][Ee][Yy]|[Cc][Rr][Ee][Dd][Ee][Nn][Tt][Ii][Aa][Ll][Ss]?|AUTH)[A-Za-z0-9_]* *[:=] *(\"[^\"]*\"|'[^']*'|[^ '\"`,;]+)", "=:", "assign")
  t = labelled(t, "--?(password|passwd|token|secret|api-key|apikey|key)[= ]+(\"[^\"]*\"|'[^']*'|[^ ]+)", "= ", "flag")
  t = labelled(t, "([Pp]ass(word|wd|phrase)?|[Pp][Ww][Dd]|[Ss]ecret|[Tt]oken|[Aa][Pp][Ii][ _-]?[Kk]ey|[Aa]ccess[ _-]?[Kk]ey|[Pp]rivate[ _-]?[Kk]ey|[Cc]lient[ _-]?[Ss]ecret|[Cc]redentials?|PIN|[Pp]in|OTP|[Aa]uth[ _-]?[Cc]ode)( +(word|value|string|code))? *(is|was|=|:|->|of) *[:=]? *(\"[^\"][^\"][^\"]+\"|'[^'][^'][^']+'|[^ ,;.][^ ,;.][^ ,;.][^ ,;.][^ ,;]*)", "", "prose")
  # Long random-looking strings.
  out = ""
  while (match(t, /[A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-][A-Za-z0-9+\/_=-]+/)) {
    m = substr(t, RSTART, RLENGTH)
    out = out substr(t, 1, RSTART - 1) (randomish(m) ? "[secret removed]" : m)
    if (randomish(m)) SCRUBBED = 1
    t = substr(t, RSTART + RLENGTH)
  }
  return out t
}
# cls repeated at least n times, without regex intervals (not portable across awks).
function atl(cls, n,    out, i) {
  out = ""
  for (i = 1; i <= n; i++) out = out cls
  return out cls "*"
}
function gsubc(t, re,    out) {
  out = ""
  while (match(t, re)) {
    out = out substr(t, 1, RSTART - 1) "[secret removed]"
    t = substr(t, RSTART + RLENGTH)
    SCRUBBED = 1
  }
  return out t
}
# kind: url (keep scheme), auth (keep word), assign/flag (keep name and separator), prose (keep label if
# the value looks like a secret).
function labelled(t, re, seps, kind,    out, m, cut, i, v, lab) {
  out = ""
  while (match(t, re)) {
    m = substr(t, RSTART, RLENGTH)
    out = out substr(t, 1, RSTART - 1)
    t = substr(t, RSTART + RLENGTH)
    if (index(m, "[secret removed]")) { out = out m; continue }
    if (kind == "url") { cut = index(m, "://") + 2; out = out substr(m, 1, cut) "[secret removed]@"; SCRUBBED = 1; continue }
    if (kind == "auth") { cut = index(m, " "); out = out substr(m, 1, cut) "[secret removed]"; SCRUBBED = 1; continue }
    if (kind == "assign" || kind == "flag") {
      cut = 0
      for (i = 1; i <= length(m); i++) if (index(seps, substr(m, i, 1))) { cut = i; break }
      while (cut < length(m) && substr(m, cut + 1, 1) ~ /[ :=]/) cut++
      v = substr(m, cut + 1)
      lab = substr(m, 1, cut)
      if (kind == "assign") {
        gsub(/^["']|["']$/, "", v)
        if (!(m ~ /["']$/ ? length(v) >= 4 : (length(v) >= 6 && v !~ /^[a-z]+$/)) || v ~ /^\$\{?[A-Z_]+\}?$/ || v ~ /^<[^>]+>$/) { out = out m; continue }
      }
      out = out lab "[secret removed]"
      SCRUBBED = 1
      continue
    }
    # prose: label, glue, value
    if (match(m, /(is|was|=|:|->|of) *[:=]? */)) {
      lab = substr(m, 1, RSTART + RLENGTH - 1)
      v = substr(m, RSTART + RLENGTH)
      if (secretlike(v)) { out = out lab "[secret removed]"; SCRUBBED = 1; continue }
    }
    out = out m
  }
  return out t
}

# ---------- rules ----------
# Rule files are "key: value" lines. Lists repeat the key. Loaded into:
#   RV[id, key]  first value      RL[id, key, i] / RN[id, key]  every value
#   IDS[1..NIDS] in numeric order
function loadline(id, line,    p, k, v) {
  p = index(line, ": ")
  if (!p) return
  k = substr(line, 1, p - 1)
  v = substr(line, p + 2)
  if (!((id, k) in RV)) RV[id, k] = v
  RL[id, k, ++RN[id, k]] = v
}
function addid(id,    i, j, num) {
  num = substr(id, 2) + 0
  for (i = NIDS; i >= 1 && (substr(IDS[i], 2) + 0) > num; i--) IDS[i + 1] = IDS[i]
  IDS[i + 1] = id
  NIDS++
}
function get(id, k) { return ((id, k) in RV) ? RV[id, k] : "" }
function cnt(id, k) { return ((id, k) in RN) ? RN[id, k] : 0 }
function isglobal(id) { return !cnt(id, "path") && !cnt(id, "command") && !cnt(id, "keyword") }
function hascheck(id) { return cnt(id, "forbid_path") + cnt(id, "forbid_command") + cnt(id, "forbid_content") > 0 }
function joinlist(id, k, sep,    i, out) {
  out = ""
  for (i = 1; i <= cnt(id, k); i++) out = out (i > 1 ? sep : "") RL[id, k, i]
  return out
}
function scopelabel(id,    parts) {
  parts = ""
  if (cnt(id, "path")) parts = joinlist(id, "path", ", ")
  if (cnt(id, "command")) parts = parts (parts ? "; " : "") "commands /" joinlist(id, "command", "/, /") "/"
  if (cnt(id, "keyword")) parts = parts (parts ? "; " : "") "topics: " joinlist(id, "keyword", ", ")
  return parts == "" ? "everywhere" : parts
}
function untillabel(id,    b) {
  b = ""
  if (get(id, "until") != "") b = get(id, "until")
  if (get(id, "until_branch") != "" && index(b, get(id, "until_branch")) == 0) b = b (b ? " / " : "") "branch " get(id, "until_branch") " merged"
  if (get(id, "until_date") != "") b = b (b ? " / " : "") get(id, "until_date")
  if (get(id, "until_exists") != "") b = b (b ? " / " : "") get(id, "until_exists") " exists"
  if (get(id, "until_missing") != "") b = b (b ? " / " : "") get(id, "until_missing") " is gone"
  if (get(id, "until_commit") != "") b = b (b ? " / " : "") "a commit mentions \"" get(id, "until_commit") "\""
  return b
}
# One readable line per rule.
function describe(id, withscope,    s, meta, u) {
  s = id ": " get(id, "text")
  if (get(id, "why") != "") s = s " — why: " get(id, "why")
  meta = get(id, "by")
  if (get(id, "at") != "") meta = meta (meta ? ", " : "") substr(get(id, "at"), 1, 10)
  if (meta != "") s = s " (" meta ")"
  u = untillabel(id)
  if (u != "") s = s " [until " u "]"
  if (withscope && !isglobal(id)) s = s " [applies to " scopelabel(id) "]"
  if (get(id, "level") == "block" && hascheck(id)) s = s " [enforced: blocked]"
  if (cnt(id, "backed_by")) s = s " [checked by: " joinlist(id, "backed_by", "; ") "]"
  if (get(id, "status") == "stale") s = s " [POSSIBLY OUTDATED: " get(id, "stale") "]"
  return s
}
# Loads every *.rule file given as input; call from the main rule: { if (FNR == 1) curid = ...; loadline(...) }
