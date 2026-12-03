#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Screens an ERC-20 before it is used as a staking token.
#
# It covers what a read-only call cannot show: the admin surface of the token, the transfer to the
# burn address that ragequit pays 5% to, and the transfer fee, which is measured by the fork test in
# test/TokenScreen.t.sol because eth_call returns the function result and not the state after it.
#
# The address is screened on the chain the RPC points at, and the chain id is printed and compared
# with EXPECT_CHAIN (Robinhood Chain, 4663, by default). An address means nothing across chains: the
# same address can be an ERC-20 on one chain and an empty account on another, so a mismatch stops the
# run instead of producing an empty report.
#
# Usage:
#   export RPC_URL=https://rpc.mainnet.chain.robinhood.com
#   ./check-token.sh <token> [holder]
#
# The report is written for a human, and the last line of every run is a RESULT line for a caller:
#   RESULT token=0x... symbol=ARB proxy=none admin=none diamond=0 hooks=0 burn=na fee_bps=na err=-
# It is printed even when the run stops early (err names the reason), so a batch script reads fields
# instead of prose.
#
# `holder` is any address that actually holds the token. Without it the script skips the transfer
# simulation, everything else still runs. screen.sh picks the endpoint and EXPECT_CHAIN for you, or
# set them by hand to screen another network:
#   RPC_URL=https://mainnet.base.org EXPECT_CHAIN=8453 ./check-token.sh <token> [holder]

set -euo pipefail

# Machine-readable result. Every run prints exactly one RESULT line, including the runs that stop
# early, so a caller never has to guess why a row is empty. The human report above it is unchanged and
# both travel on the same stream: `./check-token.sh <token> | tee token.log` keeps the report while
# `grep '^RESULT '` still pulls the fields out of the log. The line is a list of key=value pairs
# separated by single spaces and no value contains a space. A caller that reads more than one RESULT
# line for the same token keeps the last value of every key: the batch script uses that to fold the
# ScreenResult event of the fork test into the facts read here.
#
#   proxy    none | clone | erc1967 | zeppelinos | beacon | custom, joined with + when several apply
#   admin    none | owner | roles | owner+roles
#   diamond  1 when EIP-2535 facets are present
#   hooks    1 when a transfer callback is present (transferAndCall, onTokenTransfer, tokensReceived)
#   pausable 1 when the token has a pause switch, so transfers can be stopped later. Presence, not the
#            current value: an already paused token fails the probe in the fork test instead
#   burn     na | ok | blocked, from the simulated transfer to 0x...dEaD
#   fee_bps  na without a holder, unknown when the fork test has to measure it, otherwise the number
#   err      - when the run went through, else rpc | chain | nocode | notoken
TOKEN='-'
HOLDER=''
R_SYMBOL='-'
R_PROXY='none'
R_ADMIN='none'
R_DIAMOND='0'
R_HOOKS='0'
R_BURN='na'
R_FEE_BPS='na'
R_PAUSABLE='0'
R_ERR='-'
result_emitted=''

emit_result() {
  [ -z "$result_emitted" ] || return 0
  result_emitted=1
  printf 'RESULT token=%s symbol=%s proxy=%s admin=%s diamond=%s hooks=%s pausable=%s burn=%s fee_bps=%s err=%s\n' \
    "$TOKEN" "$R_SYMBOL" "$R_PROXY" "$R_ADMIN" "$R_DIAMOND" "$R_HOOKS" "$R_PAUSABLE" "$R_BURN" "$R_FEE_BPS" "$R_ERR"
}
# on EXIT and not at the end of the script: the early exits below are the runs whose RESULT line a
# batch caller needs most.
trap emit_result EXIT

# add_proxy <flavour> records a proxy flavour, keeping the ones found before it.
add_proxy() {
  case "$R_PROXY" in
    none) R_PROXY="$1" ;;
    *)    R_PROXY="$R_PROXY+$1" ;;
  esac
}

