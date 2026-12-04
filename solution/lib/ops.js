'use strict';
// Operations on the memory that both the CLI and the hooks use: add a rule (with duplicate / conflict
// checks against existing rules and CLAUDE.md), update, expire, record a violation.
const store = require('./store');
const stale = require('./stale');
const { scrubDeep } = require('./secrets');
const { similarity, polarity, safeRegex, tokens } = require('./match');
const { prepare, machineCheckable } = require('./conditions');
const { nowIso, whoAmI, truncate } = require('./util');

const KINDS = ['decision', 'convention', 'constraint', 'lesson', 'temporary'];
const ESCALATE_AT = 2; // a rule broken this many times is enforced as a block from then on

class OpError extends Error {
  constructor(message, code = 2) {
    super(message);
    this.code = code;
  }
}

const arr = (v) => (v == null ? [] : Array.isArray(v) ? v : [v]).map(String).map((s) => s.trim()).filter(Boolean);

function cleanInput(input, root) {
  const { value, found } = scrubDeep(input, root);
  const r = {
    text: truncate(value.text || '', 300),
    why: value.why ? truncate(value.why, 300) : '',
    by: value.by ? truncate(value.by, 60) : '',
    kind: KINDS.includes(value.kind) ? value.kind : value.until ? 'temporary' : 'decision',
    scope: {
      paths: arr(value.scope && value.scope.paths),
      commands: arr(value.scope && value.scope.commands),
      keywords: arr(value.scope && value.scope.keywords).map((k) => k.toLowerCase()),
    },
    until: value.until && typeof value.until === 'object' ? { ...value.until } : null,
    enforce: {
      level: value.enforce && value.enforce.level === 'block' ? 'block' : 'remind',
      forbid_paths: arr(value.enforce && value.enforce.forbid_paths),
      forbid_commands: arr(value.enforce && value.enforce.forbid_commands),
      forbid_content: arr(value.enforce && value.enforce.forbid_content),
    },
  };
  if (r.until) {
    for (const k of Object.keys(r.until)) if (!r.until[k]) delete r.until[k];
    if (r.until.date && !/^\d{4}-\d{2}-\d{2}/.test(r.until.date)) throw new OpError(`until.date must be YYYY-MM-DD, got "${r.until.date}"`);
    if (!Object.keys(r.until).length) r.until = null;
  }
  for (const src of [...r.scope.commands, ...r.enforce.forbid_commands, ...r.enforce.forbid_content]) {
    if (!safeRegex(src)) throw new OpError(`not a valid regular expression: ${src}`);
  }
  if (!r.text) throw new OpError('"text" is required: one short imperative line, e.g. "Use pnpm, not npm".');
  return { rule: r, secretFound: found };
}

function similarRules(mem, text, exclude = []) {
  const t = tokens(text);
  return mem.rules
    .filter((r) => !exclude.includes(r.id))
    .map((r) => ({ r, sim: similarity(t, tokens(r.text + ' ' + (r.why || ''))), simText: similarity(t, tokens(r.text)) }))
    .map((x) => ({ ...x, sim: Math.max(x.sim, x.simText) }))
    .filter((x) => x.sim >= 0.5)
    .sort((a, b) => b.sim - a.sim);
}

function similarClaudeMdLines(root, text) {
  const t = tokens(text);
  return store
    .humanLines(root)
    .filter((l) => stale.isRuleLine(l.text))
    .map((l) => ({ ...l, sim: similarity(t, tokens(stale.clean(l.text))) }))
    .filter((l) => l.sim >= 0.5)
    .sort((a, b) => b.sim - a.sim);
}

