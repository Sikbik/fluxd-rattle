# fluxd-rattle

A [Flux](https://runonflux.io) archive node written from scratch in [Rattle](https://github.com/anthropics/rattle). It downloads the whole chain from public peers, checks every block from genesis, follows the network from then on and serves the result to explorers through a web API and JSON-RPC.

> [!WARNING]
> **Work in progress.** This is an experimental daemon in an experimental language, and nobody outside the project has audited it. Don't rely on it for funds, payments or a FluxNode.

![Full sync of the Flux chain with fluxd-rattle, fluxd-rust before 0.5.0 and C++ fluxd v9.1.0. Peak memory: 1.06 GiB, 5.71 GiB, 4.00 GiB and 1.9 GiB of swap. Memory once synced: 102, 214 and 3,777 MiB. State database: 0.23, 2.60 and 12.60 GiB. Total disk: 25.68, 35.60 and 49.30 GiB. Compute: 2.71, 4.49 and 21.22 core-hours. Time: 8m 24s, 34m 46s and 22h 20m.](docs/images/full-sync.png)

## Why it exists

An explorer needs no wallet, miner or mempool. It needs the complete chain, checked and quick to read. This daemon does only that.

* **It checks everything.** Every script, signature, shielded proof, Equihash solution and FluxNode rule, from the first block to the last. No checkpoint, snapshot or remote node replaces a check.
* **It borrows nothing.** No libraries beyond Rattle's own, no database, no C or C++. Hashing, elliptic curves, zero-knowledge proofs, networking and storage are all in this repository.
* **It is proved where it can be.** The compiler proves that arithmetic doesn't overflow and that every index is in range, and the crates prove further promises of their own. This rules out whole classes of bugs. It doesn't prove that the consensus rules are the right ones. Tests and comparisons with C++ `fluxd` cover that.
* **It survives a crash.** Blocks go to append-only files and become visible once they are verified and safely on disk. Reopening the full chain takes less than a second.

## Speed

| | fluxd-rattle | fluxd-rust before 0.5.0\* | C++ fluxd v9.1.0 |
| :--- | ---: | ---: | ---: |
| Full sync | **8m 24s** | 34m 46s | 22h 20m |
| Compute | **2.71 core-hours** | 4.49 core-hours | 21.22 core-hours |
| Peak memory | **1.06 GiB** | 5.71 GiB | 4.00 GiB and 1.9 GiB of swap |
| Memory once synced | **102 MiB** | 214 MiB | 3,777 MiB |
| Disk | **25.7 GiB** | 35.60 GiB | 49.30 GiB |

One run each over public peers, on the same type of machine: Intel i7-13700K, 32 GB of RAM, NVMe SSD, gigabit line. The run of fluxd-rattle is from the night of December 23, 2026 and ends at height 3,232,789. Another one that morning took 8m 41s. For a million blocks in the middle of the chain the line was nearly full, so a much faster sync would need a faster line. Peers answer more slowly at some times of the day: at midday the day before, a sync with an older version took 11m 44s. The disk holds every block, [packed](docs/BLOCKS.md) and without losing a byte.

\*Not a matched test. That older Rust version skipped eligible old scripts, Sprout proofs and older undo writes.

At height 3,201,550 the state matches C++ `fluxd`: block hash, 4,986,695 unspent outputs and the transparent supply. The [measurements page](docs/BENCHMARKS.md#full-public-syncs) has the details.

## Status

| Works | Missing | Not planned |
| :--- | :--- | :--- |
| Full sync from public peers, with resume | Systems other than x86-64 Linux with AVX2 | Wallet and signing |
| Staying with the network, block by block | An independent audit | Mining and block production |
| All mainnet rules, including Proof of Node | | Mempool and transaction relay |
| Reorganizations and crash recovery | | |
| [Giving blocks](docs/ARCHITECTURE.md#give-blocks-to-other-nodes) to other nodes, if you switch it on | | |
| [Web API](docs/API.md) for explorers, with live events | | |
| [Explorer index](docs/API.md#the-index) of all addresses, transactions and nodes, and of who pays whom, in 1.2 GB | | |
| [Read-only JSON-RPC](docs/EXPLORER.md) for indexers | | |
| [Running in a container](docs/USAGE.md#run-it-in-a-container) of 9.4 MB | | |

## Quick start

You need x86-64 Linux with AVX2 and 35 GB of free disk. With Docker, this runs a node with the web API and the explorer index:

```sh
docker run -d --name fluxd --restart unless-stopped -v fluxd:/data \
  -p 127.0.0.1:8124:8124 -e FLUXD_INDEX=on ghcr.io/sikbik/fluxd-rattle
docker logs -f fluxd
```

It downloads and checks the chain, and stays with the network until you stop it. Ask it something as soon as it is up to date:

```sh
curl http://127.0.0.1:8124/api/v1/status
```

The [web API](docs/API.md) answers questions about every block, transaction, address and node. The [usage guide](docs/USAGE.md) covers the settings, the JSON-RPC interface, the container and the other commands.

### Build it yourself

This needs Bazel, and Rattle has to be compiled first. That takes several hours and 32 GiB of RAM, but only once: [get the toolchain](docs/DEVELOPMENT.md#get-the-toolchain). Then build the daemon and start it:

```sh
bazel build //:fluxd_rattle
bazel-bin/daemon/fluxd_rattle run --data "$HOME/flux" --api 127.0.0.1:8124 --index on
```

`tools/container/build.sh` makes the image.

## Find your way around

```text
daemon/          the program: command line and HTTP listener
crates/
  base/          byte parsing, network parameters, errors
  crypto/        hashes, curves, pairings, Equihash, proof systems
  consensus/     blocks, transactions, scripts, difficulty, payouts
  shielded/      Sprout and Sapling: state, signatures, proofs
  fluxnode/      FluxNode registry and Proof of Node
  index/         the optional explorer index
  storage/       archive, coins, undo data, checkpoints
  network/       peer protocol, discovery, download, sync
  rpc/           HTTP, JSON-RPC, explorer answers
  web/           the public web API and its server
tools/           container file, benchmarks, replay checks, test peers
tests/           tests that span several crates
docs/            the pages below
```

| Page | What it answers |
| :--- | :--- |
| [Usage](docs/USAGE.md) | How do I run it? |
| [How a sync works](docs/ARCHITECTURE.md) | What happens to a block between the peer and the disk? |
| [Web API](docs/API.md) | How does an explorer or a website get its data? |
| [JSON-RPC](docs/EXPLORER.md) | Which RPC methods are there, and with which limits? |
| [Build, test and extend](docs/DEVELOPMENT.md) | How do I get the compiler, run the tests and add code? |
| [Measurements](docs/BENCHMARKS.md) | How fast is it, and how is that measured? |
| [Block storage](docs/BLOCKS.md), [coin storage](docs/COINS.md), [archive replay](docs/REPLAY.md) | What do the files look like, and how are they checked? |
| [Plan](docs/PLAN.md), [feature map](docs/FEATURES.md) | What does a release need, and how does this compare to the Rust node? |

## How far to trust it

Rattle is [experimental](https://github.com/anthropics/rattle/tree/3237c1496bb7566637d2bacf51c67d8c984d4e56#security-considerations). Its proofs hold for the stated contracts and rest on [assumptions](https://github.com/anthropics/rattle/blob/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle/docs/THREAT_MODEL.md) about the compiler, the processor and Linux. When a check cannot run, or stored data is damaged, the daemon stops. It never publishes a block that it hasn't verified.

## License

[MIT](LICENSE). The Rattle toolchain is a separate project under the Apache License 2.0.
