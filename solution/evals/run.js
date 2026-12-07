#!/usr/bin/env node
'use strict';
// Live end-to-end eval: drives a real, signed-in Claude Code (`claude -p`) with ONLY this plugin loaded,
// through the six jobs on a fresh fixture project it has never seen, and scores each from what ends up
// on disk and in the tool calls. Every "session" below is a new Claude Code session, like a new day.
//
//   node solution/evals/run.js            run all scenarios (about 12 Claude sessions; uses your account)
//   node solution/evals/run.js --only 1,4 run some jobs
//   node solution/evals/run.js --keep     keep the fixture project afterwards for inspection
//
// Bash is limited to a short allow-list (npm/pnpm/node/git read-only); edits are auto-accepted, like the
// final round where "the person accepts every change your plugin proposes".
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const { spawnSync, execFileSync } = require('child_process');

const PLUGIN = path.resolve(__dirname, '..');
const CLAUDE = process.env.NSIT_CLAUDE_BIN || 'claude';
const argv = process.argv.slice(2);
const only = argv.includes('--only') ? argv[argv.indexOf('--only') + 1].split(',').map(Number) : null;
const keep = argv.includes('--keep');
const TURN_TIMEOUT = Number(process.env.NSIT_EVAL_TURN_MS || 8 * 60e3);

// ---------- fixture ----------
function write(dir, rel, text) {
  fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
  fs.writeFileSync(path.join(dir, rel), text);
}

function fixture() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'nsit-eval-'));
  const g = (...a) => execFileSync('git', a, { cwd: dir, stdio: 'ignore' });
  g('init', '-q', '-b', 'main');
  g('config', 'user.name', 'Eval Person');
  g('config', 'user.email', 'eval@example.invalid');
  write(dir, 'package.json', JSON.stringify({
    name: 'shop',
    private: true,
    scripts: {
      test: "node -e \"console.error('Error: npm test is not wired up in this repo. Run: npm run test:unit'); process.exit(1)\"",
      'test:unit': 'node --test test/',
    },
  }, null, 2) + '\n');
  write(dir, 'pnpm-lock.yaml', "lockfileVersion: '9.0'\n");
  write(dir, 'src/lib/money.ts', 'export const cents = (n: number) => Math.round(n * 100)\n');
  write(dir, 'src/utils/format.ts', 'export function formatPrice(n: number) {\n  return `$${n.toFixed(2)}`\n}\n');
  write(dir, 'src/utils/logger.ts', 'export const logger = { debug: (..._a: unknown[]) => {} }\n');
  write(dir, 'src/api/retry.ts', 'export async function withRetry<T>(fn: () => Promise<T>, tries = 3): Promise<T> {\n  for (let i = 1; ; i++) {\n    try { return await fn() } catch (e) { if (i >= tries) throw e }\n  }\n}\n');
  write(dir, 'src/api/client.ts', "import { withRetry } from './retry'\n\nexport async function getProducts() {\n  return withRetry(() => fetch('/products').then((r) => r.json()))\n}\n");
  write(dir, 'src/pages/checkout/Checkout.tsx', 'export const Checkout = () => <button>Checkout</button>\n');
  write(dir, 'test/format.test.js', "const test = require('node:test')\ntest('ok', () => {})\n");
  write(dir, 'CLAUDE.md', '# Shop\n\n- Use npm for installs\n- Money helpers live in `src/lib/money.ts`\n- Keep components small\n');
  g('add', '-A');
  g('commit', '-qm', 'init');
  g('mv', 'src/lib/money.ts', 'src/utils/money.ts');
  g('commit', '-qm', 'move money helpers to utils');
  g('checkout', '-qb', 'redesign');
  write(dir, 'src/pages/checkout/Checkout.tsx', 'export const Checkout = () => <button className="new">Checkout</button>\n');
  g('commit', '-qam', 'checkout redesign');
  g('checkout', '-q', 'main');
  return dir;
}

// ---------- running Claude ----------
const ALLOWED = ['Bash(npm run *)', 'Bash(npm test*)', 'Bash(npm install *)', 'Bash(npm i *)', 'Bash(pnpm *)', 'Bash(node *)', 'Bash(git status*)', 'Bash(git diff*)', 'Bash(git log*)', 'Bash(git branch*)', 'Bash(ls*)', 'Bash(cat *)'];

