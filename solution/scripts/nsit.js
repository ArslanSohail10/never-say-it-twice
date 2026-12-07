#!/usr/bin/env node
// nsit: the command Claude (or you) uses to read and change the project memory. See lib/cli.js.
// Kept to syntax any Node.js parses, so an old Node gets a clear message instead of a syntax error.
var major = Number(process.versions.node.split('.')[0]);
if (major < 16) {
  process.stdout.write('never-say-it-twice needs Node.js 16 or newer (found ' + process.version + ').\n');
  process.exit(1);
}
require('../lib/cli.js');
