# token-screen: the artifacts this release was built from

Everything below sits in the working directory these were produced in. If that directory is
ephemeral, copy the release and the patches into the repository; the checksums here are how the
copy is verified afterwards.

| what | file | md5 | bytes |
| --- | --- | --- | --- |
| release (asset) | [`token-screen-v1.0.0.zip`](https://github.com/lavFACTORY/token-screen/releases/download/v1.0.0/token-screen-v1.0.0.zip) | md5 `38f98402a3accdb3b49ca73965e5a2e2`, sha256 `d335a2aaf3aaf717007607c4af261724f392a051555043fadce110770d137c87` | 37056 |
| release-note | `token-screen-v1.0.0-CHECK.md` | `bff359d50962d15600c524dc84d0698e` | 7689 |
| source | `token-screen-v1.0.0-README.md` | `8a145985cb38cedf910c19f8701aef05` | 5684 |
| source | `token-screen-v1.0.0-tokens.txt` | `877b9d7a3a94ad2bfcd0c5ece3b84340` | 319 |
| source | `_foundry-v4.toml` | `c5c7fa5c34ad6ead39677ceac4bee27c` | 1669 |
| source | `_foundry-v3.toml` | `e8f5c481d45cc74342b67d2f7d843c78` | 1289 |
| patch | `r6.patch` | `dc82c116a7db27e3355ebc2b663939e7` | 12755 |
| patch | `r5.patch` | `48d6ccd76693c398e73b5bd27c4e8d10` | 372 |
| patch | `r4.patch` | `cdb1b457622ff40c43e92ab50dd89587` | 24406 |
| patch | `r3.patch` | `3ad3285bcc33f4e201b70471fa54aa6b` | 14331 |
| archive | `result-patch-2026-12-03-r6.zip` | `24cefe39a4b7c5570a149417721e667f` | 32794 |
| archive | `result-patch-2026-12-03-r5.zip` | `f4a991d2c6f76903e338f687c1e5f998` | 32172 |
| archive | `result-patch-2026-12-03-r4.zip` | `fac757f13bc2ba618d9c7b53054dba53` | 32166 |
| archive | `result-patch-2026-12-03-r3.zip` | `a27d7b3ac869d774216f16cf487d3527` | 26288 |
| note | `r6-RELEASE.md` | `c12d001df0a08d9d2e51f52742ab64b3` | 3964 |
| note | `r5-RELEASE.md` | `d0bc81455d344d4d6c95ea599bd5c439` | 4266 |
| log | `r5-live-arb.log` | `bd072ff28aade13a8dd2676208c7215e` | 1145 |
| log | `r5-check-token-arb.log` | `06820250ef753cb5c6deb710fca8561e` | 1992 |
| tree | `result-patch-r6//` | (a directory, 12 files) | - |
| tree | `result-patch-r5//` | (a directory, 12 files) | - |
| tree | `result-patch//` | (a directory, 12 files) | - |

## What each step changed

* r3 to r4: the `notoken` verdict for a contract that is not an ERC-20, the endpoint resolved once
  and handed to both halves of a row, the herestring that replaced a process substitution, the
  beacon slot with a conservative reading, `pausable` as a field of its own, and the anvil fixture
  for the beacon branch.
* r4 to r5: one line in `selftest/beacon-e2e.sh`. `params="[$*]"` joined the JSON arguments with a
  space, so anvil answered `Parse error` before a single case ran; `IFS=,` fixed it.
* r5 to r6: `symbol` became the first column of `result_fields` and the second key of the batch
  `RESULT` line, the fixture column numbers moved with it, an offline check pins the column order,
  and the `foundry.toml` aliases became literal URLs because the parser does not understand the
  bash `${VAR:-default}` form.
* r6 to v1.0.0: packaging only. The folder prefix became `token-screen-v1.0.0/`, `foundry.toml` and
  `tokens.txt` joined the archive, a top level `README.md` was written, and the executable bits
  and the single timestamp came back, so the archive unpacks into something that runs as it is.

## Where the live numbers came from

The ARB row in the release notes and in the README is a real fork run with the holder from the
list, `fee 0.00` with no `*`, which means the balance existed on chain rather than being funded by
the test. The two JSON fixtures under `selftest/` are synthetic, and the topic hashes in them were
checked against an independent keccak256 of both event signatures.
