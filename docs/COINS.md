# Immutable UTXO runs

The archive keeps its coins in a table in memory, or in files with `--disk ABS_DIR`. Both share the ordered [connection and rollback logic](../crates/consensus/connect/src/chain.rt). The durable source is the verified chain of archive records and receipts. No run file, manifest or external snapshot can bootstrap consensus.

## In-memory table

After validating a block, [the table](../crates/storage/utxo/src/table.rt) applies sorted changes under an exclusive borrow. It holds the coins in short sorted buckets that the first four bytes of the transaction ID select, so the buckets follow `OutPoint` order and a lookup reads one bucket. Every bucket splits in two when they hold more than four coins on average, up to 16,777,216 buckets. All changes to one transaction go to its bucket together, and a bucket of 256 or more coins takes several changes in one pass. Each key changes exactly once and the table advances its generation once. Preimage checks, monetary accounting and rollback retain their original order.

## Disk-backed validation

The workspace is a private directory with mode `0700` outside the archive. The daemon creates it on first use and reopens it later. It holds the directory open by device and inode, refuses links and any overlap with the archive, and locks it for one writer or several readers. Its `STATE` file names the archive tip that it belongs to, and the daemon verifies the blocks behind that tip again. Archive readers can use either backend, regardless of the writer used originally. The disk writer builds a new stack when it starts from genesis and keeps the latest changes in a bounded group. When reading a block, it prepares the exact input coins, checks pre-existing outputs for BIP30, resolves referenced FluxNode collateral and includes legacy parent-selected payout keys. It applies pending changes over those results before staging the block. Rollback checks every expected coin before accepting the inverse changes.

The archive’s private scratch writer flushes before a new transition would take the group past 256 changes of chain tip, 12,288 keys or 32 MiB. The key and byte checks conservatively count the incoming entries before combining them with pending changes. The standalone group and replay tools retain their default 32-step ceiling. A single larger transition can use up to the 512 MiB hard ceiling. A snapshot allows 32 MiB of encoded sparse indexes, 16 MiB per index, 64 KiB per page and 16 MiB across simultaneous input cursor pages. These limits apply to individual components. Compaction temporarily opens input and output runs together, and decoding, the block catalog, shielded state and FluxNode state all need additional memory.

When an incoming delta has at most one key per eight pending entries and the group has at least 32 entries, [the planner](../crates/storage/coindelta/src/group.rt) searches for each key individually. It uses the already checked totals for unchanged entries and replaces the charge for each exact overlap. The same preimage and cancellation rules apply to both plans. Larger updates scan the two sorted lists together.

For groups allowing more than 32 steps with room for at least 12,288 entries and 32 MiB, growth between 512 and 12,288 entries can request space for 12,288 entries at once. This lets successive merges reuse the same size of allocation. If that reservation fails, the writer tries the exact required capacity. The extra space never counts as a live entry or changes the flush threshold.

At 16 runs, the next flush merges at least two neighboring runs before adding the next delta. The [planner](../crates/storage/coincompact/src/rules.rt) looks from newest to oldest for a pair whose newer run is at least as large as its older neighbor, counting page and index bytes. It includes the next older run while the selected inputs together are at least as large. When no such pair exists, it takes the smallest eligible pair by combined bytes. All choices preserve generation order. A merge reaching the oldest generation may discard spent markers. Every other merge keeps them.

The archive targets 4 KiB pages in new scratch runs to limit the cost of checking individual coins. It uses the smaller target only when even one page per changed key would fit the index. A single entry can occupy a larger page up to the hard page limit. Ordinary flushes and small merges target 16 KiB pages. Once the selected input pages total at least 512 MiB, the writer targets 64 KiB pages to limit index growth. The page budget can lower that target. This changes the size of output pages without increasing the index limits. If a run still exceeds its limits, publication stops.

The writer never reuses a run ID once it has reserved it, even if the write fails. After a successful merge, it switches to the new runs before removing replaced files from the private workspace. If cleanup fails, the scratch layer count and flush counters may already have changed. The logical ledger stays at the same tip and generation. The writer reports a temporary storage error before staging another block or planning a rewind.

A damaged workspace is never repaired. Run a writing command with `--rebuild` to derive it again from the durable archive.

