# Measuring sync speed and resource use

Measure elapsed time from starting with an empty directory to a durable, fully verified target height and hash, followed by successful raw and decoded reads of that block. Include discovery, verification, flushes and all mandatory state. Also report time to reopen and confirm the same tip. An early headers tip or an unfinished background verification pass cannot stop the clock.

The initial engineering goal is to beat the strict Rust median by at least 20% with no increase in peak memory, CPU time or device writes on the same host. This is a proposed target. Report the actual tradeoffs even if it misses. A language choice or an isolated hash benchmark cannot establish the result.

## Controls

1. Record source and compiler revisions, build options and proof results. Compare a proved optimized Rattle build to the [pinned Rust release source](https://github.com/Sikbik/fluxd-rust/tree/d8c2e40ca283ad463db83e248f93909326da63ba). Build Rust in release mode with its archive and RPC functionality, no optional explorer indexes, and use `--verify-all-scripts` **from genesis**. Verify effective flags and count executed checks in both builds. Use [C++ v9.1.0](https://github.com/RunOnFlux/fluxd/tree/19eba475e5ae9a28c24105d8d85054bf7da27600) for independent compatibility checks. Track differences in checkpoint, proof and undo behavior.
2. Fix the same chain, height, hash, corpus digest, archival peer set, latency, bandwidth, request mix, physical host, CPU allocation, memory limit, filesystem, durability and cache state. Isolate each data directory. Build before timing. Avoid concurrent compilation and unrelated I/O. Never drop shared host caches. Use an isolated test host or report a warm-cache run explicitly.
3. Alternate clients for at least five paired runs per workload. Keep failed and outlying runs with reasons. Report individual results, paired ratios, median and spread. For example, elapsed-time reduction is `100 * (1 - candidate_seconds / baseline_seconds)`. Use the median of the paired reductions. Avoid a speedup claim when variation obscures the effect.
4. Before accepting a result, compare active hashes, cumulative work, UTXO counts, amounts and the Rust `utxo_commitment_v1` encoding at matched heights. Compare shielded roots, nullifiers, balances, FluxNode queues and recent undo behavior. Commitments are offline cross-checks and never validation inputs. Reject a timing with any mismatch, skipped check or unresolved reference difference.

The [historical Rust measurements](https://github.com/Sikbik/fluxd-rust/blob/d8c2e40ca283ad463db83e248f93909326da63ba/docs/BENCHMARKS.md) used different validation workloads and final heights. Rerun the comparison. Count transactions, script checks, proofs and bytes per interval to explain expensive stretches, especially heights one to two million and the transition to PoN.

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
* If state reads dominate, coalesce unique outpoint lookups and prefetch against the exact parent generation. Preserve same-block spend order.
* If writes dominate, measure delta coalescing, group commit delay, immutable run size and compaction amplification. Keep durability identical.
* If explorer reads dominate, first reduce allocations and duplicate decoding. Measure any new range API separately from RPC compatibility.

Store measurements outside Git under `runs/`. A publishable report includes sanitized commands, revisions, fixture digests, host and cache conditions, run-level counters, errors, paired results and remaining correctness gaps. Exclude credentials, local paths, peer addresses and raw user data.
