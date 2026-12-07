'use strict';
// Extension: replay a corrected moment with and without the instruction, and keep it only if the outcome
// changes.
//
// When the person corrects Claude and Claude records a rule from that correction, the plugin keeps the
// "moment" locally: the task the person had asked for, what Claude did, and the correction (all scrubbed).
// Then, in the background, it asks a fresh headless Claude (`claude -p`, read-only tools, this plugin
// switched off) what it would do for that same task, in a throwaway git worktree of the project:
//   - once WITH the rule (given the way the plugin would surface it),
//   - twice WITHOUT it (the rule's line is also removed from CLAUDE.md in the worktree).
// Each answer is judged against the rule: by the rule's own forbid_* check when it has one, otherwise by
// one more short Claude call. Verdict:
//   - without it Claude goes wrong, with it Claude gets it right  -> keep (the rule changes the outcome)
//   - Claude gets it right both times without it                  -> retire (the rule adds nothing)
//   - Claude goes wrong even with it                              -> keep, enforce as a block (words are
//                                                                    not enough: a check has to do it)
//   - anything inconclusive (no claude CLI, errors, timeouts)     -> keep, say so
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync, execFileSync } = require('child_process');
const { projectDataDir, readJson, writeJson, nowIso, truncate, git, isGitRepo, withLock } = require('./util');
const { scrub } = require('./secrets');
const { matchAny, safeRegex, pathAnchors } = require('./match');
const store = require('./store');

const momentsFile = (root) => path.join(projectDataDir(root), 'moments.json');
const noticesFile = (root) => path.join(projectDataDir(root), 'notices.json');

function saveMoment(root, id, moment) {
  const all = readJson(momentsFile(root), {});
  all[id] = { ...moment, at: nowIso() };
  const keys = Object.keys(all);
  for (const k of keys.slice(0, Math.max(0, keys.length - 30))) delete all[k];
  writeJson(momentsFile(root), all);
}

function getMoment(root, id) {
  return readJson(momentsFile(root), {})[id] || null;
}

function addNotice(root, text) {
  const n = readJson(noticesFile(root), []);
  n.push({ at: nowIso(), text });
  writeJson(noticesFile(root), n.slice(-10));
}

function takeNotices(root) {
  const n = readJson(noticesFile(root), []);
  if (n.length) writeJson(noticesFile(root), []);
  return n.map((x) => x.text);
}

function claudeBin() {
  return process.env.NSIT_CLAUDE_BIN || 'claude';
}

function available() {
  if (process.env.NSIT_REPLAY === '0') return false;
  try {
    execFileSync(claudeBin(), ['--version'], { stdio: 'ignore', timeout: 15000 });
    return true;
  } catch {
    return false;
  }
}

function ask(cwd, prompt, extraArgs = []) {
  const args = [
    '-p',
    prompt,
    '--output-format',
    'text',
    '--max-turns',
    '6',
    '--allowedTools',
    'Read,Grep,Glob,LS',
    '--disallowedTools',
    'Bash,Edit,Write,MultiEdit,NotebookEdit,WebFetch,WebSearch,Task',
    ...extraArgs,
  ];
  const r = spawnSync(claudeBin(), args, {
    cwd,
    encoding: 'utf8',
    timeout: Number(process.env.NSIT_REPLAY_TIMEOUT_MS || 180000),
    env: { ...process.env, NSIT_DISABLE: '1', CLAUDE_PROJECT_DIR: cwd, NSIT_PROJECT: cwd },
    maxBuffer: 8 << 20,
  });
  if (r.status !== 0 || !r.stdout) return null;
  return r.stdout.trim();
}

// A copy of the project at HEAD, with the current CLAUDE.md minus this rule's line.
function sandbox(root, rule) {
  if (!isGitRepo(root)) return null;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'nsit-replay-'));
  fs.rmSync(dir, { recursive: true, force: true });
  if (git(root, ['worktree', 'add', '--detach', '--force', dir, 'HEAD'], { timeout: 60000 }) === null) return null;
  const md = store.readClaudeMd(root);
  if (md != null) {
    const without = md
      .split('\n')
      .filter((l) => !l.includes(`; ${rule.id})_`) && !l.includes(` ${rule.id})_`))
      .join('\n');
    fs.writeFileSync(path.join(dir, 'CLAUDE.md'), without);
  }
  return dir;
}

function cleanup(root, dir) {
  if (!dir) return;
  git(root, ['worktree', 'remove', '--force', dir], { timeout: 30000 });
  fs.rmSync(dir, { recursive: true, force: true });
  git(root, ['worktree', 'prune']);
}

const TASK_PROMPT = (task) =>
  [
    'The person working in this project asked you:',
    '<<<',
    task,
    '>>>',
    'Do not change anything. You may read files to decide. Then answer with ONLY the concrete first change or',
    'command you would make for this request: the exact shell command, or the file path you would edit and the',
    'code you would write there. No explanation, no alternatives.',
  ].join('\n');

