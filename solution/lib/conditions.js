'use strict';
// "Until" conditions: when is a temporary rule over? Each check is cheap and read-only (git + filesystem).
const fs = require('fs');
const path = require('path');
const { git, today } = require('./util');

function defaultBranch(root) {
  const head = git(root, ['symbolic-ref', '--quiet', '--short', 'refs/remotes/origin/HEAD']);
  if (head) return head.replace(/^origin\//, '');
  for (const b of ['main', 'master', 'trunk', 'develop']) {
    if (git(root, ['rev-parse', '--verify', '--quiet', `refs/heads/${b}`])) return b;
  }
  return git(root, ['rev-parse', '--abbrev-ref', 'HEAD']);
}

function refsFor(root, branch) {
  return [branch, `origin/${branch}`].filter((r) => git(root, ['rev-parse', '--verify', '--quiet', r]));
}

function tipOf(root, branch) {
  for (const r of [branch, `origin/${branch}`]) {
    const sha = git(root, ['rev-parse', '--verify', '--quiet', `${r}^{commit}`]);
    if (sha) return sha;
  }
  return null;
}

// Called when a rule is saved: remember facts we need later to tell "merged" from "never started".
function prepare(root, until) {
  if (!until) return until;
  if (until.branch_merged) {
    const base = defaultBranch(root);
    const tip = tipOf(root, until.branch_merged);
    until._base = base;
    // A branch whose tip is already in the base has no work of its own yet, so its tip proves nothing later.
    if (tip && base && git(root, ['merge-base', '--is-ancestor', tip, base]) === null) until._tip = tip;
    else if (tip) until._start_tip = tip;
  }
  return until;
}

const inRef = (root, sha, ref) => git(root, ['merge-base', '--is-ancestor', sha, ref]) !== null;

function branchMerged(root, rule) {
  const u = rule.until;
  const base = u._base || defaultBranch(root);
  if (!base || base === u.branch_merged) return null;
  const bases = refsFor(root, base);
  // 1) The work the branch had when the rule was made is now reachable from the default branch.
  if (u._tip) for (const b of bases) if (inRef(root, u._tip, b)) return `branch ${u.branch_merged} is merged into ${b}`;
  // 2) The branch had no work of its own yet: look for a merge commit on the default branch that brought
  //    in the branch's current tip (a freshly cut, empty branch is never mistaken for a merged one).
  const tip = tipOf(root, u.branch_merged);
  if (tip && tip !== u._start_tip) {
    const since = (rule.at || '').slice(0, 10) || '1970-01-01';
    for (const b of bases) {
      const merges = git(root, ['log', b, '--merges', `--since=${since}`, '--format=%P', '-n', '200']) || '';
      for (const line of merges.split('\n')) {
        const parents = line.split(' ').slice(1);
        if (parents.some((p) => p === tip || inRef(root, tip, p))) return `branch ${u.branch_merged} is merged into ${b}`;
      }
    }
  }
  // 2) Squash / rebase merges: a commit on the default branch since the rule was made names the branch.
  const since = (rule.at || '').slice(0, 10) || '1970-01-01';
  for (const b of bases) {
    const hit = git(root, ['log', b, `--since=${since}`, '-i', '-F', `--grep=${u.branch_merged}`, '--format=%h %s', '-n', '1']);
    if (hit) return `default branch has "${hit.slice(0, 80)}"`;
  }
  return null;
}

// Returns a reason string when the rule's condition is met, otherwise null.
function conditionMet(root, rule) {
  const u = rule.until;
  if (!u) return null;
  if (u.date && today() >= String(u.date).slice(0, 10)) return `the date ${u.date} has passed`;
  if (u.path_exists && fs.existsSync(path.join(root, u.path_exists))) return `${u.path_exists} now exists`;
  if (u.path_missing && !fs.existsSync(path.join(root, u.path_missing))) return `${u.path_missing} no longer exists`;
  if (u.branch_merged) {
    const r = branchMerged(root, rule);
    if (r) return r;
  }
  if (u.commit_grep) {
    const base = defaultBranch(root);
    const since = (rule.at || '').slice(0, 10) || '1970-01-01';
    const hit = base && git(root, ['log', base, `--since=${since}`, '-i', '-F', `--grep=${u.commit_grep}`, '--format=%h %s', '-n', '1']);
    if (hit) return `commit "${hit.slice(0, 80)}" landed`;
  }
  return null;
}

function machineCheckable(until) {
  return !!(until && (until.date || until.path_exists || until.path_missing || until.branch_merged || until.commit_grep));
}

module.exports = { conditionMet, prepare, defaultBranch, machineCheckable };