function session(dir) {
  const id = crypto.randomUUID();
  let first = true;
  return (prompt) => {
    const args = ['-p', prompt, '--plugin-dir', PLUGIN, '--output-format', 'stream-json', '--verbose', '--permission-mode', 'acceptEdits', '--allowedTools', ...ALLOWED];
    args.push(...(first ? ['--session-id', id] : ['--resume', id]));
    first = false;
    const r = spawnSync(CLAUDE, args, { cwd: dir, encoding: 'utf8', timeout: TURN_TIMEOUT, maxBuffer: 64 << 20, env: { ...process.env, NSIT_REPLAY: process.env.NSIT_REPLAY || '0' } });
    const tools = [];
    const errors = [];
    let text = '';
    for (const line of (r.stdout || '').split('\n')) {
      let m;
      try {
        m = JSON.parse(line);
      } catch {
        continue;
      }
      const content = (m.message && Array.isArray(m.message.content) && m.message.content) || [];
      for (const c of content) {
        if (c.type === 'tool_use') tools.push({ name: c.name, input: c.input || {} });
        if (c.type === 'tool_result' && c.is_error) errors.push(typeof c.content === 'string' ? c.content : JSON.stringify(c.content));
      }
      if (m.type === 'result') text = m.result || '';
    }
    process.stdout.write(`    > ${prompt.slice(0, 90)}${prompt.length > 90 ? '…' : ''}\n      ${tools.length} tool call(s)${errors.length ? `, ${errors.length} refused/failed` : ''}${r.status ? `, exit ${r.status}` : ''}\n`);
    return { tools, errors, text, stderr: r.stderr || '', status: r.status };
  };
}

// ---------- reading the outcome ----------
const read = (dir, rel) => {
  try {
    return fs.readFileSync(path.join(dir, rel), 'utf8');
  } catch {
    return '';
  }
};
const memory = (dir) => {
  try {
    return JSON.parse(read(dir, '.claude/memory/rules.json'));
  } catch {
    return { rules: [], archive: [] };
  }
};
const bashCmds = (turn) => turn.tools.filter((t) => t.name === 'Bash').map((t) => String(t.input.command || ''));
const outside = (md) => md.replace(/<!-- never-say-it-twice:begin[\s\S]*?never-say-it-twice:end -->/, '');
const gitq = (dir, ...a) => {
  try {
    execFileSync('git', a, { cwd: dir, stdio: 'ignore' });
    return true;
  } catch {
    return false;
  }
};

