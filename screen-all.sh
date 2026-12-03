#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Batch mode: screens every token in a list and prints one compact line per token.
#
# Usage:
#   ./screen-all.sh [list]        default list is tokens.txt
#
# List format, one token per line, text after # is ignored:
#   token [holder] [network]
#   holder   an address that holds the token. Optional: the fork test funds its own probe address
#            when the field is empty or -, so a fresh token needs no holder at all.
#   network  robinhood (default) | base | arbitrum | bsc | mainnet
#
# Columns:
#   TOKEN   address, shortened
#   NET     network name
#   PROXY   none | clone | erc1967 | zeppelinos | beacon | custom, with +diamond when facets are present
#   ADMIN   none | owner | roles | owner+roles, with +pause when a pause switch is present
#   FEE%    measured on a fork, in percent of the amount sent, two decimals, a * when the balance was
#           fabricated by the test; - when nothing was measured
#   BURN    ok when a transfer to 0x...dEaD goes through, blocked when it does not, na untested
#   STATUS  CLEAN, WARN or FAIL, with the reason in brackets on a FAIL: FAIL(chain), FAIL(fork)
#
# Nothing here parses human prose. check-token.sh prints one RESULT line with the facts it can read,
# the fork test emits a ScreenResult event, and this script reads that event out of the JSON file
# forge writes with --json-file. The two greps that used to pull SCREEN_FEE_BPS and SCREEN_BURN_OK
# out of the test's stdout are gone, and with them the two ways they could silently return nothing.
#
# Environment:
#   SCREEN_FORK=0       skip the fork test: fee and burn stay unmeasured, and status stays CLEAN on
#                       those two fields
#   SCREEN_FORK_PIN=N   fork every network at block N, so that a report can be replayed later
#   SCREEN_CHECK_ALIAS=0  skip the one cast call per network that compares the foundry.toml alias
#                       with the URL from networks.sh
#
# The endpoint is resolved once, in networks.sh, and the same URL goes to both halves of a row:
# check-token.sh gets it in RPC_URL, the fork test in --rpc-url. An override from the environment
# (ARBITRUM_RPC_URL and friends) therefore applies to the whole row, and no row can mix facts read
# from one node with a fee measured on another. The [rpc_endpoints] alias in foundry.toml stays for
# manual runs, and is compared once per network below: a stale alias, or one that stopped expanding,
# would otherwise stay invisible until somebody ran it by hand.
#
# The fork test runs at -vv, and not for the traces: below verbosity 2 forge clears the logs of every
# test result before it serializes them, so the event would disappear with them. That is true of
# 1.7.x and of 1.10.x; the check is in the source, not in the help text of either release.
#
# The JSON comes out of --json-file when the local forge has it (1.10 and later), and out of --json
# on stdout otherwise (1.7 has no --json-file). Both are detected once, below.

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=networks.sh
. "$here/networks.sh"

LIST="${1:-$here/tokens.txt}"
[ -f "$LIST" ] || { printf 'FAIL  list not found: %s\n' "$LIST" >&2; exit 1; }

SCREEN_FORK="${SCREEN_FORK:-1}"
SCREEN_FORK_PIN="${SCREEN_FORK_PIN:-}"
SCREEN_CHECK_ALIAS="${SCREEN_CHECK_ALIAS:-1}"

# check_toml_alias <network> looks at the alias the manual command uses, once per network. It is
# informational on purpose: the rows are built from the URL that networks.sh resolves, so a stale
# alias cannot corrupt a row, and the check exists so that the drift that used to be silent is not.
checked_nets=''
check_toml_alias() {
  [ "$SCREEN_CHECK_ALIAS" = 1 ] || return 0
  case " $checked_nets " in *" $1 "*) return 0 ;; esac
  checked_nets="$checked_nets $1"
  alias_chain=$( cd "$here" && cast chain-id --rpc-url "$1" 2>/dev/null || printf '' )
  case "$alias_chain" in
    '')
      printf 'note  the foundry.toml alias %s does not answer: rows use %s, and a manual\n' "$1" "$(rpc_url "$1")" >&2
      printf '      "forge test --match-contract TokenScreen --rpc-url %s" will fail until it does\n' "$1" >&2
      ;;
    "$(chain_id "$1")") ;;
    *)
      printf 'WARN  the foundry.toml alias %s answers chain id %s, networks.sh expects %s: a run\n' \
        "$1" "$alias_chain" "$(chain_id "$1")" >&2
      printf '      made with that alias by hand screens another chain\n' >&2
      ;;
  esac
}

