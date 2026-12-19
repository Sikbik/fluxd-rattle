# fluxd-rattle

A standalone, read-only Flux archive node for explorers and other infrastructure. The first release must discover peers, sync from genesis, validate the entire chain and serve the committed result without relying on another node for consensus. All daemon code, including cryptographic verification, networking and storage, belongs in Rattle.

**Loopback development checkpoint.** The CLI validates genesis, syncs from explicitly configured loopback peers and verifies committed history on restart. The [offline replay](docs/REPLAY.md) through Flux mainnet height 5,500 checked 5,501 blocks and 11,141 transactions against 147 reference states. Historical Sprout proofs begin at height 110. This prefix stops before Acadia, FluxNode activation and PoN. Public discovery, sustained mainnet operation and explorer serving are still in development.

We use [fluxd-rust as the engineering and performance baseline](docs/FEATURES.md). Flux C++ v9.1.0 provides an independent check on consensus and historical wire behavior.

[Implementation plan](docs/PLAN.md) · [Performance protocol](docs/BENCHMARKS.md) · [Fixture manifest](testdata/fluxd-rust.sha256)

## Build from source

Use x86-64 Linux with AVX2. Install Git, GCC, Bash, GNU coreutils, rustup and Bazelisk as `bazel` (or the Bazel version in [`.bazelversion`](.bazelversion)). Allow 32 GiB of RAM and several hours for the first compiler build. See the [upstream bootstrap instructions](https://github.com/anthropics/rattle/tree/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle#building-from-source).

From a fresh checkout, fetch the exact revision in [TOOLCHAIN](TOOLCHAIN). Keep the whole upstream repository together. AnTT and the x86 model are siblings of the compiler.

```sh
set -eu
git init -q .toolchain/rattle
git -C .toolchain/rattle fetch --depth=1 https://github.com/anthropics/rattle.git "$(cat TOOLCHAIN)"
git -C .toolchain/rattle checkout --detach FETCH_HEAD
test "$(git -C .toolchain/rattle rev-parse HEAD)" = "$(cat TOOLCHAIN)"
(cd .toolchain/rattle/antt && rustup target add x86_64-unknown-linux-musl)
(cd .toolchain/rattle/rattle && ./bootstrap.sh)
```

The bootstrap uses Rust to build AnTT, a build-time proof checker. The daemon must have no foreign code or external database. Run the bootstrap only once per fresh checkout. Starting it again removes intermediate compiler stages.

```sh
bazel test //...
bazel build //:fluxd_rattle
bazel-bin/fluxd_rattle --version
bazel-bin/fluxd_rattle rules 2020000
```

The last command should print `mainnet height=2020000 consensus=PoN reorg_limit=5000`. The limit is a rejection threshold based on the active tip. An unsigned decimal height is required.

While the compiler builds, `bazel build --nobuild //:fluxd_rattle //:cli_test //params:params_test` checks target analysis only. Passing analysis says nothing about compilation, proofs or runtime behavior.

## Run a loopback sync

Start one or more copies of the [fixture peer](fixturepeer/src/main.rt) in separate terminals with the pinned [replay corpus](docs/REPLAY.md). Each server accepts one client. Port zero selects a free IPv4 loopback port.

```sh
bazel build //:fluxd_rattle //fixturepeer:fixturepeer_runner //chainreplay:chainreplay_runner
bazel-bin/fixturepeer/fixturepeer_runner 0 114 reversed-ping < "$corpus/blocks.dat"
```

Set `ports` to one printed port or to a comma-separated list of up to 16 distinct ports. For a retry exercise, start a peer in `bad-body:5` mode first and a second peer in `default` mode. Put the first port first.

```sh
scratch="$(mktemp -d)"
bazel-bin/fluxd_rattle sync-peers "$scratch/archive" "$ports" 114
bazel-bin/fluxd_rattle recover "$scratch/archive"
cat "$corpus"/{blocks.dat,strict-state.tsv} |
  bazel-bin/chainreplay/chainreplay_runner --check-readonly "$scratch/archive" 114
```

The client downloads genesis for a new archive. To resume, start fresh peers serving a higher target and reuse the directory. A single-peer `sync DIR PORT HEIGHT` command publishes one block at a time. The multi-peer command groups contiguous bodies, checks all blocks against the correct parent and exposes a new tip only after durable publication. It stops if the selected branch cannot fit the configured limits. Unverified hints never add chainwork.

For offline maintenance, `genesis` checks the embedded block, `init NEW_DIR` creates an archive at genesis and `append DIR` takes one raw block on standard input. Use absolute paths in a disposable directory. `recover DIR` replays committed history under the writer lock before it repairs any uncommitted tail.

## Check the reference inputs

The manifest identifies 25 upstream files, including raw headers and blocks, script cases, shielded verification vectors and verifying keys. From the project root, check a clean export of the pinned Rust source in an empty directory. Set `FLUXD_RUST` to a local clone containing the commit.

```sh
set -eu
ref="$(mktemp -d)"
git -C "$FLUXD_RUST" archive -o "$ref/source.tar" d8c2e40ca283ad463db83e248f93909326da63ba
tar -xf "$ref/source.tar" -C "$ref"
manifest="$PWD/testdata/fluxd-rust.sha256"
(cd "$ref" && sha256sum --check --strict "$manifest")
```

These inputs are for offline comparison. Runtime validation must work with no reference checkout, remote RPC, trusted snapshot or verification bypass.

With the verified export above, run the bounded replay from the project root.

```sh
bazel build //replay
cat "$ref/crates/pow/tests/vectors/mainnet_headers.txt" \
    "$ref/crates/node/tests/vectors/historical_blocks.txt" | bazel-bin/replay/replay
```

The runner checks both input digests and verifies the header IDs, Equihash solutions and per-block work. It also checks each historical block's Merkle root, transaction context, transport framing and segment round trip. Only height 1 has a complete parent history in this sample.

The script runner checks all five pinned JSON corpora with public signature verification. Each cached ZIP 143 or ZIP 243 digest is bound to one transaction and its original bytes. Use the same export for the reference cases.

```sh
bazel build //scriptcases:scriptcases_runner //zipbench:zipbench_runner
vectors="$ref/crates/script/tests/vectors"
cat "$vectors"/{sighash,tx_valid,tx_invalid,script_valid,script_invalid}.json |
  bazel-bin/scriptcases/scriptcases_runner all
bazel-bin/zipbench/zipbench_runner 500 6
```

Expect 500 digest cases, 86 transaction cases and 1,020 script cases. The benchmark alternates direct and shared transaction digests on four fixed inputs. Timings cover signature digest computation only.

## Archive validation

The writer verifies each block against its parent before publishing a receipt. Its recovery path replays committed blocks from genesis, checks the undo data and restores the active height and hash indexes. A read-only open never shortens the files. Unavailable verification or corrupt committed data stops progress.

See [archive replay](docs/REPLAY.md) for the pinned corpus format, expected state, negative cases and remaining limits. The fixture data stays outside Git.

## Shielded verification

`shieldedverify::Verifier` checks JoinSplit Ed25519 signatures, Sapling spend and binding signatures, and the proof format for the block height. It prepares the three Groth16 keys once. Historical Flux transactions require a separate Sprout PHGR verifier. The public key is 1,449 bytes with SHA-256 `4bd498dae0aacfd8e98dc306338d017d9c08dd0918ead18172bd0aec2fc5df82`, pinned by the [historical Flux parameter manifest](https://github.com/RunOnFlux/fluxd/blob/d49ad6279f1bf5aa5018636795cdf37c49d13756/zcutil/fetch-params.sh#L215).

Run the public proof vectors and compare serial and parallel verification on four historical blocks from the same Rust export.

```sh
bazel test //phgr:phgr_test //shieldedverify:shieldedverify_test
bazel build //proofbench:proofbench_runner
bazel-bin/proofbench/proofbench_runner 1 4 < "$ref/crates/node/tests/vectors/historical_blocks.txt"
```

The unit tests include PHGR transactions from Flux heights 110, 111 and 117 and a Zcash interoperability case at height 396. The timed corpus covers seven Groth16 proofs across six transactions. Key preparation is timed separately. The benchmark excludes chain state, anchors, nullifiers and transparent inputs. The arithmetic contracts cover specific bounds and operations. Known-answer and rejection tests provide additional evidence for the pairing and signature implementations.

## Peer protocol and scheduling

The v1 transport and peer libraries handle bounded framing, handshake control messages, BIP 155 addresses and Flux compact header hints. A compact PoW header lacks the full solution. Its claimed ID cannot grant work. The fixture server binds only to IPv4 loopback and requires an exact public corpus through height 5,500. No live peer or data directory is needed for the scheduler simulations.

```sh
bazel build //schedbench:schedbench_runner
bazel-bin/schedbench/schedbench_runner all 1 100000
```

The runner compares fixed and adaptive requests with and without speculative retries. It checks ordered output digests, buffer accounting and capacity limits on the same synthetic arrivals. Simulated ticks measure scheduling decisions only.

## Trust and readiness

[Rattle is experimental](https://github.com/anthropics/rattle/tree/3237c1496bb7566637d2bacf51c67d8c984d4e56#security-considerations). Its proofs apply to specific contracts and carry upstream [assumptions](https://github.com/anthropics/rattle/blob/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle/docs/THREAT_MODEL.md). Consensus parity, crash recovery, resource bounds and performance each need independent evidence. No sync speedup has been established.
