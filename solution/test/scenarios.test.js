'use strict';
// End-to-end scenarios for the six jobs. Each test builds a throwaway git project, feeds the hook the same
// JSON Claude Code would, and checks what comes back and what is kept on disk.
// Run: node --test solution/test
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync, spawnSync } = require('child_process');

const ROOT = path.resolve(__dirname, '..');
const HOOK = path.join(ROOT, 'scripts', 'hook.js');
const CLI = path.join(ROOT, 'scripts', 'nsit.js');

function project() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'nsit-proj-'));
  const data = fs.mkdtempSync(path.join(os.tmpdir(), 'nsit-data-'));
  const sh = (...a) => execFileSync('git', a, { cwd: dir, stdio: 'ignore' });
  sh('init', '-q', '-b', 'main');
  sh('config', 'user.name', 'Arslan');
  sh('config', 'user.email', 'dev@example.invalid');
  fs.mkdirSync(path.join(dir, 'src/pages/checkout'), { recursive: true });
  fs.mkdirSync(path.join(dir, 'src/api'), { recursive: true });
  fs.writeFileSync(path.join(dir, 'src/pages/checkout/Checkout.tsx'), 'export const x = 1\n');
  fs.writeFileSync(path.join(dir, 'src/api/client.ts'), 'export const y = 1\n');
  fs.writeFileSync(path.join(dir, 'package.json'), JSON.stringify({ scripts: { test: 'vitest', lint: 'eslint .' } }));
  fs.writeFileSync(
    path.join(dir, 'CLAUDE.md'),
    '# Demo\n\n- Run unit tests with `npm run test:unit`\n- The API client lives in `src/api/client.ts`\n- Use pnpm for installs\n- Use pnpm to install packages\n'
  );
  sh('add', '-A');
  sh('commit', '-qm', 'init');
  const env = { ...process.env, CLAUDE_PROJECT_DIR: dir, CLAUDE_PLUGIN_DATA: data, NSIT_DEBUG: '1' };
  delete env.CLAUDE_ENV_FILE;
  const hook = (event, input) => {
    const r = spawnSync('node', [HOOK, event], { input: JSON.stringify(input), env, encoding: 'utf8' });
    assert.equal(r.status, 0, r.stderr);
    return r.stdout ? JSON.parse(r.stdout) : null;
  };
  const cli = (args, stdin) => spawnSync('node', [CLI, ...args], { input: stdin || '', env, cwd: dir, encoding: 'utf8' });
  const rules = () => JSON.parse(fs.readFileSync(path.join(dir, '.claude/memory/rules.json'), 'utf8'));
  const claudeMd = () => fs.readFileSync(path.join(dir, 'CLAUDE.md'), 'utf8');
  return { dir, data, sh, hook, cli, rules, claudeMd, env };
}

const context = (o) => (o && o.hookSpecificOutput && o.hookSpecificOutput.additionalContext) || '';
const decision = (o) => o && o.hookSpecificOutput && o.hookSpecificOutput.permissionDecision;
const reason = (o) => (o && o.hookSpecificOutput && o.hookSpecificOutput.permissionDecisionReason) || '';

test('1. a decision made in passing is kept with who, when and why, and comes back next session', () => {
  const p = project();
  const start = p.hook('SessionStart', { session_id: 's1', source: 'startup' });
  assert.match(context(start), /remember <<'JSON'/);
  const ups = p.hook('UserPromptSubmit', { session_id: 's1', prompt: 'From now on we use pnpm, because the lockfile is pnpm-lock.yaml' });
  assert.match(context(ups), /record it with remember/);
  // Claude did not record it: the turn may not end silently.
  assert.equal(p.hook('Stop', { session_id: 's1', stop_hook_active: false }).decision, 'block');
  const r = p.cli(['remember'], JSON.stringify({ text: 'Use pnpm, not npm', why: 'the lockfile is pnpm-lock.yaml', replaces_claude_md_line: ['- Use pnpm for installs', '- Use pnpm to install packages'] }));
  assert.equal(r.status, 0, r.stdout);
  const cmd = `node "${CLI}" remember <<'JSON'\n{}\nJSON`;
  p.hook('PostToolUse', { session_id: 's1', tool_name: 'Bash', tool_input: { command: cmd }, tool_response: { stdout: r.stdout } });
  assert.equal(p.hook('Stop', { session_id: 's1', stop_hook_active: false }), null);
  const kept = p.rules().rules[0];
  assert.equal(kept.by, 'Arslan');
  assert.equal(kept.why, 'the lockfile is pnpm-lock.yaml');
  assert.match(kept.at, /^\d{4}-\d{2}-\d{2}T/);
  // Next session: project-wide rules live in CLAUDE.md, which Claude Code loads by itself.
  assert.match(p.claudeMd(), /Use pnpm, not npm — the lockfile is pnpm-lock.yaml _\(Arslan, \d{4}-\d{2}-\d{2}; R1\)_/);
  assert.doesNotMatch(p.claudeMd(), /Use pnpm for installs/);
});

