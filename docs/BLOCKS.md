# How the blocks are stored

An archive node keeps every block since the first one. An explorer may ask for any of them, and everything else that the node knows can be made again from the blocks. Up to height 3,232,789 they have 35.03 GB. fluxd-rattle stores them in 26.78 GB, and every block comes back byte for byte.

## What is left out

With a confirmation a FluxNode says that it is still there. Every node does that several times a day. By now there are 130 million confirmations, twenty times as many as all other transactions together. They make up three quarters of all bytes, and they nearly always say the same thing. This is an average one:

| | In the block | In the archive |
| :--- | ---: | ---: |
| Which node it is, and its address | 52 bytes | 24 bits |
| When it was made, and when the node was tested | 8 bytes | 34 bits |
| Version, type, tier and lengths | 10 bytes | 3 bits |
| Two signatures | 130 bytes | 128 bytes and 3 bits |
| Together | 200 bytes | 136 bytes |

The address of a node hardly ever changes. In all these years there were only 302,441 different pairs of a node and its address. So [each pair is stored once](../crates/storage/blockpack/src/names.rt) and gets a number, and a confirmation has this number. There are numbers for 16.7 million pairs. Both times are close to the time of the block, so a [short distance](../crates/storage/blockpack/src/terms.rt) from it is enough.

The signatures are what remains. They look like random data, so they cannot get any smaller. An archive that leaves them out could not give the blocks back.

A confirmation is packed only if it comes back exactly. A few do not, for example because somebody wrote the address in an unusual way. They stay as they are, like every other transaction.

## The files

| File | What it has | Size at 3,232,789 |
| :--- | :--- | ---: |
| `blocks.flx` | The packed blocks, one right behind the other | 26.76 GB |
| `chain.flx` | A receipt of 172 bytes for each block | 0.56 GB |
| `nodes.flx` | The pairs of node and address, 42 bytes each, in the order of their numbers | 0.01 GB |
| `CURRENT` | The last receipt that counts | 192 bytes |

The first three only grow. New blocks are written behind the last ones. Once they are safely on the disk, `CURRENT` is replaced as a whole, and only that makes them count. If the power fails before, the next start cuts off what is behind the receipt in `CURRENT`. After a reorganization the new blocks come behind the ones that lost, and their receipts lead back to where the branches part.

### A packed block

A [packed block](../crates/storage/blockpack/src/shape.rt) begins with its shape: how many bytes stay as they are, how many confirmations follow them, and so on by turns. Then come all bytes that stay, then eight bytes for each confirmation, and all signatures at the end.

A payment is never packed. So the [table of the coins](COINS.md) knows the place of each one in the file, and a single read gets it. The packed form of a block is never more than 16 bytes longer than the block.

### A receipt

A [receipt](../crates/storage/manifest/src/lib.rt) says where its block is in the file, and which block came before it. It also has the ID of the block, the work of the chain up to it, a checksum of the block as it was before packing, and one of the complete state after it: the coins, the nodes and the shielded amounts. The last 16 bytes are a hash of everything before them, and that includes the hash of the receipt before. So the last receipt vouches for all of them.

## How a block is read

1. The receipt says where the packed form is.
2. The packed form is read and [unpacked](../crates/storage/blockpack/src/pack.rt). The pairs are in memory, which takes about 9 MB.
3. The checksum of the result is compared with the one in the receipt.

The last step means that nothing here has to be trusted. A damaged file, a wrong number or an error in the packing would give another block, and then the node stops with an error.

Unpacking takes a few millionths of a second per block. With the files in memory, 16 threads read, unpacked and checked the whole chain in 8 seconds, and most of that time went to the checksums.

## After an update

Older versions stored the blocks as they are, in files with other names. A node does not read an archive of another format. It says so at the start, and leaves the files as they are. Remove the folders `archive`, `state` and `index` from the data folder then, or choose another one, and the node downloads the chain again.

## How it is checked

* The compiler proves that the eight bytes give back every part that went into them, for all values that fit.
* The [tests](../crates/storage/blockpack/src/tests.rt) pack blocks with confirmations of every kind, and damage each part of the result. The tests of the archive cut a write off at many places.
* All 3,232,790 blocks of the chain were packed, unpacked and compared with the original bytes.
* The receipts of a full sync were compared with those of the version before, which kept the blocks as they are. The IDs, the work, the checksums of the blocks and the states are the same.
