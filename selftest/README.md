# selftest: the event reader, without a chain

```
./selftest.sh                 # checks the reader against the two synthetic results here
./selftest.sh /tmp/real.json  # diagnoses one real result and prints the row it produces
```

| file | what it is |
| --- | --- |
| `result.ok.json` | one suite, `test_screen()` with `status: Success` and the two events in `logs`, using the real topic hashes |
| `result.nologs.json` | the same result with an empty `logs` array, which is what a run below `-vv` produces |
| `expected.ok.txt` | the tab separated row expected for the first file |
| `expected.nologs.txt` | the row expected for the second: dashes, so `screen-all.sh` reports `err=forkparse` |
| `selftest.sh` | the runner and the diagnosis tool |

The topic hashes in the fixtures are the ones in `../networks.sh`:

```
SIG_SCREEN_RESULT=0x682f7921ad08c57d5865085ca69e9109d273c66b6686cf54173f62b295010166
SIG_SCREEN_PROBE=0xbe37aaeb4887bdd9d9ea7aa57acb61f27eef183677e1fa9f3a2fbb689c5847f8
```

so a fixture that no longer matches `networks.sh` makes the first check fail rather than pass
silently. Everything else matches what forge 1.7.x and 1.10.x write: a map of suite name
(`test/TokenScreen.t.sol:TokenScreen`) to a `SuiteResult` with `test_results` keyed by
`test_screen()`, log entries with `address`, `topics` and `data`, and event data as ABI words.
The two fixtures are deliberately asymmetric about `fork_block_number`: `result.ok.json` carries it,
as forge 1.10.x writes it, and `result.nologs.json` does not, as forge 1.7.1 does not. Both branches
of that optional key are therefore covered, and on 1.7.1 the `block` field of the RESULT line stays
`-` for every row.

One caveat worth stating: the fixture is synthetic, so `selftest.sh` proves the arithmetic and the
shape of the row, not that forge writes this schema. The second form of the command is what settles
that, on a real file:

```
TOKEN=0x912ce59144191c1204e64559fe8253a0e49e6548 \
  forge test --match-contract TokenScreen --rpc-url robinhood -vv --json /tmp/real.json --allow-failure
./selftest.sh /tmp/real.json
```

The `topic0` line printed there is the deciding one: it must show the two hashes from `networks.sh`.
If it shows something else, or `logs` is 0, the event never reached the JSON and the reason is in the
`-vv` gate, the event name, or the topic hashes.
## beacon-e2e.sh, and the ladder

```
./beacon-e2e.sh          # needs anvil, cast, curl and jq; prints SKIP when one is missing
./beacon-e2e.sh --keep   # leave anvil running afterwards
```

`selftest.sh` and `beacon-e2e.sh` cover the two halves that can be tested without a real token:

* the reader, against the two synthetic results above, the verdict ladder itself, and the column order
  of `result_fields`: `selftest.sh` calls `status_of` directly for the rules that used to be a silent
  CLEAN (`beacon`, `pausable`, an unmeasured fee, and a contract that is not an ERC-20), and checks
  that a synthetic `RESULT` line comes back as a row whose first column is `symbol`;
* the beacon branch of `check-token.sh`, against an empty anvil whose state is written with
  `anvil_setCode` and `anvil_setStorageAt`. Three cases: a beacon that answers `implementation()`, a
  beacon slot holding an address with no code, and an empty slot. The first two must read
  `proxy=beacon`, the third `proxy=none`, which is the same control the live ARB run gave on
  arbitrum.

The fixtures answer no ERC-20 method, so `beacon-e2e.sh` also pins `err=notoken`: a contract with
code that is not a token must not come out as a clean row.
