#!/bin/sh
# Puts beside the sources what they are built and tested with: FreeCoreData
# for Cappuccino (its framework, the Foundation it is tested with, and its
# tools), from a checkout beside this one.
#   Scripts/setup.sh [<FreeCoreData-Cappuccino checkout>]
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
port=$(cd "${1:-$here/../FreeCoreData-Cappuccino}" && pwd)
[ -d "$port/Frameworks/Foundation" ] || { echo "run Scripts/use-local-foundation.sh in $port first" >&2; exit 1; }
mkdir -p "$here/Frameworks"
ln -sfn "$port/Frameworks/Foundation" "$here/Frameworks/Foundation"
ln -sfn "$port/CoreData" "$here/Frameworks/CoreData"
ln -sfn ../ODataKit "$here/Frameworks/ODataKit"
[ -e "$here/node_modules" ] || ln -s "$port/node_modules" "$here/node_modules"
echo "Frameworks/ is set up from $port"
