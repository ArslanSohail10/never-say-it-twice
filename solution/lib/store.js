'use strict';
// The project memory: .claude/memory/rules.json in the project (meant to be committed and shared),
// and a short managed block in CLAUDE.md that mirrors only the rules that apply everywhere.
const fs = require('fs');
const path = require('path');
const { readJson, writeJson, nowIso, truncate } = require('./util');
const { matchAny } = require('./match');

const ARCHIVE_KEEP = 40;
const BEGIN = '<!-- never-say-it-twice:begin (managed by the plugin: change it with /nsit:memory, not by hand) -->';
const END = '<!-- never-say-it-twice:end -->';
const BLOCK_RE = /\n*<!-- never-say-it-twice:begin[^\n]*-->[\s\S]*?<!-- never-say-it-twice:end -->\n*/;

function memoryFile(root) {
  return path.join(root, '.claude', 'memory', 'rules.json');
}

function emptyMemory() {
  return { version: 1, next_id: 1, rules: [], archive: [] };
}

function load(root) {
  const m = readJson(memoryFile(root), null) || emptyMemory();
  m.rules = m.rules || [];
  m.archive = m.archive || [];
  m.next_id = m.next_id || 1 + Math.max(0, ...[...m.rules, ...m.archive].map((r) => Number(String(r.id).slice(1)) || 0));
  for (const r of m.rules) normalize(r);
  return m;
}

function save(root, mem) {
  mem.archive = mem.archive.slice(-ARCHIVE_KEEP);
  // Do not create an empty memory file in projects where nothing was ever kept.
  if (!mem.rules.length && !mem.archive.length && !fs.existsSync(memoryFile(root))) return;
  writeJson(memoryFile(root), mem);
  renderClaudeMd(root, mem);
}

function normalize(r) {
  r.scope = r.scope || {};
  r.scope.paths = r.scope.paths || [];
  r.scope.commands = r.scope.commands || [];
  r.scope.keywords = r.scope.keywords || [];
  r.enforce = r.enforce || {};
  r.enforce.level = r.enforce.level || 'remind';
  r.enforce.forbid_paths = r.enforce.forbid_paths || [];
  r.enforce.forbid_commands = r.enforce.forbid_commands || [];
  r.enforce.forbid_content = r.enforce.forbid_content || [];
  r.stats = r.stats || { violations: 0 };
  r.history = r.history || [];
  r.status = r.status || 'active';
  return r;
}

function isGlobal(r) {
  return !r.scope.paths.length && !r.scope.commands.length && !r.scope.keywords.length;
}

function hasCheck(r) {
  const e = r.enforce;
  return e.forbid_paths.length + e.forbid_commands.length + e.forbid_content.length > 0;
}

function get(mem, id) {
  id = String(id || '').toUpperCase();
  return mem.rules.find((r) => r.id === id) || null;
}

function note(r, what) {
  r.history.push({ at: nowIso(), what: truncate(what, 160) });
  r.history = r.history.slice(-6);
}

// Move a rule out of the active list. Archived rules are never injected again.
function archive(mem, id, status, reason) {
  const r = get(mem, id);
  if (!r) return null;
  mem.rules = mem.rules.filter((x) => x !== r);
  r.status = status;
  r.ended_at = nowIso();
  r.ended_reason = truncate(reason || status, 200);
  mem.archive.push(r);
  return r;
}

function scopeLabel(r) {
  const parts = [];
  if (r.scope.paths.length) parts.push(r.scope.paths.join(', '));
  if (r.scope.commands.length) parts.push('commands /' + r.scope.commands.join('/, /') + '/');
  if (r.scope.keywords.length) parts.push('topics: ' + r.scope.keywords.join(', '));
  return parts.join('; ') || 'everywhere';
}

function untilLabel(r) {
  const u = r.until || {};
  const bits = [];
  if (u.text) bits.push(u.text);
  if (u.branch_merged) bits.push(`branch ${u.branch_merged} merged`);
  if (u.date) bits.push(`${u.date}`);
  if (u.path_exists) bits.push(`${u.path_exists} exists`);
  if (u.path_missing) bits.push(`${u.path_missing} is gone`);
  if (u.commit_grep) bits.push(`a commit mentions "${u.commit_grep}"`);
  return bits.length ? [...new Set(bits)].join(' / ') : '';
}

