#!/usr/bin/env zsh
# Runs every check in the repository: engine syntax, the engine ↔ app
# contract, the engine smoke test, the Swift core tests and the Raycast build.
set -euo pipefail
cd "${0:A:h}"

echo "== engine syntax"
zsh -n engine/bin/handzoff && echo "ok"

echo "\n== engine ↔ app contract"
tests/contract/run.sh

echo "\n== engine smoke test"
tests/engine/run.sh | tail -1

echo "\n== engine properties"
tests/engine/properties.sh | tail -1

echo "\n== Swift core tests"
(cd app && swift build --product test-core >/dev/null && .build/debug/test-core | tail -1)

echo "\n== Raycast build"
if [[ -d raycast/node_modules ]]; then
  (cd raycast && npx ray build -e dist 2>&1 | tail -1)
else
  echo "skipped (run npm ci in raycast/)"
fi

echo "\nAll checks passed."
