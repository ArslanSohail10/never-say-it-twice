'use strict';
// The four extensions: failing commands become instructions, unused instructions retire, corrected moments
// are replayed with and without the instruction, and instructions get a check that runs outside Claude.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const { project, context, decision, reason, CLI } = require('./helpers');

const FAKE = path.join(__dirname, 'fake-claude.js');
fs.chmodSync(FAKE, 0o755);

test('ext 1: a command that keeps failing becomes an instruction even with no fix and nobody typing it', () => {
  const p = project();
  const fail = (s, id) =>
    p.hook('PostToolUseFailure', { session_id: s, tool_use_id: id, tool_name: 'Bash', tool_input: { command: 'npm run e2e' }, error: 'Exit code 1\nnpm ERR! Missing script: "e2e"' });
  p.hook('UserPromptSubmit', { session_id: 'a', prompt: 'run e2e' });
  assert.doesNotMatch(context(fail('a', '1')), /lesson R/);
  p.hook('UserPromptSubmit', { session_id: 'b', prompt: 'run e2e' });
  const second = fail('b', '2');
  assert.match(context(second), /keeps failing the same way, so it is now lesson R1/);
  const r = p.rules().rules[0];
  assert.equal(r.kind, 'lesson');
  assert.match(r.text, /Missing script/);
  // Next time, it is shown right before the command.
  const pre = p.hook('PreToolUse', { session_id: 'c', tool_name: 'Bash', tool_input: { command: 'npm run e2e' } });
  assert.match(context(pre), /Don't rely on `npm run e2e`/);
  // A failing test (a code problem, not the environment) is never turned into a lesson.
  for (const [s, id] of [['d', '3'], ['e', '4'], ['f', '5']])
    p.hook('PostToolUseFailure', { session_id: s, tool_use_id: id, tool_name: 'Bash', tool_input: { command: 'npm test' }, error: 'Exit code 1\nexpected 2 to equal 3' });
  assert.equal(p.rules().rules.length, 1);
});

test('ext 2: instructions that never matter are retired, and can be restored', () => {
  const p = project({ NSIT_RETIRE_SESSIONS: '3', NSIT_RETIRE_DAYS: '0', NSIT_RETIRE_STALE_SESSIONS: '2' });
  p.cli(['remember'], JSON.stringify({ text: 'Use the legacy date helpers in src/api', scope: { paths: ['src/api/**'] } }));
  p.cli(['remember'], JSON.stringify({ text: 'Run the checkout snapshot tests before merging', scope: { paths: ['src/pages/checkout/**'] }, new_despite_similar: true }));
  for (const s of ['s1', 's2', 's3']) {
    p.hook('SessionStart', { session_id: s, source: 'startup' });
    // The checkout rule keeps coming up; the API one never does.
    p.hook('PostToolUse', { session_id: s, tool_name: 'Read', tool_input: { file_path: path.join(p.dir, 'src/pages/checkout/Checkout.tsx') } });
  }
  const start = p.hook('SessionStart', { session_id: 's4', source: 'startup' });
  assert.match(context(start), /Retired R1 .*did not come up in 3 sessions/);
  assert.match(start.systemMessage, /1 retired as unused: R1/);
  assert.deepEqual(p.rules().rules.map((r) => r.id), ['R2']);
  assert.equal(p.rules().archive[0].status, 'retired');
  assert.equal(p.cli(['restore', 'R1']).status, 0);
  assert.deepEqual(p.rules().rules.map((r) => r.id).sort(), ['R1', 'R2']);
});

test('ext 2b: a rule that keeps pointing at deleted code is retired', () => {
  const p = project({ NSIT_RETIRE_STALE_SESSIONS: '2' });
  p.cli(['remember'], JSON.stringify({ text: 'Keep `src/api/client.ts` free of UI imports', new_despite_similar: true, scope: { paths: ['src/api/**'] } }));
  p.sh('rm', '-r', '-q', 'src/api');
  p.sh('commit', '-qm', 'drop api');
  for (const s of ['s1', 's2']) p.hook('SessionStart', { session_id: s, source: 'startup' });
  const start = p.hook('SessionStart', { session_id: 's3', source: 'startup' });
  assert.match(context(start), /Retired R1 .*pointed at missing code/);
});

function replayProject(fakeEnv) {
  const log = path.join(require('os').tmpdir(), `nsit-fake-${process.pid}-${Math.random().toString(36).slice(2)}.log`);
  const p = project({ NSIT_REPLAY: '1', NSIT_CLAUDE_BIN: FAKE, FAKE_LOG: log, ...fakeEnv });
  p.log = () => (fs.existsSync(log) ? fs.readFileSync(log, 'utf8').trim().split('\n').map((l) => JSON.parse(l)) : []);
  return p;
}

test('ext 3: replay keeps a corrected rule only when it changes the outcome', () => {
  // a) Without the rule Claude would use npm; with it, pnpm -> kept.
  const a = replayProject({});
  a.cli(['remember'], JSON.stringify({ text: 'Install packages with pnpm, never npm', new_despite_similar: true, enforce: { forbid_commands: ['\\bnpm (install|i)\\b'] } }));
  const ra = a.cli(['replay', 'R1', 'add dayjs to the project']);
  assert.match(ra.stdout, /Replay of R1: kept/);
  const calls = a.log();
  assert.ok(calls.every((c) => c.disabled === '1'), 'the nested Claude runs with this plugin switched off');
  assert.ok(calls.some((c) => c.appended.includes('Install packages with pnpm')), 'one run is shown the rule');
  const bare = calls.filter((c) => !c.appended);
  assert.ok(bare.length >= 1 && bare.every((c) => !c.claudeMd.includes('Install packages with pnpm')), 'runs without it do not see it in CLAUDE.md either');
  assert.ok(bare.every((c) => c.cwd !== a.dir), 'replays run in a throwaway worktree, not the project');
  assert.equal(a.rules().rules[0].replay.verdict, 'kept');
  assert.equal(spawnSync('git', ['worktree', 'list'], { cwd: a.dir, encoding: 'utf8' }).stdout.trim().split('\n').length, 1, 'worktree removed');

  // b) Claude uses pnpm anyway -> the rule adds nothing -> retired (after two runs without it).
  const b = replayProject({ FAKE_WITHOUT: 'pnpm add dayjs' });
  b.cli(['remember'], JSON.stringify({ text: 'Install packages with pnpm, never npm', new_despite_similar: true, enforce: { forbid_commands: ['\\bnpm (install|i)\\b'] } }));
  assert.match(b.cli(['replay', 'R1', 'add dayjs']).stdout, /retired/);
  assert.equal(b.rules().rules.length, 0);
  assert.equal(b.rules().archive[0].status, 'retired');
  assert.equal(b.log().filter((c) => !c.appended).length, 2);

  // c) Even with the rule Claude would break it -> words are not enough -> enforced as a block.
  const c = replayProject({ FAKE_WITH: 'npm install dayjs' });
  c.cli(['remember'], JSON.stringify({ text: 'Install packages with pnpm, never npm', new_despite_similar: true, enforce: { forbid_commands: ['\\bnpm (install|i)\\b'] } }));
  assert.match(c.cli(['replay', 'R1', 'add dayjs']).stdout, /enforced/);
  assert.equal(c.rules().rules[0].enforce.level, 'block');

  // d) A rule without a check is judged by one more (fake) Claude call.
  const d = replayProject({});
  d.cli(['remember'], JSON.stringify({ text: 'Add dependencies with pnpm', new_despite_similar: true }));
  assert.match(d.cli(['replay', 'R1', 'add dayjs']).stdout, /kept/);
  assert.ok(d.log().some((c) => /Does the proposed action follow the rule/.test(c.prompt)));
});

test('ext 3b: a correction captures the moment and replays it in the background', async () => {
  const p = replayProject({});
  p.hook('SessionStart', { session_id: 'r', source: 'startup' });
  p.hook('UserPromptSubmit', { session_id: 'r', prompt: 'add dayjs please' });
  p.hook('PostToolUse', { session_id: 'r', tool_name: 'Bash', tool_input: { command: 'npm install dayjs' }, tool_response: { stdout: 'added 1 package' } });
  p.hook('UserPromptSubmit', { session_id: 'r', prompt: "No, I told you we use pnpm here. Don't use npm." });
  const out = p.cli(['remember'], JSON.stringify({ text: 'Install packages with pnpm, never npm', new_despite_similar: true, enforce: { forbid_commands: ['\\bnpm (install|i)\\b'] } }));
  const cmd = `sh "${CLI}" remember <<'JSON'\n{}\nJSON`;
  const post = p.hook('PostToolUse', { session_id: 'r', tool_name: 'Bash', tool_input: { command: cmd }, tool_response: { stdout: out.stdout } });
  assert.match(context(post), /R1 came from a correction, so it is being replayed in the background/);
  for (let i = 0; i < 100 && !p.rules().rules[0].replay; i++) await new Promise((r) => setTimeout(r, 100));
  assert.equal(p.rules().rules[0].replay.verdict, 'kept');
  assert.ok(p.log().some((c) => c.prompt.includes('add dayjs please')), 'the original task was replayed');
  const next = p.hook('UserPromptSubmit', { session_id: 'r', prompt: 'thanks' });
  assert.match(context(next), /Replay result: R1 .* was replayed and kept/);
});

test('ext 4: a rule is backed by a check that runs outside Claude, plus a native lint suggestion', () => {
  const p = project();
  fs.writeFileSync(path.join(p.dir, 'package.json'), JSON.stringify({ scripts: { test: 'vitest' }, devDependencies: { eslint: '^9' } }));
  p.cli(['remember'], JSON.stringify({ text: 'Never call fetch directly in src/api; use withRetry()', why: 'the gateway rate-limits', scope: { paths: ['src/api/**'] }, enforce: { forbid_content: ['\\bfetch\\('] } }));
  const out = p.cli(['backcheck']).stdout;
  assert.match(out, /Wrote \.claude\/memory\/verify\.sh/);
  assert.match(out, /pre-commit/);
  assert.match(out, /R1 could also be a native check: ESLint \(no-restricted-syntax/);
  assert.match(fs.readFileSync(path.join(p.dir, '.git/hooks/pre-commit'), 'utf8'), /never-say-it-twice:begin/);
  assert.deepEqual(p.rules().rules[0].backed_by, ['pre-commit: .claude/memory/verify.sh']);
  // A commit that breaks the rule is refused, with or without Claude.
  fs.writeFileSync(path.join(p.dir, 'src/api/client.ts'), 'export const y = () => fetch("/x")\n');
  p.sh('add', '-A');
  const bad = spawnSync('git', ['commit', '-qm', 'bad'], { cwd: p.dir, encoding: 'utf8' });
  assert.notEqual(bad.status, 0);
  assert.match(bad.stderr, /breaks R1: Never call fetch directly/);
  // The same code elsewhere is fine (the rule is scoped to src/api).
  spawnSync('git', ['reset', '-q'], { cwd: p.dir });
  fs.writeFileSync(path.join(p.dir, 'src/api/client.ts'), 'export const y = 1\n');
  fs.writeFileSync(path.join(p.dir, 'src/pages/checkout/Checkout.tsx'), 'export const x = () => fetch("/y")\n');
  p.sh('add', '-A');
  assert.equal(spawnSync('git', ['commit', '-qm', 'ok'], { cwd: p.dir }).status, 0);
  // Commands written into scripts are checked too.
  p.cli(['remember'], JSON.stringify({ text: 'Never run prisma migrate from scripts', enforce: { level: 'block', forbid_commands: ['prisma migrate'] } }));
  p.cli(['backcheck', 'R2']);
  fs.writeFileSync(path.join(p.dir, 'deploy.sh'), '#!/bin/sh\nnpx prisma migrate deploy\n');
  p.sh('add', '-A');
  assert.notEqual(spawnSync('git', ['commit', '-qm', 'deploy'], { cwd: p.dir }).status, 0);
});

test('ext 4b: when a rule becomes a block, the hook backs it with the check by itself', () => {
  const p = project();
  p.cli(['remember'], JSON.stringify({ text: 'Never run database migrations from Claude', enforce: { forbid_commands: ['\\bprisma migrate\\b'] } }));
  const run = { tool_name: 'Bash', tool_input: { command: 'npx prisma migrate deploy' } };
  p.hook('PreToolUse', { session_id: 'x', ...run });
  p.hook('UserPromptSubmit', { session_id: 'x', prompt: 'I told you not to run migrations!' });
  const second = p.hook('PreToolUse', { session_id: 'x', ...run });
  assert.equal(decision(second), 'deny');
  assert.match(reason(second), /pre-commit/);
  assert.ok(fs.existsSync(path.join(p.dir, '.claude/memory/verify.sh')));
  assert.ok(p.rules().rules[0].backed_by.length);
});

test('recall: "why do we ..." brings up the kept rule with who, when and why, and ended ones too', () => {
  const p = project();
  p.cli(['remember'], JSON.stringify({ text: 'Use pnpm, not npm', why: 'the lockfile is pnpm-lock.yaml', by: 'Sara', new_despite_similar: true }));
  p.cli(['remember'], JSON.stringify({ text: 'Freeze the checkout page', why: 'redesign in progress', scope: { paths: ['src/pages/checkout/**'] } }));
  p.cli(['expire', 'R2', 'redesign merged']);
  const why = p.hook('UserPromptSubmit', { session_id: 'q', prompt: 'Why do we use pnpm here?' });
  assert.match(context(why), /R1: Use pnpm, not npm — why: the lockfile is pnpm-lock.yaml \(Sara, /);
  const ended = p.hook('UserPromptSubmit', { session_id: 'q', prompt: 'What did we decide about the checkout page?' });
  assert.match(context(ended), /\(ended\) R2: Freeze the checkout page — expired .*redesign merged/);
});

test('secrets written as prose or held in the environment are never kept', () => {
  const p = project({ MY_SERVICE_TOKEN: 'zz9-plural-z-alpha-77' });
  p.hook('UserPromptSubmit', { session_id: 'k', prompt: 'From now on deploy with the staging password is Tr0ub4dor&3 and token zz9-plural-z-alpha-77' });
  p.cli(['remember'], JSON.stringify({ text: 'Deploy to staging with password: Tr0ub4dor&3', why: 'db pass is hunter2hunter2', new_despite_similar: true }));
  const files = [path.join(p.dir, 'CLAUDE.md')];
  const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? walk(path.join(d, e.name)) : [path.join(d, e.name)]));
  const all = [...files, ...walk(path.join(p.dir, '.claude/memory')), ...walk(p.data)].map((f) => fs.readFileSync(f, 'utf8')).join('\n');
  for (const secret of ['Tr0ub4dor&3', 'hunter2hunter2', 'zz9-plural-z-alpha-77']) assert.ok(!all.includes(secret), secret);
});

// A PATH holding only standard POSIX tools (and optionally git): no Node, no Python, no jq.
const TOOLS = ['sh', 'awk', 'sed', 'grep', 'cat', 'dirname', 'basename', 'mktemp', 'date', 'cksum', 'cut', 'tr', 'head', 'tail', 'sort', 'wc', 'mkdir', 'rm', 'mv', 'cp', 'cmp', 'env', 'find', 'sleep', 'touch', 'ls', 'chmod', 'uniq', 'nohup'];
function posixBin(extra = []) {
  const bin = fs.mkdtempSync(path.join(require('os').tmpdir(), 'nsit-bin-'));
  for (const tool of [...TOOLS, ...extra]) {
    // The system's own copy (not a wrapper some environments put first on PATH).
    const real = ['/usr/bin/', '/bin/', '/usr/local/bin/'].map((d) => d + tool).find((f) => fs.existsSync(f)) ||
      spawnSync('/bin/sh', ['-c', `command -v ${tool}`], { encoding: 'utf8' }).stdout.trim();
    if (real && real.startsWith('/')) fs.symlinkSync(real, path.join(bin, tool));
  }
  return bin;
}

test('runtime: everything works with only sh and standard tools (no Node, Python or jq)', () => {
  const p = project();
  const bin = posixBin(['git']);
  assert.ok(!fs.existsSync(path.join(bin, 'node')));
  const env = { ...p.env, PATH: bin };
  const { RUN } = require('./helpers');
  const hook = (ev, input) => spawnSync('/bin/sh', [RUN, ev], { input: JSON.stringify(input), env, encoding: 'utf8' });
  const cli = (args, stdin) => spawnSync('/bin/sh', [CLI, ...args], { input: stdin || '', env, cwd: p.dir, encoding: 'utf8' });
  const start = hook('SessionStart', { session_id: 'n', source: 'startup' });
  assert.equal(start.status, 0, start.stderr);
  assert.match(JSON.parse(start.stdout).hookSpecificOutput.additionalContext, /remember <<'JSON'/);
  const saved = cli(['remember'], JSON.stringify({ text: 'Leave the checkout page alone', why: 'redesign', scope: { paths: ['src/pages/checkout/**'] }, enforce: { level: 'block', forbid_paths: ['src/pages/checkout/**'] } }));
  assert.equal(saved.status, 0, saved.stdout + saved.stderr);
  const edit = hook('PreToolUse', { session_id: 'n', tool_name: 'Edit', tool_input: { file_path: path.join(p.dir, 'src/pages/checkout/Checkout.tsx'), old_string: 'x', new_string: 'y' } });
  assert.equal(JSON.parse(edit.stdout).hookSpecificOutput.permissionDecision, 'deny');
  assert.equal(edit.stderr, '', 'nothing printed to stderr');
});

test('runtime: without awk the hooks do nothing and say so once', () => {
  const bin = fs.mkdtempSync(path.join(require('os').tmpdir(), 'nsit-noawk-'));
  for (const tool of ['cat', 'dirname']) fs.symlinkSync(spawnSync('/bin/sh', ['-c', `command -v ${tool}`], { encoding: 'utf8' }).stdout.trim(), path.join(bin, tool));
  const env = { PATH: bin, HOME: process.env.HOME };
  const { RUN } = require('./helpers');
  const start = spawnSync('/bin/sh', [RUN, 'SessionStart'], { input: '{"session_id":"x"}', env, encoding: 'utf8' });
  assert.equal(start.status, 0);
  assert.match(JSON.parse(start.stdout).systemMessage, /needs awk/);
  for (const ev of ['UserPromptSubmit', 'PreToolUse', 'PostToolUse', 'PostToolUseFailure', 'Stop', 'PreCompact']) {
    const r = spawnSync('/bin/sh', [RUN, ev], { input: '{"session_id":"x","tool_name":"Bash","tool_input":{"command":"ls"}}', env, encoding: 'utf8' });
    assert.equal(r.status, 0, ev);
    assert.equal(r.stdout, '', ev);
  }
});

test('runtime: without git, git-based features are skipped quietly', () => {
  const p = project();
  fs.rmSync(path.join(p.dir, '.git'), { recursive: true, force: true });
  const env = { ...p.env, PATH: posixBin() };
  const { RUN } = require('./helpers');
  const run = (ev, input) => spawnSync('/bin/sh', [RUN, ev], { input: JSON.stringify(input), env, encoding: 'utf8' });
  const cli = (args, stdin) => spawnSync('/bin/sh', [CLI, ...args], { input: stdin || '', env, cwd: p.dir, encoding: 'utf8' });
  const r0 = cli(['remember'], JSON.stringify({ text: 'Freeze checkout', scope: { paths: ['src/pages/checkout/**'] }, until: { branch_merged: 'redesign' } }));
  assert.equal(r0.status, 0, r0.stdout + r0.stderr);
  for (const ev of ['SessionStart', 'UserPromptSubmit', 'PostToolUse']) {
    const r = run(ev, { session_id: 'g', source: 'startup', prompt: 'hi', tool_name: 'Bash', tool_input: { command: 'git mv a b' }, tool_response: { stdout: '' } });
    assert.equal(r.status, 0, ev + r.stderr);
    assert.equal(r.stderr, '', ev);
  }
  assert.equal(JSON.parse(cli(['export']).stdout).rules.length, 1, 'the rule stays (its git condition cannot be checked, so it does not end)');
  assert.match(cli(['backcheck']).stdout, /no rules with a forbid_\* check|not a git repository/);
});
