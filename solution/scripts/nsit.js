#!/usr/bin/env node
'use strict';
// nsit: the command Claude (or you) uses to read and change the project memory.
//   node nsit.js remember <<'JSON'  {...}  JSON
//   node nsit.js list | show R3 | update R3 <<'JSON' {...} JSON | expire R3 "why" | forget R3 "why"
//   node nsit.js violated R3 "what happened" | enforce R3 block|remind | check | lint | skip "why"
const store = require('../lib/store');
const stale = require('../lib/stale');
const ops = require('../lib/ops');
const { conditionMet } = require('../lib/conditions');
const { projectRoot, readStdin, truncate, cliCmd, withLock } = require('../lib/util');
const { scrub } = require('../lib/secrets');
const usage = require('../lib/usage');
const replayLib = require('../lib/replay');
const { backcheck } = require('../lib/backcheck');
const { verify } = require('./verify');

const root = projectRoot();
const [cmd = 'help', ...args] = process.argv.slice(2);
process.stdout.on('error', () => {}); // e.g. piped into head
const out = (s) => process.stdout.write(s + '\n');

function readInput() {
  const inline = args.find((a) => a.trim().startsWith('{'));
  const raw = inline || readStdin();
  if (!raw.trim()) throw new ops.OpError('expected a JSON object on stdin (use a <<\'JSON\' heredoc)');
  try {
    return JSON.parse(raw);
  } catch (e) {
    throw new ops.OpError(`could not parse the JSON: ${e.message}`);
  }
}

const idArg = () => {
  const id = (args.find((a) => /^r?\d+$/i.test(a)) || '').toUpperCase();
  if (!id) throw new ops.OpError('which rule? pass an id like R3 (see "list")');
  return id.startsWith('R') ? id : `R${id}`;
};
const reasonArg = () => truncate(scrub(args.filter((a) => !/^r?\d+$/i.test(a) && !a.startsWith('--')).join(' '), root).text, 200);

function list(all) {
  const mem = store.load(root);
  if (!mem.rules.length) out('No rules yet. Decisions you make while working will be kept here.');
  const global = mem.rules.filter(store.isGlobal);
  const scoped = mem.rules.filter((r) => !store.isGlobal(r));
  if (global.length) {
    out(`Everywhere (${global.length}, also in CLAUDE.md):`);
    for (const r of global) out('  ' + store.describe(r) + stats(r));
  }
  if (scoped.length) {
    out(`Only where they apply (${scoped.length}, shown at the moment they matter):`);
    for (const r of scoped) out('  ' + store.describe(r) + stats(r));
  }
  if (all && mem.archive.length) {
    out(`Ended (${mem.archive.length}, kept for history, never shown):`);
    for (const r of mem.archive.slice(-15)) out(`  ${r.id} [${r.status} ${String(r.ended_at || '').slice(0, 10)}: ${r.ended_reason}] ${r.text}`);
  }
  out(`\nStored in ${store.memoryFile(root).replace(root + '/', '')}`);
}

function stats(r) {
  const s = r.stats || {};
  const u = usage.load(root)[r.id] || {};
  const bits = [];
  if (u.shown) bits.push(`shown ${u.shown}x`);
  if (s.violations) bits.push(`broken ${s.violations}x`);
  return bits.length ? ` {${bits.join(', ')}}` : '';
}

function check() {
  const mem = store.load(root);
  const lines = [];
  for (const r of [...mem.rules]) {
    const why = conditionMet(root, r);
    if (why) {
      store.archive(mem, r.id, 'expired', why);
      lines.push(`Expired ${r.id} (${why}): ${r.text}`);
    }
  }
  const res = stale.refreshRules(root, mem);
  for (const m of res.moved) lines.push(`Followed a move in ${m.rule.id}: ${m.from} -> ${m.to}`);
  for (const r of res.stale) lines.push(`Possibly outdated ${r.id}: ${r.stale_reason}. Fix with update or forget.`);
  for (const r of res.healed) lines.push(`${r.id} points at existing code again.`);
  store.save(root, mem);
  const issues = stale.lintClaudeMd(root);
  for (const i of issues) lines.push(`CLAUDE.md${i.line ? ` line ${i.line}` : ''} [${i.kind}]: ${i.message}`);
  const used = usage.load(root);
  for (const r of mem.rules.filter((x) => !store.isGlobal(x) && !(used[x.id] && used[x.id].shown) && !x.stats.violations)) {
    const age = (Date.now() - new Date(r.at).getTime()) / 864e5;
    if (age > 30) lines.push(`${r.id} has never come up in ${Math.round(age)} days: consider forget ${r.id}.`);
  }
  out(lines.length ? lines.join('\n') : 'All rules are current and CLAUDE.md has no stale, duplicate or contradicting lines.');
}

