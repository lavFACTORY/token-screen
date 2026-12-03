# RESULT line: the one contract between the screener, the fork test and the table

## The line

```
RESULT token=<addr> symbol=<sym> proxy=<flavour> admin=<surface> diamond=<0|1> hooks=<0|1> \
       burn=<na|ok|blocked|unknown> fee_bps=<na|unknown|N> err=<-|rpc|chain|nocode>
```

Space separated `key=value` pairs, fixed order, no value contains a space.
`screen-all.sh` repeats the facts above, `symbol` included, and adds `net=<network>`,
`test=<Success|Failure|Skipped>`, `block=<N>`, `fee_addr=<addr>` and `status=<CLEAN|WARN|FAIL>` to the
line it prints per row.

| key | values | written by |
| --- | --- | --- |
| `token` | the address as given | check-token.sh, screen-all.sh |
| `symbol` | `symbol()`, non `[A-Za-z0-9._-]` replaced by `_`, cut to 16 chars, `-` when empty | check-token.sh, screen-all.sh |
| `proxy` | `none`, `clone`, `erc1967`, `zeppelinos`, `beacon`, `custom`, joined with `+` when several apply (a clone behind an ERC-1967 proxy is `clone+erc1967`), `unknown` when the run stopped early | check-token.sh |
| `admin` | `none`, `owner`, `roles`, `owner+roles`, `unknown` | check-token.sh |
| `diamond` | `1` when EIP-2535 facet selectors are in the dispatcher | check-token.sh |
| `hooks` | `1` on `transferAndCall`, `onTokenTransfer` or `tokensReceived` | check-token.sh |
| `pausable` | `1` when the token has a pause switch, so transfers can be stopped later. Presence of the switch, not its current value: a token that is paused right now fails the fork probe instead, and lands on `fee_bps=unknown` | check-token.sh |
| `burn` | `na` untested, `ok` or `blocked` from a real transfer to `0x...dEaD`, `unknown` when the fork test could not measure it | check-token.sh simulates it, the fork test measures it |
| `fee_bps` | `na` when no fork test ran, `unknown` when it ran and measured nothing, otherwise the measured basis points | the fork test |
| `err` | `-` fine, else `rpc`, `chain`, `nocode`, `notoken` (check-token.sh) or `network`, `noscreen`, `fork`, `forkparse` (screen-all.sh) | see values |
| `net` | the network name from the list | screen-all.sh |
| `test` | the status forge reported for `test_screen` | screen-all.sh, from the JSON |
| `block` | the fork's block number after the test | screen-all.sh, from the JSON |
| `fee_addr` | the address the fee was measured from, which the test may have funded itself | screen-all.sh, from the JSON |
| `status` | `CLEAN`, `WARN`, `FAIL` | `status_of` in networks.sh |

## Two channels, one line

`check-token.sh` reads the chain and prints a `RESULT` line on every exit path, including the ones
that stop early, where `err` names the reason.

The fork test is the other half, and it does not print a `RESULT` line at all: it emits

```solidity
event ScreenResult(address indexed token, uint256 feeBps, bool burnOk);
event ScreenProbe(address indexed token, address indexed payer, uint256 amount, uint256 received, bool fabricated);
```

and `screen-all.sh` reads them out of the JSON that `forge test --json-file <PATH>` writes:

```
forge test --match-contract TokenScreen --rpc-url <net> -vv --json-file <PATH> --allow-failure
```

Three details make that work, all of them verified in the source at tag v1.10.1:

* **`-vv` is required.** Below verbosity 2, `prepare_results_for_json` in
  `crates/forge/src/cmd/test/mod.rs` clears the `logs` array of every test result before writing the
  file, and the events disappear with it. At `-vv` and above the logs are kept.
* **The events are emitted by the test contract, from the test body.** They are not the token's
  events, so isolation mode (`FOUNDRY_ISOLATE` defaults to true) and any log filtering cannot drop
  them: the frame that emits them is the test's own.