The disk writer keeps an optional [transaction ID filter](../crates/storage/coinfilter/src/lib.rt) for each immutable run. It reads the whole run, including spent markers, checks the page and entry totals, and records each transaction ID regardless of output number. Both ordinary lookups and preimage checks before a flush skip a run only on a definite absence. The search continues in older runs. Every possible hit takes the ordinary ordered lookup path. An unchanged run can carry its filter across a flush if its file names, receipt and generation range match. A failed bitmap allocation leaves that run on the exact path. A failed disk check still stops the operation.

The writer enables filters only for stacks of up to 16 layers with enough room for two cursor pages. Each filter holds at most 512 KiB, or 8 MiB for the active stack. A compacting flush can temporarily hold two additional filters while the original stack is still pinned. The archive checks the private workspace before publication. A rewind checks coin postimages and prepares the FluxNode and shielded changes before flushing a full group.

### Compare both writers

With the [pinned corpus](REPLAY.md), select the target, group length and high and low layer counts. The comparison runner retains all of its run files for inspection.

```sh
bazel test //tests/diskcases:diskcases_test
bazel build //tests/diskcases:diskcases_runner
trial="$(mktemp -d)"
for low in 8 10; do
  cat "$corpus"/{blocks.dat,strict-state.tsv} |
    bazel-bin/tests/diskcases/diskcases_runner "$trial/runs-$low" 5500 32 16 "$low"
done
cat "$corpus"/{blocks.dat,strict-state.tsv} |
  bazel-bin/tests/diskcases/diskcases_runner --ratio "$trial/by-size" 5500 32 16
```

The runner compares the proposed extensions and undo bytes, applied state, balances, roots, commitments, four disconnections and reconnection. For the 5,500-block prefix after genesis, both settings matched 147 reference rows. Before rollback, each had made 172 flushes. A low count of 8 wrote 81,935,939 bytes in run files and performed 20 merges. A low count of 10 wrote 43,925,094 bytes and performed 26 merges. These are encoded page and index bytes for this prefix. Device traffic, full-chain behavior and elapsed sync time require separate measurements.

With size-based merges, the same 172 forward flushes required 12 compactions and wrote 39,153,823 bytes. The run matched the same 147 rows, disconnected four blocks and reconnected them. Its forward probes loaded 25,681 pages and the active filters reached 299,008 bytes. The fixture is too small to exercise the 512 MiB page-size transition.

The `forward_probes` line counts coin lookups made while staging the forward blocks on disk. It excludes flush checks, commitment walks, rollback, reconnection and archive recovery. A page load includes reading and checking a run page, even if the OS already cached it. A reuse finds that page still held by the block's probe. Neither count measures device I/O.

At group size 32 and layer counts 16 and 10, a transaction-ID-ordered pass over BIP30 and spend lookups loaded 154,281 pages, down from 170,295 in the two-pass implementation. Both versions returned 27,425 coins and 5,079 explicit absences and elided 39 same-block references. The checks above matched on both runs. With the same grouping and the filter enabled, the forward pass loaded 27,922 pages and returned the same results. This count excludes the extra reads to build filters.

### Exercise the page-size transition

The [storage trial](../crates/storage/coincompact/trial.rt) writes real files with synthetic outpoints and 10,000-byte scripts. Use a fresh local directory with at least 3 GiB free for the wide case. The trial leaves its inputs and output there. It never opens an archive.

```sh
bazel build //crates/storage/coincompact:coincompact_trial
trial="$(mktemp -d)"
bazel-bin/crates/storage/coincompact/coincompact_trial small "$trial/small"
bazel-bin/crates/storage/coincompact/coincompact_trial wide "$trial/wide"
```

The small trial fits 128 entries on 128 pages. The wide trial writes two inputs of 65,536 pages each. At the 16 KiB target, each script needs its own page and the index would exceed the 119,836-page limit. The trial requires that attempt to return `Limit` without leaving a temporary or final output. With larger pages it merges the same 1,337,720,832 input page bytes into 21,846 pages with a 3,058,544-byte index. It compares the merged rows with the two inputs and verifies exact totals on the original and resulting snapshots. This tests the storage policy with large synthetic scripts. It provides no estimate of the size of the mainnet UTXO set.

### Model a long sequence of merges

