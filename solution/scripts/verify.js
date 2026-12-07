#!/usr/bin/env node
'use strict';
// never-say-it-twice: check changes against the project's kept rules, outside Claude.
// Self-contained on purpose: the plugin copies this file to .claude/memory/verify.js so a git pre-commit
// hook, CI or a teammate without the plugin can run it. It only reads .claude/memory/rules.json.
//
//   node .claude/memory/verify.js --staged        staged changes (pre-commit)
//   node .claude/memory/verify.js --base main     changes since main (CI)
//   node .claude/memory/verify.js --all           every tracked file, whole content
//
// Exit 1 when a rule with a check is broken; 0 otherwise.
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');

function git(root, args) {
  try {
    return execFileSync('git', args, { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], maxBuffer: 64 << 20 });
  } catch {
    return null;
  }
}

function globToRegex(glob) {
  let g = String(glob).trim().replace(/^\.?\//, '');
  const magic = /[*?{]/.test(g);
  if (g.endsWith('/')) g += '**';
  else if (!magic && !/\.[A-Za-z0-9]+$/.test(g.split('/').pop())) g += '{,/**}';
  const conv = (s) =>
    s
      .replace(/[.+^$()|[\]\\]/g, '\\$&')
      .replace(/\*\*\//g, '\u0001')
      .replace(/\*\*/g, '\u0002')
      .replace(/\*/g, '[^/]*')
      .replace(/\?/g, '[^/]')
      .replace(/\u0001/g, '(?:.*/)?')
      .replace(/\u0002/g, '.*');
  let re = '';
  for (let i = 0; i < g.length; i++) {
    if (g[i] === '{') {
      const end = g.indexOf('}', i);
      if (end > i) {
        re += '(?:' + g.slice(i + 1, end).split(',').map(conv).join('|') + ')';
        i = end;
        continue;
      }
    }
    let j = i;
    while (j < g.length && g[j] !== '{') j++;
    re += conv(g.slice(i, j));
    i = j - 1;
  }
  return new RegExp((g.includes('/') ? '^' : '^(?:.*/)?') + re + '$');
}
const matchAny = (globs, p) => (globs || []).some((g) => globToRegex(g).test(p));
const rx = (src, flags) => {
  try {
    return new RegExp(src, flags);
  } catch {
    return null;
  }
};

// Files where a written-down shell command would later be run: scripts, CI, Makefiles, package.json.
const SCRIPTISH = /(^|\/)(Makefile|Dockerfile|justfile|package\.json|[^/]+\.(sh|bash|zsh|ya?ml|mk|toml))$/;

// { file -> added text } for the chosen mode.
function changes(root, mode, base) {
  const out = new Map();
  if (mode === 'all') {
    for (const f of (git(root, ['ls-files']) || '').split('\n').filter(Boolean)) {
      try {
        const st = fs.statSync(path.join(root, f));
        if (st.size < 1 << 20) out.set(f, fs.readFileSync(path.join(root, f), 'utf8'));
      } catch {
        /* deleted or unreadable */
      }
    }
    return out;
  }
  const args = mode === 'staged' ? ['diff', '--cached', '-U0', '--no-color'] : ['diff', '-U0', '--no-color', `${base}...HEAD`];
  let file = null;
  for (const line of (git(root, args) || '').split('\n')) {
    if (line.startsWith('+++ ')) {
      file = line.slice(4).replace(/^b\//, '');
      if (file === '/dev/null') file = null;
      else if (!out.has(file)) out.set(file, '');
    } else if (file && line.startsWith('+') && !line.startsWith('+++')) out.set(file, out.get(file) + line.slice(1) + '\n');
  }
  // Deleted or renamed-away files are changes to those paths too.
  const del = mode === 'staged' ? ['diff', '--cached', '--name-only', '--diff-filter=D'] : ['diff', '--name-only', '--diff-filter=D', `${base}...HEAD`];
  for (const f of (git(root, del) || '').split('\n').filter(Boolean)) if (!out.has(f)) out.set(f, '');
  return out;
}

function verify(root, mode = 'staged', base = 'main') {
  let mem;
  try {
    mem = JSON.parse(fs.readFileSync(path.join(root, '.claude', 'memory', 'rules.json'), 'utf8'));
  } catch {
    return { problems: [], checked: 0 };
  }
  const today = new Date().toISOString().slice(0, 10);
  const rules = (mem.rules || []).filter((r) => r.status !== 'stale' && !(r.until && r.until.date && today >= r.until.date));
  const files = changes(root, mode, base);
  const problems = [];
  let checked = 0;
  for (const r of rules) {
    const e = r.enforce || {};
    const scope = (r.scope && r.scope.paths) || [];
    if (!(e.forbid_paths || []).length && !(e.forbid_content || []).length && !(e.forbid_commands || []).length) continue;
    checked++;
    const label = `${r.id}: ${r.text}${r.why ? ` (why: ${r.why})` : ''}`;
    for (const [f, added] of files) {
      if (mode !== 'all' && matchAny(e.forbid_paths, f)) problems.push(`${f}: changes a path this rule protects. ${label}`);
      if (scope.length && !matchAny(scope, f)) continue;
      for (const src of e.forbid_content || []) {
        const re = rx(src, 'm');
        const line = re && added.split('\n').find((l) => re.test(l));
        if (line != null) problems.push(`${f}: "${line.trim().slice(0, 100)}" breaks ${label}`);
      }
      if (SCRIPTISH.test(f))
        for (const src of e.forbid_commands || []) {
          const re = rx(src, 'im');
          const line = re && added.split('\n').find((l) => re.test(l.replace(/^\s*(?:-\s*)?(?:run:\s*|"[\w:-]+":\s*")?/, '')));
          if (line != null) problems.push(`${f}: "${line.trim().slice(0, 100)}" runs a command that breaks ${label}`);
        }
    }
  }
  return { problems, checked };
}

module.exports = { verify, globToRegex };

if (require.main === module) {
  const argv = process.argv.slice(2);
  const root = (git(process.cwd(), ['rev-parse', '--show-toplevel']) || process.cwd()).trim();
  const mode = argv.includes('--all') ? 'all' : argv.includes('--base') ? 'base' : 'staged';
  const base = argv[argv.indexOf('--base') + 1] || 'main';
  const { problems, checked } = verify(root, mode, base);
  if (problems.length) {
    process.stderr.write(`never-say-it-twice: ${problems.length} change(s) break kept project rules:\n${problems.map((p) => '  - ' + p).join('\n')}\n`);
    process.stderr.write('Fix them, or if a rule is over, end it in Claude Code ("that rule no longer applies").\n');
    process.exit(1);
  }
  if (argv.includes('--verbose')) process.stdout.write(`never-say-it-twice: ${checked} rule check(s) passed.\n`);
}
