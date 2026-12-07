'use strict';
// Small shared helpers: paths, JSON files, git, dates. No dependencies beyond Node itself.
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const { execFileSync } = require('child_process');

const PLUGIN_ROOT = path.resolve(__dirname, '..');
const CLI = path.join(PLUGIN_ROOT, 'scripts', 'nsit.js');

// Hooks get CLAUDE_PROJECT_DIR from Claude Code. The CLI runs in Claude's shell, which gets NSIT_PROJECT
// from the SessionStart hook; failing that, the nearest folder up that already has a memory or CLAUDE.md.
function projectRoot(cwd) {
  const env = process.env.CLAUDE_PROJECT_DIR || process.env.NSIT_PROJECT;
  if (env) return path.resolve(env);
  const start = path.resolve(cwd || process.cwd());
  const top = git(start, ['rev-parse', '--show-toplevel']);
  for (let dir = start; ; dir = path.dirname(dir)) {
    if (fs.existsSync(path.join(dir, '.claude', 'memory', 'rules.json')) || fs.existsSync(path.join(dir, 'CLAUDE.md'))) return dir;
    if ((top && path.resolve(dir) === path.resolve(top)) || path.dirname(dir) === dir) break;
  }
  return top ? path.resolve(top) : start;
}

// Local, per-machine state (session bookkeeping, failure counts). Never committed.
function dataDir() {
  const base =
    process.env.CLAUDE_PLUGIN_DATA || process.env.NSIT_DATA || path.join(os.homedir(), '.cache', 'never-say-it-twice');
  fs.mkdirSync(base, { recursive: true });
  return base;
}

function projectDataDir(root) {
  const id = crypto.createHash('sha1').update(root).digest('hex').slice(0, 12);
  const dir = path.join(dataDir(), 'projects', id);
  fs.mkdirSync(dir, { recursive: true });
  return dir;
}

function readJson(file, fallback) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch {
    return fallback;
  }
}

// Write atomically so a hook killed mid-write never leaves half a file.
function writeJson(file, value) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(value, null, 2) + '\n');
  fs.renameSync(tmp, file);
}

function git(root, args, { timeout = 4000 } = {}) {
  try {
    return execFileSync('git', args, {
      cwd: root,
      encoding: 'utf8',
      timeout,
      stdio: ['ignore', 'pipe', 'ignore'],
    }).trim();
  } catch {
    return null;
  }
}

function isGitRepo(root) {
  return git(root, ['rev-parse', '--is-inside-work-tree']) === 'true';
}

// A small cross-process lock (one per project) so two sessions, or a background replay, never overwrite
// each other's changes to the memory. A lock older than 15 s is treated as abandoned.
function withLock(root, fn) {
  const dir = path.join(projectDataDir(root), 'lock');
  const deadline = Date.now() + 5000;
  for (;;) {
    try {
      fs.mkdirSync(dir);
      break;
    } catch {
      try {
        if (Date.now() - fs.statSync(dir).mtimeMs > 15000) {
          fs.rmSync(dir, { recursive: true, force: true });
          continue;
        }
      } catch {
        continue;
      }
      if (Date.now() > deadline) break; // never hang Claude Code: go ahead without the lock
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 40);
    }
  }
  try {
    return fn();
  } finally {
    try {
      fs.rmSync(dir, { recursive: true, force: true });
    } catch {
      /* ignore */
    }
  }
}

function today() {
  return new Date().toISOString().slice(0, 10);
}

function nowIso() {
  return new Date().toISOString().replace(/\.\d+Z$/, 'Z');
}

function whoAmI(root) {
  return git(root, ['config', 'user.name']) || process.env.USER || os.userInfo().username || 'unknown';
}

function relPath(root, p) {
  if (!p) return null;
  const abs = path.isAbsolute(p) ? p : path.join(root, p);
  const rel = path.relative(root, abs).split(path.sep).join('/');
  if (!rel || rel.startsWith('..')) return null;
  return rel;
}

function readStdin() {
  try {
    return fs.readFileSync(0, 'utf8');
  } catch {
    return '';
  }
}

function truncate(s, n) {
  s = String(s || '').replace(/\s+/g, ' ').trim();
  return s.length > n ? s.slice(0, n - 1) + '…' : s;
}

function shellQuote(s) {
  return `'${String(s).replace(/'/g, `'\\''`)}'`;
}

function cliCmd() {
  return `node "${CLI}"`;
}

module.exports = {
  PLUGIN_ROOT,
  CLI,
  projectRoot,
  dataDir,
  projectDataDir,
  readJson,
  writeJson,
  git,
  isGitRepo,
  withLock,
  today,
  nowIso,
  whoAmI,
  relPath,
  readStdin,
  truncate,
  shellQuote,
  cliCmd,
};
