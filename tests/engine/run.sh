#!/usr/bin/env zsh
# Engine smoke test: drives analyze → implement → test → cleanup against a
# scratch HOME with throwaway git repos and stub `opencode`, `jarkdown` and
# `sandbox-exec` binaries. Nothing here touches Jira, real repos or real state.
set -uo pipefail
ROOT=${0:A:h:h:h}
ENGINE=$ROOT/engine/bin/handzoff
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

export HOME=$T/home
unset HANDZOFF_CONFIG HANDZOFF_HOME HANDZOFF_STATE HANDZOFF_CONTEXT_DIR AGENT_MODEL 2>/dev/null
STATE=$HOME/.local/share/handzoff/state
CTX=$HOME/src/.jira-context
BIN=$HOME/.opencode/bin          # first on the engine's pinned PATH
mkdir -p $BIN $HOME/.config/handzoff $HOME/src

failures=0
ok()   { print -r -- "  ok    $1"; }
fail() { print -r -- "  FAIL  $1"; failures=$((failures + 1)); }
check() { if eval "$2"; then ok "$1"; else fail "$1"; fi }   # $1=name $2=condition

for repo in RepoA RepoB; do
  git init -q -b main $HOME/src/$repo
  git -C $HOME/src/$repo -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done

cat >$HOME/.config/handzoff/config.env <<'EOF'
export JIRA_SITE="http://127.0.0.1:9" JIRA_EMAIL="me@example.com" JIRA_API_TOKEN="secret-token"
JQL='assignee = currentUser()'
WORKSPACE_ROOT="$HOME/src"
typeset -A REPO_MAP
REPO_MAP[TST]="RepoA,RepoB"
MAX_PARALLEL=2
AGENT_PROMPT='IMPLEMENT $KEY'
ANALYZE_PROMPT='ANALYZE $KEY'
TEST_PROMPT='TEST $KEY'
EOF

# opencode stub: `run [-m MODEL] PROMPT` writes the artifact its phase owes
cat >$BIN/opencode <<'EOF'
#!/bin/zsh
key=${PWD:t}
prompt=${@[-1]}
print -r -- "$PWD" >>$HOME/opencode-cwds.log
case $prompt in
  ANALYZE*)   print analysis >$key-analysis.md; print -r -- "$HOME/src/RepoB" >$key-repos.txt ;;
  IMPLEMENT*) print summary >$key-summary.md ;;
  TEST*)      print -r -- "$prompt" >$HOME/test-prompt.txt
              print -l "# report" "" "Verdict: PASS" >$key-test-report.md ;;
