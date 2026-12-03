# token-screen-v1.0.0: check result and one repack

The archive is the r6 tree, file for file: twelve entries under `result-patch/`, every one byte for
byte identical to `result-patch-r6/` and to `result-patch-2026-12-03-r6.zip`. Nothing is missing,
nothing was edited, and the archive passes `testzip`.

## What was checked

* all twelve files are LF only, and every file ends with a newline except the two JSON fixtures
  (`result.ok.json`, `result.nologs.json`), which is harmless: `selftest.sh` compares them through
  command substitution, which strips the trailing newline on both sides;
* the r6 invariants hold in the packaged bytes: `result_fields` split list starts with `symbol`, the
  batch `read -r` list and its `printf` carry the same nine columns and fifteen keys, the default line
  still has `symbol='-'`, `beacon-e2e.sh` keeps `IFS=,` and reads columns 2 and 9 with no column 1
  left, and `selftest.sh` still holds the symbol check;
* the two topic hashes are right: `keccak256("ScreenResult(address,uint256,bool)")` and
  `keccak256("ScreenProbe(address,address,uint256,uint256,bool)")` recomputed independently equal both
  the constants in `networks.sh` and the `topic0` values inside `result.ok.json`;
* `expected.ok.txt` and `expected.nologs.txt` both carry eight tab separated fields, which is what the
  event reader produces.

## The one real difference from r3 and r4: the executable bit

| archive | shell scripts | everything else | timestamp |
| --- | --- | --- | --- |
| `result-patch-2026-12-03-r3.zip` | `0o755` | `0o644` | one value, `2026-12-03 00:00` |
| `result-patch-2026-12-03-r4.zip` | `0o755` | `0o644` | one value, `2026-12-03 12:00` |
| `result-patch-2026-12-03-r5.zip` | `0o644` | `0o644` | seven values, from the files |
| `result-patch-2026-12-03-r6.zip` | `0o644` | `0o644` | seven values, from the files |
| `token-screen-v1.0.0.zip` | `0o100664` | `0o100664` | one value, `2026-12-03 10:43` |

r5 and r6 lost the bit when they were repacked here, and v1.0.0 inherited that: none of its five shell
scripts is executable. Eleven lines across `selftest/README.md`, `selftest/selftest.sh`,
`check-token.sh`, `screen-all.sh` and `RESULT-contract.md` call the scripts as `./name.sh`, so after a
plain `unzip` those runs stop with `Permission denied` until somebody runs `chmod +x *.sh`. r3 and r4
did not have this problem.

`token-screen-v1.0.0-repack.zip` is the same twelve files with the same content, the same single
timestamp, and the mode restored: `0o100755` on the five shell scripts and `0o100644` on the rest, which
is what r3 and r4 carried. The build is deterministic, so the checksum is stable:

```
md5  token-screen-v1.0.0-repack.zip   14ba1ea32a4adc65ce314ec596ef6e33
```

Note for testing the modes: the `unzip` command restores them, Python's `zipfile.extractall` does not
(a documented limitation of that module, not a property of the archive).

## Still open, your call

1. The archive is named `token-screen-v1.0.0.zip` and unpacks into `result-patch/`. A release named
   1.0.0 that lands in a directory called `result-patch` is easy to mix up with the r-prefixed working
   archives; renaming the prefix to `token-screen-1.0.0/` is a repack away.
2. `foundry.toml` is still not inside: the archive keeps its twelve files, and the environment file
   travels as `_foundry-v4.toml` plus the hunk in `r6.patch`. For a 1.0.0 that anybody else has to run,
   including it would make the archive self-contained.
3. There is no top level `README.md` and no version file in the archive: what the tool is and what the
   columns mean live in `RESULT-contract.md` and in the script headers.

## Final archive, token-screen-v1.0.0

`token-screen-v1.0.0.zip` was re-cut with the structure the release needs, so it is self-contained:

