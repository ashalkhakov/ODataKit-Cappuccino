#!/bin/sh
# Runs each test file on its own and prints one line a file: ojtest stops at
# the first file that does not compile, and its output buries the failures.
#   Scripts/run-tests.sh [-v] [Tests/SomeTest.j ...]
cd "$(dirname "$0")/.." || exit 1
PATH="$PWD/node_modules/.bin:$PATH"
# The frameworks are found in Frameworks/ (Scripts/setup.sh).
[ -e Frameworks/CoreData ] || Scripts/setup.sh
verbose=no
[ "$1" = "-v" ] && { verbose=yes; shift; }
[ $# -eq 0 ] && set -- Tests/*Test.j
status=0
for file in "$@"; do
    output=$(ojtest "$file" 2>&1)
    if printf '%s\n' "$output" | grep -q '^All tests passed'; then
        printf '%-52s ok   %s\n' "$(basename "$file" .j)" "$(printf '%s\n' "$output" | sed -n 's/^Total tests: *//p')"
    else
        status=1
        printf '%-52s FAIL %s\n' "$(basename "$file" .j)" "$(printf '%s\n' "$output" | grep -E '^Test suite failed|^ERROR line [0-9]' | head -1 | cut -c1-150)"
        [ $verbose = yes ] && printf '%s\n' "$output" | grep -E '^addError|^addFailure|^ERROR' | cut -c1-400
    fi
done
exit $status