The [merge simulator](../tools/bench/mergebench/src/sim.rt) compares six policies without writing any files. The argument counts flushes. At a fixed 32 blocks per flush, 62,500 flushes model two million blocks. The simulation does not predict how often a private scratch writer will reach its key or byte limits.

```sh
bazel test //tools/bench/mergebench:mergebench_test
bazel build //tools/bench/mergebench:mergebench_runner
bazel-bin/tools/bench/mergebench/mergebench_runner 62500
```

The `SIMULATED` rows use a constant 32 KiB input, a repeating sequence of eight input sizes, or the same sequence with modeled tombstone cancellation. Compare `size_ratio_16` with `size_ratio_16_wide` to isolate the page target. The latter switches to 64 KiB when the selected input pages reach 512 MiB, measured before cancellations and excluding index bytes. The model assumes fully packed pages except for the last page. Real entries cannot straddle page boundaries and each page has a header. Use the storage trial above to check actual packing and the [loopback benchmark](BENCHMARKS.md) to measure elapsed time and resource use.

At 62,500 flushes, the repeating additive workload first exceeded the 16 MiB per-run index limit at flush 52,842 with a fixed 16 KiB target. The adaptive policy made three wide merges on this workload. The largest modeled index occupied 5,317,164 bytes and all resident indexes together peaked at 11,013,504 bytes. All three synthetic workloads stayed within both index limits using the adaptive target. Actual mainnet capacity remains unmeasured.

## Layout and checks

* `coinpage` writes sorted outpoints into size-bounded pages, with a sparse index over non-overlapping key intervals. Page checksums bind the entries and their identity. `coinfile` streams separate page and index files, keeps the index in memory and reads the required pages by offset.
* `coinrun` merges in-memory runs. `coinlayers` walks disk runs newest first. A deletion in a newer layer suppresses all older copies. Both representations require unbroken coverage from the base through the requested generation. Only a merge reaching the base may discard deletions. The disk merge limits resident page data to 16 MiB by default, separately from index memory. Full totals verification and compaction use the sum of input entry counts as a work bound. Interactive range reads retain their shorter scan limit.
* `coinmanifest` encodes a derived layer list bound to an independently replayed receipt, its checksum, chain state, tip and generation. Paths follow the run ID under a caller-supplied directory. The manifest records the branch because a page alone lacks the branch hash. The `decode_matching` entry point requires the replayed generation and exact table totals. Genesis has an empty table. A zero-value coin still counts as live.
* `coinprobes` pins one snapshot and collects the exact spend and pre-block BIP30 lookups for a decoded block. An unrequested coin is unknown. Missing coverage returns an error. The caller can supply up to four additional parent-state outpoints, including the three possible legacy FluxNode payees. The input references and result keys have explicit memory limits. `nodecheck::payee_utxo_outpoints` selects those legacy payees from the parent state. `prepare_outpoints` also supports exact point reads for rollback. These reads cannot answer BIP30 range queries.
* `coindelta::Group` combines up to 32 consecutive deltas by default. It keeps the first preimage and the final coin for each key and removes changes that cancel out. A failed push leaves the previous group intact. Its view applies the pending changes over a generation-matched parent. A deletion stops lookup, and an unanswered parent lookup remains an error. Prepared additions and reversals reserve their output before commit. With at least 32 staged entries, the writer can insert up to four disjoint keys in place. It looks up every insertion point before commit. Any overlap goes through the full merge and preimage checks. Abandoning the plan can leave spare vector capacity, but no entry, generation, total or statistic changes. A reversal compares every expected coin with the current view, including keys untouched by the group.
* `coinhash` streams both commitment formats over the ordered disk snapshot and pending changes. It checks the exact preimage for every changed key, conservation of counts and amounts, and the identity of the backing files.
* `coinflush` checks preimages in page groups, writes a fresh delta run, compares every resulting entry with the group and reopens the revised layer stack. `coinbuffer` swaps to the new stack only after these checks pass. It can merge layers before a flush to stay within a chosen run count.
* `coincompact` chooses a contiguous merge window by input bytes and generation order. Standalone compaction verifies totals on a full walk before creating output. The default cursor budget is 16 MiB. `compact_if_needed_with_page_budget` accepts up to 32 MiB for larger input sets. The writer also caps each output page at the budget used for readback. The incremental path accepts an open parent and checks every output entry, including deletions, against the selected input layers. It reads one extra output page, keeps the original files and leaves verification of unrelated pages to their next read.
* `coinstore` exports the verified table into a fresh, private directory. It syncs the pages, index and manifest and installs them with Linux `RENAME_NOREPLACE`. A filesystem lacking this operation returns an error. Opening the export requires the matching archive receipt, generation, totals and an ordered comparison of every coin. An interrupted export is disposable. It does not change the archive.