```
token-screen-v1.0.0/README.md
token-screen-v1.0.0/RESULT-contract.md
token-screen-v1.0.0/check-token.sh
token-screen-v1.0.0/foundry.toml
token-screen-v1.0.0/networks.sh
token-screen-v1.0.0/screen-all.sh
token-screen-v1.0.0/selftest/README.md
token-screen-v1.0.0/selftest/beacon-e2e.sh
token-screen-v1.0.0/selftest/expected.nologs.txt
token-screen-v1.0.0/selftest/expected.ok.txt
token-screen-v1.0.0/selftest/result.nologs.json
token-screen-v1.0.0/selftest/result.ok.json
token-screen-v1.0.0/selftest/selftest.sh
token-screen-v1.0.0/test/TokenScreen.t.sol
```

* fourteen files: the twelve of r6 unchanged, plus `foundry.toml` and a top level `README.md`;
* the folder prefix is `token-screen-v1.0.0/`, so the archive no longer lands in a directory called
  `result-patch`;
* `foundry.toml` is `_foundry-v4.toml`: solc 0.8.24, `evm_version = "cancun"`, five literal rpc URLs;
* `README.md` describes what the tool is, the requirements, the quick start, the list format, the seven
  columns, the `RESULT` line and the two offline test commands, and names the author as
  `lavFACTORY protocol author`;
* permissions: `0o100755` on `check-token.sh`, `networks.sh`, `screen-all.sh`,
  `selftest/selftest.sh` and `selftest/beacon-e2e.sh`, `0o100644` on the other nine files;
* one timestamp for every entry, `2026-12-03 10:43:00`, so the build is deterministic: two runs produce
  the same bytes.

```
md5  token-screen-v1.0.0.zip  e6dd244e36545b768ae6ac5b6d1bdfda
```

The content of every file was compared against its source after packing: the twelve r6 files against
the r6 tree, `foundry.toml` against `_foundry-v4.toml`, `README.md` against the source copy kept here as
`token-screen-v1.0.0-README.md`. The table header, the eleven offline checks and the six beacon checks
quoted in the README were checked against the code, not copied from memory.

One side effect worth stating: the previous upload under this name held exactly the same twelve files,
so nothing was lost, and only the container bytes differed (its entries carried `0o100664` and no
executable bit).

## tokens.txt, the fifteenth file

`tokens.txt` ships in the archive root, so `./screen-all.sh` runs with no argument and nothing has to be
created by hand. The file is the example the release carries:

```
# format: <token_address> [holder_address|-] [network]
# if holder is "-" or omitted, balance is fabricated via deal()
0x912ce59144191c1204e64559fe8253a0e49e6548 0x278d858f05b94576c1e6f73285886876ff6ef8d2 arbitrum
0x833589fcd6edb6e08f4c7c32d4f71b54bda02913 - base
0x0000000000000000000000000000000000000000 - robinhood
```

Each line was parsed the way `screen-all.sh` parses it (text after `#` dropped, three whitespace
separated fields, `-` for the holder turned into an empty string, the network name checked against
`known_network`): all three produce a valid triple, and all three networks are ones the script knows.

The first two lines were also checked against the chains themselves, from an independent RPC call:

| line | chain id | code | `symbol()` | `decimals()` |
| --- | --- | --- | --- | --- |
| `0x912ce59144...` on arbitrum | `0xa4b1` (42161) | 2593 bytes | `ARB` | 18 |
| `0x833589fcd6e...` on base | `0x2105` (8453) | 1852 bytes | `USDC` | 6 |
| `0x0000...0000` on robinhood | `0x1237` (4663) | 0 bytes | no answer | - |

The third line is not a token: the zero address has no code, so `check-token.sh` stops with
`err=nocode` and the row reads `FAIL(nocode)`. That is the failure path being visible in a sample run
rather than a defect, and it costs one RPC call because no fork test runs for a row with an `err`.

The README gained two lines because of this file: a row for `tokens.txt` in the contents table, and the
quick start now shows `./screen-all.sh` on its own, with `./screen-all.sh <list>` for a list of your own.

```
md5  token-screen-v1.0.0.zip  38f98402a3accdb3b49ca73965e5a2e2
```
