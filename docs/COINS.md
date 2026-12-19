# Immutable UTXO runs

The authoritative table is still built by full archive replay. These packages exercise an alternative representation for an archive that outgrows RAM. A run, a layer manifest or a matching checksum cannot bootstrap consensus.

## Layout and checks

* `coinpage` writes sorted outpoints into size-bounded pages, with a sparse index over non-overlapping key intervals. Page checksums bind the entries and their identity. `coinfile` streams separate page and index files, keeps the index in memory and reads the required pages by offset.
* `coinrun` merges in-memory runs. `coinlayers` walks disk runs newest first. A deletion in a newer layer suppresses all older copies. Both representations require unbroken coverage from the base through the requested generation. Only a merge reaching the base may discard deletions. The disk merge limits resident page data to 16 MiB by default, separately from index memory. Full totals verification and compaction use the sum of input entry counts as a work bound. Interactive range reads retain their shorter scan limit.
* `coinmanifest` encodes a derived layer list bound to an independently replayed receipt, its checksum, chain state, tip and generation. Paths follow the run ID under a caller-supplied directory. The manifest records the branch because a page alone lacks the branch hash. The `decode_matching` entry point requires the replayed generation and exact table totals. Genesis has an empty table. A zero-value coin still counts as live.
* `coinprobes` pins one snapshot and collects the exact spend and pre-block BIP30 lookups for a decoded block. An unrequested coin is unknown. Missing coverage returns an error. The caller can supply up to four additional parent-state outpoints, including the three possible legacy FluxNode payees. The input references and result keys have explicit memory limits. `nodecheck::payee_utxo_outpoints` selects those legacy payees from the parent state. `prepare_outpoints` also supports exact point reads for rollback. These reads cannot answer BIP30 range queries.
* `coindelta::Group` combines up to 32 consecutive deltas by default. It keeps the first preimage and the final coin for each key and removes changes that cancel out. A failed push leaves the previous group intact. Its view applies the pending changes over a generation-matched parent. A deletion stops lookup, and an unanswered parent lookup remains an error. Prepared additions and reversals reserve their output before commit. A reversal compares every expected coin with the current view, including keys untouched by the group.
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
bazel test //coinpage:coinpage_test //coinfile:coinfile_test //coinrun:coinrun_test \
  //coinlayers:coinlayers_test //coinmanifest:coinmanifest_test \
  //coinprobes:coinprobes_test //coindelta:coindelta_test //coinbench:coinbench_test
bazel test //coinflush:coinflush_test //coinbuffer:coinbuffer_test //coinhash:coinhash_test
bazel test //coincompact:coincompact_test //coinstore:coinstore_test //transparent:transparent_test //diskreplay:diskreplay_test
bazel build //coinbench:coinbench_runner //diskreplay:diskreplay_runner
scratch="$(mktemp -d)"
bazel-bin/coinbench/coinbench_runner "$archive" "$scratch/run" 256 6
```

The runner checks every outpoint and coin in order after reopening the new files. It then compares RAM and disk lookups on the same keys. A second comparison groups point queries by page, preserving the caller's order and result types. Every timed round consumes the results. Page reads count requests made by the reader and can hit the operating system cache.

For the 5,500-height reorganization fixture, the single-run scan matched all 164,950 live coins across 764 pages. A sample of 256 hits and 256 misses required 509 page reads individually and 376 grouped. Three misses were answered by the index. This experiment excludes concurrent writer activity, crash publication of derived files, cold-cache control and the cost of maintaining layers during sync.

## Compare consecutive blocks

For a disposable archive through height 5,500, use the following command with a fresh workspace.

```sh
bazel-bin/diskreplay/diskreplay_runner "$archive" "$scratch/check" 5437 5500
bazel-bin/diskreplay/diskreplay_runner "$archive" "$scratch/grouped" 5437 5500 32
```

Choose one to 64 consecutive heights between 1 and the smaller of 5,500 and the source tip. The runner opens the source read-only and builds an independent archive from genesis through the parent in groups of at most 32 blocks and 32 MiB. It checks every height's receipt, pools and block bytes. It exports and reopens the parent table, then stages each block against both the full table and the disk probes. It compares fees, signature operation counts, generations, ordered changes and totals. Only the ordinary archive validator advances the replay. The optional final argument selects how many accepted blocks to combine into a run, from 1 through 32. The default writes one run per block. Between writes, the next block sees the pending changes over the same pinned disk layers. The final partial group is always written.

At heights 5,437 through 5,500 the parent held 161,925 coins. Both commands matched all 164,950 live coins and the reference UTXO commitment. The first used 65 layers including the parent. The second used three layers, coalescing 4,181 changes into 4,001 entries. The two archive replays produced identical block and undo records, receipt indexes and `CURRENT` files. The disk snapshot remains a derived comparison. Sync and recovery still require the RAM table.
