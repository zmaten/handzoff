#!/usr/bin/env zsh
# Produces a versioned release artifact:
#   releases/<version>/
#     Handzoff.app            (version-stamped bundle)
#     install.sh             (backup + install/update)
#     Handzoff-<version>.zip  (the only thing that travels to another machine)
#
# Usage: release.sh [version]     (default: git describe, e.g. v1.0.0 or <sha>)
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:-$(git describe --tags --always 2>/dev/null || echo dev)}"
OUT="releases/$VERSION"
rm -rf "$OUT"
mkdir -p "$OUT"

HANDZOFF_VERSION="$VERSION" ./build-app.sh
cp -R Handzoff.app "$OUT/Handzoff.app"
cp build/install.sh "$OUT/install.sh"
chmod +x "$OUT/install.sh"

ditto -c -k --sequesterRsrc --keepParent "$OUT/Handzoff.app" "$OUT/Handzoff-$VERSION.app.zip"

echo
echo "release ready: $OUT"
ls -la "$OUT"
