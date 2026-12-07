// never-say-it-twice: version check before anything else is loaded. Kept to syntax any Node.js parses,
// so an old Node gets one clear message at session start instead of a syntax error on every hook.
var major = Number(process.versions.node.split('.')[0]);
if (major < 16) {
  process.stdin.resume();
  process.stdin.on('data', function () {});
  process.stdin.on('end', function () {
    if (process.argv[2] === 'SessionStart')
      process.stdout.write(JSON.stringify({ systemMessage: 'never-say-it-twice is installed but not running: it needs Node.js 16 or newer, found ' + process.version + '.' }));
    process.exit(0);
  });
} else {
  require('./hook.js');
}
