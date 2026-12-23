# A standalone Flux archive for explorers

## Release contract

From an empty directory and ordinary Flux peers, the node must select and validate the active mainnet chain from genesis, durably maintain reversible state, restart, follow reorganizations and serve historical blocks to a local indexer. A header tip, downloaded body or unchecked snapshot cannot advance the reported block height. A missing consensus rule blocks the release.

Keep one small daemon. Implement all executable paths in Rattle using its standard library and OS interfaces. Keep specifications and proofs in AnTT. Exclude FFI, subprocess helpers, database engines, signing, wallet services, mining, PoN production, FluxNode operation, mempool relay, address indexes and a general-purpose transaction index. FluxNode state and PoN verification remain mandatory. The indexer owns search, addresses, rich lists and historical transaction lookups.

## Reference points

* [fluxd-rust v0.6.0 source](https://github.com/Sikbik/fluxd-rust/tree/d8c2e40ca283ad463db83e248f93909326da63ba/crates) is the primary engineering and performance baseline. Use the [local feature map](FEATURES.md) to track parity, tests and paired measurements. Study `chainstate/src/state/{connect_windows,prefetch,publication,reorg}.rs`, `storage/src/overlay.rs` and `node/src/{p2p,rpc}.rs`. It already batches state changes and overlaps reads with verification. Its validator-only build omits RPC. Its explorer preset adds indexes an external indexer can own.
* [Flux v9.1.0](https://github.com/RunOnFlux/fluxd/tree/19eba475e5ae9a28c24105d8d85054bf7da27600/src) provides an independent cross-check for consensus and historical wire compatibility. Trace network upgrades in `chainparams.cpp`, headers and state connection in `main.cpp`, and difficulty and work in `pow.cpp`. Record any disagreement with a reproducer, pinned revisions and the exact affected heights. Recheck upstream rules before a release.
* [Flux indexer](https://github.com/RunOnFlux/flux-indexer-explorer/tree/d53124388b45b732055860109a2888224f4225cf/flux-indexer/src) defines the consumer workload. Capture requests from `indexer/sync-engine.ts`, `indexer/block-indexer.ts` and `rpc/flux-rpc-client.ts`. Test with recorded batches and a clean indexer database.

Reference software is for offline tests and measurements only. No runtime state or trust comes from another daemon.

## Data flow and limits

1. **Acquire.** Use bounded outbound connections to independent archival peers. Support configured peers, seed discovery, `version`/`verack`, ping, inventory, locators, `getheaders`, `getdata`, blocks, `notfound`, deadlines and reassignment. Announce only services actually provided. Enforce magic, checksum, command, count and byte limits before allocating. The C++ [wire limit](https://github.com/RunOnFlux/fluxd/blob/19eba475e5ae9a28c24105d8d85054bf7da27600/src/net.h#L55) is 2 MiB, while the [Rust decoder](https://github.com/Sikbik/fluxd-rust/blob/d8c2e40ca283ad463db83e248f93909326da63ba/crates/p2p/src/wire.rs#L9) allows 4 MiB. Start with the C++ bound and tighter per-command limits. The block rule is **2,000,000 bytes**.
2. **Plan downloads.** Support ordinary `headers` (160) and negotiated `cmpheaders` (2,000) at protocol 170021. A compact PoW header omits its solution. Treat it as a scheduling hint. Recompute identity and work from the complete header. Maintain a bounded fork graph and prioritize the earliest missing parent. Adjust per-peer windows using measured delivery time, useful bytes and the writer backlog. Reserve capacity for filling gaps even if later heights arrive first.
3. **Decode once.** Keep the exact bytes in a leased buffer with checked offsets. Require canonical CompactSize, bounded counts, exact consumption and checked arithmetic before slicing. Distinguish serialized bytes, transaction ID, header hash and signature preimages. PoN signatures and some FluxNode fields are excluded from identifiers. Never cache a verification success or a permanent rejection by identifier alone when the checked bytes differ.
4. **Verify in parallel.** Schedule independent digest, Merkle, Equihash, proof and signature work in bounded batches. Bind results to the body, parent, branch rules, height and exact spent outputs. Resolve dependent spends in order. Cancel stale results on branch change. Use worker-local scratch space, reserve bytes for work in flight and backpressure the downloader when memory or storage is saturated.
5. **Connect in order.** One writer owns the active generation. Resolve spends against a staged overlay before the durable state, including outputs created earlier in the same block. Fold repeated mutations, preserve first preimages for undo, and check every contextual rule. Only a complete, verified transition can enter the durable commit queue.
6. **Publish.** Expose immutable snapshots. A batch observes one generation across tip, height map, block locations and derived state. Bound response bytes, outstanding requests, pinned generations and reader lifetimes. Slow consumers must back off without holding the writer lock.

Use distinct results for consensus-invalid, incomplete, unsupported, stale, temporary I/O failure and corrupt committed data. Missing inputs during download, a changed parent, a short disk write or a malformed signature excluded from a hash must never permanently invalidate all candidates with that hash.

### Why start with 2 MiB per message?

The [C++ receive path](https://github.com/RunOnFlux/fluxd/blob/19eba475e5ae9a28c24105d8d85054bf7da27600/src/net.cpp#L629) disconnects above 2,097,152 payload bytes. This is a transport policy, independent of consensus and the total bytes in flight. The initial sync path can request many blocks concurrently. Increasing a single-message ceiling cannot pack more blocks into a `block` message.

The Rust comparator applies a [2,004,096-byte block limit](https://github.com/Sikbik/fluxd-rust/blob/d8c2e40ca283ad463db83e248f93909326da63ba/crates/p2p/src/flux_v2_transport.rs#L41) below its 4 MiB general limit in both the [v1](https://github.com/Sikbik/fluxd-rust/blob/d8c2e40ca283ad463db83e248f93909326da63ba/crates/p2p/src/flux_v2_transport.rs#L917) and [v2](https://github.com/Sikbik/fluxd-rust/blob/d8c2e40ca283ad463db83e248f93909326da63ba/crates/p2p/src/flux_v2_transport.rs#L1020-L1025) paths. Neither transport allowance changes the 2,000,000-byte consensus limit. The framing tests model these limits separately. Interoperability with reference peer processes still needs a loopback run.

| Payload | Size calculation in bytes | Upper bound |
| --- | --- | --- |
| One full block | Consensus serialization limit | 2,000,000 |
| Inventory or getdata | 3 + 50,000 × (4 + 32) | 1,800,003 |
| Full PoW headers, largest historical solution | 1 + 160 × (140 + 3 + 1,344 + 1) | 238,081 |
| Compact PoW headers | 3 + 2,000 × (108 + 32 + 32) | 344,003 |
| Compact PoN headers, worst case using emergency signature capacity throughout | 3 + 2,000 × (108 + 36 + 3 + 512) | 1,318,003 |

These are serialized payload sizes, excluding the outer frame. The bounds follow the [inventory layout](https://github.com/Sikbik/fluxd-rust/blob/d8c2e40ca283ad463db83e248f93909326da63ba/crates/p2p/src/wire.rs#L698-L714), [compact header encoding](https://github.com/RunOnFlux/fluxd/blob/19eba475e5ae9a28c24105d8d85054bf7da27600/src/primitives/block.h#L225-L248) and [signature limits](https://github.com/RunOnFlux/fluxd/blob/19eba475e5ae9a28c24105d8d85054bf7da27600/src/consensus/consensus.h#L23-L29). Test each command against both peers at its boundary. Revisit the ceiling if a supported message genuinely needs more space. Measure throughput by varying outstanding bytes independently of the frame limit.

## Consensus checklist

Test each activation immediately before, at and after its height. Also test the last accepted old parameters, the first disallowed case and a competing branch across each transition.

| Mainnet height | Required evidence |
| --- | --- |
| 0 | Reproduce the serialized genesis hash and omit its unspendable coinbase from the UTXO set. |
| 125,000 and 125,100 | Digishield to LWMA and Equihash (200,9) to (144,5). Check the 11-block overlap through 125,110. |
| 250,000 and 372,500 | Acadia, then Kamiooka with Equihash (125,4). Exercise the second overlap through 372,510. |
| 558,000 and 560,000 | Kamata and the separate FluxNode payment transition. |
| 835,554 and 1,076,532 | Flux and halving rules, issuance, transaction economics and payouts. |
| 1,549,500 | P2SH collateral, node identity, delegation and version-specific serialization. |
| 2,020,000 | PoW to PoN. Validate eligibility, collateral, signature, slot timing, payouts and fixed work of 2^40. Exercise the target change between 2,020,029 and 2,020,030. |
| 2,025,000 and 2,025,001 | The active-tip reorganization threshold returns from 5,000 to 40. PoN continues. |

The table is a test guide. Derive every rule from source, including non-upgrade heights, time-based rules, emergency and historical exceptions. Verify parent linkage, median time, permitted future time, target encoding and retargets, cumulative work and ties, solution validity, transaction and block size, sigops, Merkle mutation and final commitment roots. Recheck the full fork against its own parent state before switching.

* Decode historical transaction formats 1 through 4 and FluxNode 5 and 6. Preserve raw IP bytes, signing formats and transaction identifiers. Check contextual version and branch IDs, expiry, finality, duplicates, maturity, money ranges, fees, subsidy, recipients and coinbase protection. Implement the historical script flags, sighash variants, P2SH and special transactions. Separate consensus from relay policy.
* Implement standard verification algorithms in Rattle. Cover SHA-256 and double hashing, SHA-1, RIPEMD-160, BLAKE2b personalization, secp256k1 verification and public-key recovery, Ed25519, Jubjub, RedJubjub, historical Sprout PHGR and BLS12-381 Groth16 as required. Use published vectors, compare accepted encodings to the references and independently review arithmetic and serialization. No key generation, signing or proof creation is needed.
* Validate JoinSplit, Sprout and Sapling structures, proof inputs, spend authorization and binding signatures, anchors, nullifiers, commitment trees and pool balances. Pin verification key bytes by digest. The [legacy PHGR visitor](https://github.com/RunOnFlux/fluxd/blob/19eba475e5ae9a28c24105d8d85054bf7da27600/src/primitives/transaction.cpp#L100-L111) returns true in this C++ revision. The [modern Rust verifier](https://github.com/Sikbik/fluxd-rust/blob/d8c2e40ca283ad463db83e248f93909326da63ba/crates/shielded/src/verify.rs#L316-L319) also skips this proof. The first such mainnet transaction appears at height 110. Use the [historical strict verification path](https://github.com/RunOnFlux/fluxd/blob/d49ad6279f1bf5aa5018636795cdf37c49d13756/src/zelcash/JoinSplit.cpp) and the pinned public verification key. Require all five pairing equations and the signature, including below checkpoints.
* Reproduce deterministic FluxNode starts, confirms, updates, expiry, cooldowns, tier queues, collateral spends, payment ordering and PoN operator selection. Undo every mutation including same-block transitions. Keep all amounts in integer zatoshis.

### Reference decisions

The implementation follows the Rust engineering baseline. For consensus disagreements, record the exact source evidence, boundary cases and any remaining need for differential tests. The following choices preserve historical mainnet behavior or require stronger verification.

* **Header time.** C++ `main.cpp` lines 5358 to 5378 selects the future allowance from the active tip. With tip 124,999 and candidate 125,000 a timestamp 361 seconds ahead remains inside the old 7,200 second allowance. The Rust paths in `chainstate/src/state.rs` lines 2245, 2641 and 2903 select the candidate height and apply 360 seconds. The node follows the active tip and treats a clock rejection as temporary.
* **Difficulty.** The 17-block, 120-second mainnet schedule in `chainparams.cpp` and the arithmetic in `pow.cpp` yield `0x1d012fee`, `0x1c04ddc3` and `0x1c4a8e0f` for the three old Digishield cases. The C++ test file still expects `0x1d011998`, `0x1c04bceb` and `0x1c4a93bb`. The implementation uses the live parameters. LWMA needs 61 headers for 60 intervals. Parent-based checks put the reset at child heights 125,111 through 125,171 and the ZelHash ramp at 372,511 through 372,574. Preserve the unsigned subtraction at the end of the ramp.
* **Legacy versions.** C++ `primitives/transaction.h` uses the old transparent layout below version 2 and the Sprout layout from version 2 onward, except the distinct FluxNode v5 and v6 encodings. Version 0 can be decoded but fails the minimum-version rule. A legacy version above 6 is still subject to the pre-Acadia structural and contextual checks.
* **FluxNode v5 collateral.** For a normal v5 Start, C++ `main.cpp` lines 1528 to 1584 uses `ExtractDestination`. Its `script/standard.cpp` solver accepts a 20-byte key hash pushed directly or with PUSHDATA1, PUSHDATA2 or PUSHDATA4. Rust `chainstate/src/state.rs` lines 8318 to 8344 requires the canonical 25-byte script. Follow the historical C++ rule for v5 and require the canonical script for v6 normal Start. Tests cover destination extraction, exact script termination and the signature-check boundary. A signed mainnet v5 Start using a non-minimal push is still needed for an end-to-end fixture.
* **FluxNode v6.** C++ `main.cpp` lines 1320 to 1333 applies the pre-PoN version check to Confirm as well as Start. A Confirm omits the internal version, which defaults to zero. Rust `chainstate/src/validation.rs` line 692 checks only StartV6. Follow C++ and reject v6 Confirm from 1,549,500 through 2,019,999. For legacy P2SH payees C++ extracts a destination and reconstructs its script. Rust copies the collateral script, which can differ for bare public keys.
* **Activation.** The comparator pins a hash at Acadia. The C++ mainnet upgrade definition sets the height without that hash. The node applies the height-based rules while continuing to validate every ancestor, transaction, proof and resulting commitment.

## Persistence and restart

Use one locked directory with a network, genesis and format identifier. Append [packed blocks](BLOCKS.md) and their receipts with checksums. Keep undo data in memory and save them with the state. Store a dense active height map, hash locator and compact state tables. Start with sorted immutable runs plus a byte-limited mutable overlay. Measure read and write amplification before choosing compaction thresholds or a different layout. Index only data needed for validation, reorganization and block reads.

For each group commit, write the blocks and their receipts, sync their files, then write and sync a head containing the generation, parent, tip, work, extents and checksums of blocks and state. Atomically replace the head and sync its directory before making the generation visible. Bound group size by bytes and time. Retain the prior generation and all files pinned by readers until safe to reclaim.

Recover the last complete committed generation and discard only identified uncommitted tails. Stop on corruption of committed data. Test process death at each write, sync, rename and reclamation step, short reads and writes, exhausted disk, interrupted compaction and network mismatch. Compare recovered state to a clean replay. Retain enough undo **before** the PoN transition to handle its deeper window. Test depth limit minus one, equal and plus one against the [contextual comparison](https://github.com/RunOnFlux/fluxd/blob/19eba475e5ae9a28c24105d8d85054bf7da27600/src/main.cpp#L5484) and separately test activation, disconnect and restart behavior.

## Explorer contract

Serve authenticated HTTP JSON-RPC over loopback, with bounded requests, batches and responses. Match IDs, per-item errors, amount precision and hash byte order. Use a single snapshot per batch. Return a clear retry or stale-chain error if an expected hash is no longer active.

* Start with `getblockchaininfo`, `getblockcount`, `getbestblockhash`, `getblockhash`, `getblockheader` and `getblock` at verbosity 0, 1 and 2. Preserve exact raw bytes. Report connected height, headers, best hash, progress, difficulty, work and value pools consistently.
* Implement the specific `getnetworkinfo` and `listfluxnodes` fields the indexer consumes, including payee and tier. Replay groups of 100 height and decoded-block calls with up to three workers, plus independent raw-block batches of 15. Check a reorganization between batches. Large batches need a bounded streaming encoder or an explicit smaller-batch retry.
* Validate the indexer's supply calculation at a matching height **and hash**. The Rust RPC exposes two shielded pools and an indexer path can default an absent transparent pool to zero. Provide the true transparent total or an explicit unavailable result. Never attach current supply to a historical block.
* Document unsupported mempool and general transaction lookup methods. Exercise the indexer's raw-block fallback and disable optional live-transaction features explicitly in an integration harness. A successful block import alone does not establish drop-in compatibility. Consider a cursor-based raw range request only after the standard RPC workload passes.

## Delivery sequence

| Gate | Deliverable | Exit test |
| --- | --- | --- |
| 0 | Pinned toolchain, params, proof targets, reference manifest | Bootstrap matches, proved builds and CLI boundary tests pass. |
| 1 | Wire cursor, hashes, block and transaction views, block file reader | Reproduce genesis and all eight header IDs. Round-trip the four historical blocks exactly. Reject truncation and noncanonical counts. |
| 2 | Offline full verifier, state transition and undo | Run script, sighash, shielded and node fixtures. Compare valid and invalid outcomes, tree roots, balances and state commitments. Disconnect and reconnect to identical state. |
| 3 | Peer sync, fork choice and persistent generations | Sync from local archival peers with reordered and missing blocks, restarts and competing branches. Survive the crash matrix with no premature publication. |
| 4 | Explorer reads during continuous validation | Run the recorded RPC workload, restart and reorg tests against a clean indexer. Check raw and decoded blocks and exact supply. |
| 5 | Release candidate | Complete independent from-genesis sync, cross-check all eras and the fixed tip, complete independent review and publish reproducible benchmark evidence. |

Work on independent components in parallel. Split ownership by codecs, hashes, headers and chainwork, peer scheduling, scripts, shielded verification, FluxNode and PoN, state transitions, storage, RPC and measurement. Freeze shared types and error semantics first. Integrate the shortest end-to-end path through each gate and keep unsupported paths closed. No public release until every gate is met.
