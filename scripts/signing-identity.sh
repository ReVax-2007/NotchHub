#!/bin/sh
# Prints the codesign identity bundle.sh should use: $SIGN_IDENTITY if set, else the first valid
# "Developer ID Application", "Apple Development" or "NotchHub Local Signing" certificate in the
# keychain. Prints nothing when there's none (bundle.sh then signs ad-hoc).
if [ -n "$SIGN_IDENTITY" ]; then echo "$SIGN_IDENTITY"; exit 0; fi
IDENTITIES=$(security find-identity -v -p codesigning 2>/dev/null)
for kind in "Developer ID Application" "Apple Development" "NotchHub Local Signing"; do
    FOUND=$(printf '%s\n' "$IDENTITIES" | grep "\"$kind" | head -1 | sed -E 's/.*"(.*)"/\1/')
    if [ -n "$FOUND" ]; then echo "$FOUND"; exit 0; fi
done
