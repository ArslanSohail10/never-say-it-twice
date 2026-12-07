# Scrub each input line (one-line encoded text) of secrets.
{ print scrub($0) }
