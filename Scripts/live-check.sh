#!/bin/sh
# The store against a running service: see Scripts/live-check.j.
#   Scripts/live-check.sh [service root, default http://127.0.0.1:8651/odata/]
cd "$(dirname "$0")/.." || exit 1
PATH="$PWD/node_modules/.bin:$PATH"
[ -e Frameworks/CoreData ] || Scripts/setup.sh
[ -n "$1" ] && export OIS_SERVICE_URL="$1"
exec objj Scripts/live-check.j