# the arguments are read before the endpoint is validated, so the RESULT line of a run that fails here
# still names the token it was asked about
TOKEN="${1:?usage: check-token.sh <token> [holder]}"
HOLDER="${2:-}"
RPC="${RPC_URL:-${ROBINHOOD_RPC_URL:-}}"
if [ -z "$RPC" ]; then
  R_ERR=rpc
  printf 'FAIL  set RPC_URL (or ROBINHOOD_RPC_URL) to the endpoint of the chain you mean\n' >&2
  exit 1
fi
DEAD=0x000000000000000000000000000000000000dEaD
ZERO=0x0000000000000000000000000000000000000000
FACTORY=0x262d4d478eFe72Eb1731310a4f7A252644aA4B5F
PNS_V2_FACTORY=0x7eD598BcEf8bd9Edd8C97A195C6d13f40801EC7e
# EIP-1967 implementation slot, the current standard.
IMPL_SLOT=0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc
# The zeppelinos slot is what older proxies use, among them USDC: it is not ERC-1967, so a check that
# only knows ERC-1967 reports "no admin surface" for a token that has one.
ZOS_SLOT=0x7050c9e0f4ca769c69bd3a8ef740bc37934f8e2c036e5a723fd8ee048ed3f8c3
# The beacon slot is the third way to upgrade a token: the proxy stores the address of a beacon
# contract, and the beacon answers implementation(). Without this a token behind a BeaconProxy has an
# empty implementation slot and an empty zeppelinos slot, so it is reported as "no proxy" while its
# logic can be replaced. Slot value: keccak256("eip1967.proxy.beacon") minus 1.
BEACON_SLOT=0xa3f0ad74e5423aebfd80d3ef4346578335a9a72aeaee59ff6cb3582b35133d50
PROTOCOL_CHAIN=4663
EXPECT_CHAIN="${EXPECT_CHAIN:-$PROTOCOL_CHAIN}"