# The event topic hashes are constants, cross checked against cast sig-event when it exists. Every
# failure in this block is loud: a table of empty columns reading as clean tokens is the one outcome
# that is not allowed.
if [ "$SCREEN_FORK" = 1 ]; then
  command -v jq >/dev/null 2>&1 || {
    printf 'FAIL  jq is required to read the test result: install it, or run with SCREEN_FORK=0\n' >&2
    exit 1
  }
  # Which channel this forge has for the JSON result. --json-file keeps stdout free, --json prints
  # the same JSON to stdout, and 1.7.x has only the second one.
  JSON_CHANNEL=''
  if forge test --help 2>/dev/null | grep -q -- '--json-file'; then
    JSON_CHANNEL=file
  elif forge test --help 2>/dev/null | grep -q -- '--json'; then
    JSON_CHANNEL=stdout
  else
    printf 'FAIL  this forge has neither --json-file nor --json: a measured fee cannot be read back.\n' >&2
    printf '      check forge --version, or run with SCREEN_FORK=0\n' >&2
    exit 1
  fi
  # The topic hashes are constants in networks.sh. cast sig-event is a cross check, not the source:
  # when it answers something else, the event signature changed and the constants, the reader and the
  # test have to be updated together. That must stop the run, not produce a table that reads nothing.
  for pair in "ScreenResult(address,uint256,bool):$SIG_SCREEN_RESULT" \
              "ScreenProbe(address,address,uint256,uint256,bool):$SIG_SCREEN_PROBE"; do
    sig=${pair%:*}
    want=${pair##*:}
    got=$(cast sig-event "$sig" 2>/dev/null | tr 'A-F' 'a-f' || printf '')
    if [ -n "$got" ] && [ "$got" != "$want" ]; then
      printf 'FAIL  %s hashes to %s, but networks.sh carries %s\n' "$sig" "$got" "$want" >&2
      printf '      the event signature changed: update the constants in networks.sh\n' >&2
      exit 1
    fi
  done
fi

printf '%-14s %-9s %-18s %-17s %-7s %-8s %s\n' TOKEN NET PROXY ADMIN FEE% BURN STATUS
printf '%-14s %-9s %-18s %-17s %-7s %-8s %s\n' '--------------' '--------' '-----------------' '-----------------' '------' '-------' '------'


json_file=$(mktemp)
json_err=$(mktemp)
cleanup() { rm -f "$json_file" "$json_err"; }
trap cleanup EXIT

while IFS= read -r line || [ -n "$line" ]; do
  line="${line%%#*}"
  # shellcheck disable=SC2086
  set -- $line
  token="${1:-}"
  [ -n "$token" ] || continue
  holder="${2:-}"
  net="${3:-robinhood}"
  [ "$holder" = "-" ] && holder=""

  symbol='-' proxy=unknown admin=unknown diamond=0 hooks=0 pausable=0 burn=unknown fee=unknown err=-
  test_status='-' block='-' fee_addr='-' fabricated=0
  fee_word='-' burn_word='-' amount_word='-' recv_word='-' fab_word='-' payer_word='-'

  if ! known_network "$net"; then
    # no endpoint to read from, so there are no facts either: the row says so instead of showing a
    # row of dashes that reads like a clean token
    err=network
  else
    check_toml_alias "$net"
    # one resolution for the whole row: the same URL below goes to check-token.sh in RPC_URL and to
    # forge in --rpc-url, so a row cannot read facts from one node and measure a fee on another
    endpoint=$(rpc_url "$net")
    out=$(RPC_URL="$endpoint" EXPECT_CHAIN="$(chain_id "$net")" \
          "$here/check-token.sh" "$token" "$holder" 2>&1 || true)
    silent=''
    printf '%s\n' "$out" | grep -q '^RESULT ' || silent=1
    # a herestring and not <( ... ): a process substitution needs /dev/fd, and a container without it
    # answers the read with "No such file or directory", which the trailing || true would then hide
    # behind a row of defaults
    row_fields=$(printf '%s\n' "$out" | result_fields || printf '')
    IFS=$'\t' read -r symbol proxy admin diamond hooks pausable burn fee err <<< "$row_fields" || true
    # a screener that died before its RESULT line reports nothing, which must not read as CLEAN
    [ -z "$silent" ] || err=noscreen

    if [ "$err" = '-' ] && [ "$SCREEN_FORK" = 1 ]; then
      rm -f "$json_file"
      env_args=(TOKEN="$token")
      if [ -n "$holder" ]; then env_args+=(HOLDER="$holder"); fi
      run_args=(forge test --match-contract TokenScreen --rpc-url "$endpoint" -vv --allow-failure)
      # a pinned block makes the report replayable, and lets the fork cache at
      # ~/.foundry/cache/rpc/<chain>/<block>/ answer the second run without touching the endpoint
      if [ -n "$SCREEN_FORK_PIN" ]; then run_args+=(--fork-block-number "$SCREEN_FORK_PIN"); fi
      if [ "$JSON_CHANNEL" = file ]; then
        run_args+=(--json-file "$json_file")
        out_target=/dev/null
      else
        # in this mode the JSON is the payload of stdout
        run_args+=(--json)
        out_target="$json_file"
      fi
      if ! ( cd "$here" && env "${env_args[@]}" "${run_args[@]}" ) >"$out_target" 2>"$json_err"; then
        printf 'WARN  %s: the fork test did not finish: %s\n' "${token:0:12}..." \
          "$(tail -n1 "$json_err" | cut -c1-120)" >&2
        err=fork
      elif [ "$JSON_CHANNEL" = stdout ] && [ "$(head -c 1 "$json_file" 2>/dev/null)" != '{' ]; then
        # --json put something on stdout that is not a result object: a build log, or a compiler error
        printf 'WARN  %s: --json printed something that is not JSON\n' "${token:0:12}..." >&2
        err=fork
      elif [ ! -s "$json_file" ]; then
        printf 'WARN  %s: the fork test wrote no JSON\n' "${token:0:12}..." >&2
        err=fork
      else
        row=''
        row=$(jq -r --arg sr "$SIG_SCREEN_RESULT" --arg sp "$SIG_SCREEN_PROBE" "$JQ_READ" "$json_file" 2>/dev/null || printf '')
        if [ -z "$row" ]; then err=forkparse; fi
        IFS=$'\t' read -r test_status block fee_word burn_word amount_word recv_word fab_word payer_word \
          <<< "$row" || true
        case "$test_status" in
          Success)
            fee_val=$(word_dec "$fee_word" 2>/dev/null || printf '')
            burn_val=$(word_dec "$burn_word" 2>/dev/null || printf '')
            if [ -z "$fee_val" ] || [ -z "$burn_val" ]; then
              # the test passed but its event is not in the JSON: a renamed event, or a forge that
              # dropped the logs. Loud, because this is the silent failure this script is removing
              err=forkparse
            else
              fee="$fee_val"
              case "$burn_val" in 1) burn=ok ;; *) burn=blocked ;; esac
              [ "$payer_word" = '-' ] || fee_addr="0x${payer_word: -40}"
              fab_val=$(word_dec "$fab_word" 2>/dev/null || printf '')
              [ "$fab_val" = 1 ] && fabricated=1
            fi
            ;;
          Skipped)
            # the probe could not be funded, or every candidate amount reverted: nothing was measured
            fee=unknown
            burn=unknown
            ;;
          norslt|'')
            # jq found no test_screen result at all: the file is from another run, or the test name
            # changed. Neither may pass for a clean token
            err=forkparse
            ;;
          '-')
            [ -n "$row" ] || err=forkparse
            ;;
          *)
            err=fork
            ;;
        esac
      fi
    fi
  fi

  status=$(status_of "$proxy" "$admin" "$diamond" "$hooks" "$pausable" "$burn" "$fee" "$err")
  feepct=$(fee_percent "$fee")
  [ "$fabricated" = 1 ] && [ "$feepct" != '-' ] && feepct="${feepct}*"
  proxydisp="$proxy"
  if [ "$diamond" = 1 ] && [ "$proxy" != unknown ]; then proxydisp="$proxy+diamond"; fi
  # the pause switch has no column of its own and is the reason several WARN rows deserve a second
  # look, so it rides along with the admin surface it belongs to
  admindisp="$admin"
  if [ "$pausable" = 1 ] && [ "$admin" != unknown ]; then admindisp="${admin}+pause"; fi
  [ "$err" = '-' ] || status="$status($err)"

  printf '%-14s %-9s %-18s %-17s %-7s %-8s %s\n' \
    "${token:0:12}..." "$net" "$proxydisp" "$admindisp" "$feepct" "$burn" "$status"
  printf 'RESULT token=%s symbol=%s net=%s proxy=%s admin=%s diamond=%s hooks=%s pausable=%s burn=%s fee_bps=%s err=%s test=%s block=%s fee_addr=%s status=%s\n' \
    "$token" "$symbol" "$net" "$proxy" "$admin" "$diamond" "$hooks" "$pausable" "$burn" "$fee" "$err" \
    "$test_status" "$block" "$fee_addr" "$status"
done < "$LIST"

printf '\nCLEAN   nothing in the report needs attention\n'
printf 'WARN    owner, roles, a proxy, a diamond, a transfer hook, or a measurement that did not\n'
printf '        arrive: read the full report before depositing\n'
printf 'FAIL    a transfer fee, a blocked burn, or a run that did not finish, reason in brackets\n'
printf 'FEE%%    a * marks a fee measured from a balance this test created, not one found on chain\n'
printf 'ADMIN   +pause marks a pause switch: whoever holds it can stop transfers later\n'
