# Use the daemon

Build the daemon as shown in the [README](../README.md#quick-start), then call it by a short name:

```sh
fluxd=bazel-bin/daemon/fluxd_rattle
$fluxd --help
```

## Run a node

`run` does everything in one process. It finds peers, downloads and checks the chain, stays with the network from then on and answers the queries of an explorer.

```sh
export FLUXD_RPC_USER=explorer FLUXD_RPC_PASSWORD=choose-a-password
$fluxd run --data "$HOME/flux"
```

```text
2026-12-22 06:01:31 fluxd-rattle with 24 processors and the coins in memory.
2026-12-22 06:01:31 Opening. Blocks that came after the last save are checked again, which takes as long as it did the first time.
2026-12-22 06:01:36 Open at block 3,232,789 after 5 s.
2026-12-22 06:01:36 Answering queries on 127.0.0.1:16124.
2026-12-22 06:01:39 Up to date at block 3,234,018, 16 peers.
2026-12-22 06:02:04 Block 3,234,019 34581d3ba0b179a692171bbfb88db376732af25cd62f5565e95822d5a46e571b, 0 s old, 16 peers.
```

Ask it something from another terminal:

```sh
curl -u explorer:choose-a-password -H 'Content-Type: application/json' \
  --data '{"id":1,"method":"getblockcount"}' http://127.0.0.1:16124/
```

Stop it with Ctrl+C or `kill`. It ends within a second and continues from there the next time. Even a power cut costs only work: the blocks on the disk stay, and those that came after the last save are checked again.

Every setting is a flag or a variable of the environment. The flag wins.

| Flag | Variable | Meaning |
| :--- | :--- | :--- |
| `--data DIR` | `FLUXD_DATA` | The folder for everything, as an absolute path. It is made if its parent exists. |
| `--state auto` | `FLUXD_STATE` | Where the unspent coins are kept. `ram` is fast. `disk` needs about half the memory, and a first sync takes several times as long. `auto` takes `ram` if there are 4 GB of memory. A change takes effect at the next start, with the same files. |
| `--rpc 127.0.0.1:16124` | `FLUXD_RPC` | The address and port for queries, or `off`. |
| `--rpc-workers 4` | `FLUXD_RPC_WORKERS` | How many queries are answered at once, from 1 to 8. |
| `--rpc-login-file FILE` | `FLUXD_RPC_LOGIN_FILE` | A file with one line of the form `user:password`, instead of the two variables below. |
| | `FLUXD_RPC_USER`, `FLUXD_RPC_PASSWORD` | The login for queries. They have no flags, because other users of a computer can read those. Without a login no query is answered. |
| `--api 127.0.0.1:8124` | `FLUXD_API` | The address and port of the public [web API](API.md), or `off`, which is the default. It has no login. |
| `--index on` | `FLUXD_INDEX` | Keep the [explorer index](API.md#the-index) for the web API: transactions, addresses, statistics and the history of the nodes. The default is `off`. It takes about 650 MB on the disk. |
| `--dns 1.1.1.1:53` | `FLUXD_DNS` | The resolver that is asked for the seed names of the network. The default is the one of the computer or the container. `off` starts from a pinned list of addresses. |
| `--peers IP[:PORT],...` | `FLUXD_PEERS` | Use only these 1 to 16 public peers. |
| `--stop-at HEIGHT` | `FLUXD_STOP_AT` | End once this block is there. |

A listener on another address than the loopback one is open to other computers. The login for queries travels unencrypted, so keep that port inside a private network. The web API may be seen by anyone, but a website should put its own server in front of it.

## Run it in a container

The image holds the daemon and nothing else. It is about 8 MB in size.

```sh
bazel build //:fluxd_rattle
docker build -t fluxd-rattle -f tools/container/Dockerfile bazel-bin/daemon
docker run -d --name fluxd --restart unless-stopped -v fluxd:/data \
  -e FLUXD_RPC_USER=explorer -e FLUXD_RPC_PASSWORD=choose-a-password fluxd-rattle
```

In the image the data folder is `/data`. Other containers of the same private network get queries answered at port 16124 and the [web API](API.md) at port 8124. Leave the login out if you need only the API. `docker logs` shows what it does. `docker stop` ends it properly, and it needs less than a second for that. The number of threads follows the processor share of the container, and the choice of `auto` its memory limit.

For a Flux app next to an explorer, give the daemon its own component:

* `containerData` is `/data`, without a prefix. Every instance syncs its own copy, which is quicker and safer than to copy a database that is in use.
* Plan 45 GB of disk with room to grow. The chain takes about 35 GB and grows by some 15 MB per day. The explorer index takes less than 1 GB of that.
* Give it 4 GB of memory and 2 processors or more. Below 4 GB it keeps the coins on disk.
* For an explorer set `FLUXD_INDEX` to `on`. The daemon makes the index by itself once the chain is complete, and tells in its log when it is ready.
* The explorer reaches the web API at port 8124 on the network that the components of an app share. Neither port has to be published. Set a login in `environmentParameters` only if something needs the JSON-RPC interface.

## Work on the parts

The other commands work on one part at a time. They serve tests, measurements and repairs, and none of them stays with the network. Stop the node before you use them on its folder.

They take two directories. The **archive** holds the blocks, their receipts and the undo data. It is the source of truth. The **workspace** holds the state derived from the archive, such as unspent coins and FluxNodes, and can be rebuilt from it at any time. `run` keeps them in `archive` and `state` inside the data folder. Give absolute paths, and keep the two apart from each other.

### Sync to a height

```sh
mkdir -p "$HOME/flux"
$fluxd --ram-state "$HOME/flux/state" sync-seeds "$HOME/flux/archive" 1.1.1.1:53 3232789
```

The last argument is the height to reach. The sync publishes verified blocks as it goes and exits at that height. Run the same command with a higher target to continue from there.

You can stop it at any time. The published blocks stay. The state is saved every minute or two, so a restart first verifies the blocks since the last save again and then goes on with the download.

Two commands reach public peers. Both use the same checks, and a new archive appears only after the genesis block has been verified. When the target is already reached they exit without contacting anyone.

* `sync-seeds DIR RESOLVER HEIGHT` finds peers by itself. `RESOLVER` is the numeric address of a DNS server such as `1.1.1.1:53`, which is asked for the pinned seed names. The word `fallback` skips DNS and starts from a pinned list of addresses. The system's own resolver is never used. Further addresses come from the peers.
* `sync-mainnet DIR IP[:PORT][,...] HEIGHT` uses only the 1 to 16 public addresses that you list. IPv6 with a port needs brackets. The default port is 16125.

`sync`, `sync-peers` and `sync-compact` accept loopback ports only. They exist for [tests and measurements](DEVELOPMENT.md#run-a-loopback-sync).

### Reopen in seconds

Without a workspace every command replays the whole archive from genesis in memory. That is a thorough check and takes a long time on a full chain. Put one of these in front of the command to keep the state between runs:

| Option | What it does |
| :--- | :--- |
| `--ram-state DIR` | Loads the state into memory. The fastest choice for a sync. |
| `--disk DIR` | Leaves the unspent coins on disk and reads them when needed. |
| `--rebuild` | Added to a writing command, throws the workspace away and derives it again from genesis. It refuses to delete files that it doesn't know. |

Both options use the same files, so a workspace can change from one to the other. Opening the full chain at height 3,232,789 took about five seconds with either.

A reopened workspace is checked against the archive by checksums, height and block hash. Blocks that it lacks are verified again from the archive. Damage stops the daemon with an error. It is never repaired silently or skipped.

### Answer an explorer

`query` reads one JSON-RPC request or batch from standard input and prints the reply:

```sh
printf '%s\n' '[{"id":1,"method":"getblockcount"},{"id":2,"method":"getblock","params":["2020000",1]}]' |
  $fluxd --ram-state "$HOME/flux/state" query "$HOME/flux/archive"
```

`serve` answers over HTTP on `127.0.0.1`. Clients must send a login in their `Authorization` header. Put the expected value into a private file first:

```sh
(umask 077; printf 'Basic %s\n' "$(printf '%s' 'explorer:choose-a-password' | base64 -w0)" > "$HOME/flux/authorization")
```

The number behind the port is how many connections the daemon accepts before it exits, from 1 to 65,535:

```sh
$fluxd --ram-state "$HOME/flux/state" serve "$HOME/flux/archive" 16124 1000 < "$HOME/flux/authorization"
```

```sh
curl -u explorer:choose-a-password -H 'Content-Type: application/json' \
  --data '{"id":1,"method":"getblockcount"}' http://127.0.0.1:16124/
```

Add `-serve` to a sync command to answer requests while the chain is still loading:

```sh
$fluxd --ram-state "$HOME/flux/state" --rpc-workers 4 \
  sync-seeds-serve "$HOME/flux/archive" 1.1.1.1:53 3232789 16124 65535 < "$HOME/flux/authorization"
```

Every batch sees one published tip, also while blocks arrive. The [explorer interface](EXPLORER.md) lists the methods and limits.

### Look after an archive

| Command | What it does |
| :--- | :--- |
| `genesis` | Verifies the built-in genesis block without touching the disk. |
| `init NEW_DIR` | Creates an archive that holds only genesis. The directory must not exist yet. |
| `recover DIR` | Verifies the published blocks, then removes anything unfinished behind them. |
| `append DIR < block.bin` | Adds one raw mainnet block that extends the tip. A block without its parent is refused. |
| `query DIR`, `serve DIR ...` | Read only. They share the archive with other readers and leave unfinished data alone. |
| `rules HEIGHT` | Prints the consensus era and the reorganization limit at a height. |

One writer or any number of readers can hold an archive at a time.
