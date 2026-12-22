# fluxd-rattle

A standalone, read-only Flux archive node for explorers and other infrastructure. The first release must discover peers, sync from genesis, validate the entire chain and serve the committed result without relying on another node for consensus. All daemon code, including cryptographic verification, networking and storage, belongs in Rattle.

**Development checkpoint.** The CLI can sync from loopback fixtures, configured public peers or discovered peers. It supports ephemeral in-memory replay (default), durable reopenable [disk-backed UTXO workspaces](docs/COINS.md) (`--disk ABS_DIR`), and durable persisted-state workspaces reloaded into RAM (`--ram-state ABS_DIR`), with explicit `--rebuild` for clean from-genesis workspace rebuilds. Durable workspaces bind derived state (`STATE` and chained `marks-*.flx`) cryptographically by SHA256d checksum, generation, height, tip hash and genesis hash to committed archive `CURRENT`, recovering in seconds and catching up only any uncommitted tail while failing closed on corruption. Manifest v2 stores reversible undo data in rotating segment files and prunes old undo segments beyond the configured retention window, keeping full-chain disk usage compact.

Full live public mainnet sync from genesis through height 3,232,789 (`bcb6e9f`) has been verified end to end with 100% strict consensus validation (every Equihash (200,9) and (125,4) header, every transparent script, every Sprout PHGR and Sapling Groth16 proof, deterministic FluxNode state and PoN blocks past activation height 2,020,000). Height 3,201,550 matched the Flux C++ v9.1.0 and `fluxd-rust` references exactly (`c1f2e140711dc80d751bf5b621bc10bd4466220873dfc07304e5780b5f649952`, 4,986,695 UTXOs, 43,323,941,408,141,937 zatoshis transparent supply), and 15/15 sampled era hashes matched `explorer.runonflux.io` (6,969 confirmed FluxNodes at tip). That run completed in 59m 41s active sync time (902.8 blk/s average, 2,025.7 blk/s 5s peak), 4.26 core-hours total compute, 2,123.0 MiB peak RSS and 34.71 GiB total disk footprint (33.75 GiB archive including ~33 MiB retained undo segments + 980.5 MiB derived state workspace), with 4.15 s (`--disk`) and 5.40 s (`--ram-state`) full-chain fast reopen at height 3,232,789.

Later changes move verification ahead of the ordered writer. They pass all 120 test targets and reproduce the records and receipts of that archive byte for byte over selected ranges on loopback. A new full public sync has not been measured yet.

Direct replay and three-peer loopback sync through mainnet height 5,500 also produce byte-identical archive files, UTXO commitments, shielded roots and explorer RPC outputs across 5,501 blocks, 11,141 transactions and 2,903 historical Sprout PHGR proofs ([replay checks](docs/REPLAY.md)). The loopback server accepts up to three workers with `--rpc-workers 3` (one by default); in a three-peer disk-backed run with 32-block windows, three simultaneous clients checked 3,663 authenticated batches across 172 publications with byte-identical final output.

The pinned Rust node is the primary engineering and performance baseline. Flux C++ v9.1.0 provides an independent check on consensus and historical wire behavior. See the [feature map](docs/FEATURES.md) for the implementation, fixtures and measurements.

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

Use an empty scratch location for the offline archive checks. The initialization command requires an absolute path that does not exist. Recovery validates committed records before removing any uncommitted tail.

```sh
scratch="$(mktemp -d)"
bazel-bin/fluxd_rattle genesis
bazel-bin/fluxd_rattle init "$scratch/archive"
bazel-bin/fluxd_rattle recover "$scratch/archive"
printf '%s\n' '[{"id":1,"method":"getblockcount","params":[]},{"id":2,"method":"getblockhash","params":[0]}]' |
  bazel-bin/fluxd_rattle query "$scratch/archive"
```

The `query` command takes a shared read lock, replays the committed chain and leaves uncommitted tails untouched. The `recover` command takes the writer lock and may clean up uncommitted tails after verified replay. To submit a complete, unframed mainnet block extending the verified tip, run `bazel-bin/fluxd_rattle append "$scratch/archive" < block.bin`. An isolated historical fixture with a missing parent cannot be appended.

The `serve DIR PORT CONNECTIONS` command reads a single `Basic <token>` authorization value from standard input up to EOF. Supply it from a protected file or a pipe. An optional final LF or CRLF is accepted. The server binds only to `127.0.0.1` and handles one HTTP POST per connection, with five seconds to read and ten seconds to write. The count (1 to 65,535) includes rejected connections. All requests see the same generation. This command holds a shared archive lock while waiting for clients, so close the server before resuming writes.

