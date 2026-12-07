'use strict';
// Cheap language cues in the person's message. They never decide anything on their own: they tell
// Claude (which reads the whole message) to look again and record what it judges worth keeping.

// Phrases that almost always set something meant to outlast the task.
const STRONG = [
  /\bfrom now on\b/i,
  /\bgoing forward\b/i,
  /\bfrom here on\b/i,
  /\b(?:in|for) (?:the )?future\b/i,
  /\bnext time\b/i,
  /\bremember (?:that|this|to|:)/i,
  /\b(?:please )?(?:note|keep in mind) that\b/i,
  /\bwe(?:'ve| have)? (?:agreed|decided)\b/i,
  /\b(?:the )?(?:rule|convention|policy) (?:is|here is)\b/i,
  /\blet'?s (?:always|never|stick|keep|only)\b/i,
  /\b(?:always|never) (?:use|run|call|commit|push|add|edit|touch|import|write|put|create|delete|remove|mock|skip|merge)\b/i,
  /\b(?:don'?t|do not|never)\s+(?:ever\s+)?(?:touch|edit|change|modify|refactor|commit|push|use|run|add|delete|remove|rename|move|upgrade|bump|import|call|mock)\b/i,
  /\bleave\b.{1,80}?\balone\b/i,
  /\b(?:hands off|off[- ]limits|is frozen|code freeze)\b/i,
  /\buntil (?:the |we |it |they |that |after |[A-Z#])/,
  /\b(?:only|just) (?:for )?(?:today|this week|this sprint|until)\b/i,
];

// Weaker cues: a habit or preference, or a reason. Both together count as strong.
const PREF = [
  /\b(?:always|never|prefer|instead of|rather than|we use|we don'?t|our convention|in this (?:repo|project|codebase))\b/i,
  /\bshould(?:n'?t| not| always| never)\b/i,
];
const REASON = /\b(?:because|the reason (?:is|being)|that'?s why|since (?:we|the|our|it))\b/i;

// The person says they are repeating themselves: a kept or written rule was broken again.
const REPEAT = [
  /\bi (?:already |just )?(?:told|asked|said to) you\b/i,
  /\bhow many times\b/i,
  /\byou (?:keep|kept|did it again|broke|ignored|forgot|always do)\b/i,
  /\bwe (?:already )?(?:agreed|said)\b/i,
  /\bas i (?:said|mentioned|told you)\b/i,
  /\bdidn'?t i (?:say|tell)\b/i,
  /\b(?:not )?again[?!]/i,
];

// The person is correcting something.
const CORRECTION = [
  ...REPEAT,
  /^\s*(?:no|nope|wrong|stop)[,.!]\s/i,
  /\b(?:that'?s|this is) (?:wrong|not (?:right|how|what))\b/i,
  /\bnot (?:like that|that way)\b/i,
  /\bwhy did you\b/i,
];

// Something the person reports as finished, which may end an "until …" rule.
const DONE =
  /\b(?:is|are|was|were|got|has been|have been|been|just)\s+(?:now\s+|finally\s+|just\s+)?(?:merged|done|finished|shipped|released|landed|deployed|over|complete|completed|closed|lifted|live|out)\b|\bno longer (?:needed|frozen|blocked|in progress|relevant)\b|\bwe can (?:now )?(?:touch|edit|change)\b|\b(?:merged|shipped|released|landed|deployed)\b/i;

// A question about what was agreed before.
const RECALL =
  /\b(?:why (?:do|did|are|is|don'?t|can'?t|should) (?:we|i|you)\b|what (?:did|have) we (?:decide|agree|say|settle)|what (?:are|were) (?:the|our) (?:rules?|conventions?|decisions?)|do you remember|remind me (?:why|what|how)|what do you know about|did we (?:decide|agree|say)|is there a rule|any rules? (?:about|for|on))/i;

function classify(prompt) {
  const p = String(prompt || '');
  const pref = PREF.some((r) => r.test(p));
  const reason = REASON.test(p);
  return {
    strong: STRONG.some((r) => r.test(p)) || (pref && reason),
    weak: pref || reason,
    correction: CORRECTION.some((r) => r.test(p)),
    repeat: REPEAT.some((r) => r.test(p)),
    done: DONE.test(p) && !/\buntil\b/i.test(p),
    recall: RECALL.test(p),
  };
}

module.exports = { classify };
