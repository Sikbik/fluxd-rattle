# Where the coins are

A payment is valid only if nobody has spent its inputs before. So every node has to know all outputs that are still unspent, the **coins**. At height 3,232,789 there are 5,058,909 of them.

Other nodes keep them in a database. fluxd-rattle has every coin already, because each one is an output of a transaction in the block file, and that file never changes. It only keeps a table in memory that tells where they are.

## The table

An [entry](../crates/storage/coinplaces/src/table.rt) has 16 bytes for up to 32 outputs of a transaction:

| Bytes | Meaning |
| ---: | :--- |
| 4 | A tag, made of the transaction ID and a secret number |
| 4 | One bit for each output that is not spent |
| 3 | The height of the block |
| 5 | Where the transaction begins in [`blocks.flx`](BLOCKS.md) |

All coins of the chain take 34 MB this way. A table with the coins themselves took 660 MB.

## How a coin is read

1. The tag leads to an entry, and a bit in it says whether the output is unspent.
2. The transaction is read from the block file. The newest blocks are still in memory.
3. Its ID is computed from what was read. It has to be the one that was asked for.
4. The amount and the script come from there.

The third step is what makes this safe. An ID covers everything that a coin consists of. So neither a damaged file nor two transactions with the same tag, which one in 2,000 has, can bring up a wrong coin.

All coins that the checks of a block may ask for are [read before the checks begin](../crates/storage/coinplaces/src/fetch.rt), and the checks read no file. A question about a coin that is not among them is an error in the program. It stops the node, and it never counts as a verdict on the block.

## What makes it fast

* **Helpers read ahead.** While the writer is at one block, [other threads](../crates/storage/archive/src/preview.rt) read the coins of the next 512. They first [tell the system](../crates/storage/coinplaces/src/tape.rt) every place they will need, because a disk is much faster when it knows many places at once. The writer takes such a coin only if the table still has it in the same place.
* **Long transactions are hashed once.** Pools pay hundreds of addresses at a time, and the ID covers the whole transaction. After the first time the node [remembers a secret checksum](../crates/storage/coinplaces/src/pieces.rt) for each part with 128 outputs. The next coin takes only its part. If the checksum differs, the whole transaction is read again and decides.
* **The coins of the nodes stay in memory.** A FluxNode confirms itself many times a day, and each time its collateral must be unspent. These coins are [kept in a small list](../crates/storage/coinplaces/src/known.rt), and the table is asked only whether they still exist.

A sync needs no more computing time than with all coins in memory, and up to a tenth less in the years with many FluxNode transactions.

## Going back

A reorganization takes blocks off the chain and puts their spent coins back. The undo record of a block has every coin that it spent, and the height at which each one was made. The node finds the transaction in that block and restores the entry. It compares each coin with the record before it changes anything.

## Saving

The table is one file in the workspace, `coins-N.flx`, with its secret number and a checksum. Every save writes a new file. The `STATE` file names the one that counts and is replaced last, so an interrupted save does no harm. If the workspace is lost or damaged, `--rebuild` makes it again from the archive.

## How it is checked

* The [tests](../crates/storage/coinplaces/src/tests.rt) compare it with a table that has all coins, on a chain of random blocks. They go back and forth, use a bad secret number so that many tags are equal, and damage the files.
* The receipt of every block has a checksum of the state after it. It also covers the undo record, which has all coins that the block spent. A sync of the whole chain gives the same checksums as an earlier version that kept all coins in memory.
