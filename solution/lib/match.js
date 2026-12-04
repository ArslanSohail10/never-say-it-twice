'use strict';
// Matching helpers: globs, text similarity (for duplicates/conflicts), and path anchors in prose.

const globCache = new Map();

// Minimal gitignore-flavoured glob: **, *, ?, {a,b}. A pattern without a slash matches at any depth;
// a plain folder ("src/legacy" or "src/legacy/") matches everything inside it.
function globToRegex(glob) {
  if (globCache.has(glob)) return globCache.get(glob);
  let g = String(glob).trim().replace(/^\.\//, '').replace(/^\//, '');
  const hasMagic = /[*?{]/.test(g);
  if (g.endsWith('/')) g += '**';
  else if (!hasMagic && !/\.[A-Za-z0-9]+$/.test(g.split('/').pop())) g += '{,/**}';
  let re = '';
  for (let i = 0; i < g.length; i++) {
    const c = g[i];
    if (c === '*') {
      if (g[i + 1] === '*') {
        if (g[i + 2] === '/') {
          re += '(?:.*/)?';
          i += 2;
        } else {
          re += '.*';
          i += 1;
        }
      } else re += '[^/]*';
    } else if (c === '?') re += '[^/]';
    else if (c === '{') {
      const end = g.indexOf('}', i);
      if (end === -1) {
        re += '\\{';
        continue;
      }
      const alts = g.slice(i + 1, end).split(',');
      re += '(?:' + alts.map((a) => globToRegex.__inner(a)).join('|') + ')';
      i = end;
    } else re += c.replace(/[.+^$()|[\]\\]/g, '\\$&');
  }
  const prefix = g.includes('/') ? '^' : '^(?:.*/)?';
  const rx = new RegExp(prefix + re + '$');
  globCache.set(glob, rx);
  return rx;
}
// Alternatives inside {} : same translation but without anchoring.
globToRegex.__inner = (a) =>
  a
    .replace(/[.+^$()|[\]\\]/g, '\\$&')
    .replace(/\*\*\//g, '\u0001')
    .replace(/\*\*/g, '\u0002')
    .replace(/\*/g, '[^/]*')
    .replace(/\?/g, '[^/]')
    .replace(/\u0001/g, '(?:.*/)?')
    .replace(/\u0002/g, '.*');

function matchGlob(glob, relPath) {
  if (!relPath) return false;
  return globToRegex(glob).test(relPath);
}

function matchAny(globs, relPath) {
  return (globs || []).some((g) => matchGlob(g, relPath));
}

// The literal folder part of a glob, used to spot a scope being mentioned in a prompt.
function globStem(glob) {
  const parts = String(glob).replace(/^\.\//, '').split('/');
  const out = [];
  for (const p of parts) {
    if (/[*?{]/.test(p)) break;
    out.push(p);
  }
  return out.join('/');
}

function safeRegex(src, flags = 'i') {
  try {
    return new RegExp(src, flags);
  } catch {
    return null;
  }
}

const STOP = new Set(
  (
    'the a an and or but to of in on at for with from by as is are be was were been being it its this that these ' +
    'those we you our your i me my they them their he she his her do does did done have has had will would should ' +
    'could can may might must shall not no yes all any some each every when where which who whom what why how than ' +
    'then there here so too very just only also into onto over under about after before again once more most other ' +
    'such own same into via per please always make sure use using used file files code project'
  ).split(' ')
);

function stem(w) {
  if (w.length > 5 && w.endsWith('ing')) return w.slice(0, -3);
  if (w.length > 4 && w.endsWith('ed')) return w.slice(0, -2);
  if (w.length > 3 && w.endsWith('es')) return w.slice(0, -2);
  if (w.length > 3 && w.endsWith('s')) return w.slice(0, -1);
  return w;
}

function tokens(text) {
  const words = String(text || '')
    .toLowerCase()
    .replace(/[`'"]/g, ' ')
    .split(/[^a-z0-9_.@/-]+/)
    .flatMap((w) => (w.includes('/') ? [w, ...w.split('/')] : [w]))
    .map((w) => w.replace(/^[.\-/]+|[.\-/]+$/g, ''))
    .filter((w) => w.length >= 2 && !STOP.has(w));
  return new Set(words.map(stem));
}

// Dice coefficient over content words.
function similarity(a, b) {
  const A = a instanceof Set ? a : tokens(a);
  const B = b instanceof Set ? b : tokens(b);
  if (!A.size || !B.size) return 0;
  let inter = 0;
  for (const t of A) if (B.has(t)) inter++;
  return (2 * inter) / (A.size + B.size);
}

const NEG = /\b(never|don'?t|do not|avoid|no longer|stop|not|without|instead of|forbid|forbidden|must not|shouldn'?t)\b/i;
function polarity(text) {
  return NEG.test(text) ? -1 : 1;
}

const EXT =
  'ts|tsx|js|jsx|mjs|cjs|kt|kts|java|py|rb|go|rs|md|mdx|json|ya?ml|toml|gradle|xml|css|scss|less|html|sh|sql|swift|c|cc|cpp|h|hpp|vue|svelte|php|cs|lock|env|ini|cfg|txt|proto|graphql|tf';
const PATHISH = new RegExp(
  `(?:^|[\\s(\`'"])((?:\\.{0,2}/)?(?:[\\w@.-]+/)+[\\w@.*{},-]*|[\\w.-]+\\.(?:${EXT}))(?=$|[\\s)\`'",;:])`,
  'gi'
);

// Paths a line of prose refers to: `backticked` things that look like paths, and bare a/b/c or name.ext tokens.
// Bare tokens like "and/or" or "client/server" look like paths too, so a bare token without a file
// extension, ./ prefix or second slash only counts when `isWeakOk(firstSegment)` says so.
function pathAnchors(text, isWeakOk = () => true) {
  const found = new Set();
  const s = String(text || '');
  const hasExt = (t) => new RegExp(`\\.(?:${EXT})$`, 'i').test(t);
  for (const m of s.matchAll(/`([^`\s]+)`/g)) {
    const t = m[1];
    if (/^[\w@.*{},/-]+$/.test(t) && (t.includes('/') || hasExt(t))) found.add(t);
  }
  for (const m of s.matchAll(PATHISH)) {
    const t = m[1];
    const strong = hasExt(t) || /^\.{0,2}\//.test(t) || (t.replace(/\/$/, '').match(/\//g) || []).length >= 2;
    if (strong || isWeakOk(t.split('/')[0])) found.add(t);
  }
  return [...found]
    .map((p) => p.replace(/[.,:;]+$/, ''))
    .filter((p) => p && !/^[a-z]+:\/\//i.test(p) && !p.startsWith('//') && !/^\d+(\.\d+)+$/.test(p))
    .filter((p) => !/^(?:e\.g|i\.e|etc|vs)\.?$/i.test(p))
    .filter((p) => !/^\.{1,2}\/?$/.test(p) && p !== '/');
}

module.exports = {
  globToRegex,
  matchGlob,
  matchAny,
  globStem,
  safeRegex,
  tokens,
  similarity,
  polarity,
  pathAnchors,
};
