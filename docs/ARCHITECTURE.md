# How a sync works

One process does everything. It fetches blocks from public peers, checks them on many threads, connects them in order and stores them durably. This page follows a block on its way.

```mermaid
flowchart LR
  P[Peers] --> N[Network thread]
  N -->|bodies| H[Helper threads]
  H -->|verdicts| W[Writer]
  W -->|scripts, operator signatures, roots| H
  W --> S[Scribe]
  S --> A[(Archive)]
  W -->|every two minutes or sooner| C[(State checkpoint)]
```

## Find the blocks

With four or more peers, a quarter of the links walks the chain ahead of the download, four at most, because a peer names at most 500 blocks per reply. As soon as the next 131,072 blocks have names, one of them goes on alone and the others fetch blocks. The walks start from known blocks at every 5,000th height, so they cover several parts of the chain at once. The identifiers that they find select bodies to request and nothing else. The walks go as far ahead as the memory allows, one block for each KiB that the daemon may use and a million at most, so the names take a 32nd part of it and never more than 32 MB. A walk that makes no progress for a second goes to the next link with room. When all walks fail, the pool goes back to the headers that it has checked. With fewer peers the pool asks for the next headers from its last checked header while bodies are still queued. Buffered blocks stay charged to the same memory budget throughout.

A sync from public peers uses up to 16 links. Each attempt to open one runs on its own thread, so a sync begins with the first four links and the others join while it runs. Block requests go to the nearest links first. When other links have to deliver the blocks that one owes, a new link takes its place. While the writer waits for blocks, the same goes for a link that brings less than half of what the links bring on average, but only for an address that is nearer than they are on average. On long lines that lose packets one link can carry ten times as much as another. The daemon makes at most 1,024 connection attempts per hour. The search for better links gets 256 of them at first and one more every eight seconds. At most 20 links and handshakes are open at a time. The peer protocol (v1) is not encrypted.

A peer owes as many blocks as it delivers in two round trips and 150 ms, so one that is far away or on a slow line is asked for less. When the peer that owes the next block shows no progress for 250 ms and two round trips, another one is asked for that block as well. When those two keep everything waiting, the next one is asked, and then one more, and the first copy that arrives counts. A part of a block counts as progress while the peer sends at least a quarter of what the others send on average. Once nothing is left to ask for, idle links also fetch what another one cannot deliver soon. Blocks differ a thousandfold in size, and on a slow line a large one takes a while. So a request ends after 8 seconds in which nothing comes, and not while the block is still on its way, for up to 192 seconds. When the memory for blocks is full, the links wait with what they have, only the one with the next block goes on, and hardly anything has to be sent twice. At seven places in the chain there are 855 blocks of 200 KB to 2 MB, a hundred times as much as the blocks before them, and nobody tells the size of a block in advance. [These places are known](../crates/network/ingest/src/heavy.rt), so the daemon asks for no more of them than its memory holds, and a slow peer owes at most two at a time.

The [known blocks](../crates/network/ingest/src/anchors.rt) only say where to look. They are no checkpoints: every block is checked against its real parent from genesis on, and a sync without them would only take longer.

## Check and connect them

One thread receives bodies and asks for more while the writer works. Up to 30 helper threads, one for each processor if there is enough memory for them, parse each body as soon as it arrives. This parser checks every byte against the header or leaves it to a signature check, so blocks are the only messages whose checksum nobody calculates. They take the lowest height first and check Equihash solutions, FluxNode signatures and shielded proofs. One writer applies the blocks in order against their real parent and leaves transparent scripts, PoN operator signatures and Sapling roots to the helpers. Another thread seals the transitions and writes them as an uncommitted tail. On a straight extension up to 2,048 blocks share one publication, with 32 MiB at most and less on a small machine. A new tip becomes visible only after every check of every block in the group has succeeded and the data is durable. Any failure unwinds the group, and a strict pass over the same blocks decides. After a refused body the blocks below it are published first and its replacement alone, so a peer that repeats the fault costs one block and not a long group. Replacement branches, speculative non-tip forks and windows across the PoN activation seam keep the 32-body limit.

How much memory a sync takes depends on how much the daemon may use, and it knows the limits of its container or service. Each helper needs up to 32 MB, so there is one for each 32 MB beyond the first 384 MB, and at least one. Blocks that are on their way or wait for the writer get 64 MB and 8 MB more for each processor, up to 256 MB, but no more than an eighth of the memory beyond the first 256 MB, and at least 32 MB. The keys of the FluxNodes, which save up to a third of the time, take up to 40 MB. That is enough for the 15,000 nodes of the busiest years: when there is no room for another key, any other one gives way.

The writer verifies each block against its parent before publishing a receipt. Unavailable verification or corrupt committed data stops progress. It is never treated as a verdict on a block.

## Stay with the network

`run` has no last block. Its goal is the height that at least half of its peers have, so a single false claim moves nothing. Within ten blocks of that height it counts as up to date. Then it asks its peers to announce new blocks by their header. A header that extends the tip leads to a request for the body at once, and a block is usually connected within a second of its creation. A peer that only names a block is asked for the headers first.

