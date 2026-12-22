# Read-only explorer interface

A node that was started with [`run`](USAGE.md#run-a-node) answers JSON-RPC over HTTP while it follows the network. This page lists the methods, the rules for requests and the limits. The commands further down serve tests and offline work.

## Ask a running node

Send `POST /` with HTTP/1.1, one Host, one `Authorization: Basic` header with the login, a decimal `Content-Length` and the content type `application/json`. The body is one JSON-RPC request or a batch of up to 100. The reply comes with `Connection: close`, so each request needs its own connection. Requests from web pages, which carry an Origin or Sec-Fetch header, are refused, and so is transfer encoding. Reading a request may take five seconds and writing the reply ten.

On the loopback address the Host has to be `127.0.0.1`, `localhost` or `[::1]`. A listener for other computers accepts every valid Host, since each container has its own name for this one. The login guards all requests alike.

Up to eight workers answer at once, four by default. A slow or silent client holds one of them until its time is up. No client can end the service. Only a failed archive or a signal does.

## Query an archive offline

The [usage guide](USAGE.md#answer-an-explorer) shows the common commands. The two commands below open a shared read lock and replay the entire committed history from genesis. Each batch reads one active branch and tip. Finish the offline reader before resuming a writer on the same directory.

```sh
bazel build //:fluxd_rattle
printf '%s\n' '[{"id":"tip","method":"getblockchaininfo","params":[]},{"id":2,"method":"getblock","params":["0",2]}]' |
  bazel-bin/daemon/fluxd_rattle query "$archive"
bazel-bin/daemon/fluxd_rattle serve "$archive" 16124 100 < "$protected_header_file"
```

Put `--ram-state ABS_DIR` or `--disk ABS_DIR` in front of the command to start from a [saved state](USAGE.md#reopen-in-seconds) instead of replaying everything. With [coins on disk](COINS.md) the daemon reads just the legacy collateral keys needed for the confirmed FluxNode ranking. Both backends serve the same JSON and use the same request bounds.

The file supplies one complete `Basic <token>` authorization value with optional LF or CRLF. Keep it private. The listener accepts 100 connections in this example, including rejections. It handles one `POST /` per connection on `127.0.0.1`, replies with `Connection: close`, and exits after the specified count. Use HTTP/1.1, a single loopback Host, one Authorization header and a decimal Content-Length. Requests with Origin, Sec-Fetch headers or transfer encoding are rejected. Read and write deadlines are five and ten seconds respectively.

By default one worker serves requests in arrival order. For independent clients, prefix any of these listener commands with `--rpc-workers` and a number up to 8. The same process-wide connection count includes all workers and rejected clients. The last admission closes the listener. Each worker finishes its own request before the command returns. A worker handles one batch at a time and preserves item order within that batch. Replies on separate connections can finish in either order.

```sh
bazel-bin/daemon/fluxd_rattle --rpc-workers 3 serve "$archive" 16124 100 < "$protected_header_file"
```

Each worker allows up to 64 MiB of response body and 4 KiB of headers. Eight workers therefore allow up to 512 MiB and 32 KiB of response bytes in flight. Request decoding, temporary buffers, the archive and the chain state require additional memory. A request using a previous publication can also keep its ranking snapshot alive until it finishes.

The server compares the complete authorization value, including the scheme, over 1,024 zero-padded byte positions and checks its length. A mismatch at any position fails authentication. The source uses a fixed iteration count. Machine-level timing has not been measured.

## Query a running sync

Each command below starts a writer and a loopback HTTP listener in one process. Pick one command. Use a clean absolute directory for a new run or the directory of a previously verified archive to resume. The [network settings](USAGE.md#sync-to-a-height) are the same as for the corresponding headless commands.

```sh
bazel-bin/daemon/fluxd_rattle sync-serve "$archive" "$ports" "$height" 0 5000 < "$protected_header_file"
bazel-bin/daemon/fluxd_rattle sync-mainnet-serve "$archive" "$numeric_peers" "$height" 16124 5000 < "$protected_header_file"
bazel-bin/daemon/fluxd_rattle sync-seeds-serve "$archive" fallback "$height" 16124 5000 < "$protected_header_file"
```

The first command dials only loopback peers. The other two opt into public network access. RPC always stays on `127.0.0.1`. A zero RPC port asks the OS to choose a port. After genesis verification or recovery, read the bound port from the startup line. The final argument counts accepted connections including rejections, from 1 to 65,535. The worker setting also applies here. The reader stops at the limit or five seconds after the writer finishes. The writer still finishes if the reader reaches its limit first. New requests during that final five-second period share the same deadline. A request that was already in progress keeps its original deadlines.

A client can see a newer tip on its next batch. Within a batch every chain answer refers to one published tip. The process keeps a separate copy of the FluxNode rankings. If the required copy has yet to catch up, `listfluxnodes` reports temporary unavailability instead of returning another tip's rankings. The other methods remain usable.

## Methods

| Method | Parameters and behavior |
| --- | --- |
| `getblockcount`, `getbestblockhash` | No arguments. Return connected height and the display hash of that tip. |
| `getblockchaininfo` | No arguments. Reports active work, height, branch IDs, commitments, pool amounts and supply. With `run`, `headers` is the height that most peers have, `verificationprogress` the fraction of it that is connected, and `initialblockdownload` ends within ten blocks of it. The other commands measure against their target height and always report initial download. |
| `getblockhash` | Integer height. Only active heights resolve. |
| `getblockheader` | Display hash and optional boolean verbosity. False returns the exact raw header in hex. |
| `getblock` | Height, canonical decimal height string or display hash. A 64-character hex string selects a hash. Verbosity 0 returns raw bytes as hex, 1 returns transaction IDs and 2 returns decoded transactions. False and true also select 0 and 1. |
| `getnetworkinfo` | Returns the observed outbound peer count and address families during sync, zero peers offline. Neither mode advertises services or relays transactions. |
| `listfluxnodes` | Optional filter. Uses the active registry, collateral and block times from the same generation. |

Match a supply reading to both height and best block hash. Use integer zatoshis. A historical block includes its end-of-block Sprout anchor, Sprout and Sapling balance changes and the two balances at that block. The active tip's transparent balance is available in `getblockchaininfo`. The server preserves raw wire bytes even where a signature is excluded from the block ID. A query checks the exact block record against its checksum from verified replay. Recovery and disconnection check the full record pair including undo.

Request bodies are limited to 256 KiB. A batch has at most 100 items and the response budget is 64 MiB. Match by the original JSON IDs. Retry a batch-size error in smaller groups, preserving the expected hash. Re-resolve an orphaned hash against the new active chain. Use groups of up to 15 raw blocks for the largest mainnet bodies. Unknown methods return an error. General transaction lookup, the mempool, spending indexes, wallet calls and subscriptions are unavailable.

## Offline checks

```sh
bazel test //crates/rpc/rpc:rpc_test //crates/rpc/http:http_test //crates/rpc/explorer:explorer_test //crates/rpc/rpcserve:rpcserve_test
bazel build //tools/bench/explorerbench:explorerbench_runner
bazel-bin/tools/bench/explorerbench/explorerbench_runner "$archive" 5301 5500 100 1 6 1
```

The runner accepts a range of 1 to 200 blocks and separates archive open time from query time. The 5,301 through 5,500 run compared single replies with batches of 100 hashes, headers and decoded blocks, groups of 15 raw blocks and mixed metadata calls. It also checked smaller retries under a tight byte budget. The HTTP tests use disposable two-block archives, real loopback sockets and synthetic authorization. Neither check establishes compatibility with a deployed indexer.

## Concurrent HTTP replay

```sh
bazel test //tests/indexercases:indexercases_test //tests/livecases:livecases_test
bazel build //tests/indexercases:indexercases_runner
bazel-bin/tests/indexercases/indexercases_runner "$archive" 0 5500
```

Both benchmark runners accept a disk workspace before the archive path. Each invocation replays the archive under a shared lock and writes its coin layers only in the supplied workspace.

```sh
work="$(mktemp -d)"
bazel-bin/tools/bench/explorerbench/explorerbench_runner --disk "$work/queries" "$archive" 5301 5500 100 1 6 1
bazel-bin/tests/indexercases/indexercases_runner --disk "$work/http" "$archive" 0 5500
```

The [loopback client](../tests/indexercases/src/streams.rt) opens three streams against a verified read-only archive. It exercises batches of up to 100 mixed calls, 15 raw blocks per batch, retries and error responses. The service uses a fresh loopback port and synthetic authorization kept in memory. The replay through height 5,500 matched all three streams on 631 connections, including 17 expected HTTP rejections. The archive stayed unchanged. This check uses the built-in workload with a fixed tip.

The [worker tests](../tests/livecases/src/tests.rt) also reopen a two-block extension of genesis with each coin backend. Three client threads submit the same 12-call batch to servers configured for one and three workers. The tests compare the bodies with the in-process response and with each other, count a rejected request toward the connection limit and check that the listener closes at the limit. The fixture has an empty FluxNode registry.

## Reads during publication

The [archive reader](../crates/storage/archive/src/reader.rt) lets a writer share its replayed index in process. A batch pins its tip and up to 100 hash or height lookups, including the following block where present. The reader copies at most 201 index rows while holding the publication lock. It authenticates block bytes against those rows after releasing the lock. A later append or branch replacement cannot change an existing batch's answers, including failed hash lookups.

Only a successful durable commit exposes a new tip. An aborted replacement leaves the old generation visible. The writer reserves index space before installing the new pointer. Reserved hashes stay invisible until publication. A confirmed failure of a committed receipt, block checksum or archive identity stops subsequent reads, including cached metadata, until the archive is reopened and replayed. A failed candidate that was fully rolled back leaves the old tip available. The [reader tests](../crates/storage/archive/src/reader_tests.rt) cover failures before and after the pointer rename, an old batch that stays pinned across replacement, and reopened generations. The standalone commands above keep their shared lock for the whole session.

## Repeat the live test

The [probe](../tools/peers/liveprobe/src/main.rt) uses a public synthetic authorization value. Use it only with disposable test directories, the pinned [local corpus](REPLAY.md) and the loopback fixture peers. Start the fixture peers with target 5,500 as shown in the [development guide](DEVELOPMENT.md#run-a-loopback-sync). From the repository root, provide their ports as a comma-separated list in `ports`.

```sh
bazel build //:fluxd_rattle //tools/peers/liveprobe:liveprobe_runner
scratch="$(mktemp -d)"
set +x
sed -n '/^pub const SYNTHETIC_AUTH: /{n;s/^[^"]*"\([^"]*\)".*/\1/p;}' liveprobe/src/lib.rt |
  bazel-bin/daemon/fluxd_rattle sync-serve "$scratch/archive" "$ports" 5500 0 5000
```

In a second terminal, set `rpcport` to the reported port and `corpus` to the fixture directory. Run the probe during the download.

```sh
bazel-bin/tools/peers/liveprobe/liveprobe_runner "$rpcport" 5500 5000 25 < "$corpus/blocks.dat"
```

To repeat the three-client run, add `--rpc-workers 3 --disk "$scratch/coins"` before `sync-serve`, use a connection limit of 15,000 and launch three copies of the probe concurrently. Check each exit status. One writer run served 3,663 batches across 172 publications. Every client reached the same target using raw block bytes, and all three archive files matched a run without live requests. The number of batches depends on scheduling and the polling gap.

The last two numbers limit the batch count and set the gap in milliseconds. The probe checks ordered IDs, agreement between tip fields, exact raw blocks, future-height errors and peer status. The fixture is a straight chain, so the probe also requires monotonic heights. A genuine reorganization can reduce height. This test exercises the local HTTP client and server. It does not establish compatibility with an independently running indexer.

The probe reports nearest-rank p50, p95, p99 and maximum latencies in nanoseconds for TCP connection, request and response transfer, and client-side verification. Each sample covers a whole mixed batch. The observed interval between tip changes includes the probe's polling gap and response time. It can span several publications. A run with no observed change reports no interval.
