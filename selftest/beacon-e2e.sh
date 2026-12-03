#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# The beacon branch of check-token.sh, against a chain that is not a chain: anvil is started empty and
# the token, the beacon and the implementation are written into its state with anvil_setCode and
# anvil_setStorageAt. No fork, no network, no need to find a real BeaconProxy anywhere, and the same
# answer on every run.
#
#   ./beacon-e2e.sh          needs anvil, cast, curl and jq; prints SKIP when one of them is missing
#   ./beacon-e2e.sh --keep   leave anvil running afterwards for hand inspection
#
# Three cases, each read out of the RESULT line check-token.sh prints:
#   1. a nonzero beacon slot, the beacon answers implementation(), that implementation has code
#      -> proxy=beacon, and the log names the implementation it scanned
#   2. a nonzero beacon slot whose value has nothing behind it
#      -> still proxy=beacon: the branch is conservative on purpose, because a value in that slot that
#         cannot be resolved must not read as "no proxy"
#   3. an empty beacon slot
#      -> proxy=none, the same control the live ARB run on arbitrum gave: no false beacon on an
#         ERC-1967 token
#
# What is not asserted here: the admin surface. Reading owner() or paused() needs a dispatcher with
# real selectors, and hand written runtime bytecode for that would test the fixture instead of the
# screener. The fixtures below answer no ERC-20 method at all, so every case also lands on
# err=notoken. That is expected, and case 3 asserts it: a contract with code that is not an ERC-20
# must not pass as a clean row.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../networks.sh
. "$here/../networks.sh"

for tool in anvil cast curl jq; do
  command -v "$tool" >/dev/null 2>&1 || { printf 'SKIP  %s is not installed, nothing to test\n' "$tool"; exit 0; }
done

port=${ANVIL_PORT:-8549}
rpc="http://127.0.0.1:$port"
chain=42161                     # anvil reports this chain id, so EXPECT_CHAIN matches
token=0x1111111111111111111111111111111111111111
beacon=0x2222222222222222222222222222222222222222
impl=0x3333333333333333333333333333333333333333
lonely=0x4444444444444444444444444444444444444444    # a value in the slot with nothing behind it
zero_word=0x0000000000000000000000000000000000000000000000000000000000000000
# keccak256("eip1967.proxy.beacon") minus 1, written out here on purpose: a test that imported the
# constant from check-token.sh would pass even if that constant were wrong
beacon_slot=0xa3f0ad74e5423aebfd80d3ef4346578335a9a72aeaee59ff6cb3582b35133d50
# PUSH1 0 PUSH1 0 REVERT: code with a size that answers nothing
plain_code=0x60006000fd
# PUSH20 <impl> PUSH1 00 MSTORE PUSH1 20 PUSH1 00 RETURN: answers implementation() and nothing else
beacon_code="0x73${impl#0x}60005260206000f3"

pad64() {   # an address, or any short hex string, as a 32 byte storage word
  local h=${1#0x}
  printf '0x%0*d%s' $((64 - ${#h})) 0 "$h"
}

rpc_call() {   # $1 = method, rest = JSON encoded parameters
  local method=$1 params='[]' IFS=,
  shift
  [ "$#" -eq 0 ] || params="[$*]"
  curl -s -H 'Content-Type: application/json' --data \
    "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$method\",\"params\":$params}" "$rpc"
}
rpc_set() {    # same arguments; stops the test when the node answers with an error
  local method=$1 out
  out=$(rpc_call "$@")
  if printf '%s' "$out" | jq -e 'has("error")' >/dev/null 2>&1; then
    printf 'FAIL  %s answered %s\n' "$method" "$(printf '%s' "$out" | jq -c '.error')" >&2
    exit 1
  fi
}

keep=0
if [ "${1:-}" = '--keep' ]; then keep=1; fi

log=$(mktemp)
anvil --chain-id "$chain" --port "$port" >"$log" 2>&1 &
anvil_pid=$!
cleanup() {
  if [ "$keep" = 1 ]; then
    printf 'anvil still running on %s, pid %s\n' "$rpc" "$anvil_pid"
  else
    kill "$anvil_pid" 2>/dev/null || true
  fi
  rm -f "$log"
}
trap cleanup EXIT

ready=''
for _ in $(seq 1 100); do
  if cast chain-id --rpc-url "$rpc" >/dev/null 2>&1; then ready=1; break; fi
  sleep 0.1
done
if [ -z "$ready" ]; then
  printf 'FAIL  anvil did not answer on %s\n' "$rpc" >&2
  tail -n5 "$log" >&2
  exit 1
fi

rpc_set anvil_setCode "\"$token\"" "\"$plain_code\""
rpc_set anvil_setCode "\"$beacon\"" "\"$beacon_code\""
rpc_set anvil_setCode "\"$impl\"" "\"$plain_code\""

fail=0
check() {   # $1 = what, $2 = got, $3 = want
  if [ "$2" = "$3" ]; then
    printf 'ok    %s\n' "$1"
  else
    printf 'FAIL  %s\n      got  %s\n      want %s\n' "$1" "$2" "$3"
    fail=1
  fi
}
screen() {   # the screener itself, against the local node, human log and RESULT line on one stream
  RPC_URL="$rpc" EXPECT_CHAIN="$chain" "$here/../check-token.sh" "$1" 2>&1 || true
}
field() {    # $1 = screener output, $2 = column number in the result_fields order:
             # 1 symbol, 2 proxy, 3 admin, 4 diamond, 5 hooks, 6 pausable, 7 burn, 8 fee_bps, 9 err
  printf '%s\n' "$1" | result_fields | cut -f"$2"
}

# case 1: the beacon answers
rpc_set anvil_setStorageAt "\"$token\"" "\"$beacon_slot\"" "\"$(pad64 "$beacon")\""
out=$(screen "$token")
check 'case 1: proxy=beacon'                 "$(field "$out" 2)" beacon
check 'case 1: the log names the implementation' \
  "$(printf '%s\n' "$out" | grep -c "implementation: $impl" || true)" 1

# case 2: a nonzero slot with nothing behind it
rpc_set anvil_setStorageAt "\"$token\"" "\"$beacon_slot\"" "\"$(pad64 "$lonely")\""
out=$(screen "$token")
check 'case 2: still beacon, not none'       "$(field "$out" 2)" beacon
check 'case 2: the log says the beacon did not answer' \
  "$(printf '%s\n' "$out" | grep -c 'the beacon does not answer implementation()' || true)" 1

# case 3: the control, an empty beacon slot
rpc_set anvil_setStorageAt "\"$token\"" "\"$beacon_slot\"" "\"$zero_word\""
out=$(screen "$token")
check 'case 3: an empty slot is not a beacon' "$(field "$out" 2)" none
check 'case 3: no ERC-20 surface is err=notoken' "$(field "$out" 9)" notoken

if [ "$fail" = 0 ]; then printf '\nall checks passed\n'; else printf '\nchecks failed\n'; exit 1; fi