esac
EOF
# jarkdown stub: `KEY -o DIR`; records where it ran and whether it had a .env
cat >$BIN/jarkdown <<'EOF'
#!/bin/zsh
print -r -- "$PWD $([[ -f .env ]] && print env || print noenv)" >>$HOME/jarkdown.log
mkdir -p "$3/$1" && print "# $1" >"$3/$1/$1.md"
EOF
# sandbox-exec stub: `-f PROFILE cmd…`; the profile must exist, then run cmd
cat >$BIN/sandbox-exec <<'EOF'
#!/bin/zsh
[[ -f $2 ]] || { print -u2 "no sandbox profile $2"; exit 97 }
shift 2; exec "$@"
EOF
chmod +x $BIN/*

wait_exit() { # $1=key [$2=pid of the previous run] -> exit code of the next finished run
  local i code pid
  for i in {1..100}; do
    pid=$(jq -r --arg k $1 '.[$k].pid // empty' $STATE/agents.json 2>/dev/null)
    code=$(jq -r --arg k $1 '.[$k].exit // empty' $STATE/agents.json 2>/dev/null)
    [[ -n $code && $pid != ${2:-} ]] && { print -r -- $code; return 0 }
    sleep 0.1
  done
  print timeout
}
agent_pid() { jq -r --arg k $1 '.[$k].pid // empty' $STATE/agents.json 2>/dev/null }
# runs `handzoff <phase> KEY` and prints the exit code its agent recorded
run_phase() { # $1=phase $2=key
  local before=$(agent_pid $2)
  $ENGINE $1 $2 >/dev/null 2>&1
  wait_exit $2 $before
}

print "== cli"
check "help works without a config" '$ENGINE help >/dev/null 2>&1'
check "a key that is not a Jira key is refused" '! $ENGINE analyze ../../etc >/dev/null 2>&1'
check "the refusal is reported in script-status.json" \
  '[[ $(jq -r .exit $STATE/script-status.json) == 1 && $(jq -r .error $STATE/script-status.json) == *usage* ]]'
check "errors reach the caller's stderr" '[[ "$($ENGINE nonsense 2>&1 >/dev/null)" == *"unknown command"* ]]'
check "an unmapped project is refused" '! $ENGINE analyze NOPE-1 >/dev/null 2>&1'

print "== analyze"
code=$(run_phase analyze TST-1)
check "analyze exits 0" '[[ $code == 0 ]]'
WT=$HOME/src/RepoA/.worktrees/TST-1
check "worktree on a ticket branch cut from main" '[[ $(git -C $WT symbolic-ref --short HEAD) == feat/TST-1 ]]'
check "only the primary repo gets a worktree" '[[ ! -d $HOME/src/RepoB/.worktrees/TST-1 ]]'
check "context downloaded although the Jira query failed" '[[ -f $CTX/TST-1/TST-1.md && -f $WT/TST-1/TST-1.md ]]'
check "jarkdown ran in the data dir with credentials" \
  '[[ "$(<$HOME/jarkdown.log)" == "$HOME/.local/share/handzoff/jarkdown env" ]]'
check "no credentials written into a repo" '[[ ! -e $HOME/src/RepoA/.env && ! -e $HOME/src/RepoB/.env ]]'
check "credentials file is private" '[[ $(stat -f %Lp $HOME/.local/share/handzoff/jarkdown/.env) == 600 ]]'
check "analysis and repo list copied to the context dir" \
  '[[ -f $CTX/TST-1-analysis.md && "$(<$CTX/TST-1-repos.txt)" == "$HOME/src/RepoB" ]]'
check "opencode.json allows edits only in the worktree" \
  '[[ $(jq -r --arg wt "$WT/**" --arg root "$HOME/src/**" \
        "[.permission.edit[\$root], .permission.edit[\$wt], .permission.external_directory[\$root]] | join(\",\")" \
        $WT/opencode.json) == deny,allow,allow ]]'
check "sandbox profile names the worktree" 'grep -qF "(subpath \"$WT\")" $WT/.sandbox.sb'
check "the agent pid is recorded, mode analyze" '[[ $(jq -r ".[\"TST-1\"].mode" $STATE/agents.json) == analyze ]]'

print "== implement"
code=$(run_phase implement TST-1)
check "implement exits 0" '[[ $code == 0 ]]'
check "worktree added in the repo the analysis named" '[[ -d $HOME/src/RepoB/.worktrees/TST-1 ]]'
check "sandbox profile now covers both worktrees" \
  'grep -qF "(subpath \"$HOME/src/RepoB/.worktrees/TST-1\")" $WT/.sandbox.sb'
check "summary copied and stamped" '[[ "$(<$CTX/TST-1-summary.md)" == *"Generated with:"* ]]'
check "generated files excluded from git" 'grep -qx "TST-1-summary.md" $(git -C $WT rev-parse --git-dir)/info/exclude'
check "bare push is pinned to the ticket branch" '[[ $(git -C $WT config --worktree push.default) == current ]]'

print "== test"
code=$(run_phase test TST-1)
check "test exits 0" '[[ $code == 0 ]]'
check "PASS verdict recorded" '[[ $(jq -r ".[\"TST-1\"].testResult" $STATE/agents.json) == pass ]]'

print "== test stack"
cat >>$HOME/.config/handzoff/config.env <<'CFG'
TEST_STACK_UP='print -r -- "up $HANDZOFF_KEY $HANDZOFF_STACK_NAME $HANDZOFF_STACK_PORT" >>$HOME/stack.log
  print -r -- "$HANDZOFF_WORKTREES" >$HOME/stack-worktrees.log
  print "STACK: API at http://localhost:$HANDZOFF_STACK_PORT"; print "build noise"'
TEST_STACK_DOWN='print -r -- "down $HANDZOFF_KEY $HANDZOFF_STACK_PORT" >>$HOME/stack.log'
TEST_STACK_PORT_FIRST=5190
CFG
code=$(run_phase test TST-1)
check "test with a stack exits 0" '[[ $code == 0 ]]'
port=$(awk '/^up/ {print $4}' $HOME/stack.log)
check "stack started with key, name and a port from the range" \
  '[[ $(head -1 $HOME/stack.log) == "up TST-1 handzoff-tst-1 "<5190-5199> ]]'
check "stack is told the ticket's worktrees" 'grep -qx "$WT" $HOME/stack-worktrees.log'
check "STACK: lines reach the prompt, other output does not" \
  '[[ "$(<$HOME/test-prompt.txt)" == *"- API at http://localhost:$port"* && "$(<$HOME/test-prompt.txt)" != *"build noise"* ]]'
for i in {1..50}; do grep -q '^down' $HOME/stack.log && break; sleep 0.1; done
check "stack taken down on the same port after the run" '[[ $(tail -1 $HOME/stack.log) == "down TST-1 $port" ]]'
check "port released" '[[ ! -s $STATE/stack-ports ]]'
print "TEST_STACK_UP='exit 3'" >>$HOME/.config/handzoff/config.env
code=$(run_phase test TST-1)
check "a stack that fails to start does not stop the run" '[[ $code == 0 ]]'
check "the agent is told the stack failed" '[[ "$(<$HOME/test-prompt.txt)" == *"FAILED to start (exit 3"* ]]'
sed -i '' '/^TEST_STACK_/d;/^  print/d' $HOME/.config/handzoff/config.env

print "== missing artifact"
print '#!/bin/zsh\nexit 0' >$BIN/opencode
code=$(run_phase implement TST-2)
check "a run without its artifact is a failure" '[[ $code == 1 ]]'
check "failure names the phase" '[[ $(jq -r ".[\"TST-2\"].errorPhase" $STATE/agents.json) == implementation ]]'

print "== overrides and cleanup"
print "OTH=RepoB" >$STATE/ui_repomap
check "ui_repomap replaces the map" \
  '[[ "$(DRY_RUN=1 $ENGINE analyze OTH-7 2>&1)" == *"would create worktree $HOME/src/RepoB/.worktrees/OTH-7"* ]]'
check "projects missing from the override are unmapped" '! DRY_RUN=1 $ENGINE analyze TST-1 >/dev/null 2>&1'
rm -f $STATE/ui_repomap
$ENGINE rm-worktrees TST-1 >/dev/null 2>&1
check "rm-worktrees removes every worktree" '[[ ! -d $WT && ! -d $HOME/src/RepoB/.worktrees/TST-1 ]]'
check "rm-worktrees forgets the agent" '[[ $(jq -r "has(\"TST-1\")" $STATE/agents.json) == false ]]'
check "the ticket branch is kept" 'git -C $HOME/src/RepoA show-ref --verify --quiet refs/heads/feat/TST-1'

print "== transcript"
check "session messages render as markdown" \
  '[[ "$(print -r -- "[{\"info\":{\"role\":\"user\"},\"parts\":[{\"type\":\"text\",\"text\":\"hi\"}]},{\"info\":{\"role\":\"assistant\"},\"parts\":[{\"type\":\"tool\",\"tool\":\"bash\",\"state\":{\"result\":{\"ok\":true}}}]}]" \
        | zsh -c "source <(sed -n \"/^transcript_markdown()/,/^}/p\" $ENGINE); transcript_markdown")" == "### User"*hi*"### Assistant"*bash* ]]'

if (( failures )); then
  print "engine: $failures check(s) failed"
  print -r -- "--- last script-error.log"; cat $STATE/script-error.log 2>/dev/null
  exit 1
fi
print "engine: all checks passed"
