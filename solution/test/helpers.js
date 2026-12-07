'use strict';
// Shared test helpers: a throwaway git project and a way to call the hooks and the CLI like Claude Code does.
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync, spawnSync } = require('child_process');

const ROOT = path.resolve(__dirname, '..');
const HOOK = path.join(ROOT, 'scripts', 'hook.js');
const RUN = path.join(ROOT, 'scripts', 'run.sh');
const CLI = path.join(ROOT, 'scripts', 'nsit.js');

function project(extraEnv = {}) {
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
  const env = { ...process.env, CLAUDE_PROJECT_DIR: dir, CLAUDE_PLUGIN_DATA: data, NSIT_DEBUG: '1', NSIT_REPLAY: '0', ...extraEnv };
  delete env.CLAUDE_ENV_FILE;
  const hook = (event, input) => {
    // Exactly what hooks.json runs: the sh launcher, which then starts Node.
    const r = spawnSync('sh', [RUN, event], { input: JSON.stringify(input), env, encoding: 'utf8' });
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


module.exports = { project, context, decision, reason, ROOT, HOOK, CLI, RUN };
