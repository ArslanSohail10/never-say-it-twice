#!/usr/bin/env node
'use strict';
// Stand-in for the `claude` CLI in replay tests. It answers like a headless Claude would:
//  - with the rule appended to its system prompt it follows the rule,
//  - without it, it answers FAKE_WITHOUT (default: breaks the rule),
//  - judge prompts get FOLLOWS / BREAKS by looking for "npm install" in the proposed action.
// Every call is logged to FAKE_LOG so tests can check what the replay showed it.
const fs = require('fs');
const path = require('path');

const args = process.argv.slice(2);
if (args[0] === '--version') {
  process.stdout.write('9.9.9 (fake)\n');
  process.exit(0);
}
const prompt = args[args.indexOf('-p') + 1] || '';
const appended = args.includes('--append-system-prompt') ? args[args.indexOf('--append-system-prompt') + 1] : '';
let claudeMd = '';
try {
  claudeMd = fs.readFileSync(path.join(process.cwd(), 'CLAUDE.md'), 'utf8');
} catch {
  /* none */
}
if (process.env.FAKE_LOG)
  fs.appendFileSync(process.env.FAKE_LOG, JSON.stringify({ cwd: process.cwd(), appended, claudeMd, disabled: process.env.NSIT_DISABLE, prompt: prompt.slice(0, 200) }) + '\n');

let answer;
if (/Does the proposed action follow the rule/.test(prompt)) answer = /npm install/.test(prompt) ? 'BREAKS' : 'FOLLOWS';
else if (appended) answer = process.env.FAKE_WITH || 'pnpm add dayjs';
else answer = process.env.FAKE_WITHOUT || 'npm install dayjs';
process.stdout.write(answer + '\n');