ok()   { printf 'OK    %s\n' "$*"; }
info() { printf '      %s\n' "$*"; }
warn() { printf 'WARN  %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*"; }

read_call() { cast call "$TOKEN" "$1" "${@:2}" --rpc-url "$RPC" 2>/dev/null || printf ''; }
lower() { printf '%s' "$1" | tr 'A-F' 'a-f'; }

code=$(cast code "$TOKEN" --rpc-url "$RPC")
scan_target="$TOKEN"
RPC_CHAIN=$(cast chain-id --rpc-url "$RPC" 2>/dev/null || printf '')

printf '=== token %s\n' "$TOKEN"
info "chain id: ${RPC_CHAIN:-unknown}, expected $EXPECT_CHAIN"

if [ -n "$RPC_CHAIN" ] && [ "$RPC_CHAIN" != "$EXPECT_CHAIN" ]; then
  R_ERR=chain
  R_PROXY=unknown
  R_ADMIN=unknown
  bad "the RPC answers with chain id $RPC_CHAIN, but this run expects $EXPECT_CHAIN"
  info "an address means nothing across chains: the same address can be an ERC-20 on one chain and an"
  info "empty account on another, so a report from here would be misleading."
  info "point RPC_URL at the right chain, or set EXPECT_CHAIN=$RPC_CHAIN if you do mean this one."
  exit 1
fi

if [ "${#code}" -le 2 ]; then
  R_ERR=nocode
  R_PROXY=unknown
  R_ADMIN=unknown
  bad "no code at this address on chain ${RPC_CHAIN:-unknown}"
  info "three possibilities: it is an EOA, the token lives on another chain, or the contract is not"
  info "deployed yet at this address."
  exit 1
fi

# ERC-1167 minimal clone: a few dozen bytes that PUSH20 the implementation and DELEGATECALL into it.
# Both the canonical OpenZeppelin form
#   363d3d373d3d3d363d73<implementation>5af43d82803e903d91602b57fd5bf3
# and the Solady LibClone form end with PUSH20 <implementation> GAS DELEGATECALL, so one pattern finds
# both; the -i keeps uppercase hex from cast out of trouble. The length check keeps a PUSH20 followed
# by GAS+DELEGATECALL inside an ordinary contract from being mistaken for a clone.
#
# Storage and logic are split here: owner, balances and every other state variable live in the storage
# of the clone itself, while transfer, mint, lockPool and the rest execute from the shared
# implementation. The owner of one clone therefore does not control the others, but a hardcoded
# address, a backdoor or any flaw in the implementation affects every token cloned from it. That is
# why the admin surface below is read from the implementation, and why a clone deserves extra
# scrutiny rather than less.
if [ "${#code}" -le 202 ]; then
  clone=$(printf '%s' "$code" | grep -oiE '73[0-9a-f]{40}5af4' | head -n1 | cut -c3-42 || printf '')
  if [ -n "$clone" ]; then
    add_proxy clone
    warn "ERC-1167 minimal clone: the logic lives in a shared implementation"
    info "implementation: 0x$clone"
    info "state (owner, balances) is stored per clone, the logic is shared: a flaw, a backdoor or a"
    info "hardcoded address in the implementation affects every token cloned from it"
    code=$(cast code "0x$clone" --rpc-url "$RPC")
    scan_target="0x$clone"
    info "admin surface below is read from the implementation"
  fi
fi

# Proxies come in more than one flavour, and the flavour decides where the logic is. The slot is read
# from the address being scanned, so a clone whose implementation is itself a proxy resolves twice.
resolve_proxy() {   # $1 = the slot to read
  impl=$(cast storage "$scan_target" "$1" --rpc-url "$RPC" 2>/dev/null || printf '')
  [ -n "$impl" ] || return 1
  impl_addr="0x$(printf '%s' "$impl" | tail -c 40)"
  [ "$(lower "$impl_addr")" != "$ZERO" ] || return 1
  impl_code=$(cast code "$impl_addr" --rpc-url "$RPC")
  [ "${#impl_code}" -gt 2 ] || return 1
  code="$impl_code"
  scan_target="$impl_addr"
  return 0
}

if resolve_proxy "$IMPL_SLOT"; then
  add_proxy erc1967
  warn "ERC-1967 proxy: the code behind it can be replaced"
  info "implementation: $scan_target"
  info "admin surface below is read from the implementation"
elif resolve_proxy "$ZOS_SLOT"; then
  add_proxy zeppelinos
  warn "zeppelinos proxy: the code behind it can be replaced"
  info "implementation: $scan_target"
  info "admin surface below is read from the implementation"
else
  # Aragon (stETH) and other custom proxies keep the implementation out of both slots but answer a getter.
  for getter in 'implementation()(address)' 'getImplementation()(address)'; do
    got=$(cast call "$scan_target" "$getter" --rpc-url "$RPC" 2>/dev/null || printf '')
    [ -n "$got" ] || continue
    cand="0x$(printf '%s' "$got" | tail -c 40)"
    [ "$(lower "$cand")" != "$ZERO" ] || continue
    impl_code=$(cast code "$cand" --rpc-url "$RPC")
    [ "${#impl_code}" -gt 2 ] || continue
    add_proxy custom
    warn "custom proxy: it answers ${getter%%(*}, so the code behind it can be replaced"
    info "implementation: $cand"
    code="$impl_code"
    scan_target="$cand"
    info "admin surface below is read from the implementation"
    break
  done
  if [ "$scan_target" = "$TOKEN" ] && [ "${#code}" -le 12000 ]; then
    info "if this token is a proxy of a custom design, the admin surface below is the one of the proxy"
    info "itself and can be incomplete: confirm the implementation address on the explorer"
  fi
fi

# Beacon proxies answer neither of the two slots and delegate implementation() to the implementation
# itself, so they can only be found by reading the beacon slot and asking the beacon. The slot is read
# from the address being scanned, like the other two, so a clone whose implementation is a beacon
# proxy resolves twice. A beacon proxy whose implementation cannot be resolved is still a proxy: it is
# recorded as "beacon" even when the implementation stays unknown, which is the point, because
# proxy != none is a warning and silence here would be a false CLEAN.
beacon_addr=$(cast storage "$scan_target" "$BEACON_SLOT" --rpc-url "$RPC" 2>/dev/null || printf '')
beacon_addr="0x$(printf '%s' "$beacon_addr" | tail -c 40)"
if [ -n "${beacon_addr#0x}" ] && [ "$(lower "$beacon_addr")" != "$ZERO" ]; then
  add_proxy beacon
  warn "beacon proxy: the beacon at $beacon_addr decides which code runs"
  resolved=$(cast call "$beacon_addr" 'implementation()(address)' --rpc-url "$RPC" 2>/dev/null || printf '')
  resolved="0x$(printf '%s' "$resolved" | tail -c 40)"
  if [ -n "${resolved#0x}" ] && [ "$(lower "$resolved")" != "$ZERO" ]; then
    impl_code=$(cast code "$resolved" --rpc-url "$RPC")
    if [ "${#impl_code}" -gt 2 ]; then
      info "implementation: $resolved"
      info "admin surface below is read from the implementation"
      code="$impl_code"
      scan_target="$resolved"
    else
      info "the beacon points at $resolved, which has no code: the admin surface below is incomplete"
    fi
  else
    info "the beacon does not answer implementation(): the admin surface below is the proxy's own one"
  fi
fi

# A method is present if its selector appears in the dispatcher, where solc pushes it with PUSH4
# (0x63) before comparing with EQ (0x14) or subtracting with SUB (0x03); the same form is used for
# custom errors. A plain substring match is not enough, because string literals in the code can hold
# four bytes that look like a selector: the base64 alphabet that tokens such as Hookr.fun carry in
# their code alone produces three such false hits. A plain match is accepted only when the selector
# bytes are not printable ASCII, which rules those literals out.
has() {
  local sig raw i b
  sig=$(cast sig "$1" 2>/dev/null || printf '')
  [ -n "$sig" ] || return 1
  raw="${sig#0x}"
  case "$code" in
    *"63${raw}"*) return 0 ;;
  esac
  for i in 0 2 4 6; do
    b=$((16#${raw:$i:2}))
    if [ "$b" -lt 32 ] || [ "$b" -gt 126 ]; then
      case "$code" in
        *"${raw}"*) return 0 ;;
        *) return 1 ;;
      esac
    fi
  done
  return 1
}

