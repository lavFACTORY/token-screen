# r6: symbol in the batch line, literal URLs in foundry.toml

r6 keeps the twelve files of r5 and changes six of them. It also carries the `foundry.toml` change,
which is not one of the twelve: the archive has never held the environment file, so that hunk sits in
`r6.patch` and the cleaned file ships next to it as `_foundry-v4.toml`.

## 1. symbol in the batch line

`check-token.sh` has always printed `symbol=`, and the batch dropped it: `result_fields` did not read
the key, so `screen-all.sh` could not put it in the `RESULT` line it prints per row. A consumer of that
line saw the address and had to ask for the ticker separately.

Three places had to move together, plus the fixture that reads the row by column number:

| file | change |
| --- | --- |
| `networks.sh` | `result_fields` split list is now `symbol~proxy~admin~diamond~hooks~pausable~burn~fee_bps~err` |
| `screen-all.sh` | the `read -r` list gained `symbol` in front, the default line gained `symbol='-'`, and the per-row `RESULT` line now prints `symbol=%s` as the second key |
| `selftest/beacon-e2e.sh` | `field "$out"` numbers moved: `1 -> 2` for the three proxy reads, `8 -> 9` for `err` |
| `selftest/selftest.sh` | a new offline check feeds a synthetic `RESULT` line through `result_fields` and compares the whole row, so a column that silently disappears fails loudly |
| `selftest/README.md`, `RESULT-contract.md` | the row order, the `symbol` row of the key table, and the new check are described |

The row is nine columns now, `symbol` first, and the batch line is fifteen keys:
`token symbol net proxy admin diamond hooks pausable burn fee_bps err test block fee_addr status`.
`status_of` is untouched: the verdict has eight inputs and the ticker is not one of them.

## 2. foundry.toml: literal URLs

`[rpc_endpoints]` no longer uses `${VAR:-default}`. The foundry parser does not understand that form: it
reads the name up to the closing brace, so the alias resolved to the literal string
`ARBITRUM_RPC_URL:-https://arb1.arbitrum.io/rpc` and `cast chain-id --rpc-url arbitrum` stopped with
`environment variable ... not found`. The endpoints are literal URLs now, which is what the spec in
`RESULT-contract.md` described all along; the defaults for the scripts stay in `networks.sh`, which
expands `${NETWORK_RPC_URL:-default}` with bash and hands the resolved URL to both halves of a row. A
manual run overrides with `--rpc-url <url>`.

## Verification

Structural, in the sandbox that produced the patch (no bash, no forge, no anvil there):

* `r6.patch` applies to the r5 tree and reproduces every r6 file byte for byte, and applies to
  `_foundry-v3.toml` and reproduces `_foundry-v4.toml`.
* r5 against r6: twelve files, six changed, none added or removed.
* `result-patch-2026-12-03-r6.zip` holds exactly the twelve files of the r6 tree.
* The column order agrees in all four places that name it, the batch `printf` has fifteen `%s` and
  fifteen arguments in the same order, and `status_of` is still called with its eight inputs in
  signature order.
* Every `field "$out" <n>` in the fixture was checked against a synthetic row: 2 is `beacon` in cases 1
  and 2, 2 is `none` and 9 is `notoken` in case 3.
* No file in the tree carries Cyrillic, an em dash, or a tab where a `.sh` file had spaces.
* The new `selftest.sh` check passes on the synthetic line by simulation: the row comes back as
  `ARB none none 0 0 0 na na -`, nine columns, symbol first. `selftest.sh` now runs eleven checks, ten
  of which are the ones r5 had.

To run the parts that need a shell on the machine that holds the project:

```
bash -n networks.sh screen-all.sh check-token.sh selftest/selftest.sh selftest/beacon-e2e.sh
bash selftest/selftest.sh          # expect eleven ok lines and "all checks passed"
bash selftest/beacon-e2e.sh        # needs anvil, cast, curl, jq: expect six ok lines
bash screen-all.sh tokens.txt      # the ARB row should now carry symbol= on its RESULT line
```