## Private scratch file lifetime

Ordinary `Layers::flush` preserves all files. For a private workspace with a single writer, `flush_scratch` pins descriptors for each replaced run before switching the visible stack. It returns handles only after a successful switch. The owner first advances its group and releases old readers, then calls `reclaim`. Dropping the handles leaves the files alone.

Each removal checks the private directory, canonical file names, device, inode, size and link count against the open descriptors. It removes only the selected index and pages and syncs the parent directory. Linux cannot combine the identity check and unlink into one operation. Exclusive ownership of this scratch directory is required. If cleanup stops partway through, an index may already be gone. Stop the writer and start again with a fresh workspace. The authoritative archive is separate.

## Reproduce a comparison

Use a disposable archive created by the [replay procedure](REPLAY.md) and a fresh absolute output path. The output directory must not already exist.

```sh
bazel test //crates/storage/coinpage:coinpage_test //crates/storage/coinfile:coinfile_test //crates/storage/coinrun:coinrun_test \
  //crates/storage/coinlayers:coinlayers_test //crates/storage/coinmanifest:coinmanifest_test \
  //crates/storage/coinprobes:coinprobes_test //crates/storage/coindelta:coindelta_test //tools/bench/coinbench:coinbench_test
bazel test //crates/storage/coinflush:coinflush_test //crates/storage/coinbuffer:coinbuffer_test //crates/storage/coinhash:coinhash_test
bazel test //crates/storage/coincompact:coincompact_test //crates/storage/coinstore:coinstore_test //crates/consensus/transparent:transparent_test //tools/replay/diskreplay:diskreplay_test
bazel build //tools/bench/coinbench:coinbench_runner //tools/replay/diskreplay:diskreplay_runner
scratch="$(mktemp -d)"
bazel-bin/tools/bench/coinbench/coinbench_runner "$archive" "$scratch/run" 256 6
```

The runner checks every outpoint and coin in order after reopening the new files. It then compares RAM and disk lookups on the same keys. A second comparison groups point queries by page, preserving the caller's order and result types. Every timed round consumes the results. Page reads count requests made by the reader and can hit the operating system cache.

For the 5,500-height reorganization fixture, the single-run scan matched all 164,950 live coins across 764 pages. A sample of 256 hits and 256 misses required 509 page reads individually and 376 grouped. Three misses were answered by the index. This experiment excludes concurrent writer activity, crash publication of derived files, cold-cache control and the cost of maintaining layers during sync.

## Compare consecutive blocks

For a disposable archive through height 5,500, use the following command with a fresh workspace.

```sh
bazel-bin/tools/replay/diskreplay/diskreplay_runner "$archive" "$scratch/check" 5437 5500
bazel-bin/tools/replay/diskreplay/diskreplay_runner "$archive" "$scratch/grouped" 5437 5500 32
```

Choose one to 64 consecutive heights between 1 and the smaller of 5,500 and the source tip. The runner opens the source read-only and builds an independent archive from genesis through the parent in groups of at most 32 blocks and 32 MiB. It checks every height's receipt, pools and block bytes. It exports and reopens the parent table, then stages each block against both the full table and the disk probes. It compares fees, signature operation counts, generations, ordered changes and totals. Only the ordinary archive validator advances the replay. The optional final argument selects how many accepted blocks to combine into a run, from 1 through 32. The default writes one run per block. Between writes, the next block sees the pending changes over the same pinned disk layers. The final partial group is always written.

At heights 5,437 through 5,500 the parent held 161,925 coins. Both commands matched all 164,950 live coins and the reference UTXO commitment. The first used 65 layers including the parent. The second used three layers, coalescing 4,181 changes into 4,001 entries. The two archive replays produced identical block and undo records, receipt indexes and `CURRENT` files. This comparison uses the RAM archive as an independent reference. The production disk path builds its own layers from genesis.
