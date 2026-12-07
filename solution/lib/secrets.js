'use strict';
// Secret scrubbing. Everything the plugin keeps between sessions goes through scrub() first.
// Two layers: well-known token shapes, and the literal values found in the project's own .env files.
const fs = require('fs');
const path = require('path');

const REDACTED = '[secret removed]';

const TOKEN_PATTERNS = [
  /-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)/g,
  /\bsk-(?:ant-)?[A-Za-z0-9_-]{16,}/g, // Anthropic / OpenAI style keys
  /\b(?:ghp|gho|ghs|ghu|ghr)_[A-Za-z0-9]{20,}/g, // GitHub tokens
  /\bgithub_pat_[A-Za-z0-9_]{20,}/g,
  /\bnpm_[A-Za-z0-9]{20,}/g,
  /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/g, // AWS access key ids
  /\bxox[abprs]-[A-Za-z0-9-]{8,}/g, // Slack
  /\bAIza[0-9A-Za-z_-]{30,}/g, // Google API keys
  /\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/g, // JWTs
  /\b(?:sk|pk|rk)_(?:live|test)_[A-Za-z0-9]{10,}/g, // Stripe
];

// Credentials inside a URL (user and password before the @): keep the scheme and host, drop the credentials.
const URL_CREDS = /\b([a-z][a-z0-9+.-]*:\/\/)[^\s/@:]+:[^\s/@]+@/gi;
// Authorization: Bearer xxx / Basic xxx
const AUTH_HEADER = /\b(Bearer|Basic|Token)\s+[A-Za-z0-9._~+/=-]{12,}/g;
// NAME=value where NAME looks secret-ish (API_KEY, DB_PASSWORD, ...).
const SECRET_ASSIGN =
  /\b([A-Za-z0-9_]*(?:SECRET|TOKEN|PASSWORD|PASSWD|PWD|API_?KEY|ACCESS_?KEY|PRIVATE_?KEY|CREDENTIALS?|AUTH)[A-Za-z0-9_]*)(\s*[:=]\s*)("[^"]*"|'[^']*'|[^\s'"`,;]+)/gi;
// Secrets written as prose: "the staging password is Tr0ub4dor&3", "db pass: hunter2hunter2".
// The value must look like a secret (quoted, or with a digit/symbol/mixed case, or long), so ordinary
// sentences such as "the token is stored in the vault" are left alone.
const PROSE_SECRET =
  /\b(pass(?:word|wd|phrase)?|pwd|secret|token|api[ _-]?key|access[ _-]?key|private[ _-]?key|client[ _-]?secret|credentials?|pin|otp|auth[ _-]?code)((?:\s+(?:word|value|string|code))?\s*(?:is|was|=|:|->|of|for \S+ is)\s*[:=]?\s*)("[^"]{3,}"|'[^']{3,}'|`[^`]{3,}`|[^\s,;.]{4,}[^\s,;]*)/gi;
