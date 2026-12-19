# fluxd-rattle

A standalone, read-only Flux archive node for explorers and other infrastructure. The first release must discover peers, sync from genesis, validate the entire chain and serve the committed result without relying on another node for consensus. All daemon code, including cryptographic verification, networking and storage, belongs in Rattle.

**Development scaffold.** The source currently implements an offline mainnet rules inspector with parameter contracts and boundary tests. It cannot sync, persist blocks or serve RPC. Do not deploy it or point it at a live node's data directory.

[Implementation plan](docs/PLAN.md) · [Performance protocol](docs/BENCHMARKS.md) · [Fixture manifest](testdata/fluxd-rust.sha256)

## Build from source

Use x86-64 Linux with AVX2. Install Git, GCC, Bash, GNU coreutils, rustup and Bazelisk as `bazel` (or the Bazel version in [`.bazelversion`](.bazelversion)). Allow 32 GiB of RAM and several hours for the first compiler build. See the [upstream bootstrap instructions](https://github.com/anthropics/rattle/tree/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle#building-from-source).

From a fresh checkout, fetch the exact revision in [TOOLCHAIN](TOOLCHAIN). Keep the whole upstream repository together. AnTT and the x86 model are siblings of the compiler.

```sh
set -eu
git init -q .toolchain/rattle
git -C .toolchain/rattle fetch --depth=1 https://github.com/anthropics/rattle.git "$(cat TOOLCHAIN)"
git -C .toolchain/rattle checkout --detach FETCH_HEAD
test "$(git -C .toolchain/rattle rev-parse HEAD)" = "$(cat TOOLCHAIN)"
(cd .toolchain/rattle/antt && rustup target add x86_64-unknown-linux-musl)
(cd .toolchain/rattle/rattle && ./bootstrap.sh)
```

The bootstrap uses Rust to build AnTT, a build-time proof checker. The daemon must have no foreign code or external database. Run the bootstrap only once per fresh checkout. Starting it again removes intermediate compiler stages.

```sh
bazel test //...
bazel build //:fluxd_rattle
bazel-bin/fluxd_rattle --version
bazel-bin/fluxd_rattle rules 2020000
```

The last command should print `mainnet height=2020000 consensus=PoN reorg_limit=5000`. The limit is a rejection threshold based on the active tip. An unsigned decimal height is required.

While the compiler builds, `bazel build --nobuild //:fluxd_rattle //:cli_test //params:params_test` checks target analysis only. Passing analysis says nothing about compilation, proofs or runtime behavior.

## Check the reference inputs

The manifest identifies 25 upstream files, including raw headers and blocks, script cases, shielded verification vectors and verifying keys. From the project root, check a clean export of the pinned Rust source in an empty directory. Set `FLUXD_RUST` to a local clone containing the commit.

```sh
set -eu
ref="$(mktemp -d)"
git -C "$FLUXD_RUST" archive -o "$ref/source.tar" d8c2e40ca283ad463db83e248f93909326da63ba
tar -xf "$ref/source.tar" -C "$ref"
manifest="$PWD/testdata/fluxd-rust.sha256"
(cd "$ref" && sha256sum --check --strict "$manifest")
```

These inputs are for offline comparison. Runtime validation must work with no reference checkout, remote RPC, trusted snapshot or verification bypass.

## Trust and readiness

[Rattle is experimental](https://github.com/anthropics/rattle/tree/3237c1496bb7566637d2bacf51c67d8c984d4e56#security-considerations). Its proofs apply to specific contracts and carry upstream [assumptions](https://github.com/anthropics/rattle/blob/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle/docs/THREAT_MODEL.md). Consensus parity, crash recovery, resource bounds and performance each need independent evidence. No sync speedup has been established.
