# Read-only explorer interface

Start from a [verified archive](REPLAY.md). The two commands below open a shared read lock and replay the entire committed history from genesis. Each batch reads one active branch and tip. Finish the offline reader before resuming a writer on the same directory.

```sh
bazel build //:fluxd_rattle
printf '%s\n' '[{"id":"tip","method":"getblockchaininfo","params":[]},{"id":2,"method":"getblock","params":["0",2]}]' |
  bazel-bin/fluxd_rattle query "$archive"
bazel-bin/fluxd_rattle serve "$archive" 16124 100 < "$protected_header_file"
```

The file supplies one complete `Basic <token>` authorization value with optional LF or CRLF. Keep it private. The listener accepts 100 connections in this example, including rejections. It handles one `POST /` per connection on `127.0.0.1`, replies with `Connection: close`, and exits after the specified count. Use HTTP/1.1, a single loopback Host, one Authorization header and a decimal Content-Length. Requests with Origin, Sec-Fetch headers or transfer encoding are rejected. Read and write deadlines are five and ten seconds respectively.

## Methods

| Method | Parameters and behavior |
| --- | --- |
| `getblockcount`, `getbestblockhash` | No arguments. Return connected height and the display hash of that tip. |
| `getblockchaininfo` | No arguments. Reports active work, height, branch IDs, commitments, pool amounts and supply. The offline reader conservatively reports initial download. |
| `getblockhash` | Integer height. Only active heights resolve. |
| `getblockheader` | Display hash and optional boolean verbosity. False returns the exact raw header in hex. |
| `getblock` | Height, canonical decimal height string or display hash. A 64-character hex string selects a hash. Verbosity 0 returns raw bytes as hex, 1 returns transaction IDs and 2 returns decoded transactions. False and true also select 0 and 1. |
| `getnetworkinfo` | Describes the offline reader. No peer connections, advertised services or transaction relay. |
| `listfluxnodes` | Optional filter. Uses the active registry, collateral and block times from the same generation. |

Match a supply reading to both height and best block hash. Use integer zatoshis. A historical block includes its end-of-block Sprout anchor, Sprout and Sapling balance changes and the two balances at that block. The active tip's transparent balance is available in `getblockchaininfo`. The server preserves raw wire bytes even where a signature is excluded from the block ID. A query checks the exact block record against its checksum from verified replay. Recovery and disconnection check the full record pair including undo.

Request bodies are limited to 256 KiB. A batch has at most 100 items and the response budget is 64 MiB. Match by the original JSON IDs. Retry a batch-size error in smaller groups, preserving the expected hash. Re-resolve an orphaned hash against the new active chain. Use groups of up to 15 raw blocks for the largest mainnet bodies. Unknown methods return an error. General transaction lookup, the mempool, spending indexes, wallet calls and subscriptions are unavailable.

## Offline checks

```sh
bazel test //rpc:rpc_test //http:http_test //explorer:explorer_test //rpcserve:rpcserve_test
bazel build //explorerbench:explorerbench_runner
bazel-bin/explorerbench/explorerbench_runner "$archive" 5301 5500 100 1 6 1
```

The runner accepts a range of 1 to 200 blocks and separates archive open time from query time. The 5,301 through 5,500 run compared single replies with batches of 100 hashes, headers and decoded blocks, groups of 15 raw blocks and mixed metadata calls. It also checked smaller retries under a tight byte budget. The HTTP tests use disposable two-block archives, real loopback sockets and synthetic authorization. Neither check establishes compatibility with a deployed indexer.

## Concurrent HTTP replay

```sh
bazel test //indexercases:indexercases_test
bazel build //indexercases:indexercases_runner
bazel-bin/indexercases/indexercases_runner "$archive" 0 5500
```

The [loopback client](../indexercases/src/streams.rt) opens three streams against a verified read-only archive. It exercises batches of up to 100 mixed calls, 15 raw blocks per batch, retries and error responses. The service uses a fresh loopback port and synthetic authorization kept in memory. The replay through height 5,500 matched all three streams on 631 connections, including 17 expected HTTP rejections. The archive stayed unchanged. This check uses the built-in workload with a fixed tip.

## Reads during publication

The [archive reader](../archive/src/reader.rt) lets a writer share its replayed index in process. A batch pins its tip and up to 100 hash or height lookups, including the following block where present. The reader copies at most 201 index rows while holding the publication lock. It authenticates block bytes against those rows after releasing the lock. A later append or branch replacement cannot change an existing batch's answers, including failed hash lookups.

Only a successful durable commit exposes a new tip. An aborted replacement leaves the old generation visible. The writer reserves index space before installing the new pointer. Reserved hashes stay invisible until publication. A confirmed failure of a committed receipt, block checksum or archive identity stops subsequent reads, including cached metadata, until the archive is reopened and replayed. A failed candidate that was fully rolled back leaves the old tip available. The [reader tests](../archive/src/reader_tests.rt) cover failures before and after the pointer rename, an old batch that stays pinned across replacement, and reopened generations. The standalone commands above keep their shared lock for the whole session.