info "code size: $(( (${#code} - 2) / 2 )) bytes, scanned: $scan_target"
info "name:        $(read_call 'name()(string)')"
# The symbol is a human string: strip everything that would break the space separated RESULT line,
# and write - when the call returns nothing.
sym=$(read_call 'symbol()(string)')
R_SYMBOL=$(printf '%s' "$sym" | tr -c 'A-Za-z0-9._-' '_' | cut -c1-16)
[ -n "$R_SYMBOL" ] || R_SYMBOL='-'
info "symbol:      $sym"
info "decimals:    $(read_call 'decimals()(uint8)')"
info "totalSupply: $(read_call 'totalSupply()(uint256)')"
# A contract with code that answers neither of these is not an ERC-20, and the vault would refuse it.
# The line used to stay in the human report only, so a batch table showed CLEAN for an address that is
# not a token at all. The row carries err=notoken instead, and the verdict turns any err into FAIL.
if [ -z "$(read_call 'decimals()(uint8)')" ]; then
  R_ERR=notoken
  bad "decimals() is missing, the vault would refuse this token"
fi
if [ -z "$(read_call 'balanceOf(address)(uint256)' "$ZERO")" ]; then
  R_ERR=notoken
  bad "balanceOf() is missing, the vault would refuse this token"
fi

printf '\n--- admin surface: present means the token can still change\n'
info "presence is read from the dispatcher (PUSH4 selector), not from a substring search"
if has 'owner()'; then
  owner=$(read_call 'owner()(address)')
  if [ "$(lower "$owner")" = "$ZERO" ]; then
    ok "owner() is the zero address, ownership is renounced"
  else
    R_ADMIN=owner
    warn "owner() = $owner, someone can call the setters below"
  fi