Peers are not trusted with more than that. News that leads to nothing counts against a peer, and after three times it is only asked in its turn. A block that one peer announces and nobody delivers gives way to the next news. A peer that tells of no block for 30 minutes is replaced. Once every ten seconds one peer is asked for headers anyway, which also finds dead connections. After 15 minutes without a block the node looks for new peers.

When all peers are gone the node waits for one second, looks them up again, and doubles the pause up to a minute as long as that fails. Only a damaged archive or a failed write ends it.

The [loopback peer](BENCHMARKS.md#repeat-any-range-of-a-synced-archive) can play a network that grows, lies and hangs up, to repeat all this offline.

## Give blocks to other nodes

With `--listen` the daemon also lets other nodes in, as soon as its own chain is complete. They ask for headers, for the names of blocks and for whole blocks, and hear of every new one once they are close to the end of the chain. All of it comes from the published chain, and each block has to pass the checksum of its receipt again before it leaves. There is no mempool, so the daemon takes no transactions and passes none on.

[Each link](../crates/network/peerserve/src/lib.rt) has a thread with the lowest priority, so other nodes get only the processor time that nothing else needs. There is one link for each 32 MB of memory, but at least 8 and at most 64, and one public address can have 8 of them. When no place is free, the link that has been silent for the longest time makes room. A block has to leave at 32 KB per second or more. After two minutes of silence a node is asked for a sign of life, and after ten it is gone.

Up to block 2,027,000 a node that understands them gets 2,000 headers at a time without their Equihash solutions, which its own checkpoints replace. After that it gets 160 complete ones. The C++ node would cut the link if a short header was from block 2,029,000 or later.

Others find the daemon through its peers. At the end of the chain it tells each of them [where it can be reached](USAGE.md#run-a-node), and again after a day. The address comes from the greeting of the peer, which contains how it sees the other side. In the same way the daemon can hear of its own address and call itself. It notices that by a number in the greeting and hangs up.

## Switch branches

For a competing branch the pool moves contiguous bodies into an anonymous file under the archive directory. The limit is 8,192 bodies and 16,384,000,000 bytes of scratch space, allocated as bodies arrive. A shorter network window can refill while the previous tip stays readable. An interrupted download leaves the committed tip in place. Unverified hints never add chainwork.

The rejection limit for reorganizations follows the active tip: 40 blocks, and 5,000 blocks during the first 5,000 heights of Proof of Node.

## Store and recover

The archive has the [blocks](BLOCKS.md) in one file, a receipt for each of them in another one, and the last receipt that counts in `CURRENT`. The first two only grow, and `CURRENT` changes last. Three quarters of the chain are confirmations, with which each FluxNode says several times a day that it runs. The archive leaves out what they repeat, and still gives every block back byte for byte. A helper finds out what can be packed when it parses a block, and the thread that writes does the rest. A start reads the receipts, restores the heights and IDs from them, and cuts off what was never published. A read-only open never shortens a file.

The workspace beside the archive holds what follows from it: [where the unspent coins are](COINS.md), the FluxNodes, the shielded state and what is known of each block. It can always be made again with `--rebuild`. During a sync it is saved after 65,536 blocks, but no more than twice a minute, and after two minutes in any case. A node that is up to date saves once a day, because the blocks of a day take only seconds to check again. Two threads copy the state of one height while the writer waits. The table of the coins is the largest part, and goes straight to its new file, so memory never has a second copy of it. Another thread writes the rest and makes everything durable while the writer goes on. Files that were replaced are removed only after the new `STATE` is safely on the disk.

[Undo data](../crates/storage/archive/src/wayback.rt) lead back to an older block when another branch wins. They can be larger than the blocks: a FluxNode confirmation has 200 bytes, and its undo data 310, because they describe the node before and after it. So they stay in memory. They cover the last 80 blocks, and the last 5,000 around the start of Proof of Node, where the rules allow such long branches. A saved state has them for the blocks before it, and a start makes those of the blocks behind it again. Nothing trusts them. The receipt of each block has a seal of the state, which covers its undo data.

[Blocks behind the last save](../crates/storage/archive/src/stretch.rt) go through the same helpers and the same writer as in a sync, only that they come from the disk. The work in progress takes 16 to 64 MB, depending on the number of processors. Every step has to give exactly what the stored receipt says: the checksum of the block, its ID, the work and the seal of the state. Anything else ends the start with an error. A state that is missing, damaged or from another version of the program is made anew from the first block on in the same way. It is saved every minute meanwhile, so an interruption costs little.

Memory keeps what can still change. No reorganization that the rules allow goes 5,000 blocks back, so a block at a depth of 10,000 has settled. With the next save, everything about it moves to files that grow with the chain: its time, its ID, the shielded balances after it, and the [anchors and nullifiers](../crates/storage/notefile/src/lib.rt) that it added. Those have to be known forever: a shielded payment refers to an earlier state of all notes with an anchor, and marks a note as spent with a nullifier. There are 1.7 million of them.

The [row files](../crates/storage/rowfile/src/lib.rt) are read in pages of 4 KB, and memory has eight bytes for each page: a checksum with a secret key. Every read is compared with it, which takes one or two microseconds. The receipts are read in the same way. Before the checks of a block begin, the writer looks up every old anchor and nullifier that its transactions mention. The checks themselves read no file, and a question that was not looked up before is an error in the program, never a verdict on the block. All that memory needs for the 3.2 million blocks is 2 MB this way.

## Answer explorers

The writer never waits for a question. After each publication it leaves a copy of what may be asked: the tip, the balances and the list of nodes. The text of `listfluxnodes`, 4 MB, is only made where JSON-RPC is on. Readers take that copy and read blocks from the append-only files, whose bytes never change once they are published.

The [web API](API.md) and the [JSON-RPC interface](EXPLORER.md) have separate listeners. Near the tip, the writer also describes each new block for the web API and sends it to everyone who follows the events. This costs a few milliseconds per block. An older block is described when somebody asks, which takes a fraction of a millisecond. At most half of the processors work on such answers at once, so visitors cannot slow a sync down much. The memory that the answers took goes back to the system every two seconds, from each thread that has nothing to do.

## Keep the explorer index

With `--index on` another thread follows the published blocks and keeps an index of them. The node does not need it: the writer only tells it that there is news, and an error in the index is written to the log and tried again.

The index has two parts. The **base** is a folder of files that are written once and never changed. It ends at a midnight in UTC that is at least 128 blocks deep. The **tail** is everything after that, as plain lists in memory in the order of the chain. A new block is added at the end of the lists. A block that leaves the chain is cut off there, so a reorganization costs nothing on the disk. When the tail has more than eight days, the days that are settled are merged with the base into a new one, which takes the place of the old one once it is safely on the disk.

What makes it small is that nothing is stored that a block can tell:

* Every coin transaction and every output has a number, in the order of the chain. The list of an address has only these numbers, as the distances between them, and their values, unless one is the same as the one before. Everything else is read from the block, which takes about 50 microseconds.
* For every two addresses that ever dealt with each other, the index has what went each way, in how many transactions, and from when to when. There are 21 million such pairs. Each of them takes 9 bytes in the list of either of the two. Most begin when an older address pays a new one for the first time, and then the height is not stored again.
* Two bits for each of these numbers say where a transaction begins, so that the outputs of two addresses are known to belong to the same one, and which outputs are spent. This takes 14 MB, together with what the shares depend on where several addresses pay together. The transactions between two addresses, and what went between them in each month, are worked out from their lists when somebody asks.
* A transaction is found by 28 bits of its ID. The table stores the distances between the sorted keys and the height of the block, about 30 bits for each. If two transactions have the same bits, both blocks are looked at.
* A confirmation of a node is found by the group of 64 blocks that it is in. There are 130 million of them, twenty times as many as all others together, and they make up a quarter of the index.
* The blocks do not say which node a payment is for. That follows from the queue of the nodes, so the index goes through the whole history of the queue once, with the same code as the node itself.

A new index is made in one pass over the chain, once the node is up to date. In memory it has the numbers of all addresses, and every output that a later block will spend. The node knows [which outputs nobody has spent](../crates/storage/coinplaces/src/unspent.rt), so the pass can leave those out, and they are most of the old ones. What is not written yet gets the rest of a [fixed room](../crates/index/chainindex/src/means.rt), which is a part of the memory that the node may use. A small computer moves the tail into the base more often, and needs a minute longer. Up to six threads read ahead, and one puts everything in its order.

Every page of the files has a checksum. If one is wrong, the index is made again.

## Verify shielded transactions

`shieldedverify::Verifier` checks JoinSplit Ed25519 signatures, Sapling spend and binding signatures, and the proof format for the block height. It prepares the three Groth16 keys and the fixed Sprout pairing inputs once. Each Sprout PHGR proof still has five independent pairing checks. Historical Flux transactions require a separate Sprout PHGR verifier. The public key is 1,449 bytes with SHA-256 `4bd498dae0aacfd8e98dc306338d017d9c08dd0918ead18172bd0aec2fc5df82`, pinned by the [historical Flux parameter manifest](https://github.com/RunOnFlux/fluxd/blob/d49ad6279f1bf5aa5018636795cdf37c49d13756/zcutil/fetch-params.sh#L215).

## Where the time goes

Measured on an i7-13700K with a gigabit line, in the order of the chain:

| Heights | What limits the sync |
| :--- | :--- |
| 0 to 850,000 | The processor. Shielded proofs, Equihash solutions and signatures fill all threads. |
| 850,000 to 2,020,000 | Large blocks. The line carries up to 107 MB/s, and FluxNode signatures use most of the processor. |
| 2,020,000 to the tip | Small blocks. The round trips to the peers set the pace, at 9,000 to 13,000 blocks per second. |

[The measurement protocol](BENCHMARKS.md) explains how to repeat any part of this.