* **`--allow-failure` keeps the exit status meaningful.** A failed assertion still exits 0 and still
  writes the file, while a crash (no file, or a file with no result) stays visible as `err=fork`.

A caller that reads more than one `RESULT` line for the same token keeps the last value of every key.
That is what lets the fee arrive from a second process without either side knowing which process
wrote which field.

`networks.sh` holds the only readers: `result_fields` turns the stream into one tab separated row in
a fixed order (`symbol proxy admin diamond hooks pausable burn fee_bps err`), and `status_of` turns
that row into the verdict. A key that never appeared is `-`, and a missing `RESULT` line is turned
into `err=noscreen` before the verdict, so a screener that died cannot be reported as a clean token.

## The verdict

`status_of` in this order, first match wins:

| condition | status |
| --- | --- |
| `err` is not `-` | `FAIL` |
| `burn=blocked` | `FAIL` |
| `fee_bps` is a number other than 0 | `FAIL` |
| `fee_bps=unknown`, meaning a measurement was expected and did not arrive | `WARN` |
| `proxy=unknown` or `admin=unknown` | `FAIL` |
| `proxy` is not `none` | `WARN` |
| `admin` is not `none` | `WARN` |
| `diamond=1` | `WARN` |
| `hooks=1` | `WARN` |
| `pausable=1` | `WARN` |
| otherwise | `CLEAN` |

`fee_bps=na` (no fork test ran) is not a warning: nothing was measured and nothing is claimed.
`test=Skipped` lands on `fee_bps=unknown` and therefore on `WARN`, which is the honest reading: a
probe that could not be funded, or a transfer that reverted for every candidate amount, is not a
pass and not a failure.
`status` is never written by `check-token.sh`, because the fee is not known when it exits.

## Which upgrade paths are seen

| pattern | how it is found | verdict |
| --- | --- | --- |
| ERC-1167 minimal clone | the `73<impl>5af4` pattern in the bytecode | `proxy=clone` | 
| ERC-1967 proxy | the implementation slot, or `cast implementation` | `proxy=erc1967` | 
| zeppelinos proxy (USDC) | the zeppelinos slot | `proxy=zeppelinos` | 
| beacon proxy | the beacon slot, then `implementation()` on the beacon; the admin surface is read from the implementation | `proxy=beacon` | 
| custom proxy (Aragon) | `implementation()`, `getImplementation()` answered by the token itself | `proxy=custom` | 
| EIP-2535 diamond | facet selectors in the dispatcher | `diamond=1` | 
| transparent proxy admin | **not read.** The upgrade authority sits in the ERC-1967 admin slot, which is not asked for | safe: any `proxy != none` is already `WARN`, but the report does not name the admin |

A nonzero value in the beacon slot is enough to record `proxy=beacon`, even when the beacon cannot be
reached or points at an address with no code. A torn read, or an unrelated value that happens to sit
in that slot, must not render as `proxy=none`, and any `proxy != none` is already a warning, so the
reading is conservative in the safe direction; the price is a possible extra `WARN`. Both readings
are pinned by `selftest/beacon-e2e.sh` against a local anvil.

## Failing loudly

Every way the fork test can fail to deliver a number has its own `err`, and the table shows it:

| err | meaning |
| --- | --- |
| `fork` | forge exited non-zero, or wrote no JSON file |
| `forkparse` | the file was written, but no `test_screen` result or no `ScreenResult` event is in it |
| `noscreen` | `check-token.sh` produced no `RESULT` line at all |
| `network` | the list names a network that `networks.sh` does not know |
| `notoken` | the address has code, but answers neither `decimals()` nor `balanceOf()`: it is not an ERC-20, and the vault would refuse it |

`forkparse` is the one that matters most: it is what a renamed event, a downgraded forge, or a
verbosity regression looks like. Without it those cases would all render as a clean token.