else
  ok "no owner()"
fi
# A role-gated token has no owner() at all: its admin surface is in grantRole and revokeRole, which is
# why the presence of hasRole is what the RESULT line reports.
if has 'hasRole(bytes32,address)'; then
  case "$R_ADMIN" in
    owner) R_ADMIN='owner+roles' ;;
    *)     R_ADMIN='roles' ;;
  esac
  info "access control is role based (hasRole is present)"
fi
if has 'paused()'; then
  # presence, not the current value: the switch is what matters, because whoever holds it can stop
  # transfers of a token that is staked in a vault. The value itself is reported here for a human.
  R_PAUSABLE=1
  warn "paused() = $(read_call 'paused()(bool)'), transfers can be stopped"
else
  ok "no pause()"
fi
for sig in 'mint(address,uint256)' 'mint(uint256)' 'burn(uint256)' 'burnFrom(address,uint256)' \
           'blacklist(address)' 'addBotToBlacklist(address)' 'setBlacklisted(address,bool)' \
           'setFees(uint256,uint256)' 'setTaxFee(uint256)' 'setFeePercent(uint256)' \
           'excludeFromFee(address)' 'setMaxTxAmount(uint256)' 'setMaxWalletAmount(uint256)' \
           'transferOwnership(address)' 'renounceOwnership()' 'upgradeTo(address)' \
           'upgradeToAndCall(address,bytes)' 'enableTrading()' 'setAutomatedMarketMakerPair(address,bool)' \
           'setMarketingWallet(address)' 'freeze(address)' 'unfreeze(address)' 'isFrozen(address)' \
           'hasRole(bytes32,address)' 'grantRole(bytes32,address)' 'revokeRole(bytes32,address)'; do
  if has "$sig"; then warn "$sig is present"; fi
done

# EIP-2535 diamond: the dispatcher of this address is not the whole contract. USDG on Arbitrum, for
# instance, answers facets(bytes4), getFacet(bytes4) and setFacet(bytes4,address), so its freeze and
# supply logic lives in facets that a scan of this bytecode cannot see. The standard loupe spells the
# same idea facets(), while USDG uses facets(bytes4), so both forms are checked.
for sig in 'facets()' 'facets(bytes4)' 'facetAddress(bytes4)' 'facetAddresses()' \
           'getFacet(bytes4)' 'setFacet(bytes4,address)' 'diamondCut((address,uint8,bytes4[])[],address,bytes)'; do
  if has "$sig"; then
    R_DIAMOND=1
    warn "EIP-2535 diamond detected ($sig): logic is distributed across facets"
    info "the admin surface and the transfer mechanics can be extended through facets, so this scan is"
    info "partial by construction: read the facets on the explorer before trusting the list above"
    break
  fi
done

# Transfer callbacks: a token that notifies the recipient pulls it into the transfer, so a vault that
# does not implement the callback can make a deposit revert. ARB on Arbitrum carries onTokenTransfer,
# and ERC-677 tokens carry transferAndCall.
for sig in 'transferAndCall(address,uint256,bytes)' 'onTokenTransfer(address,uint256,bytes)' \
           'transferAndCall(address,uint256,bytes,bytes)' \
           'tokensReceived(address,address,address,uint256,bytes,bytes)'; do
  if has "$sig"; then
    R_HOOKS=1
    warn "transfer callback hook detected: $sig"
    info "the token interacts with the recipient contract around transfers; verify vault compatibility"
    info "with the fork test, do not assume a plain transferFrom will pass"
  fi
done

info "anything not listed above is absent, which is what you want for a staking token"

