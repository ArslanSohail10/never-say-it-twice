'use strict';
// Staleness: instructions that point at code which has moved or gone. Works on our own rules and on the
// person's hand-written CLAUDE.md lines (dead paths, npm scripts / make targets that no longer exist,
// duplicates and contradictions).
const fs = require('fs');
const path = require('path');
const { git, isGitRepo } = require('./util');
const { pathAnchors, globToRegex, globStem, similarity, polarity, tokens } = require('./match');
const store = require('./store');

function fileList(root) {
  if (fileList.cache && fileList.cache.root === root) return fileList.cache.files;
  let files = null;
  if (isGitRepo(root)) {
    const out = git(root, ['ls-files', '-co', '--exclude-standard'], { timeout: 8000 });
    if (out != null) files = out.split('\n').filter(Boolean);
  }
  if (!files) {
    files = [];
    const walk = (dir, depth) => {
      if (depth > 8 || files.length > 20000) return;
      let ents = [];
      try {
        ents = fs.readdirSync(path.join(root, dir), { withFileTypes: true });
      } catch {
        return;
      }
      for (const e of ents) {
        if (/^(node_modules|\.git|build|dist|out|target|\.gradle|\.next|vendor)$/.test(e.name)) continue;
        const rel = dir ? `${dir}/${e.name}` : e.name;
        if (e.isDirectory()) walk(rel, depth + 1);
        else files.push(rel);
      }
    };
    walk('', 0);
  }
  fileList.cache = { root, files };
  return files;
}