const secretLike = (v) => /^["'`]/.test(v) || /[0-9!@#$%^&*_+=\-~]/.test(v) || (/[a-z]/.test(v) && /[A-Z]/.test(v)) || v.length >= 16;

// --password xxx / -p xxx style flags.
const SECRET_FLAG = /(--?(?:password|passwd|token|secret|api-key|apikey|key)[= ]+)("[^"]*"|'[^']*'|\S+)/gi;

function entropy(s) {
  const counts = {};
  for (const ch of s) counts[ch] = (counts[ch] || 0) + 1;
  let h = 0;
  for (const c of Object.values(counts)) {
    const p = c / s.length;
    h -= p * Math.log2(p);
  }
  return h;
}

// Long random-looking strings are treated as secrets even without a known prefix.
function looksRandom(tok) {
  if (tok.length < 28) return false;
  if (/^[0-9a-f]{7,40}$/i.test(tok)) return false; // git SHAs are fine
  if (/^[a-z]+(?:[-_/.][a-z]+)*$/i.test(tok)) return false; // long words / paths
  const classes = [/[a-z]/, /[A-Z]/, /[0-9]/].filter((r) => r.test(tok)).length;
  return classes >= 2 && entropy(tok) > 3.6;
}

// Values of secret-named variables in the environment Claude Code runs in (ANTHROPIC_API_KEY, GH_TOKEN...).
function processEnvSecrets() {
  const out = [];
  for (const [k, v] of Object.entries(process.env)) {
    if (!v || v.length < 8 || !/(KEY|TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|AUTH|COOKIE|SESSION)/i.test(k)) continue;
    if (/^(true|false|\d+|https?:\/\/[^@]*)$/i.test(v) || /^\//.test(v)) continue; // flags, numbers, plain URLs, paths
    out.push(v);
  }
  return out;
}

const envCache = new Map();
// Values from .env, .env.local, ... (not .env.example). Read only to know what to redact; never stored.
function envValues(root) {
  if (!root) return [];
  if (envCache.has(root)) return envCache.get(root);
  const values = new Set();
  let entries = [];
  try {
    entries = fs.readdirSync(root);
  } catch {
    /* no root */
  }
  for (const name of entries) {
    if (!/^\.env(\..+)?$/.test(name) || /\.(example|sample|template|dist)$/.test(name)) continue;
    let text = '';
    try {
      text = fs.readFileSync(path.join(root, name), 'utf8');
    } catch {
      continue;
    }
    for (const line of text.split(/\r?\n/)) {
      const m = line.match(/^\s*(?:export\s+)?[A-Za-z_][A-Za-z0-9_]*\s*=\s*(.*)$/);
      if (!m) continue;
      const v = m[1].trim().replace(/^(['"])(.*)\1$/, '$2');
      if (v.length < 6 || /^(true|false|null|localhost|development|production|test|\d+)$/i.test(v)) continue;
      values.add(v);
    }
  }
  const list = [...values].sort((a, b) => b.length - a.length);
  envCache.set(root, list);
  return list;
}

function scrub(text, root) {
  if (text == null) return text;
  let s = String(text);
  let found = false;
  const sub = (re, rep) => {
    s = s.replace(re, (...args) => {
      found = true;
      return typeof rep === 'function' ? rep(...args) : rep;
    });
  };
  for (const v of [...envValues(root), ...processEnvSecrets()].sort((a, b) => b.length - a.length)) {
    if (s.includes(v)) {
      found = true;
      s = s.split(v).join(REDACTED);
    }
  }
  for (const re of TOKEN_PATTERNS) sub(re, REDACTED);
  sub(URL_CREDS, (_m, scheme) => `${scheme}${REDACTED}@`);
  sub(AUTH_HEADER, (_m, kind) => `${kind} ${REDACTED}`);
  s = s.replace(SECRET_ASSIGN, (m, name, eq, value) => {
    if (value.includes(REDACTED)) return m;
    const bare = value.replace(/^(['"])(.*)\1$/, '$2');
    const quoted = bare !== value;
    // "Auth: we use OAuth" is prose, "API_KEY=abc123xyz" is a value.
    const valueLike = quoted ? bare.length >= 4 : bare.length >= 6 && !/^[a-z]+$/.test(bare);
    if (!valueLike || /^\$\{?[A-Z_]+\}?$/.test(bare) || /^<[^>]+>$/.test(bare)) return m;
    found = true;
    return `${name}${eq}${REDACTED}`;
  });
  sub(SECRET_FLAG, (_m, flag) => `${flag}${REDACTED}`);
  s = s.replace(PROSE_SECRET, (m, label, glue, value) => {
    if (value.includes(REDACTED) || !secretLike(value)) return m;
    found = true;
    return `${label}${glue}${REDACTED}`;
  });
  s = s.replace(/[A-Za-z0-9+/_=-]{28,}/g, (tok) => {
    if (!looksRandom(tok)) return tok;
    found = true;
    return REDACTED;
  });
  return found ? { text: s, found } : { text: s, found: false };
}

// Scrub every string in a JSON-ish value. Returns { value, found }.
function scrubDeep(value, root) {
  let found = false;
  const walk = (v) => {
    if (typeof v === 'string') {
      const r = scrub(v, root);
      if (r.found) found = true;
      return r.text;
    }
    if (Array.isArray(v)) return v.map(walk);
    if (v && typeof v === 'object') {
      const out = {};
      for (const [k, x] of Object.entries(v)) out[k] = walk(x);
      return out;
    }
    return v;
  };
  return { value: walk(value), found };
}

module.exports = { scrub, scrubDeep, REDACTED, looksRandom };
