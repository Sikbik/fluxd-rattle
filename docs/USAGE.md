# Use the daemon

Build the daemon as shown in the [README](../README.md#quick-start), then call it by a short name:

```sh
fluxd=bazel-bin/daemon/fluxd_rattle
$fluxd --help
```

It works with two directories. The **archive** holds the blocks, their receipts and the undo data. It is the source of truth. The **workspace** holds the state derived from the archive, such as unspent coins and FluxNodes, and can be rebuilt from it at any time. Give absolute paths, and keep the two apart from each other.

## Sync the chain

```sh
mkdir -p "$HOME/flux"
$fluxd --ram-state "$HOME/flux/state" sync-seeds "$HOME/flux/archive" 1.1.1.1:53 3232789
```

The last argument is the height to reach. The sync publishes verified blocks as it goes and exits at that height. Run the same command with a higher target to continue from there. It does not follow the tip on its own yet.

You can stop it at any time. The published blocks stay. The state is saved every minute or two, so a restart first verifies the blocks since the last save again and then goes on with the download.

Two commands reach public peers. Both use the same checks, and a new archive appears only after the genesis block has been verified. When the target is already reached they exit without contacting anyone.

* `sync-seeds DIR RESOLVER HEIGHT` finds peers by itself. `RESOLVER` is the numeric address of a DNS server such as `1.1.1.1:53`, which is asked for the pinned seed names. The word `fallback` skips DNS and starts from a pinned list of addresses. The system's own resolver is never used. Further addresses come from the peers.
* `sync-mainnet DIR IP[:PORT][,...] HEIGHT` uses only the 1 to 16 public addresses that you list. IPv6 with a port needs brackets. The default port is 16125.

`sync`, `sync-peers` and `sync-compact` accept loopback ports only. They exist for [tests and measurements](DEVELOPMENT.md#run-a-loopback-sync).

## Reopen in seconds

Without a workspace every command replays the whole archive from genesis in memory. That is a thorough check and takes a long time on a full chain. Put one of these in front of the command to keep the state between runs:

| Option | What it does |
| :--- | :--- |
| `--ram-state DIR` | Loads the state into memory. The fastest choice for a sync. |
| `--disk DIR` | Leaves the unspent coins on disk and reads them when needed. |
| `--rebuild` | Added to a writing command, throws the workspace away and derives it again from genesis. It refuses to delete files that it doesn't know. |

Both options use the same files, so a workspace can change from one to the other. Opening the full chain at height 3,232,789 took about five seconds with either.

A reopened workspace is checked against the archive by checksums, height and block hash. Blocks that it lacks are verified again from the archive. Damage stops the daemon with an error. It is never repaired silently or skipped.

## Answer an explorer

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
$fluxd --ram-state "$HOME/flux/state" --rpc-workers 3 \
  sync-seeds-serve "$HOME/flux/archive" 1.1.1.1:53 3232789 16124 65535 < "$HOME/flux/authorization"
```

Every batch sees one published tip, also while blocks arrive. The [explorer interface](EXPLORER.md) lists the methods and limits.

## Look after an archive

| Command | What it does |
| :--- | :--- |
| `genesis` | Verifies the built-in genesis block without touching the disk. |
| `init NEW_DIR` | Creates an archive that holds only genesis. The directory must not exist yet. |
| `recover DIR` | Verifies the published blocks, then removes anything unfinished behind them. |
| `append DIR < block.bin` | Adds one raw mainnet block that extends the tip. A block without its parent is refused. |
| `query DIR`, `serve DIR ...` | Read only. They share the archive with other readers and leave unfinished data alone. |
| `rules HEIGHT` | Prints the consensus era and the reorganization limit at a height. |

One writer or any number of readers can hold an archive at a time.