// strict: the path must exist from the project root (rule scopes). Otherwise a path written relative to
// some folder ("`transport/x.py`" under a "`_internal/`" bullet) counts if it exists anywhere in the tree.
function anchorExists(root, anchor, { strict = false } = {}) {
  const a = anchor.replace(/^\.\//, '').replace(/\/$/, '');
  if (!a) return true;
  if (/[*?{]/.test(a)) {
    const rx = globToRegex(a);
    return fileList(root).some((f) => rx.test(f));
  }
  if (fs.existsSync(path.join(root, a))) return true;
  if (strict && a.includes('/')) return false;
  return fileList(root).some((f) => f === a || f.endsWith('/' + a) || f.startsWith(a + '/') || f.includes('/' + a + '/'));
}

// old path -> new path, from recent renames in git history.
function renames(root) {
  if (renames.cache && renames.cache.root === root) return renames.cache.map;
  const map = new Map();
  const out = git(root, ['log', '-M', '--diff-filter=R', '--name-status', '--format=', '-n', '400'], { timeout: 8000 }) || '';
  for (const line of out.split('\n')) {
    const [st, from, to] = line.split('\t');
    if (st && st.startsWith('R') && from && to && !map.has(from)) map.set(from, to);
  }
  renames.cache = { root, map };
  return map;
}

// Paths deleted or renamed away in recent history: a missing path is only "stale" if it once existed.
function gone(root) {
  if (gone.cache && gone.cache.root === root) return gone.cache.set;
  const set = new Set();
  const out = git(root, ['log', '--diff-filter=DR', '--name-status', '--format=', '-n', '2000'], { timeout: 8000 }) || '';
  for (const line of out.split('\n')) {
    const [st, from] = line.split('\t');
    if (st && from && (st.startsWith('D') || st.startsWith('R'))) set.add(from);
  }
  gone.cache = { root, set };
  return set;
}

function onceExisted(root, anchor) {
  const a = anchor.replace(/^\.\//, '').replace(/\/$/, '');
  const stem = /[*?{]/.test(a) ? globStem(a) : a;
  if (!stem) return false;
  for (const f of gone(root)) {
    if (f === stem || f.startsWith(stem + '/') || f.endsWith('/' + stem) || f.includes('/' + stem + '/')) return true;
  }
  return false;
}

function chaseRename(map, p) {
  let cur = p;
  for (let i = 0; i < 10 && map.has(cur); i++) cur = map.get(cur);
  return cur !== p ? cur : null;
}

// Where did this path go? Works for files and for folders (common prefix of renamed files).
function movedTo(root, anchor) {
  const a = anchor.replace(/^\.\//, '').replace(/\/$/, '');
  const stem = /[*?{]/.test(a) ? globStem(a) : a;
  if (!stem) return null;
  const map = renames(root);
  const direct = chaseRename(map, stem);
  if (direct) return a.replace(stem, direct);
  const targets = new Map();
  for (const [from] of map) {
    if (from.startsWith(stem + '/')) {
      const to = chaseRename(map, from);
      const rest = from.slice(stem.length);
      if (to && to.endsWith(rest)) {
        const newStem = to.slice(0, to.length - rest.length);
        targets.set(newStem, (targets.get(newStem) || 0) + 1);
      }
    }
  }
  if (!a.includes('/') && !/[*?{]/.test(a)) {
    for (const [from, to] of map) if (from.endsWith('/' + a) && !anchorExists(root, from)) return to;
  }
  const best = [...targets.entries()].sort((x, y) => y[1] - x[1])[0];
  return best ? a.replace(stem, best[0]) : null;
}

// A bare "word/word" only counts as a path when its first folder exists (so "and/or" is ignored).
const weakOk = (root) => (first) => !!first && fs.existsSync(path.join(root, first));

function ruleAnchors(root, rule) {
  const strict = [...rule.scope.paths, ...rule.enforce.forbid_paths];
  const loose = pathAnchors(rule.text, weakOk(root)).filter((a) => !strict.includes(a));
  return [...new Set(strict)].map((a) => ({ a, strict: true })).concat([...new Set(loose)].map((a) => ({ a, strict: false })));
}

// Paths a rule mentions that exist right now (stored when the rule is saved, so a rule about a folder
// that is still to be created is not called stale later).
function existingAnchors(root, rule) {
  return ruleAnchors(root, rule)
    .filter((x) => anchorExists(root, x.a, { strict: x.strict }))
    .map((x) => x.a);
}

// Returns [{ anchor, movedTo }] for anchors of the rule that existed (when saved, or in git history)
// and no longer do.
function brokenAnchors(root, rule, { all = false } = {}) {
  const known = new Set(rule.anchors || []);
  return ruleAnchors(root, rule)
    .filter((x) => !anchorExists(root, x.a, { strict: x.strict }))
    .map((x) => ({ anchor: x.a, movedTo: movedTo(root, x.a) }))
    .filter((x) => all || x.movedTo || known.has(x.anchor) || onceExisted(root, x.anchor));
}

// Apply a rename to a rule in place (paths in scope, checks and text). Returns true when anything changed.
function applyMove(rule, from, to) {
  let changed = false;
  const swap = (s) => {
    if (typeof s !== 'string' || !s.includes(from)) return s;
    changed = true;
    return s.split(from).join(to);
  };
  rule.scope.paths = rule.scope.paths.map(swap);
  rule.enforce.forbid_paths = rule.enforce.forbid_paths.map(swap);
  rule.text = swap(rule.text);
  if (rule.why) rule.why = swap(rule.why);
  if (rule.anchors) rule.anchors = rule.anchors.map(swap);
  return changed;
}

// Check every active rule. Renames we can follow are applied; anything else marks the rule stale.
// Returns { moved: [{rule, from, to}], stale: [rule], healed: [rule] }.
function refreshRules(root, mem) {
  const res = { moved: [], stale: [], healed: [] };
  for (const r of mem.rules) {
    const broken = brokenAnchors(root, r);
    for (const b of broken.filter((x) => x.movedTo)) {
      const from = b.anchor.replace(/[*?{].*$/, '').replace(/\/$/, '');
      const to = b.movedTo.replace(/[*?{].*$/, '').replace(/\/$/, '');
      if (from && to && applyMove(r, from, to)) {
        store.note(r, `path moved: ${from} -> ${to}`);
        res.moved.push({ rule: r, from, to });
      }
    }
    const still = brokenAnchors(root, r);
    if (still.length) {
      const reason = `refers to ${still.map((x) => x.anchor).join(', ')}, which no longer exist${still.length > 1 ? '' : 's'}`;
      if (r.status !== 'stale' || r.stale_reason !== reason) {
        r.status = 'stale';
        r.stale_reason = reason;
        store.note(r, 'marked stale: ' + reason);
        res.stale.push(r);
      }
    } else if (r.status === 'stale') {
      r.status = 'active';
      delete r.stale_reason;
      store.note(r, 'no longer stale');
      res.healed.push(r);
    }
  }
  return res;
}

function isIgnored(root, p) {
  if (!isGitRepo(root)) return false;
  return git(root, ['check-ignore', '-q', '--no-index', p.replace(/[*?{].*$/, '') || p]) !== null;
}

function packageScripts(root) {
  try {
    return JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8')).scripts || {};
  } catch {
    return null;
  }
}

function makeTargets(root) {
  try {
    const text = fs.readFileSync(path.join(root, 'Makefile'), 'utf8');
    return new Set([...text.matchAll(/^([A-Za-z0-9_.-]+)\s*:(?!=)/gm)].map((m) => m[1]));
  } catch {
    return null;
  }
}

const isRuleLine = (t) => /^\s*(?:[-*+]|\d+\.)\s+\S/.test(t) || /^\s*[A-Z][^#|]{15,}[.!]$/.test(t);
const clean = (t) => t.replace(/^\s*(?:[-*+]|\d+\.)\s+/, '').trim();

// Lint the person's CLAUDE.md (outside our block). Returns [{ line, kind, message }].
function lintClaudeMd(root) {
  const lines = store.humanLines(root);
  if (!lines.length) return [];
  const issues = [];
  const scripts = packageScripts(root);
  const targets = makeTargets(root);
  let inFence = false;
  for (const { n, text } of lines) {
    if (/^\s*```/.test(text)) {
      inFence = !inFence;
      continue;
    }
    if (inFence) continue; // examples and shell snippets, not claims about the tree
    for (const a of pathAnchors(text, weakOk(root))) {
      if (/^(?:https?:|www\.)/.test(a) || a.startsWith('~') || a.startsWith('/') || /[<>$%]/.test(a)) continue;
      if (/(^|\/)(node_modules|dist|build|out|coverage|target|vendor|\.next|\.venv|venv)(\/|$)/.test(a) || /(^|\/)\.env/.test(a)) continue;
      if (isIgnored(root, a)) continue; // generated or local-only files are expected to be missing
      if (!anchorExists(root, a)) {
        const to = movedTo(root, a);
        // Package names, module specifiers and paths still to be created are not stale: only flag a path
        // that git history shows was there and was deleted or moved.
        if (!to && !onceExisted(root, a)) continue;
        issues.push({
          line: n,
          kind: 'stale-path',
          message: `\`${a}\` no longer exists${to ? ` — it moved to \`${to}\`` : ''}`,
          text: text.trim(),
        });
      }
    }
    if (scripts) {
      for (const m of text.matchAll(/\b(?:npm run|pnpm run|yarn run|bun run)\s+([\w:.-]+)|\bnpm (test|start)\b/g)) {
        const s = m[1] || m[2];
        if (!(s in scripts))
          issues.push({ line: n, kind: 'stale-script', message: `script "${s}" is not in package.json`, text: text.trim() });
      }
    }
    if (targets) {
      for (const m of text.matchAll(/\bmake\s+([A-Za-z0-9_.-]+)/g)) {
        if (!targets.has(m[1]) && !/^(sure|it|this|that|the|a|an|changes?)$/i.test(m[1]))
          issues.push({ line: n, kind: 'stale-target', message: `make target "${m[1]}" is not in the Makefile`, text: text.trim() });
      }
    }
  }
  // Duplicates and contradictions between instruction-like lines.
  inFence = false;
  const prose = lines.filter((l) => {
    if (/^\s*```/.test(l.text)) return (inFence = !inFence), false;
    return !inFence;
  });
  const code = (t) => [...t.matchAll(/`([^`]+)`/g)].map((m) => m[1]).sort().join('|');
  const rules = prose.filter((l) => isRuleLine(l.text)).map((l) => ({ ...l, t: clean(l.text), tok: tokens(clean(l.text)) }));
  for (let i = 0; i < rules.length; i++) {
    for (let j = i + 1; j < rules.length; j++) {
      const a = rules[i];
      const b = rules[j];
      if (a.tok.size < 2 || b.tok.size < 2) continue;
      const sim = similarity(a.tok, b.tok);
      if (code(a.t) !== code(b.t) && code(a.t) && code(b.t)) continue; // same shape, different commands
      if (sim >= 0.75 && polarity(a.t) === polarity(b.t))
        issues.push({ line: b.n, kind: 'duplicate', message: `repeats line ${a.n} ("${a.t.slice(0, 70)}")`, text: b.text.trim() });
      else if (sim >= 0.6 && polarity(a.t) !== polarity(b.t))
        issues.push({
          line: b.n,
          kind: 'contradiction',
          message: `may contradict line ${a.n} ("${a.t.slice(0, 70)}")`,
          text: b.text.trim(),
        });
    }
  }
  const total = (store.readClaudeMd(root) || '').split('\n').length;
  if (total > 200) issues.push({ line: 0, kind: 'length', message: `CLAUDE.md is ${total} lines; aim for under 200` });
  return issues;
}

module.exports = { refreshRules, brokenAnchors, existingAnchors, lintClaudeMd, anchorExists, movedTo, fileList, isRuleLine, clean };