function main() {
  const mem = store.load(root);
  switch (cmd) {
    case 'remember':
    case 'add': {
      const input = readInput();
      const { rule, notes } = ops.remember(root, mem, input, { session: process.env.NSIT_SESSION });
      store.save(root, mem);
      out(`Saved ${store.describe(rule)}`);
      out(store.isGlobal(rule) ? 'It applies everywhere, so it is in CLAUDE.md.' : `It will be shown only when work touches: ${store.scopeLabel(rule)}.`);
      if (rule.enforce.level === 'block' && store.hasCheck(rule)) out('Breaking it is blocked.');
      for (const n of notes) out('Note: ' + n);
      return;
    }
    case 'update': {
      const id = idArg();
      const { rule, notes } = ops.update(root, mem, id, readInput());
      store.save(root, mem);
      out(`Updated ${store.describe(rule)}`);
      for (const n of notes) out('Note: ' + n);
      return;
    }
    case 'expire':
    case 'forget': {
      const id = idArg();
      const reason = reasonArg() || (cmd === 'expire' ? 'condition met' : 'no longer wanted');
      const r = store.archive(mem, id, cmd === 'expire' ? 'expired' : 'forgotten', reason);
      if (!r) throw new ops.OpError(`no active rule ${id}`);
      store.save(root, mem);
      out(`${id} ended (${reason}). It will not be shown again${store.isGlobal(r) ? ' and is out of CLAUDE.md' : ''}.`);
      return;
    }
    case 'violated': {
      const id = idArg();
      const { rule, escalated } = ops.violated(mem, id, reasonArg());
      store.save(root, mem);
      out(`Counted: ${id} has been broken ${rule.stats.violations} time(s).`);
      if (escalated || rule.enforce.level === 'block')
        out(
          store.hasCheck(rule)
            ? `${id} is now enforced: the action will be blocked, not just reminded.`
            : `${id} should now be blocked, but it has no check yet. Add one so the hook can block it, e.g.\n  ${cliCmd()} update ${id} <<'JSON'\n  {"enforce":{"forbid_commands":["\\\\bnpm (install|i|run)\\\\b"]}}\n  JSON\n(forbid_paths for files that must not be edited, forbid_content for code that must not be written)`
        );
      return;
    }
    case 'enforce': {
      const id = idArg();
      const r = store.get(mem, id);
      if (!r) throw new ops.OpError(`no active rule ${id}`);
      r.enforce.level = args.includes('remind') ? 'remind' : 'block';
      store.note(r, `enforce set to ${r.enforce.level}`);
      store.save(root, mem);
      out(`${id} is now "${r.enforce.level}".${r.enforce.level === 'block' && !store.hasCheck(r) ? ' Add a forbid_* check with update so it can be blocked.' : ''}`);
      return;
    }
    case 'show': {
      const r = store.get(mem, idArg()) || mem.archive.find((x) => x.id === idArg());
      if (!r) throw new ops.OpError('no such rule');
      out(JSON.stringify(r, null, 2));
      return;
    }
    case 'list':
      return list(args.includes('--all'));
    case 'check':
      return check();
    case 'lint': {
      const issues = stale.lintClaudeMd(root);
      out(issues.length ? issues.map((i) => `line ${i.line} [${i.kind}] ${i.message}`).join('\n') : 'CLAUDE.md looks clean.');
      return;
    }
    case 'skip':
      out('OK, nothing recorded for this message.');
      return;
    case 'restore': {
      const r = ops.restore(mem, idArg());
      store.save(root, mem);
      out(`Restored ${store.describe(r)}`);
      return;
    }
    case 'replay': {
      // Replays the corrected moment with and without the rule; keeps the rule only if the outcome changes.
      const id = idArg();
      const task = args.filter((a) => !/^r?\d+$/i.test(a) && !a.startsWith('--')).join(' ');
      const res = replayLib.replay(root, id, { task: task || undefined });
      if (args.includes('--auto')) return; // background run: the result reaches Claude as a notice
      replayLib.takeNotices(root);
      out(`Replay of ${id}: ${res.verdict}. ${res.detail}`);
      return;
    }
    case 'backcheck': {
      // Back rules with a check that runs outside Claude (pre-commit / CI), and say which native check fits.
      const ids = args.filter((a) => /^r?\d+$/i.test(a)).map((a) => (a.toUpperCase().startsWith('R') ? a.toUpperCase() : `R${a}`));
      const rules = ids.length ? ids.map((id) => store.get(mem, id)).filter(Boolean) : mem.rules.filter(store.hasCheck);
      if (!rules.length) throw new ops.OpError('no rules with a forbid_* check to back yet');
      const notes = backcheck(root, mem, rules);
      store.save(root, mem);
      out(notes.join('\n'));
      return;
    }
    case 'verify': {
      const mode = args.includes('--all') ? 'all' : args.includes('--base') ? 'base' : 'staged';
      const { problems, checked } = verify(root, mode, args[args.indexOf('--base') + 1] || 'main');
      out(problems.length ? problems.map((p) => '- ' + p).join('\n') : `${checked} rule check(s) passed.`);
      if (problems.length) process.exitCode = 1;
      return;
    }
    default:
      out(`nsit — project memory for Claude Code
  remember            add a rule (JSON on stdin)        update R3     change a rule (JSON patch on stdin)
  list [--all]        show what is kept                 show R3       full record of one rule
  expire R3 "why"     end a rule whose condition is met forget R3     drop a rule
  violated R3 "what"  count a break (2 breaks => block) enforce R3 block|remind
  check               expire / re-check all rules and lint CLAUDE.md
  lint                lint CLAUDE.md only               skip "why"    nothing to record for this message
  restore R3          bring back an ended or retired rule
  replay R3 ["task"]  replay the corrected moment with and without R3; keep R3 only if the outcome changes
  backcheck [R3]      back rules with a pre-commit / CI check (.claude/memory/verify.js) and suggest a native lint rule
  verify [--all|--base main]  check staged changes (or more) against the rules`);
  }
}

try {
  // replay holds no lock while Claude thinks; it locks only to apply its verdict (inside lib/replay.js).
  if (cmd === 'replay') main();
  else withLock(root, main);
} catch (e) {
  if (e instanceof ops.OpError) {
    process.stdout.write(e.message + '\n');
    process.exit(e.code);
  }
  throw e;
}
