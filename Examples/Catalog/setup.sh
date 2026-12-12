#!/bin/sh
# Puts together what the sample runs on, then says how to run it:
#   Frameworks/Objective-J, AppKit   from the Cappuccino npm package
#   Frameworks/Foundation            the one FreeCoreData for Cappuccino is
#                                    tested with (its Scripts/use-local-foundation.sh)
#   Frameworks/CoreData              FreeCoreData for Cappuccino, built here
#   Frameworks/ODataKit              this framework, built here
# and makes again what is made of sources when the tools are there: the
# compiled model and the classes (MOMC names FreeCoreData's momc), and
# the cib (nib2cib).
#   Examples/Catalog/setup.sh [<FreeCoreData-Cappuccino checkout>]
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
port=$(cd "${1:-$root/../FreeCoreData-Cappuccino}" && pwd)

[ -e "$root/Frameworks/CoreData" ] || "$root/Scripts/setup.sh" "$port"

dist="$root/node_modules/@objj/cappuccino/dist"
PATH="$root/node_modules/.bin:$PATH"

# Both are built into this repository's Build/.
(cd "$port" && BUILD_PATH="$root/Build" jake release >/dev/null)
(cd "$root" && BUILD_PATH="$root/Build" jake release >/dev/null)

rm -rf "$here/Frameworks"
mkdir -p "$here/Frameworks"
cp -R "$dist/objective-j/Frameworks/Objective-J" "$here/Frameworks/Objective-J"
cp -R "$dist/cappuccino/Frameworks/AppKit" "$here/Frameworks/AppKit"
cp -RL "$root/Frameworks/Foundation" "$here/Frameworks/Foundation"
cp -R "$root/Build/Release/CoreData" "$here/Frameworks/CoreData"
cp -R "$root/Build/Release/ODataKit" "$here/Frameworks/ODataKit"

if [ -n "$MOMC" ]; then
    rm -rf "$here/Resources/Catalog.momd"
    $MOMC --xml "$here/Resources/Catalog.xcdatamodeld" "$here/Resources/Catalog.momd"
    $MOMC --codegen --objj "$here/Resources/Catalog.xcdatamodeld" "$here/Classes" >/dev/null
fi

if command -v nib2cib >/dev/null 2>&1; then
    nib2cib "$here/Resources/MainMenu.xib" >/dev/null
fi

echo "Ready. Start the service and the page:"
echo "  $here/run.sh"