## Where the endpoint comes from

`screen-all.sh` resolves the network once, through `rpc_url` in `networks.sh`, and hands the same URL
to both halves of a row: `check-token.sh` gets it in `RPC_URL`, the fork test gets it in `--rpc-url`.
An override from the environment (`ARBITRUM_RPC_URL` and friends) therefore applies to the whole row,
and a row cannot mix facts read from one node with a fee measured on another.

`[rpc_endpoints]` in `foundry.toml` stays for manual runs, and `screen-all.sh` looks at it once per
network: an alias that stopped resolving, or one that points at another chain, prints a note or a
warning without touching any row. `SCREEN_CHECK_ALIAS=0` skips that check, which costs one
`cast chain-id` per network.

Two consequences worth knowing:

* `forge test --match-contract TokenScreen --rpc-url arbitrum` run by hand still goes through the
  alias, so it ignores `ARBITRUM_RPC_URL`. The batch does not: it passes the resolved URL.
* `block=` comes from `fork_block_number`, which forge 1.7.x does not write, so on that release every
  row shows `block=-`. Use `SCREEN_FORK_PIN=<N>` when a report has to be replayable.

## foundry.toml: endpoints and placeholders

Endpoints in `[rpc_endpoints]` are plain URLs. Foundry expands `${VAR}` placeholders, and only that
form: the configuration reference documents it for `rpc_endpoints` URLs and `auth` ("URLs and `auth`
may contain `${VAR}` placeholders, which are resolved from the environment when the endpoint is used,
so an unset variable only fails where that endpoint is needed"), and the page for `eth_rpc_url` adds
that there a placeholder is "only expanded through an `rpc_endpoints` alias, not in a URL written here
directly".

Bash syntax such as `${ARBITRUM_RPC_URL:-https://arb1.arbitrum.io/rpc}` is not part of that grammar.
The placeholder is read up to the closing brace, so the variable being looked up is named
`ARBITRUM_RPC_URL:-https://arb1.arbitrum.io/rpc`, which is never set, and the run fails when that
endpoint is first used. The failure is lazy, so a broken line can sit in the file unnoticed until the
network it names is screened.

Defaults therefore live in `networks.sh`, where bash owns the `${VAR:-default}` form, and the alias
check above is what keeps the two files in step.

The `foundry.toml` that ships with the pipeline takes the first form: literal URLs in `[rpc_endpoints]`
and no placeholders at all. An alias then answers with nothing set in the environment, which is what a
hand written `--rpc-url arbitrum` needs, while the environment override (`ARBITRUM_RPC_URL` and
friends) reaches the rows through `networks.sh`. A `${VAR}` placeholder stays correct for an endpoint
that must come from the environment, as long as the variable is always set.

## The table on screen

`screen-all.sh` prints the same facts as columns, with three markers that carry what the columns have
no field for:

| marker | where | meaning |
| --- | --- | --- |
| `+diamond` | PROXY | `diamond=1`: the dispatcher is not the whole contract |
| `+pause` | ADMIN | `pausable=1`: a pause switch exists and whoever holds it can stop transfers |
| `*` | FEE% | the balance the fee was measured from was fabricated by the test, not found on chain |

## Still to do

* `screen.sh`: if it only sets `RPC_URL` and `EXPECT_CHAIN` and execs the screener, its `RESULT` line
  passes through untouched and nothing changes. If it rewrites the output, it must not drop the line,
  and it can print its own `RESULT ... status=<CLEAN|WARN|FAIL>` from `status_of`. If it hands the
  network name to forge as an alias, it should pass the URL from `rpc_url` the same way
  `screen-all.sh` does, or the interactive run and the batch run can end up on two different nodes.
* `--json` or `FORMAT=tsv`: still not needed as an output mode. The tab separated row exists as a
  derived view of the stream: `./screen-all.sh | grep '^RESULT ' | result_fields`.
