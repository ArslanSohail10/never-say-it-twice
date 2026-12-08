# Reads the person's message (decoded text). Prints the cues found: strong weak correction repeat done recall
{ p = p " " $0 }
END {
  l = tolower(p)
  # About this request only ("run the tests, don't change any code", "no changes please"): not a lasting rule.
  gsub(/(don'?t|do not) +(make +)?(change|modify|edit|touch|fix)[a-z]* +(any|anything)( +(code|files?))? *([.!,;]|$)|no changes/, " ", l)
  strong = l ~ /from now on|going forward|from here on|(in|for) (the )?future|next time|remember (that|this|to|:)|(note|keep in mind) that|we('ve| have)? (agreed|decided)|(the )?(rule|convention|policy) (is|here is)|let'?s (always|never|stick|keep|only)|(always|never) (use|run|call|commit|push|add|edit|touch|import|write|put|create|delete|remove|mock|skip|merge)|(don'?t|do not|never) +(ever +)?(touch|edit|change|modify|refactor|commit|push|use|run|add|delete|remove|rename|move|upgrade|bump|import|call|mock)([^a-z]|$)|leave .* alone|hands off|off[- ]limits|is frozen|code freeze|(only|just) (for )?(today|this week|this sprint|until)/
  if (p ~ /until (the |we |it |they |that |after |[A-Z#])/) strong = 1
  pref = l ~ /(^|[^a-z])(always|never|prefer|instead of|rather than|we use|we don'?t|our convention|in this (repo|project|codebase))([^a-z]|$)|should(n'?t| not| always| never)/
  reason = l ~ /(^|[^a-z])(because|the reason (is|being)|that'?s why|since (we|the|our|it))([^a-z]|$)/
  repeat = l ~ /i (already |just )?(told|asked|said to) you|how many times|you (keep|kept|did it again|broke|ignored|forgot|always do)|we (already )?(agreed|said)|as i (said|mentioned|told you)|didn'?t i (say|tell)|again[?!]/
  correction = repeat || l ~ /^ *(no|nope|wrong|stop)[,.!] |(that'?s|this is) (wrong|not (right|how|what))|not (like that|that way)|why did you/
  done = l ~ /(is|are|was|were|got|has been|have been|been|just) +(now +|finally +|just +)?(merged|done|finished|shipped|released|landed|deployed|over|complete|completed|closed|lifted|live|out)([^a-z]|$)|no longer (needed|frozen|blocked|in progress|relevant)|we can (now )?(touch|edit|change)|(^|[^a-z])(merged|shipped|released|landed|deployed)([^a-z]|$)/
  if (l ~ /(^|[^a-z])until([^a-z]|$)/) done = 0
  recall = l ~ /why (do|did|are|is|don'?t|can'?t|should) (we|i|you)([^a-z]|$)|what (did|have) we (decide|agree|say|settle)|what (are|were) (the|our) (rules?|conventions?|decisions?)|do you remember|remind me (why|what|how)|what do you know about|did we (decide|agree|say)|is there a rule|any rules? (about|for|on)/
  out = ""
  if (strong || (pref && reason)) out = out " strong"
  if (pref || reason) out = out " weak"
  if (correction) out = out " correction"
  if (repeat) out = out " repeat"
  if (done) out = out " done"
  if (recall) out = out " recall"
  print out
}
