# Measuring sync speed and resource use

Measure elapsed time from starting with an empty directory to a durable, fully verified target height and hash, followed by successful raw and decoded reads of that block. Include discovery, verification, flushes and all mandatory state. Also report time to reopen and confirm the same tip. An early headers tip or an unfinished background verification pass cannot stop the clock.

The initial engineering goal is to beat the strict Rust median by at least 20% with no increase in peak memory, CPU time or device writes on the same host. This is a proposed target. Report the actual tradeoffs even if it misses. A language choice or an isolated hash benchmark cannot establish the result.

## Full public syncs

All runs start at genesis, use public Flux peers and end at a fixed height. They ran one at a time on the same type of machine: Intel i7-13700K (24 threads), 32 GB of RAM, NVMe SSD, gigabit Ethernet.

| | fluxd-rattle `58ed880` | `646255f` | `49a8016` | `35e6975` | `fluxd-rust` before 0.5.0 | C++ `fluxd` v9.1.0 |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| Date | Dec 23, 2026, morning | Dec 23, 2026, night | Dec 22, 2026, midday | Dec 22, 2026, night | historical | historical |
| Final height | 3,232,789 | 3,232,789 | 3,232,789 | 3,232,789 | 3,198,751 | 3,201,550 |
| Sync time | 8m 41s | 8m 24s | 11m 44s | 9m 41s | 34m 46s | 22h 20m |
| Compute (core-hours) | 2.68 | 2.71 | 2.77 | 2.65 | 4.49 | 21.22 |
| Peak memory (GiB) | 1.01 | 1.06 | 1.19 | 3.54 | 5.71 | 4.00 and 1.9 of swap |
| State database alone (GiB) | 0.23 | 0.23 | 0.23 | 0.96 | 2.60 | 12.60 |
| Archive and state (GiB) | 25.68 | 25.68 | 33.98 | 34.71 | 35.60 | 49.30 |

Blocks per second in each part of the chain:

| Heights | `58ed880` | `646255f` | `49a8016` | `35e6975` | `fluxd-rust` before 0.5.0 | C++ `fluxd` v9.1.0 |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 to 500,000 | 4,924 | 5,443 | 4,620 | 5,351 | 1,435 | 85.1 |
| 500,000 to 1,000,000 | 4,967 | 4,972 | 4,395 | 4,656 | 1,047 | 50.8 |
| 1,000,000 to 1,500,000 | 4,375 | 4,424 | 3,108 | 3,867 | 1,090 | 20.6 |
| 1,500,000 to 2,000,000 | 4,290 | 4,486 | 2,653 | 3,789 | 1,150 | 17.7 |
| 2,000,000 to 2,020,000 | 4,733 | 4,725 | 2,395 | 4,154 | 2,189 | 27.9 |
| 2,020,000 to 2,500,000 | 16,973 | 15,618 | 11,031 | 12,630 | 3,437 | 99.4 |
| 2,500,000 to 3,000,000 | 14,136 | 14,028 | 8,610 | 10,178 | 3,293 | 108.9 |
| 3,000,000 to the end | 11,439 | 14,566 | 10,042 | 9,477 | 3,303 | 103.8 |

Read these numbers with care:

* Every column is a single run. The peers differ from run to run, and so does their speed over the day. From block 1,000,000 to 2,000,000 the network is the limit. There 102 MB of blocks per second arrived in the run of `646255f`, close to what a gigabit line can carry, 88 in the one of `35e6975`, also at night, and 65 in the one of `49a8016` at midday. A run of its parent `de18a2c` about an hour earlier got 58 and took 12m 58s.
* The two runs of December 23 differ by 17 seconds. Nine of them went by before block 500,000, and eight around block 3,000,000, where some blocks have 700 KB of transfers with thousands of inputs.
* `646255f` had more than 1 GiB of memory in only six of the 504 seconds, and less than 900 MiB in 370 of them.
* It keeps at most 256 MB of blocks in flight, where `35e6975` kept up to 1 GB. That costs no speed: six syncs of 40 seconds each from block 1,200,000, by turns over public peers, gave 2,606, 1,755 and 2,045 blocks per second with 256 MB and 2,056, 1,854 and 1,965 with 1 GB.
* Since `c0abcea` the archive [packs the blocks](BLOCKS.md), so the runs before it took more of the disk.
* The Rust run is no matched test. It skipped eligible historical scripts, Sprout PHGR proofs and older undo writes, and it is older than version 0.5.0.

