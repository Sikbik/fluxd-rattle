# Replaying the first 5,501 Flux blocks

This check compares a fresh Rattle archive with output from [fluxd-rust at d8c2e40](https://github.com/Sikbik/fluxd-rust/tree/d8c2e40ca283ad463db83e248f93909326da63ba/crates). The reader never loads state from the reference. Validation starts from the exact genesis bytes. A missing check, a different digest or an inconsistent state stops the run.

## Inputs

The public fixture is kept outside the repository. `blocks.dat` contains heights 0 through 5,500 in order. Each record is a four-byte little-endian length and exactly that many bytes of block data. No transport header is included.

`strict-state.tsv` contains the header and 147 tab-separated rows from a serial Rust replay with script verification enabled and checkpoint shortcuts disabled. It records every height through 120, multiples of 250 through 5,250 and heights 5,496 through 5,500. The [parser](../tools/replay/chainreplay/src/corpus.rt) checks column order, widths and canonical numbers. The block hash is in display order, work is big-endian hexadecimal and commitments and roots use raw API bytes. Amounts use integer zatoshis.

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `blocks.dat` | 25,826,498 | `315be4be1fc6090ca2f701e5925a7bb07e5c0dd72e45040996f59511f1350e15` |
| `strict-state.tsv` | 53,631 | `0529b7bade580243e1cab9a57f4c9e4fe5331e43ce5bc9f9aefed27e7c85a38c` |

The [modern Rust verifier](https://github.com/Sikbik/fluxd-rust/blob/d8c2e40ca283ad463db83e248f93909326da63ba/crates/shielded/src/verify.rs#L316-L319) skips PHGR verification. Rattle checks the 2,903 historical JoinSplit proofs in this prefix. The independent reference for these proofs is the [historical Flux verifier](https://github.com/RunOnFlux/fluxd/blob/d49ad6279f1bf5aa5018636795cdf37c49d13756/src/zelcash/JoinSplit.cpp#L104-L140). The first JoinSplit appears at height 110, in transaction `12f7d114677d94e0a7d78b29e1b51dc8f89e3de1946e84fc3befd1761391a624`.

## Commands

Set `corpus` to the directory containing the two exact files. Use a new disposable directory for each replay. A smaller target still requires the complete pinned input. Without the large fixture, the unit tests replay genesis and height one using the two embedded samples.

```sh
set -eu
bazel test //crates/storage/archive:archive_test //crates/consensus/connect:connect_test //tools/replay/chainreplay:chainreplay_test \
  //tests/crashcases:crashcases_test
bazel build //tools/replay/chainreplay:chainreplay_runner
runner=bazel-bin/tools/replay/chainreplay/chainreplay_runner
scratch="$(mktemp -d)"
cat "$corpus/blocks.dat" "$corpus/strict-state.tsv" |
  "$runner" "$scratch/full" 5500
cat "$corpus/blocks.dat" "$corpus/strict-state.tsv" |
  "$runner" --check-readonly "$scratch/full" 5500
cat "$corpus/blocks.dat" "$corpus/strict-state.tsv" |
  "$runner" --exercise-reorg "$scratch/replacement" 114
cat "$corpus"/{blocks.dat,strict-state.tsv} |
  "$runner" --exercise-workspace "$scratch/replaced" "$scratch/workspaces" 5500
```

Normal replay checks raw bytes as each block is appended, compares each applicable row, drops the writer and recovers from disk. Read-only mode with both files verifies every active block byte and all applicable receipt hashes and work values. It compares the recovered tip against the full state row when present. Supplying only the TSV in read-only mode omits the raw body comparison.

Recovery and read-only open check the blocks with the [helpers and the ordered writer](ARCHITECTURE.md#check-and-connect-them) of a sync. A [reader](../crates/storage/archive/src/stretch.rt) takes the receipts in order and hands out the records in bundles of at most 64 blocks or 128 KB. Helpers read and parse them, check proofs and signatures, and hash each record once. The writer connects groups of up to 1,024 blocks. For each block it compares the checksum of the record, the ID, the work and the seal of the state with the receipt, and rebuilds the undo data of the last blocks from the bytes. Displaced history and rows with their undo data beside them follow the serial path, one at a time. A damaged byte, a truncated record or a different result ends the replay at that block. The [tests](../crates/storage/archive/src/replay.rt) damage a record at every kind of place, cut the work into portions of different sizes and expect the same state each time.

When outbound sync resumes, the retarget window comes from this verified history. The downloader checks each predecessor's identity, link, height, cumulative work, time and target against the archive before retaining it. It can reuse the archive's prior Equihash verification only for an immutable block returned by the verified reader. Untrusted headers still require full checks.

The separate replacement exercise requires a target of at least five. At target 114 it reaches height 113, rewinds to 109 and interrupts the replacement after writing blocks 110 and 111. It checks the original receipt and state, rejects both lower-work and equal-work suffixes, then commits 110 through 114 together. The final five receipts must point into the new physical suffix and link to the correct common ancestor. Recovery verifies the result again. This exercises rollback with real historical bytes. Both branches share their first four blocks, so this test does not cover distinct competing histories.

The workspace exercise repeats the same checks and makes a new workspace for each of creation, recovery and read-only verification. Through height 5,500 it checks 5,501 raw blocks and 147 state rows. The resulting `records.flx`, `receipts.flx` and `CURRENT` are those of the replacement exercise at the same height, byte for byte. The workspaces are disposable after exit.

`"$runner" --show ARCHIVE_DIR WORKSPACE_DIR` prints the fields of any saved state and digests of its larger tables. Two states of the same block have to print the same, no matter if one comes from a sync and the other from a replay. It reads every unspent coin, which takes some minutes on the full chain.

The [recovery tests](../tests/crashcases/src/tests.rt) materialize interrupted writes in private test directories using bytes recorded from genesis and block one. They check that a reader leaves partial writes alone, a writer cleans up only an uncommitted suffix after validating the published prefix, and a damaged committed record prevents repair. They also check a second recovery and a subsequent append. These tests simulate disk contents at publication boundaries. They do not simulate device or kernel failure.

The [branch spool](../crates/network/branchspool/src/spool.rt) stores candidate bodies in a bounded temporary file in a private scratch directory. Each slot is tied to a generation, an expected block hash and a checksum of the full bytes. The writer still verifies the entire candidate suffix and requires strictly greater work before publication. The [activation tests](../crates/network/branchspool/src/activation_tests.rt) include incomplete and retired spools, rollback after an earlier candidate write, equal and lower work, and a replacement followed by recovery. The [download pool](../crates/network/ingest/src/replacement.rt) stages a competing branch in prefixes of at most 32 blocks or 16 MiB. It can release body memory before the writer starts on the replacement. The scratch file can grow to 8,192 blocks of 2,000,000 bytes each. It is unlinked and discarded on interruption. It is never a source of committed state at restart.

The pool tests stage block one again while it is still the published tip, release its RAM, then append block two to the scratch file. They check a single durable switch, read through a pin from the original generation, reopen the archive and reject a stale download generation. This exercises the actual temporary file and writer on a shared prefix. It does not simulate a distinct valid sibling or a 5,000-block mainnet reorganization. The scheduler separately tests rolling 8,192 assignments through a small buffer.

## Independent proof checks

The [historical proof runner](../tools/bench/phgrbench/src/lib.rt) accepts the pinned block file alone. The first pass checks each JoinSplit twice, once as recorded and once with the low bit of its first anchor byte flipped. The timed pass repeats the original proofs. This isolates public proof verification from signature checks and ledger connection.

```sh
bazel build //tools/bench/phgrbench:phgrbench_runner
bazel-bin/tools/bench/phgrbench/phgrbench_runner 5500 1 < "$corpus/blocks.dat"
```

A [checked point](../crates/crypto/bnpoint/src/checked.rt) retains the result of checking the curve equation and prime-order subgroup on its immutable coordinates. The [PHGR verifier](../crates/crypto/phgr/src/lib.rt) prepares the fixed pairing inputs once. It also prepares the proof's second-group point once per proof. Each of the five equations still has its own final exponentiation and must independently equal one. The pairing tests compare prepared inputs with the ordinary arithmetic path.

The run through 5,500 found 2,760 transactions with historical proofs in 1,811 blocks. All 2,903 original proofs passed and all 2,903 altered anchors failed. See the [feature map](FEATURES.md) for the stricter historical verification rule.

## Authorization windows

```sh
bazel test //tools/bench/authbench:authbench_test
bazel build //tools/bench/authbench:authbench_runner
bazel-bin/tools/bench/authbench/authbench_runner 1 5500 2 < "$corpus/blocks.dat"
bazel-bin/tools/bench/authbench/authbench_runner --balanced 1 5500 6 < "$corpus/blocks.dat"
```

The [window comparison](../tools/bench/authbench/src/lib.rt) groups consecutive bodies under 32-block and 32 MiB limits, reuses the same prepared verifying keys and alternates serial and parallel order. Both paths matched on 172 groups covering 11,140 non-genesis transactions and 2,903 JoinSplits. The check includes decoding, transaction context and shielded authorization. It excludes header work, transparent input checks, state transitions and storage. Use the [benchmark protocol](BENCHMARKS.md) for controlled timing comparisons.

The second command compares the original four-worker block split with the weighted scheduler for short groups. The scheduler first checks the blocks and their transaction contexts. It then splits the shielded transactions into at most four contiguous jobs, using one unit per transaction plus one per spend, output and JoinSplit. The weight only determines where to split. Every transaction still receives its full checks. The workers return results in block and transaction order, so a failure in an earlier block takes precedence. The writer checks the header against the parent and applies state transitions and undo in order.

For 33 to 512 small contiguous bodies, [the pipeline](../crates/consensus/authbatch/src/pipeline.rt) lets up to seven helpers verify immutable bodies while the ordered writer consumes finished checks or helps with an outstanding slot. Each slot is bound to one input and height. Errors propagate in block order and all workers join before the inputs are released. The peer pool uses [tickets](../crates/consensus/authbatch/src/ahead.rt) instead: helpers that outlive a publication check each body when it arrives. Both run the same checks. In transactions with at least 32 transparent inputs, the writer can also split script checks across up to four threads, resolving inputs in order and retaining at most 128 spent scripts at once. Each script runs with its own index, amount, script and hash type. Every input must pass. For ordinary legacy `SIGHASH_ALL`, the writer can start from the matching SHA-256 state after a multiple of 16 preceding inputs with empty scripts. A repeated compressed public key can reuse its parsed point only after a byte-for-byte comparison. Every signature still requires its own digest and verification.

For 8 to 1,024 inputs with a repeated key, the [script verifier](../crates/consensus/script/src/sigcheck.rt) can prepare inverses for the public signature scalars together. Each executed signature check verifies the proposed inverse against its own normalized scalar before using it. A mismatch uses the ordinary inversion. Unrecognized pushes or insufficient space disable preparation for the transaction. When the first eight input scripts end in direct pushes of the same compressed key, the verifier can also prepare [odd multiples of the two public points](../crates/crypto/secp/src/group.rt) at eight offsets spaced 32 bits apart. The table is read-only and lasts for one transaction. Each lookup requires an exact match on the parsed key. The calculation includes the carry above bit 255. Each input still has its own script execution, signature policy, message digest and curve check.

The window benchmark checks exact heights, block IDs, transaction views and raw byte spans before timing, alternates which scheduler runs first and checks the result digest each round. The fixture covers historical Sprout proofs. It cannot establish the relative cost of Sapling actions or the effect of a different network or storage workload.

During full-block download from one responsive peer, the client can wait until at most one eighth of the request window remains in flight before asking for more. This applies to ordered PoW extensions with a window of at least eight and buffered bodies averaging under 64 KiB. A gap, a due hedge, a reassignment or a first missing body aged at least 100 ms restores normal scheduling. The optimization leaves request deadlines and byte reservations unchanged.

## Observed result at height 5,500

The straight replay and a separate `--exercise-reorg` run at 5,500 produced the same final state. A read-only reopen after the replacement matched every active body and the 147 sampled receipts. The history check includes the Sprout root and each shielded balance at the sampled height. A separate [loopback sync](DEVELOPMENT.md#run-a-loopback-sync) using three peers in `reversed-ping`, `default` and `ping` modes reached the same state. The client grouped the 5,500 blocks after genesis into 172 durable publications, with at most 32 blocks per group.

A second three-peer run used `sync-compact` with `compact`, `compact-fallback` and `minimal`. Of 3,160 compact requests, 856 completed from prefilled transactions, 857 needed a missing-transaction response and 1,447 fell back to a full block. The complete records, receipts and `CURRENT` files matched the ordinary three-peer run byte for byte. Request counts can vary with scheduling.

| Field | Value |
| --- | --- |
| Active hash | `0000000e7724f8bace09dd762657169c10622af4a6a8e959152cd00b9119848e` |
| Cumulative work in hex | `126e5ee5955` |
| Transactions processed | 11,141 |
| Active UTXOs | 164,950 across 6,937 transactions |
| Transparent amount | 49,714,919,407,291 zatoshis |
| UTXO commitment v1 | `496f3777eb6bf3d8ff678156b60a681e1b7c743d4fd33e092e1f173d52d0ee23` |
| Sprout amount | 1,297,285,119,592,709 zatoshis |
| Sprout leaves | 5,806 |
| Sprout root | `b65c3596ab75f8ac1a5ba81dacb25d741f24a87b2b11a4f59d17c76557a8b179` |

The early prefix establishes agreement for these inputs only. It does not cover later activation boundaries, independent mainnet sync, arbitrary crash points or performance parity. Without a workspace, committed history is replayed on every open. Unusually large combined undo sections can still hit the storage limit and stop publication. See the [measurement protocol](BENCHMARKS.md) before drawing throughput conclusions.
