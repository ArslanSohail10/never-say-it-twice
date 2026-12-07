'use strict';
// Extension: back an instruction with a real check that also runs outside Claude.
// 1. Copies the self-contained verifier to .claude/memory/verify.js (commit it: CI and teammates can run it).
// 2. Adds a small marked block to the git pre-commit hook that runs it on staged changes.
// 3. Detects the project's own linters/test runners and says which native check would fit each rule, so
//    Claude can propose the lint rule or test (the person accepts or declines that edit as usual).
const fs = require('fs');
const path = require('path');
const { PLUGIN_ROOT, git, isGitRepo } = require('./util');
const store = require('./store');

const BEGIN = '# never-say-it-twice:begin';
const END = '# never-say-it-twice:end';
const VERIFY_REL = '.claude/memory/verify.js';

function installVerifier(root) {
  const src = fs.readFileSync(path.join(PLUGIN_ROOT, 'scripts', 'verify.js'), 'utf8');
  const dest = path.join(root, VERIFY_REL);
  let cur = null;
  try {
    cur = fs.readFileSync(dest, 'utf8');
  } catch {
    /* not there yet */
  }
  if (cur === src) return false;
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  fs.writeFileSync(dest, src);
  return true;
}

// Returns 'installed' | 'present' | a reason it was left alone.
function installPreCommit(root) {
  if (!isGitRepo(root)) return 'not a git repository';
  if (git(root, ['config', '--get', 'core.hooksPath'])) return 'core.hooksPath is set (husky or similar): add `node .claude/memory/verify.js --staged` to that pre-commit hook';
  const hooksDir = git(root, ['rev-parse', '--git-path', 'hooks']);
  if (!hooksDir) return 'could not find the hooks folder';
  const file = path.resolve(root, hooksDir, 'pre-commit');
  let text = '';
  try {
    text = fs.readFileSync(file, 'utf8');
  } catch {
    /* new hook */
  }
  if (text.includes(BEGIN)) return 'present';
  const block = [
    BEGIN,
    '# Checks staged changes against the rules kept by the never-say-it-twice Claude Code plugin.',
    '# Skipped (never blocking the commit) when Node.js 16+ is not available.',
    `if [ -f "${VERIFY_REL}" ] && command -v node >/dev/null 2>&1 && node -e 'process.exit(parseInt(process.versions.node, 10) < 16 ? 1 : 0)'; then node "${VERIFY_REL}" --staged || exit 1; fi`,
    END,
  ].join('\n');
  let next;
  if (!text.trim()) next = `#!/bin/sh\n${block}\n`;
  else if (text.startsWith('#!')) {
    const nl = text.indexOf('\n');
    next = text.slice(0, nl + 1) + block + '\n' + text.slice(nl + 1);
  } else next = block + '\n' + text;
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, next);
  fs.chmodSync(file, 0o755);
  return 'installed';
}

function exists(root, ...names) {
  return names.some((n) => fs.existsSync(path.join(root, n)));
}

// Native checks this project already runs, and what each could express.
function nativeTools(root) {
  const tools = [];
  let pkg = {};
  try {
    pkg = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8'));
  } catch {
    /* no package.json */
  }
  const deps = { ...(pkg.dependencies || {}), ...(pkg.devDependencies || {}) };
  if (deps.eslint || exists(root, '.eslintrc', '.eslintrc.js', '.eslintrc.json', '.eslintrc.cjs', 'eslint.config.js', 'eslint.config.mjs'))
    tools.push({ name: 'ESLint', content: 'no-restricted-syntax / no-restricted-imports / no-restricted-properties', paths: 'an "overrides"/files block for the folder' });
  if (deps['@biomejs/biome'] || exists(root, 'biome.json')) tools.push({ name: 'Biome', content: 'noRestrictedImports / a GritQL plugin rule' });
  if (exists(root, 'ruff.toml', '.ruff.toml') || /\[tool\.ruff/.test(read(root, 'pyproject.toml'))) tools.push({ name: 'Ruff', content: 'flake8-tidy-imports banned-api / TID251' });
  if (exists(root, 'detekt.yml', 'config/detekt/detekt.yml') || /detekt/.test(read(root, 'build.gradle.kts') + read(root, 'build.gradle')))
    tools.push({ name: 'detekt', content: 'ForbiddenImport / ForbiddenMethodCall / ForbiddenComment' });
  if (exists(root, '.editorconfig') && /ktlint/.test(read(root, 'build.gradle.kts') + read(root, 'build.gradle'))) tools.push({ name: 'ktlint', content: 'a custom rule set' });
  if (exists(root, '.golangci.yml', '.golangci.yaml')) tools.push({ name: 'golangci-lint', content: 'forbidigo / depguard' });
  if (exists(root, '.rubocop.yml')) tools.push({ name: 'RuboCop', content: 'Style/... or a custom cop' });
  if (exists(root, 'CODEOWNERS', '.github/CODEOWNERS')) tools.push({ name: 'CODEOWNERS', paths: 'an owner for the protected folder, so changes need their review' });
  if (exists(root, '.github/workflows')) tools.push({ name: 'GitHub Actions', ci: true });
  return tools;
}

function read(root, f) {
  try {
    return fs.readFileSync(path.join(root, f), 'utf8');
  } catch {
    return '';
  }
}

// Install the verifier + hook, mark the rules as backed, and describe what native check would fit each.
function backcheck(root, mem, rules) {
  const notes = [];
  const wrote = installVerifier(root);
  notes.push(wrote ? `Wrote ${VERIFY_REL} (commit it: it only reads .claude/memory/rules.json).` : `${VERIFY_REL} is up to date.`);
  const hook = installPreCommit(root);
  if (hook === 'installed') notes.push('Added a never-say-it-twice block to .git/hooks/pre-commit: commits that break these rules are refused, with or without Claude.');
  else if (hook === 'present') notes.push('The git pre-commit hook already runs it.');
  else notes.push(`Pre-commit hook not changed: ${hook}.`);
  const tools = nativeTools(root);
  if (tools.some((t) => t.ci)) notes.push(`CI: add a step \`node ${VERIFY_REL} --base origin/main\` to check pull requests too.`);
  for (const r of rules) {
    const e = r.enforce;
    if (!store.hasCheck(r)) {
      notes.push(`${r.id} has no forbid_* check yet, so nothing can verify it: add one with update ${r.id}.`);
      continue;
    }
    r.backed_by = [...new Set([...(r.backed_by || []), 'pre-commit: .claude/memory/verify.js'])];
    store.note(r, 'backed by .claude/memory/verify.js');
    const fit = [];
    if (e.forbid_content.length) for (const t of tools.filter((x) => x.content)) fit.push(`${t.name} (${t.content})`);
    if (e.forbid_paths.length) for (const t of tools.filter((x) => x.paths)) fit.push(`${t.name} (${t.paths})`);
    if (fit.length)
      notes.push(
        `${r.id} could also be a native check: ${fit.join('; ')}. Propose that edit to the person; when it is in place, record it: update ${r.id} {"backed_by":["<tool and rule>"]}.`
      );
    else if (e.forbid_content.length && !tools.length)
      notes.push(`${r.id}: no linter found here; if the project has tests, a small test that fails when /${e.forbid_content[0]}/ appears would back it too.`);
  }
  return notes;
}

module.exports = { backcheck, installVerifier, installPreCommit, nativeTools, VERIFY_REL };
