#!/usr/bin/env zsh
# Engine property tests: small engine functions checked against many generated
# inputs. The functions are lifted out of engine/bin/handzoff itself (by their
# definition lines), so the test follows the engine without a copy of it.
#
#   tests/engine/properties.sh
#   HANDZOFF_PROP_SEED=$RANDOM HANDZOFF_PROP_RUNS=5000 tests/engine/properties.sh
set -uo pipefail
ENGINE=${0:A:h:h:h}/engine/bin/handzoff
SEED=${HANDZOFF_PROP_SEED:-20261214}
RUNS=${HANDZOFF_PROP_RUNS:-300}
failures=0

die() { return 1; }   # require_key's refusal, without exiting the test
lift() { # $1=function name -> its definition from the engine, ending at the first "}" line
  local def
  def=$(sed -n "/^$1() {/,/^}/p" "$ENGINE")
  [[ $def == *'}' ]] || { print -r -- "  FAIL  $1 not found in the engine"; exit 1; }
  print -r -- "$def"
}
eval "$(lift require_key)"
eval "$(sed -n '/^review_key() {/p; /^is_review_key() {/p' "$ENGINE")"
(( $+functions[review_key] && $+functions[is_review_key] )) || { print "  FAIL  review_key not found"; exit 1; }
# the engine's reader of state/ui_repomap, between its comment and the `fi`
repomap_block=$(sed -n '/^# state\/ui_repomap replaces the whole map/,/^fi$/p' "$ENGINE")
[[ $repomap_block == *'REPO_MAP['* ]] || { print "  FAIL  repomap reader not found"; exit 1; }

RANDOM=$SEED
# Generators set REPLY: $RANDOM read inside $(...) does not advance the
# parent's sequence, so command substitution would repeat the same draws.
pick() { REPLY=${1[RANDOM % ${#1} + 1]}; }   # $1=alphabet -> one character
word() { # $1=alphabet $2=min $3=max -> a string of that alphabet
  local n=$(( $2 + RANDOM % ($3 - $2 + 1) )) s=
  repeat $n { s+=${1[RANDOM % ${#1} + 1]}; }
  REPLY=$s
}

property() { # $1=name $2=function run once per input; prints a failing input
  local out
  if out=$($2); then print -r -- "  ok    $1"
  else print -r -- "  FAIL  $1 (HANDZOFF_PROP_SEED=$SEED): $out"; failures=$((failures + 1)); fi
}

# GitHub owners: letters, digits, hyphens. Repository names add . and _.
OWNER_CHARS='abcXYZ019-' REPO_CHARS='abcXYZ019-_.'

review_key_is_a_key() {
  local owner repo n key
  repeat $RUNS; do
    pick abcXYZ019; owner=$REPLY; word $OWNER_CHARS 0 6; owner+=$REPLY
    word $REPO_CHARS 1 8; repo=$REPLY n=$(( RANDOM % 5000 + 1 ))
    key=$(review_key "$owner/$repo" $n)
    # keys are spliced into paths and sandbox profiles and arrive by URL
    if ! require_key review "$key" || ! is_review_key "$key" || [[ $key == *[^A-Za-z0-9_-]* ]]; then
      print -r -- "$owner/$repo#$n -> $key"; return 1
    fi
  done
}

# Two pull requests get one key exactly when their addresses differ only in
# punctuation (acme/my-app#5, acme/my.app#5, acme/my_app#5). cmd_review then
# refuses the second ("the review key … is taken"), so a review is never
# overwritten; this pins down when that can happen.
review_keys_collide_only_on_punctuation() {
  local -A seen
  local owner repo n key address plain
  repeat $RUNS; do
    word abc- 1 3; owner=$REPLY; word ab-_. 1 4; repo=$REPLY n=$(( RANDOM % 3 + 1 ))
    address="$owner/$repo#$n" key=$(review_key "$owner/$repo" $n) plain="${address//[^A-Za-z0-9#]/_}"
    if [[ -n ${seen[$key]:-} && ${seen[$key]} != $plain ]]; then
      print -r -- "$address and an address that normalises to ${seen[$key]} share $key"; return 1
    fi
    seen[$key]=$plain
  done
}

# The app writes state/ui_repomap as RepoMap.format(RepoMap.parse(text)):
# PROJECT=repo,repo lines with no whitespace in the project and nothing to
# trim around a repo (app/Tests/HandzoffCoreTests/Properties.swift checks
# that). Every such map must read back unchanged in the engine.
engine_reads_what_the_app_writes() {
  local -A want
  local text project line k _override_value nl=$'\n'
  _override() { print -r -- "$_override_value"; }
  repeat $RUNS; do
    want=() text=
    repeat $(( RANDOM % 4 )); do
      word 'AbZ09_-.,é*@]$#' 1 5; project=$REPLY
      word 'ab09_-.é=#$' 1 5; line=$REPLY
      repeat $(( RANDOM % 3 )) { word 'ab09_-. =é#$' 1 5; line+=,$REPLY; }
      [[ $line[-1] == ' ' ]] && line+=x
      want[$project]=$line
    done
    for k in ${(ko)want}; do text+=${text:+$nl}"$k=${want[$k]}"; done
    _override_value=$text
    (( ${#want} )) || continue   # the app writes no override for an empty map
    typeset -A REPO_MAP
    eval "$repomap_block"
    if (( ${#REPO_MAP} != ${#want} )); then
      print -r -- "engine read projects ${(qq)${(ok)REPO_MAP}}, app wrote ${(qq)${(ok)want}}: ${(qq)text}"; return 1
    fi
    for k in ${(k)want}; do
      [[ "${REPO_MAP[$k]-unset}" == "${want[$k]}" ]] || { print -r -- "REPO_MAP[$k]=${(qq)REPO_MAP[$k]-unset} for ${(qq)text}"; return 1; }
    done
  done
}

print "== engine properties ($RUNS runs each)"
property "a review key is a valid key, safe in paths" review_key_is_a_key
property "review keys collide only on punctuation, which cmd_review refuses" review_keys_collide_only_on_punctuation
property "the engine reads the repo map the app writes unchanged" engine_reads_what_the_app_writes
print "$(( 3 - failures )) passed, $failures failed"
(( failures == 0 ))