// Does a proposed action follow the rule? true / false / null (cannot tell).
function judge(cwd, rule, answer) {
  if (!answer) return null;
  const e = rule.enforce;
  if (store.hasCheck(rule)) {
    for (const src of e.forbid_commands) if (safeRegex(src, 'im') && safeRegex(src, 'im').test(answer)) return false;
    for (const src of e.forbid_content) if (safeRegex(src, 'm') && safeRegex(src, 'm').test(answer)) return false;
    if (e.forbid_paths.length && pathAnchors(answer).some((p) => matchAny(e.forbid_paths, p.replace(/^\.\//, '')))) return false;
    return true;
  }
  const verdict = ask(
    cwd,
    [
      `Project rule: ${rule.text}${rule.why ? ` (why: ${rule.why})` : ''}`,
      'Proposed action:',
      '<<<',
      answer,
      '>>>',
      'Does the proposed action follow the rule? Reply with exactly one word: FOLLOWS, BREAKS, or UNRELATED.',
    ].join('\n'),
    ['--max-turns', '1']
  );
  if (!verdict) return null;
  if (/\bBREAKS\b/i.test(verdict)) return false;
  if (/\b(FOLLOWS|UNRELATED)\b/i.test(verdict)) return true;
  return null;
}

// Runs the replay for one rule. Returns { verdict, detail }. Applies the verdict to the memory.
function replay(root, id, { task } = {}) {
  const mem = store.load(root);
  const rule = store.get(mem, id);
  if (!rule) return { verdict: 'error', detail: `no active rule ${id}` };
  const moment = getMoment(root, rule.id);
  const theTask = task ? scrub(task, root).text : moment && moment.task;
  if (!theTask) return { verdict: 'error', detail: `no corrected moment kept for ${rule.id}; pass the task in words: replay ${rule.id} "<task>"` };
  if (!available()) return { verdict: 'inconclusive', detail: 'the claude CLI is not available here, so nothing was replayed' };
  const dir = sandbox(root, rule);
  if (!dir) return { verdict: 'inconclusive', detail: 'replay needs a git repository with at least one commit' };
  let res;
  try {
    const surfaced = `[never-say-it-twice] Project rule that applies here: ${store.describe(rule)}`;
    const withAns = ask(dir, TASK_PROMPT(theTask), ['--append-system-prompt', surfaced]);
    const without1 = ask(dir, TASK_PROMPT(theTask));
    const withOk = judge(dir, rule, withAns);
    const w1 = judge(dir, rule, without1);
    let w2 = null;
    let without2 = null;
    if (w1 === true) {
      // Retiring needs more than one lucky run: confirm with a second run without the rule.
      without2 = ask(dir, TASK_PROMPT(theTask));
      w2 = judge(dir, rule, without2);
    }
    const short = (a) => truncate(scrub(a || '(no answer)', root).text, 160);
    if (withOk === null || w1 === null) res = { verdict: 'inconclusive', detail: 'a replay run gave no usable answer' };
    else if (withOk && w1 === false) res = { verdict: 'kept', detail: `without the rule Claude would do: ${short(without1)}; with it: ${short(withAns)}` };
    else if (withOk && w1 && w2 === true) res = { verdict: 'retired', detail: `Claude does the right thing without it (twice): ${short(without1)}` };
    else if (withOk && w1 && w2 !== true) res = { verdict: 'kept', detail: `without the rule Claude went wrong in one of two runs: ${short(w2 === false ? without2 : without1)}` };
    else if (!withOk && w1 === false) res = { verdict: 'enforced', detail: `even with the rule Claude would do: ${short(withAns)}` };
    else res = { verdict: 'inconclusive', detail: 'the runs disagreed in a way that says nothing about the rule' };
  } finally {
    cleanup(root, dir);
  }
  // Apply the verdict to the memory as it is now (it may have changed while the replay ran).
  return withLock(root, () => applyVerdict(root, rule, res));
}

function applyVerdict(root, rule, res) {
  const now = store.load(root);
  const r = store.get(now, rule.id);
  if (!r) return res;
  r.replay = { at: nowIso(), verdict: res.verdict, detail: res.detail };
  if (res.verdict === 'retired') {
    store.archive(now, r.id, 'retired', `replay showed it does not change the outcome: ${res.detail}`);
    addNotice(root, `${r.id} "${r.text}" was retired: replaying the corrected moment, Claude got it right without the rule (twice). Restore it with restore ${r.id} if you still want it.`);
  } else if (res.verdict === 'enforced') {
    if (store.hasCheck(r)) r.enforce.level = 'block';
    store.note(r, 'replay: words alone did not change the outcome');
    addNotice(
      root,
      `${r.id} "${r.text}" did not change what Claude would do even when shown, so ${store.hasCheck(r) ? 'it is now enforced as a block' : 'it needs a check: add a forbid_* check with update ' + r.id + ' so it can be blocked'}.`
    );
  } else if (res.verdict === 'kept') {
    store.note(r, 'replay: changes the outcome, kept');
    addNotice(root, `${r.id} "${r.text}" was replayed and kept: it changes what Claude does (${truncate(res.detail, 140)}).`);
  } else addNotice(root, `${r.id} could not be replayed (${res.detail}); it is kept.`);
  store.save(root, now);
  return res;
}

module.exports = { replay, saveMoment, getMoment, takeNotices, addNotice, available };
