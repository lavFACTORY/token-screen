#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Two jobs, one file:
#
#   ./selftest.sh                 check the event reader in ../networks.sh against the synthetic
#                                 results next to it. No chain, no forge, no network.
#   ./selftest.sh <result.json>   diagnose one real result, for example the file a live run wrote,
#                                 and print the row the reader produces from it.
#
# The second form is the one that settles the schema question: it reports how many suites and
# test_screen results the file has, how many log entries are in them, which topic0 values were seen
# next to the two the reader expects, and finally the row itself.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../networks.sh
. "$here/../networks.sh"

if [ "$#" -ge 1 ]; then
  file=$1
  [ -f "$file" ] || { printf 'FAIL  no such file: %s\n' "$file" >&2; exit 1; }
  printf 'file    %s\n' "$file"
  printf 'suites  %s\n' "$(jq -r 'if type == "object" then (keys | length) else "not an object" end' "$file" 2>/dev/null || printf 'not JSON')"
  printf 'tests   %s\n' "$(jq -r '[.[]? | .test_results? // {} | keys[] | select(startswith("test_screen"))] | join(",")' "$file" 2>/dev/null || printf '-')"
  printf 'status  %s\n' "$(jq -r '[.[]? | .test_results? // {} | to_entries[]? | select(.key | startswith("test_screen")) | .value.status] | join(",")' "$file" 2>/dev/null || printf '-')"
  printf 'logs    %s\n' "$(jq -r '[.[]? | .test_results? // {} | to_entries[]? | select(.key | startswith("test_screen")) | (.value.logs // []) | length] | join(",")' "$file" 2>/dev/null || printf '-')"
  printf 'topic0  %s\n' "$(jq -r '[.[]? | .test_results? // {} | to_entries[]? | select(.key | startswith("test_screen")) | (.value.logs // [])[] | ((.topics // (.data.topics?) // [])[0] // "?")] | unique | join(" ")' "$file" 2>/dev/null || printf '-')"
  printf 'expect  %s %s\n' "$SIG_SCREEN_RESULT" "$SIG_SCREEN_PROBE"
  printf 'row     %s\n' "$(jq -r --arg sr "$SIG_SCREEN_RESULT" --arg sp "$SIG_SCREEN_PROBE" "$JQ_READ" "$file" 2>/dev/null | tr '\t' ' ' || printf '-')"
  exit 0
fi

fail=0

check_row() {   # $1 = json file, $2 = expected file, $3 = what is being checked
  local got want
  got=$(jq -r --arg sr "$SIG_SCREEN_RESULT" --arg sp "$SIG_SCREEN_PROBE" "$JQ_READ" "$1")
  want=$(cat "$2")
  if [ "$got" = "$want" ]; then
    printf 'ok    %s\n' "$3"
  else
    printf 'FAIL  %s\n      got  %s\n      want %s\n' "$3" "$got" "$want"
    fail=1
  fi
}

# the fixtures carry the real topic hashes, so a mismatch between them and networks.sh shows up here
check_row "$here/result.ok.json" "$here/expected.ok.txt" 'events are read out of the JSON'
check_row "$here/result.nologs.json" "$here/expected.nologs.txt" 'a result without logs reads as unknown, not as clean'

# result_fields has to keep symbol as its first column: screen-all.sh prints the ticker in the RESULT
# line it emits per row and reads it back with this reader, so a column that went missing would leave
# every consumer of the row without the ticker and nothing else would notice
row=$(printf 'RESULT token=0x1 symbol=ARB proxy=none admin=none diamond=0 hooks=0 pausable=0 burn=na fee_bps=na err=-\n' | result_fields)
row=${row%$'\t'}   # the reader ends every row with a tab, which a readable expected value does not need
want=$(printf 'ARB\tnone\tnone\t0\t0\t0\tna\tna\t-')
if [ "$row" = "$want" ]; then
  printf 'ok    result_fields carries symbol in the first column\n'
else
  printf 'FAIL  result_fields returned %s\n      want %s\n' "$row" "$want"
  fail=1
fi

# word_dec decodes the ABI words, and refuses a word that cannot fit in 64 bits rather than
# truncating it
got=$(word_dec '000000000000000000000000000000000000000000000000000000000000015e')
[ "$got" = 350 ] && printf 'ok    word_dec reads 0x15e as 350\n' || { printf 'FAIL  word_dec returned %s\n' "$got"; fail=1; }
if word_dec 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff' >/dev/null; then
  printf 'FAIL  word_dec accepted a word that does not fit in 64 bits\n'; fail=1
else
  printf 'ok    word_dec refuses an oversized word\n'
fi

# an empty stream must produce no row at all, which screen-all.sh turns into err=forkparse
got=$(printf '' | jq -r --arg sr "$SIG_SCREEN_RESULT" --arg sp "$SIG_SCREEN_PROBE" "$JQ_READ")
[ -z "$got" ] && printf 'ok    an empty stream produces no row\n' || { printf 'FAIL  empty stream produced %s\n' "$got"; fail=1; }

# the verdict ladder, one line per rule that used to be a silent CLEAN. status_of lives in networks.sh
# and is the only place a verdict is computed, so these cover what the table will print
check_status() {   # $1 = expected, $2 = what, rest = arguments for status_of
  local want=$1 what=$2 got
  shift 2
  got=$(status_of "$@")
  if [ "$got" = "$want" ]; then
    printf 'ok    %s\n' "$what"
  else
    printf 'FAIL  %s\n      got %s, want %s\n' "$what" "$got" "$want"
    fail=1
  fi
}
check_status CLEAN 'facts with nothing on them are CLEAN'       none none 0 0 0 na na -
check_status WARN  'a beacon proxy is a WARN'                   beacon none 0 0 0 na na -
check_status WARN  'a pause switch is a WARN'                   none none 0 0 1 na na -
check_status WARN  'an unmeasured fee is a WARN'                none none 0 0 0 ok unknown -
check_status FAIL  'a contract that is not an ERC-20 is a FAIL' none none 0 0 0 na na notoken

if [ "$fail" = 0 ]; then printf '\nall checks passed\n'; else printf '\nchecks failed\n'; exit 1; fi