test('2a. a rule ends when its condition is met (branch merged)', () => {
  const p = project();
  p.sh('checkout', '-qb', 'redesign');
  fs.appendFileSync(path.join(p.dir, 'src/pages/checkout/Checkout.tsx'), '// new\n');
  p.sh('commit', '-qam', 'redesign wip');
  p.sh('checkout', '-q', 'main');
  const r = p.cli(['remember'], JSON.stringify({
    text: 'Leave the checkout page alone', why: 'Sara is rewriting it', by: 'Sara',
    scope: { paths: ['src/pages/checkout/**'] }, until: { text: 'the redesign is merged', branch_merged: 'redesign' },
    enforce: { level: 'block', forbid_paths: ['src/pages/checkout/**'] },
  }));
  assert.equal(r.status, 0, r.stdout);
  const edit = { session_id: 's2', tool_name: 'Edit', tool_input: { file_path: path.join(p.dir, 'src/pages/checkout/Checkout.tsx'), old_string: 'x = 1', new_string: 'x = 2' } };
  assert.equal(decision(p.hook('PreToolUse', edit)), 'deny');
  p.sh('merge', '-q', '--no-ff', 'redesign', '-m', "Merge branch 'redesign'");
  const ups = p.hook('UserPromptSubmit', { session_id: 's2', prompt: 'continue' });
  assert.match(context(ups), /R1 has ended \(branch redesign is merged/);
  assert.equal(p.hook('PreToolUse', edit), null);
  assert.equal(p.rules().archive[0].status, 'expired');
});

test('2b. a branch that never had work of its own is not mistaken for merged', () => {
  const p = project();
  p.sh('branch', 'later-work');
  p.cli(['remember'], JSON.stringify({ text: 'Keep the API frozen', scope: { paths: ['src/api/**'] }, until: { branch_merged: 'later-work' } }));
  p.hook('UserPromptSubmit', { session_id: 's', prompt: 'hi' });
  assert.equal(p.rules().rules.length, 1);
});

test('2c. a spoken end condition is noticed, and instructions that point at moved code are caught', () => {
  const p = project();
  p.cli(['remember'], JSON.stringify({ text: 'Do not bump dependencies', why: 'release freeze', until: { text: 'the Q4 release is out' }, scope: { keywords: ['dependency', 'upgrade'] } }));
  const ups = p.hook('UserPromptSubmit', { session_id: 's', prompt: 'The Q4 release is out! Please upgrade react.' });
  assert.match(context(ups), /expire R1/);

  p.cli(['remember'], JSON.stringify({ text: 'Go through withRetry() in `src/api/client.ts`', scope: { paths: ['src/api/**'] }, new_despite_similar: true }));
  p.sh('mv', 'src/api', 'src/http');
  p.sh('commit', '-qam', 'move api');
  const post = p.hook('PostToolUse', { session_id: 's', tool_name: 'Bash', tool_input: { command: 'git mv src/api src/http' }, tool_response: { stdout: '' } });
  assert.match(context(post), /R2 pointed at src\/api; it now points at src\/http/);
  assert.match(context(post), /CLAUDE.md line 4 is now stale: `src\/api\/client.ts` no longer exists — it moved to `src\/http\/client.ts`/);
  assert.deepEqual(p.rules().rules.find((r) => r.id === 'R2').scope.paths, ['src/http/**']);
});

test('3. a rule comes up only where it belongs', () => {
  const p = project();
  p.cli(['remember'], JSON.stringify({ text: 'Never call fetch directly; use withRetry()', why: 'the gateway rate-limits', scope: { paths: ['src/api/**'] } }));
  p.hook('SessionStart', { session_id: 's3', source: 'startup' });
  assert.doesNotMatch(p.claudeMd(), /withRetry/, 'scoped rules stay out of CLAUDE.md');
  const elsewhere = p.hook('PostToolUse', { session_id: 's3', tool_name: 'Read', tool_input: { file_path: path.join(p.dir, 'src/pages/checkout/Checkout.tsx') } });
  assert.equal(elsewhere, null);
  assert.equal(p.hook('UserPromptSubmit', { session_id: 's3', prompt: 'polish the checkout page copy' }), null);
  const edit = { session_id: 's3', tool_name: 'Edit', tool_input: { file_path: path.join(p.dir, 'src/api/client.ts'), old_string: 'y = 1', new_string: 'y = 2' } };
  const first = p.hook('PreToolUse', edit);
  assert.equal(decision(first), 'deny');
  assert.match(reason(first), /withRetry/);
  assert.equal(p.hook('PreToolUse', edit), null, 'shown once; the retried edit goes through');
  const read = p.hook('PostToolUse', { session_id: 's3', tool_name: 'Read', tool_input: { file_path: path.join(p.dir, 'src/api/client.ts') } });
  assert.equal(read, null, 'not repeated in the same session');
  const s4 = p.hook('PostToolUse', { session_id: 's4', tool_name: 'Read', tool_input: { file_path: path.join(p.dir, 'src/api/client.ts') } });
  assert.match(context(s4), /withRetry/);
});

test('4. a failure fixed by another command becomes a lesson; repeated failures teach themselves', () => {
  const p = project();
  p.hook('UserPromptSubmit', { session_id: 'a', prompt: 'run the tests' });
  p.hook('PostToolUseFailure', { session_id: 'a', tool_use_id: '1', tool_name: 'Bash', tool_input: { command: 'npm test' }, error: 'Exit code 1\nsh: vitest: not found' });
  const ok = p.hook('PostToolUse', { session_id: 'a', tool_use_id: '2', tool_name: 'Bash', tool_input: { command: 'pnpm test' }, tool_response: { stdout: 'ok' } });
  assert.match(context(ok), /`npm test` failed .*`pnpm test` worked/);
  assert.match(p.hook('Stop', { session_id: 'a', stop_hook_active: false }).reason, /lesson/);
  // Not recorded; it fails again in another session -> the plugin records the lesson itself.
  p.hook('PostToolUseFailure', { session_id: 'b', tool_use_id: '3', tool_name: 'Bash', tool_input: { command: 'npm test' }, error: 'Exit code 1\nsh: vitest: not found' });
  const pre = p.hook('PreToolUse', { session_id: 'b', tool_name: 'Bash', tool_input: { command: 'npm test' } });
  assert.match(context(pre), /what worked instead: `pnpm test`/);
  assert.match(context(pre), /Recorded this as lesson R1/);
  const lesson = p.rules().rules[0];
  assert.equal(lesson.kind, 'lesson');
  assert.ok(new RegExp(lesson.scope.commands[0]).test('npm test'));
});

test('5. instructions stay clean: duplicates and contradictions are refused, outdated lines replaced, CLAUDE.md linted', () => {
  const p = project();
  assert.equal(p.cli(['remember'], JSON.stringify({ text: 'Use pnpm, not npm' })).status, 3, 'overlaps CLAUDE.md lines');
  assert.equal(p.cli(['remember'], JSON.stringify({ text: 'Use pnpm, not npm', replaces_claude_md_line: ['- Use pnpm for installs', '- Use pnpm to install packages'] })).status, 0);
  const dup = p.cli(['remember'], JSON.stringify({ text: 'Always use npm' }));
  assert.equal(dup.status, 3);
  assert.match(dup.stdout, /CONTRADICT/);
  assert.equal(p.cli(['remember'], JSON.stringify({ text: 'Always use npm', why: 'we moved back to npm workspaces', replaces: 'R1' })).status, 0);
  const md = p.claudeMd();
  assert.equal((md.match(/pnpm/g) || []).length, 0, 'old rule gone from CLAUDE.md');
  assert.equal((md.match(/<!-- never-say-it-twice:begin/g) || []).length, 1, 'one managed block');
  assert.equal(p.rules().archive[0].status, 'superseded');
  const lint = p.cli(['lint']).stdout;
  assert.match(lint, /script "test:unit" is not in package.json/);
});

test('6. a rule that keeps getting broken is blocked instead of reminded', () => {
  const p = project();
  p.cli(['remember'], JSON.stringify({ text: 'Never run database migrations from Claude', why: 'prod incident in March', enforce: { forbid_commands: ['\\bprisma migrate\\b'] } }));
  const run = { tool_name: 'Bash', tool_input: { command: 'npx prisma migrate deploy' } };
  const first = p.hook('PreToolUse', { session_id: 'x', ...run });
  assert.equal(decision(first), undefined);
  assert.match(context(first), /Break #1/);
  p.hook('UserPromptSubmit', { session_id: 'x', prompt: 'I told you not to run migrations!' });
  const second = p.hook('PreToolUse', { session_id: 'x', ...run });
  assert.equal(decision(second), 'deny');
  assert.match(reason(second), /broken 2 times, so it is enforced/);
  assert.equal(p.rules().rules[0].enforce.level, 'block');
  // A kept lesson ignored twice gets a check and a block by itself.
  p.cli(['remember'], JSON.stringify({ text: 'Use `make test`, not `go test ./...`', kind: 'lesson', scope: { commands: ['^go test'] } }));
  for (const [i, s] of [['1', 't1'], ['2', 't2']]) {
    p.hook('UserPromptSubmit', { session_id: s, prompt: 'test it' });
    p.hook('PostToolUseFailure', { session_id: s, tool_use_id: i, tool_name: 'Bash', tool_input: { command: 'go test ./...' }, error: 'Exit code 1\nmissing generated code' });
  }
  assert.equal(decision(p.hook('PreToolUse', { session_id: 't3', tool_name: 'Bash', tool_input: { command: 'go test ./...' } })), 'deny');
});

test('never keeps a secret', () => {
  const p = project();
  const fake = ['sk', 'ant', 'api03', 'x'.repeat(24)].join('-');
  fs.writeFileSync(path.join(p.dir, '.env'), 'DB_PASSWORD=hunter2hunter2\n');
  const dbUrl = ['postgres:', '', 'u:pw1234@db', 'x'].join('/'); // built at runtime so the repo holds no credential-shaped URL
  p.cli(['remember'], JSON.stringify({ text: `Call the API with ${fake}`, why: `db pass is hunter2hunter2, see DATABASE_URL=${dbUrl}`, new_despite_similar: true }));
  p.hook('PostToolUseFailure', { session_id: 'z', tool_use_id: '9', tool_name: 'Bash', tool_input: { command: `curl -H "Authorization: Bearer ${'abc123'.repeat(6)}" https://x` }, error: `Exit code 1\nerror: token ${fake} rejected` });
  const everything = [fs.readFileSync(path.join(p.dir, '.claude/memory/rules.json'), 'utf8'), p.claudeMd()];
  for (const f of walk(p.data)) everything.push(fs.readFileSync(f, 'utf8'));
  const all = everything.join('\n');
  assert.ok(!all.includes(fake));
  assert.ok(!all.includes('hunter2hunter2'));
  assert.ok(!all.includes('pw1234'));
  assert.ok(!all.includes('abc123abc123'));
});

test('memory commands run without a permission prompt, anything chained to them does not', () => {
  const p = project();
  const allow = (c) => decision(p.hook('PreToolUse', { session_id: 'p', tool_name: 'Bash', tool_input: { command: c } }));
  assert.equal(allow(`node "${CLI}" list`), 'allow');
  assert.equal(allow(`node "${CLI}" expire R1 "redesign merged"`), 'allow');
  assert.equal(allow(`node "${CLI}" remember <<'JSON'\n{"text":"a"}\nJSON`), 'allow');
  assert.notEqual(allow(`node "${CLI}" list; rm -rf /`), 'allow');
  assert.notEqual(allow(`node "${CLI}" remember <<'JSON'\n{}\nJSON\nrm -rf /tmp/x\nJSON`), 'allow');
  assert.notEqual(allow(`node "${CLI}" expire R1 "$(whoami)"`), 'allow');
});

function walk(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? walk(path.join(dir, e.name)) : [path.join(dir, e.name)]));
}