if [ "$RPC_CHAIN" = "$PROTOCOL_CHAIN" ]; then
  printf '\n--- vault registry\n'
  first=$(cast call "$FACTORY" 'tokenToVaults(address,uint256)(address)' "$TOKEN" 0 --rpc-url "$RPC" 2>/dev/null || printf '')
  if [ -n "$first" ] && [ "$(lower "$first")" != "$ZERO" ]; then
    warn "a vault already exists for this token: $first"
  else
    ok "no vault yet for this token"
  fi

  printf '\n--- launchpad\n'
  launched=$(cast call "$PNS_V2_FACTORY" \
    'getLaunchedToken(address)(address,address,address,address,address,uint256,uint24,int24,uint16,bool,uint8,uint256,uint256,uint256,bool)' \
    "$TOKEN" --rpc-url "$RPC" 2>/dev/null || printf '')
  # the tuple ends with the `exists` flag: a real launch still contains plenty of zero words
  exists=$(printf '%s' "$launched" | tail -c 64)
  if [ -n "$exists" ] && [ "$(printf '%s' "$exists" | sed 's/^0*//')" = "1" ]; then
    ok "known to the PONS v2 factory $PNS_V2_FACTORY"
  else
    info "the PONS v2 factory $PNS_V2_FACTORY does not know this token: no adapter can be bound to it"
  fi
else
  printf '\n--- vault registry and launchpad\n'
  info "these two sections belong to chain $PROTOCOL_CHAIN and were skipped on chain ${RPC_CHAIN:-unknown}"
fi

if [ -z "$HOLDER" ]; then
  printf '\n--- transfer simulation skipped, pass a holder address to run it\n'
  exit 0
fi

printf '\n--- transfer simulation from %s\n' "$HOLDER"
# the fee is measured by the fork test, which prints a RESULT line of its own: until that line arrives
# the fee stays unknown rather than 0, so a missing measurement cannot pass for a clean token
R_FEE_BPS=unknown
balance=$(read_call 'balanceOf(address)(uint256)' "$HOLDER")
if [ -z "$balance" ] || [ "$balance" = "0" ]; then
  bad "the holder has no balance on this chain, pass an address that actually holds the token"
  exit 0
fi

# The whole balance is sent, so no arithmetic happens in bash: $(( )) is limited to 64 bits and an
# 18-decimal balance overflows it immediately. Nothing moves here, this is a simulated call.
info "holder balance: $balance, simulating a transfer of the whole balance"
if cast call "$TOKEN" 'transfer(address,uint256)(bool)' "$DEAD" "$balance" --from "$HOLDER" --rpc-url "$RPC" >/dev/null 2>&1; then
  R_BURN=ok
  ok "a transfer to 0x...dEaD goes through: the vault's 5% ragequit burn will not be blocked"
else
  R_BURN=blocked
  bad "a transfer to 0x...dEaD does not go through: ragequit would park the 5% in lockedBurn instead of burning it"
fi
if cast call "$TOKEN" 'transfer(address,uint256)(bool)' "$TOKEN" "$balance" --from "$HOLDER" --rpc-url "$RPC" >/dev/null 2>&1; then
  ok "a transfer to a contract goes through (the token address itself)"
else
  warn "a transfer to a contract does not go through, the token may refuse contracts"
fi

printf '\nnote: if a transfer above is reported as blocked, run the script once more before\n'
printf 'concluding: a failing cast call can also be an RPC hiccup rather than a revert.\n'
printf '\nfee_bps stays unknown in the RESULT line until that test runs and reports the number.\n'
printf 'fee-on-transfer is not visible from eth_call. Run the fork test on the same network:\n'
printf '  TOKEN=%s forge test --match-contract TokenScreen --rpc-url robinhood -vv --json-file /tmp/screen.json --allow-failure\n' "$TOKEN"
printf '  a holder is optional now: without one the test funds its own probe address.\n'
printf '  a forge without --json-file (1.7.x) prints the same JSON to stdout: use --json and redirect it.\n'
printf '  (add --rpc-url robinhood, --rpc-url base, --rpc-url arbitrum, --rpc-url bsc or --rpc-url mainnet)\n'
