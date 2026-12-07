# Input: rule files. Output: "id<TAB>description" per rule, in id order. -v WS=1 adds the scope.
FNR == 1 { id = FILENAME; sub(/.*\//, "", id); sub(/\.rule$/, "", id); addid(id) }
{ loadline(id, $0) }
END { for (i = 1; i <= NIDS; i++) printf "%s\t%s\n", IDS[i], describe(IDS[i], WS == 1) }
