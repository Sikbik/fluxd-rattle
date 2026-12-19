# Immutable UTXO runs

The authoritative table is still built by full archive replay. These packages exercise an alternative representation for an archive that outgrows RAM. A run, a layer manifest or a matching checksum cannot bootstrap consensus.

## Layout and checks

* `coinpage` writes sorted outpoints into size-bounded pages, with a sparse index over non-overlapping key intervals. Page checksums bind the entries and their identity. `coinfile` streams separate page and index files, keeps the index in memory and reads the required pages by offset.
* `coinrun` merges in-memory runs. `coinlayers` walks disk runs newest first. A deletion in a newer layer suppresses all older copies. Partial compaction retains deletions. Full compaction may drop them. Opening a snapshot checks structural bounds. Use `verify_all_pages` and `verify_exact_totals` to walk the contents.
* `coinmanifest` encodes a derived layer list bound to an independently replayed receipt, its checksum, chain state, tip and generation. Paths follow the run ID under a caller-supplied directory. The manifest records the branch because a page alone lacks the branch hash. This codec grants no publication authority.
* `coinprobes` pins one snapshot and collects the exact spend and pre-block BIP30 lookups for a decoded block. An unrequested coin is unknown. Missing coverage returns an error. Additional state-dependent FluxNode payment lookups and integration with the writer remain open.

## Reproduce a comparison

Use a disposable archive created by the [replay procedure](REPLAY.md) and a fresh absolute output path. The output directory must not already exist.

```sh
bazel test //coinpage:coinpage_test //coinfile:coinfile_test //coinrun:coinrun_test \
  //coinlayers:coinlayers_test //coinmanifest:coinmanifest_test \
  //coinprobes:coinprobes_test //coinbench:coinbench_test
bazel build //coinbench:coinbench_runner
scratch="$(mktemp -d)"
bazel-bin/coinbench/coinbench_runner "$archive" "$scratch/run" 256 6
```

The runner checks every outpoint and coin in order after reopening the new files. It then compares RAM and disk lookups on the same keys. A second comparison groups point queries by page, preserving the caller's order and result types. Every timed round consumes the results. Page reads count requests made by the reader and can hit the operating system cache.

For the 5,500-height reorganization fixture, the single-run scan matched all 164,950 live coins across 764 pages. A sample of 256 hits and 256 misses required 509 page reads individually and 376 grouped. Three misses were answered by the index. This experiment excludes concurrent writer activity, crash publication of derived files, cold-cache control and the cost of maintaining layers during sync.
