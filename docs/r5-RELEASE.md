# r5: one line in selftest/beacon-e2e.sh

r5 is r4 with a single line changed. Twelve files, same names, same paths; the only file whose bytes
differ from r4 is `selftest/beacon-e2e.sh`.

## The change

```diff
diff --git a/selftest/beacon-e2e.sh b/selftest/beacon-e2e.sh
--- a/selftest/beacon-e2e.sh
+++ b/selftest/beacon-e2e.sh
@@ -55,7 +55,7 @@
 }

 rpc_call() {   # $1 = method, rest = JSON encoded parameters
-  local method=$1 params='[]'
+  local method=$1 params='[]' IFS=,
   shift
   [ "$#" -eq 0 ] || params="[$*]"
   curl -s -H 'Content-Type: application/json' --data \
```

## Why

`params="[$*]"` joins the arguments with the first character of `IFS`, which is a space, so the JSON
that reached the node was

```
"params":["0x1111111111111111111111111111111111111111" "0x60006000fd"]
```

with no comma between the two strings. Anvil answered `{"code":-32700,"message":"Parse error"}`, and
`rpc_set` turned that into `FAIL  anvil_setCode answered ...` before a single case ran. `IFS=,` on the
`local` line makes `"$*"` join with a comma, which is the separator the payload needs. Nothing else in
the file changes: the beacon slot, the fixtures, the three cases and their assertions are untouched.

## Evidence

* `selftest/beacon-e2e.sh`, local anvil 1.9.0, no fork, no network:
  `case 1: proxy=beacon`, `case 1: the log names the implementation`, `case 2: still beacon, not none`,
  `case 2: the log says the beacon did not answer`, `case 3: an empty slot is not a beacon`,
  `case 3: no ERC-20 surface is err=notoken`. All six ok, `all checks passed`.
  The same file without the fix stops on the first `anvil_setCode` with the parse error above.
* `selftest/selftest.sh`, unchanged by r5: ten checks, `all checks passed`.
* `selftest/beacon-e2e.sh` md5: r4 `dd7adaf141e9a330c1194a368bbf8afe`, r5 `b80933407263c972d96e4f11d1e5fb33`.
* The archive `result-patch-2026-12-03-r5.zip` holds exactly the twelve files of the r5 tree, and
  r4.zip against r5.zip differs in `result-patch/selftest/beacon-e2e.sh` and in nothing else.

## Live run on ARB, for the record

Holder from the list instead of the `deal` fallback, so the fee is measured on a balance that exists
on chain and the column carries no `*`:

```
TOKEN          NET       PROXY              ADMIN             FEE%    BURN     STATUS
0x912ce59144... arbitrum  erc1967            owner             0.00    ok       WARN
RESULT token=0x912ce59144191c1204e64559fe8253a0e49e6548 net=arbitrum proxy=erc1967 admin=owner diamond=0 hooks=1 pausable=0 burn=ok fee_bps=0 err=- test=Success block=529733894 fee_addr=0x278d858f05b94576c1e6f73285886876ff6ef8d2 status=WARN
```

`fee_addr` is the address from the list, `block` is filled because this forge writes
`fork_block_number` (1.7.x does not), and the `WARN` comes from `proxy=erc1967` plus `admin=owner`,
not from the fee: `fee_bps=0` never raises a verdict.

## Open points, none of them in r5

1. `foundry.toml` aliases do not answer. Every endpoint is written as `${VAR:-https://...}`, and forge
   reads the variable name up to the closing brace, so the alias resolves to the literal string
   `ARBITRUM_RPC_URL:-https://arb1.arbitrum.io/rpc` and `forge config --json` prints it unresolved.
   `cast chain-id --rpc-url arbitrum` therefore fails with `environment variable ... not found`, and
   `screen-all.sh` prints its own note about it. Rows are unaffected: the batch resolves the URL in
   `networks.sh` and passes it to both halves. Only a hand written `--rpc-url <alias>` hits it.
2. `burn` can be reported two ways in one row. `check-token.sh` simulates a transfer of the whole
   balance with `cast call` and got `burn=blocked` on ARB, while the fork test measured `ok` from a
   transfer of half the balance, and the rule "the last value of a key wins" leaves `ok` in the row.
   The script itself warns that a failing `cast call` can be an RPC hiccup rather than a revert, so
   one of the two readings is wrong and the row does not say which.
3. `symbol` is dropped by the batch line. `check-token.sh` prints it and the table has no column for
   it, but `RESULT-contract.md` says the batch line repeats the facts above, and `result_fields` does
   not read the key, so a consumer of the batch line alone never sees the ticker.
