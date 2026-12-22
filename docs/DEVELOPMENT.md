# Build, test and extend

## Get the toolchain

Use x86-64 Linux with AVX2. Install Git, GCC, Bash, GNU coreutils, rustup and Bazelisk as `bazel` (or the Bazel version in [`.bazelversion`](../.bazelversion)). Allow 32 GiB of RAM and several hours for the first compiler build. See the [upstream bootstrap instructions](https://github.com/anthropics/rattle/tree/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle#building-from-source).

From a fresh checkout, fetch the exact revision in [TOOLCHAIN](../TOOLCHAIN). Keep the whole upstream repository together. AnTT and the x86 model are siblings of the compiler.

```sh
set -eu
git init -q .toolchain/rattle
git -C .toolchain/rattle fetch --depth=1 https://github.com/anthropics/rattle.git "$(cat TOOLCHAIN)"
git -C .toolchain/rattle checkout --detach FETCH_HEAD
test "$(git -C .toolchain/rattle rev-parse HEAD)" = "$(cat TOOLCHAIN)"
(cd .toolchain/rattle/antt && rustup target add x86_64-unknown-linux-musl)
(cd .toolchain/rattle/rattle && ./bootstrap.sh)
```

The bootstrap uses Rust to build AnTT, the proof checker. Rust, GCC and Bazel are needed for building only. Nothing foreign ends up in the daemon. Run the bootstrap once per checkout. Starting it again removes the intermediate compiler stages.

## Build and test

```sh
bazel build //:fluxd_rattle
bazel test //...
bazel-bin/daemon/fluxd_rattle rules 2020000
```

The last command prints `mainnet height=2020000 consensus=PoN reorg_limit=5000`. The limit is a rejection threshold based on the active tip.

Every target is a proved target. A build checks the contracts and proofs of every crate that it compiles, so a crate with a failing proof does not build. `bazel build --nobuild //...` checks the target graph alone and says nothing about compilation, proofs or behavior.

To work on one part, name its package:

```sh
bazel test //crates/storage/archive:archive_test
bazel test //crates/network/...
```

## Find your way around

Each package under `crates/`, `tools/` and `tests/` has the same shape:

| Path | Contents |
| :--- | :--- |
| `src/` | The code in Rattle, with unit tests beside it |
| `specs/` | What the code promises, in AnTT |
| `proofs/` | Proofs of those promises that the compiler cannot find by itself |
| `BUILD.bazel` | The library, its tests and its direct dependencies |

A crate is known by the name of its target, not by its folder. `wire::take` works from everywhere once `//crates/base/wire` is among the dependencies. So a new package goes into the group where a reader would look for it, and its name must not exist yet.

The rules for changes are in [AGENTS.md](../AGENTS.md): Rattle and AnTT only, no outside libraries, no gaps in proofs, no consensus check that can be skipped. The compiler's own guides for both languages are in `.toolchain/rattle/skills/`.

## Run a loopback sync

Start one or more copies of the [fixture peer](../tools/peers/fixturepeer/src/main.rt) in separate terminals with the pinned [replay corpus](REPLAY.md). Each server accepts one client. Port zero selects a free IPv4 loopback port.

```sh
bazel build //:fluxd_rattle //tools/peers/fixturepeer:fixturepeer_runner //tools/replay/chainreplay:chainreplay_runner
bazel-bin/tools/peers/fixturepeer/fixturepeer_runner 0 114 reversed-ping < "$corpus/blocks.dat"
```

Set `ports` to one printed port or to a comma-separated list of up to 16 distinct ports. For a retry exercise, start a peer in `bad-body:5` mode first and a second peer in `default` mode. Put the first port first.

```sh
scratch="$(mktemp -d)"
bazel-bin/daemon/fluxd_rattle sync-peers "$scratch/archive" "$ports" 114
bazel-bin/daemon/fluxd_rattle recover "$scratch/archive"
cat "$corpus"/{blocks.dat,strict-state.tsv} |
  bazel-bin/tools/replay/chainreplay/chainreplay_runner --check-readonly "$scratch/archive" 114
```

The client downloads genesis for a new archive. To resume, start fresh peers serving a higher target and reuse the directory. A single-peer `sync DIR PORT HEIGHT` command publishes one block at a time.

The fixture peer has more modes:

* `short-headers` limits it to seven headers per response. `overlap` repeats up to eight ancestors before new headers. The downloader keeps a separate locator for each peer, so it can follow a competing full-header sequence before it overtakes the active chain. A full PoN suffix can guide downloads after timing, target, wire and emergency checks. The writer still verifies the operator against the actual parent state and requires strictly greater work before a branch switch. The early fixture tests locator behavior on PoW. It contains no positive PoN transition.
* `stale-height` and `stale-cmpheaders` advertise height zero and serve a longer chain. Set the client target below the peer's actual tip to exercise a partial final header batch. The scheduler uses the last accepted height for that peer.
* `old-overlap`, paired with a healthy peer, checks that repeated older replies cannot move a locator backward or prevent another peer from supplying new headers.
* `compact` and `compact-fallback` exercise Flux compact bodies. Run `sync-compact DIR PORT[,PORT...] HEIGHT` against them. This opts into low-bandwidth `sendcmpct` v1. A peer that does not negotiate it receives full-block requests. The client reconstructs candidates from prefilled and requested transactions, then applies the same block checks as `sync-peers`. A declined compact request, a collision or insufficient savings triggers a full-block request. This node has no mempool, so public sync uses full blocks by default.

For a [timed loopback trial](BENCHMARKS.md#measure-from-a-fresh-archive-on-loopback), use `syncbench_runner` with a fresh directory. It verifies raw and decoded reads at the target, times recovery separately and checks the result against the pinned corpus. To time any range of an archive that is already synced, use the [archival peer](BENCHMARKS.md#repeat-any-range-of-a-synced-archive).

## Check the reference inputs

The [manifest](../tests/data/fluxd-rust.sha256) identifies 25 upstream files, including raw headers and blocks, script cases, shielded verification vectors and verifying keys. From the project root, check a clean export of the pinned Rust source in an empty directory. Set `FLUXD_RUST` to a local clone containing the commit.

```sh
set -eu
ref="$(mktemp -d)"
git -C "$FLUXD_RUST" archive -o "$ref/source.tar" d8c2e40ca283ad463db83e248f93909326da63ba
tar -xf "$ref/source.tar" -C "$ref"
manifest="$PWD/tests/data/fluxd-rust.sha256"
(cd "$ref" && sha256sum --check --strict "$manifest")
```

After building the compiler, use the same export for the offline replay.

```sh
bazel build //tools/replay/replay
cat "$ref/crates/pow/tests/vectors/mainnet_headers.txt" \
    "$ref/crates/node/tests/vectors/historical_blocks.txt" | bazel-bin/tools/replay/replay/replay
```

The replay tool expects exactly these two files in order and verifies their lengths and SHA-256 digests. The sparse corpus supplies a full parent history only at height one. At later heights the tool can check isolated proofs and commitments, but it cannot establish chain validity, connect state or authorize publication.

These inputs are for offline comparison. Runtime validation must work with no reference checkout, remote RPC, trusted snapshot or verification bypass.

## Run the script cases

The script runner checks all five pinned JSON corpora with public signature verification. Each cached ZIP 143 or ZIP 243 digest is bound to one transaction and its original bytes. Use the same export for the reference cases.

```sh
bazel build //tests/scriptcases:scriptcases_runner //tools/bench/zipbench:zipbench_runner
vectors="$ref/crates/script/tests/vectors"
cat "$vectors"/{sighash,tx_valid,tx_invalid,script_valid,script_invalid}.json |
  bazel-bin/tests/scriptcases/scriptcases_runner all
bazel-bin/tools/bench/zipbench/zipbench_runner 500 6
```

Expect 500 digest cases, 86 transaction cases and 1,020 script cases. The benchmark alternates direct and shared transaction digests on four fixed inputs. Timings cover signature digest computation only.

## Run the proof vectors

Run the public proof vectors and compare serial and parallel verification on four historical blocks from the same Rust export.

```sh
bazel test //crates/crypto/phgr:phgr_test //crates/shielded/shieldedverify:shieldedverify_test
bazel build //tools/bench/proofbench:proofbench_runner
bazel-bin/tools/bench/proofbench/proofbench_runner 1 4 < "$ref/crates/node/tests/vectors/historical_blocks.txt"
```

The unit tests include PHGR transactions from Flux heights 110, 111 and 117 and a Zcash interoperability case at height 396. The timed corpus covers seven Groth16 proofs across six transactions. Key preparation is timed separately. The benchmark excludes chain state, anchors, nullifiers and transparent inputs. The arithmetic contracts cover specific bounds and operations. Known-answer and rejection tests provide additional evidence for the pairing and signature implementations.

## Compare coin lookups and grouped writes

The offline comparison replays an archive under a shared lock, streams its coins to a new directory and compares every exported coin before timing lookups.

```sh
bazel build //tools/bench/coinbench:coinbench_runner //tools/replay/diskreplay:diskreplay_runner
scratch="$(mktemp -d)"
bazel-bin/tools/bench/coinbench/coinbench_runner "$archive" "$scratch/run" 256 6
# For an archive through height 5,500, compare the final 64 blocks.
bazel-bin/tools/replay/diskreplay/diskreplay_runner "$archive" "$scratch/check" 5437 5500
# Compare the same blocks with 32 changesets per immutable run.
bazel-bin/tools/replay/diskreplay/diskreplay_runner "$archive" "$scratch/grouped" 5437 5500 32
```

## Simulate the scheduler

The v1 transport and peer libraries handle bounded framing, handshake control messages, BIP 155 addresses and Flux compact header hints. A compact PoW header lacks the full solution. Its claimed ID cannot grant work. The fixture server binds only to IPv4 loopback and requires an exact public corpus through height 5,500. No live peer or data directory is needed for the scheduler simulations.

```sh
bazel build //tools/bench/schedbench:schedbench_runner
bazel-bin/tools/bench/schedbench/schedbench_runner all 1 100000
```

The runner compares fixed and adaptive requests with and without speculative retries. It checks ordered output digests, buffer accounting and capacity limits on the same synthetic arrivals. Simulated ticks measure scheduling decisions only.