// One readable line per rule, used everywhere a rule is shown to Claude or the person.
function describe(r, { withScope = true } = {}) {
  let s = `${r.id}: ${r.text}`;
  if (r.why) s += ` — why: ${r.why}`;
  const meta = [r.by, (r.at || '').slice(0, 10)].filter(Boolean).join(', ');
  if (meta) s += ` (${meta})`;
  const until = untilLabel(r);
  if (until) s += ` [until ${until}]`;
  if (withScope && !isGlobal(r)) s += ` [applies to ${scopeLabel(r)}]`;
  if (r.enforce.level === 'block' && hasCheck(r)) s += ' [enforced: blocked]';
  if (r.backed_by && r.backed_by.length) s += ` [checked by: ${r.backed_by.join('; ')}]`;
  if (r.status === 'stale') s += ` [POSSIBLY OUTDATED: ${r.stale_reason}]`;
  return s;
}

// Active rules whose scope covers this file / command / prompt.
function rulesForPath(mem, rel) {
  return mem.rules.filter((r) => matchAny(r.scope.paths, rel));
}

function claudeMdPath(root) {
  return path.join(root, 'CLAUDE.md');
}

function readClaudeMd(root) {
  try {
    return fs.readFileSync(claudeMdPath(root), 'utf8');
  } catch {
    return null;
  }
}

// CLAUDE.md gets only the rules that apply everywhere; scoped rules stay out of it on purpose and are
// brought up by the hooks at the moment they matter. The block is replaced in place, never appended twice.
function renderBlock(mem) {
  const globals = mem.rules.filter((r) => isGlobal(r) && r.status === 'active');
  const scoped = mem.rules.filter((r) => !isGlobal(r)).length;
  if (!globals.length && !scoped) return '';
  const lines = [BEGIN, '## Agreed in this project'];
  for (const r of globals) {
    let l = `- ${r.text}`;
    if (r.why) l += ` — ${r.why}`;
    const meta = [r.by, (r.at || '').slice(0, 10)].filter(Boolean).join(', ');
    const until = untilLabel(r);
    l += ` _(${[meta, until && `until ${until}`, r.id].filter(Boolean).join('; ')})_`;
    lines.push(l);
  }
  if (scoped)
    lines.push(
      `- _${globals.length ? 'Plus ' : ''}${scoped} rule${scoped > 1 ? 's that apply' : ' that applies'} only to certain folders, commands or topics, shown when work gets there (\`.claude/memory/rules.json\`)._`
    );
  lines.push(END);
  return lines.join('\n');
}

function renderClaudeMd(root, mem) {
  const file = claudeMdPath(root);
  const current = readClaudeMd(root);
  const block = renderBlock(mem);
  let next;
  if (current == null) {
    if (!block) return false;
    next = `# ${path.basename(root)}\n\n${block}\n`;
  } else if (BLOCK_RE.test(current)) {
    next = current.replace(BLOCK_RE, block ? `\n\n${block}\n` : '\n');
    next = next.replace(/^\n+/, '');
  } else {
    if (!block) return false;
    next = current.replace(/\s*$/, '') + `\n\n${block}\n`;
  }
  if (next === current) return false;
  fs.writeFileSync(file, next);
  return true;
}

// The person's own part of CLAUDE.md (everything outside the managed block), as numbered lines.
function humanLines(root) {
  const text = readClaudeMd(root);
  if (text == null) return [];
  const out = [];
  let inBlock = false;
  text.split('\n').forEach((line, i) => {
    if (line.startsWith('<!-- never-say-it-twice:begin')) inBlock = true;
    if (!inBlock) out.push({ n: i + 1, text: line });
    if (line.startsWith('<!-- never-say-it-twice:end')) inBlock = false;
  });
  return out;
}

function removeClaudeMdLine(root, exact) {
  const text = readClaudeMd(root);
  if (text == null) return false;
  const lines = text.split('\n');
  const want = exact.trim();
  const idx = lines.findIndex((l) => l.trim() === want || l.trim().replace(/^[-*]\s+/, '') === want.replace(/^[-*]\s+/, ''));
  if (idx === -1) return false;
  lines.splice(idx, 1);
  fs.writeFileSync(claudeMdPath(root), lines.join('\n'));
  return true;
}

module.exports = {
  memoryFile,
  load,
  save,
  normalize,
  isGlobal,
  hasCheck,
  get,
  note,
  archive,
  describe,
  scopeLabel,
  untilLabel,
  rulesForPath,
  readClaudeMd,
  humanLines,
  removeClaudeMdLine,
  renderClaudeMd,
  BEGIN,
  END,
};
