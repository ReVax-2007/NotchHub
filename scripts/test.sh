#!/bin/sh
# Runs the unit tests. With only Command Line Tools installed (no Xcode), swift-testing
# lives outside the default search path, so point the compiler and loader at it.
set -e
# The Command Line Tools for macOS 27 lack SwiftUI's macro plugins; Xcode has them.
if [ -z "$DEVELOPER_DIR" ] && [ -d /Applications/Xcode.app ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
cd "$(dirname "$0")/.."
DEV="${DEVELOPER_DIR:-$(xcode-select -p)}"
FW="$DEV/Library/Developer/Frameworks"
if [ -d "$FW/Testing.framework" ]; then
  LIB="$DEV/Library/Developer/usr/lib"
  exec swift test -Xswiftc -F -Xswiftc "$FW" -Xlinker -rpath -Xlinker "$FW" -Xlinker -rpath -Xlinker "$LIB" "$@"
fi
exec swift test "$@"
