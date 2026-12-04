'use strict';
// How often each rule came up, kept locally (not in the committed rules file, so the repo is not dirtied
// every time a rule is shown). Used to spot rules that never matter.
const path = require('path');
const { projectDataDir, readJson, writeJson, nowIso } = require('./util');

const file = (root) => path.join(projectDataDir(root), 'usage.json');

function load(root) {
  return readJson(file(root), {});
}

function bump(root, ids) {
  if (!ids.length) return;
  const u = load(root);
  for (const id of ids) {
    const e = u[id] || { shown: 0 };
    e.shown += 1;
    e.last = nowIso();
    u[id] = e;
  }
  writeJson(file(root), u);
}

module.exports = { load, bump };