To query the writer while it syncs, use `sync-serve DIR PEER_PORT[,PEER_PORT...] HEIGHT RPC_PORT CONNECTIONS` with the same authorization input. Each batch reads one committed generation. The server shuts down after the connection limit or five seconds after reaching the target. Hitting the connection limit leaves the sync running. See [concurrent operation](docs/EXPLORER.md#query-a-running-sync) for public-peer variants and the loopback test.

While the compiler builds, `bazel build --nobuild //...` checks target analysis only. Passing analysis says nothing about compilation, proofs or runtime behavior.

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

The client downloads genesis for a new archive. To resume, start fresh peers serving a higher target and reuse the directory. A single-peer `sync DIR PORT HEIGHT` command publishes one block at a time.

One thread receives bodies and asks for more while the writer works. Up to 30 helper threads, two fewer than the available processors, parse each body as soon as it arrives. They take the lowest height first and check Equihash solutions, FluxNode signatures and shielded proofs. One writer applies the blocks in order against their real parent and leaves transparent scripts, PoN operator signatures and Sapling roots to the helpers. Another thread seals the transitions and writes them as an uncommitted tail. On a straight extension up to 2,048 blocks or 32 MiB share one publication. A new tip becomes visible only after every check of every block in the group has succeeded and the data is durable. Any failure unwinds the group, and a strict pass over the same blocks decides. After a refused body the blocks below it are published first and its replacement alone, so a peer that repeats the fault costs one block and not a long group. Replacement branches, speculative non-tip forks and windows across the PoN activation seam keep the 32-body limit.

For a competing branch the pool moves contiguous bodies into an anonymous file under the archive directory. The limit is 8,192 bodies and 16,384,000,000 bytes of scratch space, allocated as bodies arrive. A shorter network window can refill while the previous tip stays readable. An interrupted download leaves the committed tip in place. Unverified hints never add chainwork.

With four or more peers, a quarter of the links walks the chain ahead of the download, because a peer names at most 500 blocks per reply. The walks start from known blocks at every 5,000th height, so they cover several parts of the chain at once. The identifiers that they find select bodies to request and nothing else. A walk that makes no progress for a second goes to the next link with room. When all walks fail, the pool goes back to the headers that it has checked. With fewer peers the pool asks for the next headers from its last checked header while bodies are still queued. Buffered blocks stay charged to the same memory budget throughout.

Use `short-headers` to limit the fixture peer to seven headers per response or `overlap` to repeat up to eight ancestors before sending new headers. The downloader keeps a separate locator for each peer, so it can follow a competing full-header sequence before it overtakes the active chain. A full PoN suffix can guide downloads after timing, target, wire and emergency checks. The writer still verifies the operator against the actual parent state and requires strictly greater work before a branch switch. The early fixture tests locator behavior on PoW. It contains no positive PoN transition.

The `stale-height` and `stale-cmpheaders` fixtures advertise height zero and serve a longer chain. Set the client target below the peer’s actual tip to exercise a partial final header batch. The scheduler uses the last accepted height for that peer. Pair `old-overlap` with a healthy peer to check that repeated older replies cannot move a locator backward or prevent another peer from supplying new headers.

For Flux compact-body interoperability, start a fixture peer with mode `compact` or `compact-fallback` and run `sync-compact DIR PORT[,PORT...] HEIGHT` on loopback. This opts into low-bandwidth `sendcmpct` v1. A peer that does not negotiate it receives full-block requests. The client reconstructs candidates from prefilled and requested transactions, then applies the same block checks as `sync-peers`. A declined compact request, a collision or insufficient savings triggers a full-block request. This node has no mempool, so public sync uses full blocks by default.

For a [timed loopback trial](docs/BENCHMARKS.md#measure-from-a-fresh-archive-on-loopback), use `syncbench_runner` with a fresh directory. It verifies raw and decoded reads at the target, times recovery separately and checks the result against the pinned corpus.

## Outbound mainnet modes

Two commands opt into public networking. Both take an absolute archive path and a target height, use the same validation and publication path as the loopback pool and stop at the requested height. A fresh directory is created only after genesis verifies. Recovery at the target height exits without contacting a resolver or peer.

* `sync-mainnet DIR IP[:PORT][,...] HEIGHT` uses one to sixteen distinct numeric public endpoints. IPv6 with a port requires brackets. The default port is 16125. This mode never resolves names or adds peers from the network.
* `sync-seeds DIR fallback HEIGHT` starts with the pinned fallback list and requests addresses from peers. Replace `fallback` with a numeric UDP resolver such as `127.0.0.1:53` to query the pinned seed hostnames first. The resolver is explicit. There is no system resolver lookup. The registry admits public addresses on the default port and limits active connections per network group.

The seed pool uses up to 16 links. Each attempt to open one runs on its own thread, so a sync begins with the first four links and the others join while it runs. Block requests go to the nearest links first. When other links have to deliver the blocks that one owes, a new link takes its place. Both modes make at most 1,024 connection attempts per invocation and hold at most 20 links and handshakes at a time. Protocol v1 is unencrypted. Neither mode runs an inbound peer server. Deterministic tests use isolated loopback sockets and offline address fixtures; live public sync from genesis through mainnet height 3,232,789 has been verified with `sync-seeds`.

## Choose the UTXO backend and durable restart mode

Without a workspace flag, archive commands run ephemeral RAM replay from genesis on every open. For durable fast restart across daemon restarts or machine reboots, prefix an archive command with one of:

* `--disk ABS_DIR`: durable, reopenable Disk UTXO workspace (`STATE`, chained `marks-*.flx`, and immutable `utxo-run-*.{pages,index}.flx` files).
* `--ram-state ABS_DIR`: durable persisted state reloaded and verified into the in-memory `UtxoTable` on reopen (interoperable with `--disk` workspaces).
* `--rebuild`: optional flag on writable commands (`recover`, `append`, `sync*`) to discard recognized workspace artifacts and replay cleanly from genesis (refuses to delete foreign user files).

Give the workspace an absolute path disjoint from the archive directory. On restart, the daemon verifies `STATE`, `marks-*.flx`, `coinmanifest`, shielded state, FluxNode state and run files against committed archive `CURRENT`, catches up only any uncommitted delta when `STATE` trails `CURRENT`, trims uncommitted archive tails on writable open, and fails closed on any corruption.

```sh
work="$(mktemp -d)"
bazel-bin/fluxd_rattle --disk "$work/ws" init "$work/archive"
bazel-bin/fluxd_rattle --disk "$work/ws" recover "$work/archive"
printf '%s' '{"id":1,"method":"getblockcount"}' |
  bazel-bin/fluxd_rattle --disk "$work/ws" query "$work/archive"
printf '%s' '{"id":1,"method":"getblockcount"}' |
  bazel-bin/fluxd_rattle --ram-state "$work/ws" query "$work/archive"
```

[Disk-backed validation](docs/COINS.md) bounds pending changes, resident run indexes and page data. The block catalog grows in 1,024-entry chunks. Superseded run and mark files are reclaimed only after the replacement `STATE` checkpoint is durable on disk. Keep the archive directory as the canonical source of truth; the workspace can always be rebuilt cleanly with `--rebuild`. During a sync, the RAM-state workspace is saved after 65,536 blocks, but no more than once a minute, and after two minutes in any case. After a crash the blocks since then are validated again. Several threads copy the state of one height while the writer waits for about 50 milliseconds, and another thread writes the copy while the writer goes on.

## Compare coin lookups and grouped writes

The offline comparison replays an archive under a shared lock, streams its coins to a new directory and compares every exported coin before timing lookups.

```sh
bazel build //coinbench:coinbench_runner //diskreplay:diskreplay_runner
scratch="$(mktemp -d)"
bazel-bin/coinbench/coinbench_runner "$archive" "$scratch/run" 256 6
# For an archive through height 5,500, compare the final 64 blocks.
bazel-bin/diskreplay/diskreplay_runner "$archive" "$scratch/check" 5437 5500
# Compare the same blocks with 32 changesets per immutable run.
bazel-bin/diskreplay/diskreplay_runner "$archive" "$scratch/grouped" 5437 5500 32
```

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

After building the compiler, use the same export for the offline replay.

```sh
bazel build //replay
cat "$ref/crates/pow/tests/vectors/mainnet_headers.txt" \
    "$ref/crates/node/tests/vectors/historical_blocks.txt" | bazel-bin/replay/replay
```

The replay tool expects exactly these two files in order and verifies their lengths and SHA-256 digests. The sparse corpus supplies a full parent history only at height one. At later heights the tool can check isolated proofs and commitments, but it cannot establish chain validity, connect state or authorize publication.

These inputs are for offline comparison. Runtime validation must work with no reference checkout, remote RPC, trusted snapshot or verification bypass.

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

`shieldedverify::Verifier` checks JoinSplit Ed25519 signatures, Sapling spend and binding signatures, and the proof format for the block height. It prepares the three Groth16 keys and the fixed Sprout pairing inputs once. Each Sprout PHGR proof still has five independent pairing checks. Historical Flux transactions require a separate Sprout PHGR verifier. The public key is 1,449 bytes with SHA-256 `4bd498dae0aacfd8e98dc306338d017d9c08dd0918ead18172bd0aec2fc5df82`, pinned by the [historical Flux parameter manifest](https://github.com/RunOnFlux/fluxd/blob/d49ad6279f1bf5aa5018636795cdf37c49d13756/zcutil/fetch-params.sh#L215).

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

[Rattle is experimental](https://github.com/anthropics/rattle/tree/3237c1496bb7566637d2bacf51c67d8c984d4e56#security-considerations). Its proofs apply to specific contracts and carry upstream [assumptions](https://github.com/anthropics/rattle/blob/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle/docs/THREAT_MODEL.md). Consensus parity, crash recovery, resource bounds and performance each need independent evidence. Offline height-5,500 recovery and fast-reopen benchmarks have been measured against the pinned Rust daemon, and full live mainnet sync from genesis through height 3,232,789 (`bcb6e9f`) has been verified with strict validation across all eras, parity at height 3,201,550 and explorer hash cross-checks. Public-network sync times depend on peer mix and are reported separately from controlled offline comparisons; historical pre-0.5.0 `fluxd-rust` full-sync numbers also skipped eligible historical scripts and Sprout PHGR proofs.
