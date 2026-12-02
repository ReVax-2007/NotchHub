#!/bin/sh
# Runs the unit tests. With only Command Line Tools installed (no Xcode), swift-testing
# lives outside the default search path, so point the compiler and loader at it.
set -e
cd "$(dirname "$0")/.."
FW="$(xcode-select -p)/Library/Developer/Frameworks"
if [ -d "$FW/Testing.framework" ]; then
  LIB="$(xcode-select -p)/Library/Developer/usr/lib"
  exec swift test -Xswiftc -F -Xswiftc "$FW" -Xlinker -rpath -Xlinker "$FW" -Xlinker -rpath -Xlinker "$LIB" "$@"
fi
exec swift test "$@"
