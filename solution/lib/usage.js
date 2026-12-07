'use strict';
// How often each rule came up, and in which session of this project, kept locally (not in the committed
// rules file, so the repo is not dirtied every time a rule is shown). Used to retire rules that never matter.
const path = require('path');
const { projectDataDir, readJson, writeJson, nowIso } = require('./util');

const file = (root) => path.join(projectDataDir(root), 'usage.json');

function load(root) {
  const u = readJson(file(root), {});
  u._meta = u._meta || { sessions: 0 };
  return u;
}

function save(root, u) {
  writeJson(file(root), u);
}

// Called once per new session; returns the session number for this project.
function startSession(root) {
  const u = load(root);
  u._meta.sessions += 1;
  save(root, u);
  return u._meta.sessions;
}

function bump(root, ids) {
  if (!ids.length) return;
  const u = load(root);
  for (const id of ids) {
    const e = u[id] || { shown: 0, since: u._meta.sessions };
    e.shown += 1;
    e.last = nowIso();
    e.last_session = u._meta.sessions;
    u[id] = e;
  }
  save(root, u);
}

// Make sure every rule has a starting point, and remember since when a rule has been stale.
function track(root, rules) {
  const u = load(root);
  for (const r of rules) {
    const e = u[r.id] || (u[r.id] = { shown: 0, since: u._meta.sessions });
    if (r.status === 'stale' && e.stale_since == null) e.stale_since = u._meta.sessions;
    if (r.status !== 'stale') delete e.stale_since;
  }
  save(root, u);
  return u;
}

module.exports = { load, bump, startSession, track };
