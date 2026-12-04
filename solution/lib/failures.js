'use strict';
// Failed commands: what failed, how often, across how many sessions, and what worked instead.
// Stored per project in the plugin's local data folder (not in the repo), scrubbed of secrets.
const path = require('path');
const { projectDataDir, readJson, writeJson, nowIso, truncate } = require('./util');
const { scrub } = require('./secrets');

function file(root) {
  return path.join(projectDataDir(root), 'failures.json');
}

const WRAPPERS = new Set(['sudo', 'env', 'time', 'npx', 'bunx', 'exec', 'command']);

// The part of a command that identifies "the same thing": program + subcommand(s), without values.
function signature(cmd) {
  const first = String(cmd || '')
    .split(/&&|\|\||;|\|/)[0]
    .trim()
    .replace(/^(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)+/, ''); // leading VAR=value
  const words = first.split(/\s+/).filter(Boolean);
  const out = [];
  for (const w of words) {
    if (!out.length && WRAPPERS.has(w)) continue;
    if (/^-/.test(w) || /[=/\\"'$`]/.test(w) || /^\d/.test(w)) break;
    out.push(w);
    if (out.length === 3) break;
  }
  return out.join(' ') || words.slice(0, 1).join(' ');
}

function program(cmd) {
  return signature(cmd).split(' ')[0] || '';
}

// Tools that do the same job; a failure with one fixed by another is a lesson ("use pnpm, not npm").
const FAMILIES = [
  ['npm', 'pnpm', 'yarn', 'bun', 'npx', 'bunx', 'node', 'deno'],
  ['pip', 'pip3', 'poetry', 'uv', 'pipenv', 'python', 'python3', 'pytest', 'tox'],
  ['gradle', './gradlew', 'gradlew', 'mvn', './mvnw'],
  ['make', 'just', 'task', 'cmake'],
  ['docker', 'docker-compose', 'podman'],
  ['cargo', 'rustc'],
  ['go'],
  ['jest', 'vitest', 'mocha'],
  ['tsc', 'eslint', 'prettier', 'biome'],
];

function related(failedCmd, okCmd) {
  const a = signature(failedCmd);
  const b = signature(okCmd);
  if (!a || !b || a === b) return a === b && failedCmd.trim() !== okCmd.trim();
  const pa = a.split(' ')[0];
  const pb = b.split(' ')[0];
  if (pa === pb) return true;
  const fam = FAMILIES.find((f) => f.includes(pa));
  if (fam && fam.includes(pb)) return true;
  // Same verb on another tool: "npm test" vs "make test".
  const va = a.split(' ').slice(1);
  const vb = b.split(' ').slice(1);
  return va.length > 0 && va.some((w) => vb.includes(w));
}

function errorHead(err, root) {
  const lines = String(err || '')
    .split('\n')
    .map((l) => l.trim())
    .filter((l) => l && !/^Exit code \d+$/.test(l));
  const interesting = lines.find((l) => /error|not found|cannot|can't|failed|denied|missing|no such|unknown|invalid/i.test(l)) || lines[0] || '';
  return truncate(scrub(interesting, root).text, 160);
}

function load(root) {
  return readJson(file(root), { commands: {} });
}

function record(root, sessionId, cmd, err) {
  const db = load(root);
  const sig = signature(cmd);
  if (!sig) return null;
  const e = db.commands[sig] || { count: 0, sessions: [], example: '', error: '', fix: null };
  e.count += 1;
  if (!e.sessions.includes(sessionId)) e.sessions = [...e.sessions, sessionId].slice(-6);
  e.example = truncate(scrub(cmd, root).text, 140);
  e.error = errorHead(err, root);
  e.last = nowIso();
  db.commands[sig] = e;
  writeJson(file(root), db);
  return { sig, entry: e };
}

function recordFix(root, failedCmd, okCmd) {
  const db = load(root);
  const sig = signature(failedCmd);
  const e = db.commands[sig];
  if (!e) return null;
  e.fix = truncate(scrub(okCmd, root).text, 140);
  writeJson(file(root), db);
  return e;
}

function lookup(root, cmd) {
  const db = load(root);
  return db.commands[signature(cmd)] || null;
}

module.exports = { signature, program, related, errorHead, record, recordFix, lookup, load };