// Add a rule. Refuses (code 3) when it would duplicate or contradict an existing rule or CLAUDE.md line,
// unless the caller says what it replaces or explicitly that it is new.
function remember(root, mem, input, ctx = {}) {
  const replaces = arr(input.replaces).map((x) => x.toUpperCase());
  for (const id of replaces) if (!store.get(mem, id)) throw new OpError(`replaces: no active rule ${id} (see "list")`);
  // A replacement is a new version of the same fact: what it does not restate is carried over.
  const prev = replaces.length ? store.get(mem, replaces[0]) : null;
  if (prev) {
    input = { ...input };
    for (const k of ['why', 'kind', 'scope', 'until', 'enforce']) if (input[k] === undefined && prev[k]) input[k] = prev[k];
  }
  const { rule: r, secretFound } = cleanInput(input, root);
  const notes = [];
  if (secretFound) notes.push('A secret-looking value was removed before saving. Memory never keeps secrets.');

  const replacedLines = arr(input.replaces_claude_md_line);
  const sameLine = (a, b) => a.trim().replace(/^[-*]\s+/, '') === b.trim().replace(/^[-*]\s+/, '');
  if (!input.new_despite_similar) {
    const sims = similarRules(mem, r.text, replaces);
    const lines = ctx.ignoreClaudeMd ? [] : similarClaudeMdLines(root, r.text).filter((l) => !replacedLines.some((x) => sameLine(x, l.text)));
    if (sims.length || lines.length) {
      const msg = ['Not saved: this overlaps with what is already written. Keep one line per fact:'];
      for (const { r: o } of sims.slice(0, 3)) {
        const contra = polarity(o.text) !== polarity(r.text) ? ' (and seems to CONTRADICT it)' : '';
        msg.push(`  - existing rule ${store.describe(o)}${contra}`);
      }
      for (const l of lines.slice(0, 3)) msg.push(`  - CLAUDE.md line ${l.n}: ${l.text.trim()}`);
      msg.push('Then do ONE of these and run remember again:');
      if (sims.length) msg.push(`  - the new rule supersedes it: add "replaces": "${sims[0].r.id}" (the old one is archived)`);
      if (sims.length) msg.push(`  - it only adds detail: run update ${sims[0].r.id} with the merged text instead`);
      if (lines.length)
        msg.push(
          `  - it updates ${lines.length > 1 ? 'those CLAUDE.md lines' : 'that CLAUDE.md line'}: add "replaces_claude_md_line": ${JSON.stringify(
            [...replacedLines, ...lines.map((l) => l.text.trim())]
          )} (they are removed and the rule takes their place)`
        );
      msg.push('  - it is genuinely a different fact: add "new_despite_similar": true');
      if (sims.length && sims[0].sim >= 0.85 && polarity(sims[0].r.text) === polarity(r.text))
        msg.push(`(Looks like an exact duplicate of ${sims[0].r.id}: probably nothing to do.)`);
      throw new OpError(msg.join('\n'), 3);
    }
  }

  r.id = `R${mem.next_id++}`;
  r.by = r.by || whoAmI(root);
  r.at = nowIso();
  if (ctx.session) r.session = String(ctx.session).slice(0, 8);
  if (input.source) r.source = truncate(input.source, 80);
  if (r.until) r.until = prepare(root, r.until);
  store.normalize(r);
  if (prev && prev.stats.violations) r.stats.violations = prev.stats.violations;
  for (const id of replaces) {
    store.archive(mem, id, 'superseded', `replaced by ${r.id}`);
    store.note(r, `replaces ${id}`);
    notes.push(`${id} archived (superseded by ${r.id}).`);
  }
  for (const line of replacedLines) {
    if (store.removeClaudeMdLine(root, line)) {
      notes.push(`Removed the CLAUDE.md line it replaces: ${truncate(line, 80)}`);
      r.origin = 'CLAUDE.md';
    } else notes.push(`Could not find this CLAUDE.md line, so it was left alone: ${truncate(line, 80)}`);
  }
  mem.rules.push(r);

  if (r.enforce.level === 'block' && !store.hasCheck(r))
    notes.push('enforce.level is "block" but there is no forbid_paths / forbid_commands / forbid_content check, so nothing can be blocked yet: add one with update.');
  if (r.until && !machineCheckable(r.until))
    notes.push('The "until" condition can only be judged by you: when the person says it happened, run expire.');
  r.anchors = stale.existingAnchors(root, r);
  const missing = stale.brokenAnchors(root, r, { all: true });
  if (missing.length) notes.push(`Heads-up: ${missing.map((b) => b.anchor).join(', ')} does not exist in the project (yet?).`);
  return { rule: r, notes };
}

function update(root, mem, id, patch) {
  const r = store.get(mem, id);
  if (!r) throw new OpError(`no active rule ${id}`);
  const merged = {
    text: patch.text ?? r.text,
    why: patch.why ?? r.why,
    by: patch.by ?? r.by,
    kind: patch.kind ?? r.kind,
    scope: { ...r.scope, ...(patch.scope || {}) },
    until: patch.until === null ? null : patch.until ? { ...(r.until || {}), ...patch.until } : r.until,
    enforce: { ...r.enforce, ...(patch.enforce || {}) },
  };
  const { rule: c, secretFound } = cleanInput(merged, root);
  const untilChanged = JSON.stringify(c.until) !== JSON.stringify(r.until);
  Object.assign(r, { text: c.text, why: c.why, by: c.by, kind: c.kind, scope: c.scope, enforce: { ...c.enforce } });
  r.until = c.until && untilChanged ? prepare(root, c.until) : c.until ? r.until : null;
  if (r.status === 'stale') {
    r.status = 'active';
    delete r.stale_reason;
  }
  store.normalize(r);
  store.note(r, `updated: ${Object.keys(patch).join(', ')}`);
  const notes = secretFound ? ['A secret-looking value was removed before saving.'] : [];
  r.anchors = [...new Set([...(r.anchors || []), ...stale.existingAnchors(root, r)])];
  const broken = stale.brokenAnchors(root, r);
  if (broken.length) {
    r.status = 'stale';
    r.stale_reason = `refers to ${broken.map((b) => b.anchor).join(', ')}, which no longer exist`;
    notes.push(`Still points at missing paths: ${broken.map((b) => b.anchor).join(', ')}`);
  }
  return { rule: r, notes };
}

// Count a break of the rule. Returns { rule, escalated }.
function violated(mem, id, how) {
  const r = store.get(mem, id);
  if (!r) throw new OpError(`no active rule ${id}`);
  r.stats.violations = (r.stats.violations || 0) + 1;
  r.stats.last_violation = nowIso();
  store.note(r, `broken: ${how || 'reported'}`);
  let escalated = false;
  if (r.enforce.level !== 'block' && r.stats.violations >= ESCALATE_AT) {
    r.enforce.level = 'block';
    escalated = true;
    store.note(r, `escalated to block after ${r.stats.violations} breaks`);
  }
  return { rule: r, escalated };
}

module.exports = { remember, update, violated, OpError, ESCALATE_AT, KINDS, similarRules };
