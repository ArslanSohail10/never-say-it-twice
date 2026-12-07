#!/bin/sh
# never-say-it-twice tests. Plain sh + awk + git, like the plugin: no Node, Python or jq.
# Each test builds a throwaway git project, feeds the hook the same JSON Claude Code would, and checks what
# comes back and what is kept on disk.
#
#   sh solution/test/run.sh                     every *.test.sh here
#   sh solution/test/run.sh extensions.test.sh  one file
#   ONLY=ext sh solution/test/run.sh            tests whose name contains "ext"
#   KEEP=1 sh solution/test/run.sh              keep the throwaway projects
#
# Prints TAP (ok / not ok per test); exits 1 when any test fails.
TEST_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$TEST_DIR/lib.sh"
chmod +x "$FAKE"

TOTAL=0 PASSED=0 FAILED=0
LOGF=$(mktemp "${TMPDIR:-/tmp}/nsit-test-log.XXXXXX")

# it <name> <function>: runs one test in its own subshell, so its state and exits stay there.
it() {
  case "$1" in *"${ONLY:-}"*) ;; *) return 0 ;; esac
  TOTAL=$((TOTAL + 1))
  if (
    CLEAN=
    trap '[ -n "${KEEP:-}" ] || rm -rf $CLEAN' EXIT
    "$2"
  ) >"$LOGF" 2>&1; then
    PASSED=$((PASSED + 1))
    printf 'ok %d - %s\n' "$TOTAL" "$1"
  else
    FAILED=$((FAILED + 1))
    printf 'not ok %d - %s\n' "$TOTAL" "$1"
    sed 's/^/  # /' "$LOGF"
  fi
}

if [ $# -eq 0 ]; then set -- "$TEST_DIR"/*.test.sh; fi
for _file in "$@"; do
  case "$_file" in */*) ;; *) _file=$TEST_DIR/$_file ;; esac
  printf '# %s\n' "$(basename "$_file")"
  . "$_file"
done
rm -f "$LOGF"
printf '1..%d\n# %d passed, %d failed\n' "$TOTAL" "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