The archives of the older fluxd-rattle runs to height 3,232,789 are the same byte for byte, both the block records and the receipts, which hold a hash of the complete state after every block. Those of December 23 have the packed form. A tool unpacked every block of both and found the same bytes, and their receipts have the same IDs, the same work and the same hash of the state after each block. At height 3,201,550 they match C++ `fluxd` v9.1.0 and `fluxd-rust`: block hash `c1f2e140711dc80d751bf5b621bc10bd4466220873dfc07304e5780b5f649952`, 4,986,695 unspent outputs and 43,323,941,408,141,937 zatoshis of transparent supply. The hashes of 15 blocks from all eras matched `explorer.runonflux.io`.

### Memory once synced

What each node holds while it follows the network, with the parts that the system has moved to swap:

| | fluxd-rattle `625677f` | `fluxd-rust` before 0.5.0 | C++ `fluxd` v9.1.0 |
| :--- | ---: | ---: | ---: |
| Memory (MiB) | 102 | 214 | 3,777 |
| When | 1h 14m after its start | 1h 14m after its start | over 10 minutes after its sync |
| What else it did | web API, explorer index, JSON-RPC, 1,600 answers | terminal UI, Tor, Esplora | idle |

It grows a little over the days. The newest ones are in memory until they join the files of the explorer index, and what comes and goes leaves gaps. In a [simulated network](#repeat-any-range-of-a-synced-archive) where eleven days of blocks came in ten minutes, it had 138 MiB at the end. Version `58ed880` had 179 there. It gave memory back only when it saved its state, once a day, and until then each thread that had checked a signature kept some.

2,465 questions of all kinds took a node from 96 to 120 MiB. Ten seconds after the last one it was at 99. On two processors, 16 clients that asked for the largest pages of the web API without a pause took version `d12f0bf` to between 290 and 390 MiB, and five seconds after they stopped it was back at 100.

### On a small machine

Three containers on the same computer did the whole first sync over public peers, and then made the explorer index:

| | 2 processors, 2 GB | 1 processor, 1000 MB | 2 processors, 512 MB |
| :--- | ---: | ---: | ---: |
| Version | `d12f0bf` | `646255f` | `646255f` |
| Date | Dec 22, 2026 | Dec 23, 2026 | Dec 23, 2026 |
| Chain complete | 57m 03s | 2h 01m 02s | 1h 09m 02s |
| At height | 3,235,811 | 3,237,343 | 3,237,237 |
| Compute (core-hours) | 1.93 | 1.96 | not measured |
| Private memory during the sync (MiB) | up to 690 | up to 514 | up to 392 |
| Read from the disk (GB) | 168, with the index | 112 | 223, with most of an index |
| Written to the disk (GB) | 103, with the index | 33 | 54, with most of an index |
| Index ready after another | 2m 00s | 4m 39s | 3m 18s |
| Private memory while the index is made (MiB) | up to 1,071 | up to 406 | up to 313 |

The indexes of the last two are by `58ed880`. With 512 MB, `646255f` got through its sync but not through its index. The kernel ended it twice, because more than 100 MB of the new files were still on their way to the disk, and it can give none of that memory to others. Now no more than 32 MB are on their way, and an index takes less memory.

The two of December 23 ran at the same time, with other work beside them. The processors are busy all the time, so they set the pace. They are threads of a fast desktop processor. On a server with slower cores it takes longer. From what a rented server needed for a part of the chain, one of its processors would take four to five hours. Some blocks take much longer than others. Those from 2,999,000 to 3,002,000 have transfers with thousands of inputs, and took one processor a minute and a half.

The disk works more than on a machine with much memory, since there is little room to keep files in memory, and the coins that a block spends are read from the blocks that made them.

Once the index was ready, the container with 512 MB took 110 MiB. When the 2 GB container was replaced by one with a newer version, the old one stopped in 0.8 seconds, and the new one was up to date again after 4 seconds.

### On a slow or distant line

Many Flux servers are far from most of the others, and a long line that loses packets carries little per link. To compare two versions the losses have to be the same each time, so these trials are simulated. The daemon has two processors and a private network with 150 addresses, each with its own distance, loss and speed, as a node in Sydney or Frankfurt could find them. It chooses its peers itself. Each trial begins with a copy of the same archive. Nobody has measured these versions on a real server that far away.

| | `f38e650` | `068aa95` |
| :--- | ---: | ---: |
| **Blocks per second from height 1,200,000, 80 to 180 s** | | |
| Sydney, much loss, two draws of the addresses | 45 and 160 | 196 and 285 |
| Sydney, little loss, two trials | 528 and 543 | 527 and 553 |
| Frankfurt, 50 Mbit/s for all links together | 213 | 214 |
| **Megabytes of blocks from height 3,000,000 in 160 s** | | |
| Sydney, much loss, first draw | 23 | 138 and 166 |
| Sydney, much loss, second draw | 167 and 180 | 637 and 681 |
| Frankfurt, 16 Mbit/s for all links together | 57, 177 and 182 | 220 and 259 |

The first three rows show the search for better links. With little loss the two processors are the limit, and at 50 Mbit/s it is the line. The other rows show the 625 blocks from 3,000,281 on, which have 230 MB together. 160 seconds at 16 Mbit/s are 320 MB, and about 5 percent of what arrived was not needed. Before `f38e650` a node with such a line did not get past these blocks at all.

## Controls

1. Record source and compiler revisions, build options and proof results. Compare a proved optimized Rattle build to the [pinned Rust release source](https://github.com/Sikbik/fluxd-rust/tree/d8c2e40ca283ad463db83e248f93909326da63ba). Build Rust in release mode with its archive and RPC functionality, no optional explorer indexes, and use `--verify-all-scripts` **from genesis**. Verify effective flags and count executed checks in both builds. Use [C++ v9.1.0](https://github.com/RunOnFlux/fluxd/tree/19eba475e5ae9a28c24105d8d85054bf7da27600) for independent compatibility checks. Track differences in checkpoint, proof and undo behavior.
2. Fix the same chain, height, hash, corpus digest, archival peer set, latency, bandwidth, request mix, physical host, CPU allocation, memory limit, filesystem, durability and cache state. Isolate each data directory. Build before timing. Avoid concurrent compilation and unrelated I/O. Never drop shared host caches. Use an isolated test host or report a warm-cache run explicitly.
3. Alternate clients for at least five paired runs per workload. Keep failed and outlying runs with reasons. Report individual results, paired ratios, median and spread. For example, elapsed-time reduction is `100 * (1 - candidate_seconds / baseline_seconds)`. Use the median of the paired reductions. Avoid a speedup claim when variation obscures the effect.
4. Before accepting a result, compare active hashes, cumulative work, UTXO counts, amounts and the Rust `utxo_commitment_v1` encoding at matched heights. Compare shielded roots, nullifiers, balances, FluxNode queues and recent undo behavior. Commitments are offline cross-checks and never validation inputs. Reject a timing with any mismatch, skipped check or unresolved reference difference.

The [historical Rust measurements](https://github.com/Sikbik/fluxd-rust/blob/d8c2e40ca283ad463db83e248f93909326da63ba/docs/BENCHMARKS.md) used different validation workloads and final heights. Rerun the comparison. Count transactions, script checks, proofs and bytes per interval to explain expensive stretches, especially heights one to two million and the transition to PoN.

## Measure from a fresh archive on loopback

Build the proved targets, then start a new fixture peer in a separate terminal for each trial. Set `corpus` to the verified directory described in [the replay procedure](REPLAY.md). This example uses height 5,500, a height with a complete reference row.

```sh
bazel build //tools/peers/fixturepeer:fixturepeer_runner //tools/bench/syncbench:syncbench_runner
bazel-bin/tools/peers/fixturepeer/fixturepeer_runner 0 5500 default < "$corpus/blocks.dat"
```

Set `ports` to the printed port, or a comma-separated list of up to 16 distinct ports for a multi-peer run. The input files are concatenated without a delimiter.

```sh
trial="$(mktemp -d)"
cat "$corpus"/{blocks.dat,strict-state.tsv} |
  bazel-bin/tools/bench/syncbench/syncbench_runner "$trial/archive" "$ports" 5500 full
```

The lines `sync_ledger` and `recover_ledger` describe the state. The runner samples the tables on the same archive used for the target query, reads the counters again on the recovered archive, and rejects any difference before reporting a successful run. Both timed intervals include closing the corresponding archive. The eight counters cover Sprout and Sapling anchors and nullifiers, accounted shielded bytes, FluxNode records, delegate entries and accounted FluxNode bytes.

Use the byte counters to track headroom against the [shielded state limit](../crates/shielded/shieldedstate/src/rules.rt) of 512 MiB and the [FluxNode state limit](../crates/fluxnode/fluxnode/src/rules.rt) of 32 MiB. With a workspace they count only what has not [settled](ARCHITECTURE.md#store-and-recover). These are logical charges. Tree nodes, allocator overhead, worker buffers and the archive catalog also contribute to resident memory. A run through height 5,500 exercises Sprout only. Later eras still need separate measurements.

At height 5,500 the runner also checks a fixture-specific reference. The pinned `joinsplits.tsv` contains 2,903 JoinSplits at 1,811 distinct heights. Each contributes two nullifiers. Each of these blocks adds one final Sprout anchor. The [accounting rules](../crates/shielded/shieldedstate/src/rules.rt) charge `1811 * 1024 + 5806 * 32 = 2040256` bytes. The empty tree root is implicit. Sapling and FluxNode counters must still be zero. This check runs after comparing the receipt and the read-only state against the pinned files.

The runner refuses an existing output directory. Use a target between 1 and 5,500 and mode `full` or `compact`. To exercise missing-transaction requests, use a peer in mode `compact` or `compact-fallback` with a `compact` client.

* `sync_stats` starts before opening the production loopback session and includes the handshake, genesis download, full verification, durable publication and a checked explorer batch. The batch reads the raw block, decoded transactions, best hash and chain information in process. The timer stops after the session returns with the same receipt. Peer startup, public discovery and HTTP transport are outside this interval.
* `recover_stats` measures reopening, replaying and checking the new archive. After this step the runner reads the reference files. `verify_stats` measures the independent read-only comparison. Check the input digests, row count, target hash, work and state fields in `pinned` and `state`. A height absent from the table has no independent Rust state row at that height.
* Wall time uses the monotonic clock. User and system CPU cover the client process and its threads. Peak resident memory is the process high-water mark in KiB through the end of each phase. The input and output counters are Linux `getrusage` block operations. Measure physical device traffic separately. The [live explorer probe](EXPLORER.md) measures authenticated HTTP while publication continues.

These trials compare Rattle revisions or settings under a fixed workload. The pinned Rust mainnet daemon filters loopback peers, attempts seed discovery and initializes a wallet in its RPC build. Its shielded verifier also skips historical PHGR proof checks. These differences prevent a matched end-to-end Rust comparison with this fixture and these operating constraints. The Rust state rows remain useful for checking the result.

## Repeat any range of a synced archive

[The archival peer](../tools/peers/archivepeer/src/lib.rt) serves the blocks of an archive that is already synced, so any range of mainnet can be timed again without a network. It reads the receipts that count and [their blocks](BLOCKS.md). It never opens derived state, writes or dials.

```sh
bazel build //:fluxd_rattle //tools/peers/archivepeer:archivepeer_runner
bazel-bin/tools/peers/archivepeer/archivepeer_runner "$synced/archive" 0 12000 12
```

The arguments are the archive, the first and last height, and the number of links. The peer prints one loopback port for each link. Options of the form `NAME=NUMBER` can follow. `rtt_ms` and `kib_per_sec` simulate a round trip and a bandwidth on every link. `forged` names a height that every link but the last serves with a wrong signature.

```sh
trial="$(mktemp -d)"
bazel-bin/daemon/fluxd_rattle --workspace "$trial/ws" sync-peers "$trial/archive" "$ports" 12000
```

To start at a later height, stop a sync there once and keep its archive and workspace. Give each trial its own copy, because a sync changes it. A file system with reflinks makes the copy cheap.

After each trial compare `blocks.flx`, `chain.flx` and `nodes.flx` with the same number of bytes from the synced archive. Both hold the same blocks in the same order, so they must match exactly. Repeat a trial with a forged height and check that the client drops the peers that served it and still reaches the same bytes.

The same peer can play a network whose chain grows. With `tip=11000 block_ms=50` it has the blocks up to 11,000 at first and announces one more every 50 milliseconds, as a node does. The first links, as many as `liars` says, announce only blocks that do not exist. With `quit_ms=3000` the first link ends after three seconds, the second one after six and so on, again and again. `run` has to reach the end of the chain all the same, with the same bytes:

```sh
bazel-bin/tools/peers/archivepeer/archivepeer_runner "$synced/archive" 0 12000 4 tip=11000 block_ms=50 liars=1 quit_ms=3000
bazel-bin/daemon/fluxd_rattle run --data "$trial/node" --rpc off --loopback-peers "$ports" --stop-at 12000
```

A loopback trial has no loss, no slow peers and at most a fixed delay. In a network namespace of its own (`unshare -Urn`), `ip link set lo mtu 1500 gso_max_segs 1 up` and `tc qdisc add dev lo root netem delay 150ms loss 1%` add both without root. Without `gso_max_segs 1` each loss takes up to 64 KB instead of one packet. That shows what a node far from its peers goes through. Report such trials separately from a public sync, and measure both. `//tools/bench/kernelbench:kernelbench_runner` times single cryptographic kernels.

## Isolate proof verification

Build both proved runners for each revision before timing. Set `rust` to the pinned Rust source tree. This example uses one physical core for Sprout and four distinct physical cores for the two Groth16 schedules. Check the core topology on the measurement host before choosing CPU numbers.

```sh
bazel build //tools/bench/phgrbench:phgrbench_runner //tools/bench/proofbench:proofbench_runner
taskset -c 4 bazel-bin/tools/bench/phgrbench/phgrbench_runner 5500 1 < "$corpus/blocks.dat"
taskset -c 4,6,8,10 bazel-bin/tools/bench/proofbench/proofbench_runner 12 2 \
  < "$rust/crates/node/tests/vectors/historical_blocks.txt"
```

Alternate the two binaries across at least five fresh process pairs. Require the same corpus, result digests and counts on both revisions. For Sprout the gate must accept 2,903 originals and reject the same 2,903 proofs with one bit changed in each public anchor. Time only the following pass over the originals. For Groth16, compare serial with serial and parallel with parallel, averaging the two orderings within each process. Each timed side covers 84 proof checks and the accompanying signature checks. Report verifying key setup separately. These rates exclude chain state, peer traffic and storage.

## Isolate request scheduling

Run the same client in `full` mode with one fixture peer. First use `default`, then repeat with `delay:25`. The delay is 25 ms before each header or body request group is served on loopback. This models peer processing time. Public network latency and bandwidth can differ substantially.

```sh
bazel-bin/tools/peers/fixturepeer/fixturepeer_runner 0 1000 delay:25 < "$corpus/blocks.dat"
```

With the printed port, run the fresh archive command above at height 1,000. Alternate the two builds and create a new peer for every run. Check all 1,001 bodies and 125 state rows. Compare `CURRENT`, `chain.flx`, `nodes.flx` and `blocks.flx` byte for byte across each pair. Record header and block request counts, publications, peak reserved bytes and disconnects alongside the timings. A change in how early a request is sent can affect elapsed time even when the number of requests stays the same.

## Separate workloads

| Experiment | What it isolates | Required observations |
| --- | --- | --- |
| Offline replay | Decode, verification and ordered connection from identical full blocks | Per-stage CPU, verified bytes/s, transactions/s, blocks/s, queue waits, cache hits and state writes |
| Controlled peer sync | Real protocol against fixed archival peers on an isolated network | End-to-end elapsed time, useful and duplicate bytes, missing-parent stalls, timeout and reassignment counts |
| Peer sync plus explorer | Concurrent catch-up with decoded and raw historical reads, then near-tip requests | Sync slowdown, indexer lag, errors, response bytes and p50/p95/p99 latency by method |
| Recovery and reorganization | Restart, replay after cuts and branch replacement at both depth limits | Recovery time, maximum rollback, generation consistency, orphan reads and final commitments |
| Public network observation | Real peer churn and availability after readiness review | Peer mix, tip and time window, observed throughput and stalls. Report separately from controlled comparisons. |

Record wall time, process CPU seconds, peak RSS, cgroup peak including file cache, swap, bytes received and sent, device bytes read and written, final and peak disk footprint, compaction backlog and sync latency. Also report CPU seconds per million transactions and bytes written per accepted raw block byte. Include resource-constrained runs with fixed RAM and worker budgets. A memory limit must reduce in-flight work before it causes swapping or failure.

## Optimization order

Measure the bottleneck for each era. Adjust one parameter at a time and keep the change only after repeating correctness and resource checks.

* If the writer waits on missing blocks, tune peer selection, reassignment, byte windows and gap priority.
* If it waits on verification, profile per-algorithm cost, worker balance, duplicate work and buffer reuse. Preserve every required check.
* If state reads dominate, look for work that is done twice, and let helpers read [earlier](COINS.md#what-makes-it-fast). Preserve same-block spend order.
* If writes dominate, measure delta coalescing, group commit delay, immutable run size and compaction amplification. Keep durability identical.
* If explorer reads dominate, first reduce allocations and duplicate decoding. Measure any new range API separately from RPC compatibility.

Store measurements outside Git under `runs/`. A publishable report includes sanitized commands, revisions, fixture digests, host and cache conditions, run-level counters, errors, paired results and remaining correctness gaps. Exclude credentials, local paths, peer addresses and raw user data.
