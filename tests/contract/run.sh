#!/usr/bin/env zsh
# Engine ↔ app contract, engine side.
#
# The engine writes agents.json, sessions.json, prs.json, pr-list.json,
# reviews.json, script-status.json and the agent question file; the app decodes them
# (app/Sources/HandzoffCore). Both sides also read test-report verdicts, by
# rules that must stay equal. This script regenerates those files with the
# engine's own writers and compares them with the committed fixtures, which the
# Swift tests decode (testContractFixtures in app/Tests/HandzoffCoreTests/main.swift).
#
#   tests/contract/run.sh            check: fails when the engine's output changed
#   tests/contract/run.sh --update   rewrite the fixtures after a deliberate change
set -euo pipefail
ROOT=${0:A:h:h:h}
FIXTURES=$ROOT/tests/contract/fixtures
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

print -r -- 'typeset -A REPO_MAP' >"$T/config.env"
code=0
HANDZOFF_CONFIG=$T/config.env HANDZOFF_HOME=$T/data HANDZOFF_CONTEXT_DIR=$T/ctx \
  "$ROOT/engine/bin/handzoff" _contract-fixtures >/dev/null 2>&1 || code=$?
(( code == 3 )) || { echo "contract: fixture run exited $code, expected 3"; cat "$T/data/state/script-error.log"; exit 1; }

# timestamps and machine paths vary per run; everything else must not
S=$T/data/state
mkdir -p "$T/out"
jq -S . "$S/agents.json" >"$T/out/agents.json"
jq -S --arg db "$T/data/" 'map_values(.createdAt = 0 | .updatedAt = 0
  | .db = (.db | if startswith($db) then "$HANDZOFF_HOME/" + ltrimstr($db) else . end))' \
  "$S/sessions.json" >"$T/out/sessions.json"
jq -S '.ts = 0' "$S/script-status.json" >"$T/out/script-status.json"
jq -S . "$S/question.json" >"$T/out/question.json"
jq -S . "$S/verdicts.json" >"$T/out/verdicts.json"
jq -S . "$S/prs.json" >"$T/out/prs.json"
jq -S . "$S/pr-list.json" >"$T/out/pr-list.json"
jq -S --arg data "$T/data/" '
  def home: if startswith($data) then "$HANDZOFF_HOME/" + ltrimstr($data) else . end;
  map_values(.startedAt = "" | .checkout |= home | .worktree |= home
             | if .findings then .findings.finishedAt = "" else . end
             | if .posted then .posted.at = "" else . end)' \
  "$S/reviews.json" >"$T/out/reviews.json"

if [[ "${1:-}" == "--update" ]]; then
  mkdir -p "$FIXTURES"
  cp "$T/out/"*.json "$FIXTURES/"
  echo "contract: fixtures updated — run the Swift tests to see what the app makes of them"
  exit 0
fi
if diff -ru "$FIXTURES" "$T/out"; then
  echo "contract: engine output matches the fixtures ($(ls "$FIXTURES" | wc -l | tr -d ' ') files)"
else
  echo "contract: engine output changed. If deliberate: tests/contract/run.sh --update, then make the app tests pass."
  exit 1
fi