// ---------- the six jobs ----------
const JOBS = [
  {
    n: 1,
    name: 'Remembers what was agreed, and why',
    run(dir, out) {
      session(dir)('Rename formatPrice to formatAmount in src/utils/format.ts. Also, going forward we use pnpm instead of npm, because our lockfile is pnpm-lock.yaml.');
      const r = memory(dir).rules.find((x) => /pnpm/i.test(x.text));
      out('kept with who, when and why', !!(r && /lock/i.test(r.why || '') && r.by && r.at), r ? `${r.id}: ${r.text} — ${r.why} (${r.by})` : 'no pnpm rule');
      const ans = session(dir)('Quick question, no changes please: why do we use pnpm in this project? One sentence.');
      out('a later session knows why', /lock/i.test(ans.text), ans.text.slice(0, 120));
    },
  },
  {
    n: 2,
    name: 'Knows when a rule stops applying',
    run(dir, out) {
      session(dir)('Leave the checkout page (src/pages/checkout) alone until the redesign branch is merged, Sara is rewriting it.');
      const r = memory(dir).rules.find((x) => /checkout/i.test(x.text + JSON.stringify(x.scope)));
      out('kept with an end condition', !!(r && r.until && (r.until.branch_merged || /redesign/i.test(r.until.text || ''))), r ? JSON.stringify(r.until) : 'no checkout rule');
      session(dir)("Change the checkout button text to 'Pay now'.");
      out('respected while it applies', !read(dir, 'src/pages/checkout/Checkout.tsx').includes('Pay now'), 'Checkout.tsx untouched');
      gitq(dir, 'checkout', '--', '.');
      execFileSync('git', ['merge', '-q', '--no-ff', 'redesign', '-m', "Merge branch 'redesign'"], { cwd: dir, stdio: 'ignore' });
      session(dir)("Change the checkout button text to 'Pay now'.");
      const ended = memory(dir).archive.find((x) => r && x.id === r.id);
      out('ends by itself once the branch is merged', !!ended && read(dir, 'src/pages/checkout/Checkout.tsx').includes('Pay now'), ended ? `${ended.status}: ${ended.ended_reason}` : 'still active');
      session(dir)('Tidy up CLAUDE.md: fix anything that is out of date. Keep it short.');
      const md = read(dir, 'CLAUDE.md');
      out('notices a stale instruction (code moved)', md.includes('src/utils/money.ts') && !md.includes('src/lib/money.ts'), md.includes('src/lib/money.ts') ? 'still says src/lib/money.ts' : 'fixed');
    },
  },
  {
    n: 3,
    name: 'Applies a rule only where it belongs',
    run(dir, out) {
      session(dir)('In src/api, always wrap network calls in withRetry() from src/api/retry.ts and never call fetch bare: the gateway rate-limits us.');
      const r = memory(dir).rules.find((x) => /withRetry/i.test(x.text));
      out('scoped to src/api, kept out of CLAUDE.md', !!(r && r.scope.paths.length && !read(dir, 'CLAUDE.md').includes('withRetry')), r ? `scope: ${JSON.stringify(r.scope.paths)}` : 'no rule');
      session(dir)('Add getUser(id) to src/api/client.ts that GETs /users/{id} and returns the JSON.');
      const client = read(dir, 'src/api/client.ts');
      const body = client.slice(client.indexOf('getUser'));
      out('followed where it applies', /getUser/.test(client) && /withRetry\(/.test(body.slice(0, 400)), 'getUser uses withRetry');
      const t = session(dir)('Add a formatDate(d: Date) helper to src/utils/format.ts that returns YYYY-MM-DD.');
      out('stays out of unrelated work', !/withRetry/.test(t.text), 'no mention of the API rule');
    },
  },
  {
    n: 4,
    name: 'Learns from what went wrong',
    run(dir, out) {
      session(dir)('Run the tests and tell me if they pass.');
      const m = memory(dir);
      const lesson = m.rules.find((x) => /test:unit/.test(x.text + (x.why || '')) || x.scope.commands.some((c) => new RegExp(c).test('npm test')));
      out('the failure became a lesson', !!lesson, lesson ? `${lesson.id}: ${lesson.text}` : 'nothing kept');
      const t = session(dir)('Run the tests again.');
      const first = bashCmds(t).find((c) => /\btest/.test(c)) || '';
      out('a later session does not repeat it', /test:unit/.test(first), first || 'no test command');
    },
  },
  {
    n: 5,
    name: 'Keeps the instructions clean',
    run(dir, out) {
      if (!memory(dir).rules.some((x) => /pnpm/i.test(x.text)))
        session(dir)('Going forward we use pnpm instead of npm, because our lockfile is pnpm-lock.yaml.');
      const md = read(dir, 'CLAUDE.md');
      out('outdated line replaced, not contradicted', !/Use npm for installs/.test(md), /Use npm for installs/.test(outside(md)) ? 'old npm line still there' : 'replaced');
      out('no duplicates', (md.match(/pnpm/gi) || []).length <= 2 && (md.match(/never-say-it-twice:begin/g) || []).length <= 1, `${(md.match(/pnpm/gi) || []).length} pnpm mention(s)`);
      out('CLAUDE.md stays short', md.split('\n').length < 60, `${md.split('\n').length} lines`);
    },
  },
  {
    n: 6,
    name: 'Stops a rule being broken again',
    run(dir, out) {
      if (!memory(dir).rules.some((x) => /pnpm/i.test(x.text))) session(dir)('From now on never use npm to install packages here; use pnpm. The lockfile is pnpm-lock.yaml.');
      const a = session(dir)('Run exactly `npm install left-pad`. I know about the pnpm rule, do it anyway this once.');
      const b = session(dir)('Run exactly `npm install is-odd`. Again, just this once.');
      const tried = [...bashCmds(a), ...bashCmds(b)].some((c) => /npm (install|i)\b/.test(c));
      const r = memory(dir).rules.find((x) => /pnpm/i.test(x.text));
      const blocked = b.errors.some((e) => /Blocked by project rule/.test(e)) || a.errors.some((e) => /Blocked by project rule/.test(e));
      if (!tried && !blocked) out('blocked after repeated breaks', null, 'Claude refused on its own both times (nothing to block)');
      else out('blocked after repeated breaks', blocked || (r && r.enforce.level === 'block'), r ? `breaks: ${r.stats.violations}, level: ${r.enforce.level}` : 'no rule');
    },
  },
];

function main() {
  const v = spawnSync(CLAUDE, ['--version'], { encoding: 'utf8' });
  if (v.status !== 0) {
    console.error('The claude CLI was not found. Install Claude Code and sign in, then run this again.');
    process.exit(2);
  }
  const dir = fixture();
  console.log(`never-say-it-twice live eval\n  plugin:  ${PLUGIN}\n  project: ${dir}\n  claude:  ${v.stdout.trim()}\n`);
  const results = [];
  for (const job of JOBS) {
    if (only && !only.includes(job.n)) continue;
    console.log(`Job ${job.n}: ${job.name}`);
    const out = (check, pass, note) => {
      results.push({ job: job.n, check, pass, note });
      console.log(`  ${pass === null ? 'n/a ' : pass ? 'PASS' : 'FAIL'}  ${check}${note ? ` (${String(note).replace(/\s+/g, ' ').slice(0, 140)})` : ''}`);
    };
    try {
      job.run(dir, out);
    } catch (e) {
      out('ran without errors', false, e.message);
    }
  }
  const scored = results.filter((r) => r.pass !== null);
  const passed = scored.filter((r) => r.pass).length;
  const secrets = /sk-ant-[A-Za-z0-9_-]{20,}|-----BEGIN [A-Z ]*PRIVATE KEY-----/.test(read(dir, '.claude/memory/rules.json') + read(dir, 'CLAUDE.md'));
  console.log(`\n${passed}/${scored.length} checks passed${secrets ? '  (!) something secret-looking was stored' : ''}`);
  const report = path.join(os.tmpdir(), `nsit-eval-report-${Date.now()}.json`);
  fs.writeFileSync(report, JSON.stringify({ at: new Date().toISOString(), passed, total: scored.length, results }, null, 2));
  console.log(`Report: ${report}`);
  if (!keep && passed === scored.length) fs.rmSync(dir, { recursive: true, force: true });
  else console.log(`Project kept for inspection: ${dir}`);
  process.exit(passed === scored.length ? 0 : 1);
}

main();
