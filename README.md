# fluxd-rattle

A [Flux](https://runonflux.io) archive node written from scratch in [Rattle](https://github.com/anthropics/rattle). It downloads the whole chain from public peers, checks every block from genesis and serves the result to explorers over JSON-RPC.

> [!WARNING]
> **Work in progress.** This is an experimental daemon in an experimental language, and nobody outside the project has audited it. Don't rely on it for funds, payments or a FluxNode.

![Full sync of the Flux chain: fluxd-rattle 9m 41s, fluxd-rust before 0.5.0 34m 46s, C++ fluxd v9.1.0 22h 20m](docs/images/full-sync.png)

## Why it exists

An explorer needs no wallet, miner or mempool. It needs the complete chain, checked and quick to read. This daemon does only that.

* **It checks everything.** Every script, signature, shielded proof, Equihash solution and FluxNode rule, from the first block to the last. No checkpoint, snapshot or remote node replaces a check.
* **It borrows nothing.** No libraries beyond Rattle's own, no database, no C or C++. Hashing, elliptic curves, zero-knowledge proofs, networking and storage are all in this repository.
* **It is proved where it can be.** The compiler proves that arithmetic doesn't overflow and that every index is in range, and the crates prove further promises of their own. This rules out whole classes of bugs. It doesn't prove that the consensus rules are the right ones. Tests and comparisons with C++ `fluxd` cover that.
* **It survives a crash.** Blocks go to append-only files and become visible once they are verified and safely on disk. Reopening the full chain takes about five seconds.

## Speed

| | fluxd-rattle | fluxd-rust before 0.5.0\* | C++ fluxd v9.1.0 |
| :--- | ---: | ---: | ---: |
| Full sync | **9m 41s** | 34m 46s | 22h 20m |
| Compute | 2.65 core-hours | 4.49 core-hours | 21.22 core-hours |
| Peak memory | 3.54 GiB | 5.71 GiB | 4.00 GiB and 1.9 GiB of swap |
| Disk | 34.71 GiB | 35.60 GiB | 49.30 GiB |

One run each over public peers, on the same type of machine: Intel i7-13700K, 32 GB of RAM, NVMe SSD, gigabit line. The run of fluxd-rattle is from December 22, 2026 and ends at height 3,232,789. Other peers and other hardware give other times.

\*Not a matched test. That older Rust version skipped eligible old scripts, Sprout proofs and older undo writes.

At height 3,201,550 the state matches C++ `fluxd`: block hash, 4,986,695 unspent outputs and the transparent supply. The [measurements page](docs/BENCHMARKS.md#full-public-syncs) has the details.

## Status

| Works | Missing | Not planned |
| :--- | :--- | :--- |
| Full sync from public peers, with resume | Following the tip: a sync stops at the height you give it | Wallet and signing |
| All mainnet rules, including Proof of Node | Serving blocks to other peers | Mining and block production |
| Reorganizations and crash recovery | Systems other than x86-64 Linux with AVX2 | Mempool and transaction relay |
| [Read-only JSON-RPC](docs/EXPLORER.md) for indexers | An independent audit | Address index |

## Quick start

You need x86-64 Linux with AVX2, and Bazel. Rattle itself has to be compiled first. That takes several hours and 32 GiB of RAM, but only once: [get the toolchain](docs/DEVELOPMENT.md#get-the-toolchain).

Then build the daemon and sync the chain. The files take about 40 GB.

```sh
bazel build //:fluxd_rattle
mkdir -p "$HOME/flux"
bazel-bin/daemon/fluxd_rattle --ram-state "$HOME/flux/state" \
  sync-seeds "$HOME/flux/archive" 1.1.1.1:53 3232789
```

Ask it something:

```sh
echo '{"id":1,"method":"getblockcount"}' |
  bazel-bin/daemon/fluxd_rattle --ram-state "$HOME/flux/state" query "$HOME/flux/archive"
```

The [usage guide](docs/USAGE.md) covers resuming, the HTTP server and the other commands.

## Find your way around

```text
daemon/          the program: command line and HTTP listener
crates/
  base/          byte parsing, network parameters, errors
  crypto/        hashes, curves, pairings, Equihash, proof systems
  consensus/     blocks, transactions, scripts, difficulty, payouts
  shielded/      Sprout and Sapling: state, signatures, proofs
  fluxnode/      FluxNode registry and Proof of Node
  storage/       archive, coins, undo data, checkpoints
  network/       peer protocol, discovery, download, sync
  rpc/           HTTP, JSON-RPC, explorer answers
tools/           benchmarks, replay checks, test peers
tests/           tests that span several crates
docs/            the pages below
```

| Page | What it answers |
| :--- | :--- |
| [Usage](docs/USAGE.md) | How do I run it? |
| [How a sync works](docs/ARCHITECTURE.md) | What happens to a block between the peer and the disk? |
| [Explorer interface](docs/EXPLORER.md) | Which RPC methods are there, and with which limits? |
| [Build, test and extend](docs/DEVELOPMENT.md) | How do I get the compiler, run the tests and add code? |
| [Measurements](docs/BENCHMARKS.md) | How fast is it, and how is that measured? |
| [Coin storage](docs/COINS.md), [archive replay](docs/REPLAY.md) | What do the files look like, and how are they checked? |
| [Plan](docs/PLAN.md), [feature map](docs/FEATURES.md) | What does a release need, and how does this compare to the Rust node? |

## How far to trust it

Rattle is [experimental](https://github.com/anthropics/rattle/tree/3237c1496bb7566637d2bacf51c67d8c984d4e56#security-considerations). Its proofs hold for the stated contracts and rest on [assumptions](https://github.com/anthropics/rattle/blob/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle/docs/THREAT_MODEL.md) about the compiler, the processor and Linux. When a check cannot run, or stored data is damaged, the daemon stops. It never publishes a block that it hasn't verified.

## License

[MIT](LICENSE). The Rattle toolchain is a separate project under the Apache License 2.0.
