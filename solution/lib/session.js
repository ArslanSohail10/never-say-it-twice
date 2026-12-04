'use strict';
// Per-session bookkeeping (which rules were already shown, what is pending this turn, recent failures).
// Lives in the plugin's local data folder, never in the project. Holds ids and flags, plus failed commands
// that went through the secret scrubber.
const fs = require('fs');
const path = require('path');
const { dataDir, readJson, writeJson } = require('./util');

function file(sessionId) {
  const safe = String(sessionId || 'nosession').replace(/[^A-Za-z0-9_-]/g, '').slice(0, 80) || 'nosession';
  return path.join(dataDir(), 'sessions', `${safe}.json`);
}

function fresh() {
  return { shown: {}, turn: newTurn(), failures: [], handled: {}, started: Date.now() };
}

function newTurn() {
  return { pending: null, recorded: false, lesson: null, nudged: false };
}

function load(sessionId) {
  const s = readJson(file(sessionId), null) || fresh();
  s.shown = s.shown || {};
  s.turn = s.turn || newTurn();
  s.failures = s.failures || [];
  s.handled = s.handled || {};
  return s;
}

function save(sessionId, s) {
  s.failures = s.failures.slice(-12);
  const keys = Object.keys(s.handled);
  if (keys.length > 200) for (const k of keys.slice(0, keys.length - 200)) delete s.handled[k];
  writeJson(file(sessionId), s);
}

function reset(sessionId) {
  const s = fresh();
  save(sessionId, s);
  return s;
}

// Drop session files older than a week.
function prune() {
  const dir = path.join(dataDir(), 'sessions');
  let names = [];
  try {
    names = fs.readdirSync(dir);
  } catch {
    return;
  }
  const cutoff = Date.now() - 7 * 864e5;
  for (const n of names) {
    try {
      const f = path.join(dir, n);
      if (fs.statSync(f).mtimeMs < cutoff) fs.unlinkSync(f);
    } catch {
      /* ignore */
    }
  }
}

module.exports = { load, save, reset, prune, newTurn };
