# The explorer API

A public, read-only API for block explorers and other websites. It has its own port and is off until you switch it on:

```sh
fluxd-rattle run --data /var/lib/fluxd --api 127.0.0.1:8124
curl http://127.0.0.1:8124/api/v1/status
```

In a container, set `FLUXD_API` instead (the image sets it to `0.0.0.0:8124`). There is no login and no encryption, since everything here is public. A website should put its own server in front, which also takes care of HTTPS, compression and rate limits.

The API is separate from the [JSON-RPC interface](EXPLORER.md), which needs a login and speaks the language of the C++ node.

| Endpoint | State |
| --- | --- |
| `GET /api/v1/status` | live |
| `GET /api/v1/blocks` | live |
| `GET /api/v1/blocks/{height or hash}` | live |
| `GET /api/v1/nodes` | live |
| `GET /api/v1/events` | live |
| `GET /api/v1/tx/{txid}` | planned, needs the index |
| `GET /api/v1/address/{address}`, `/txs`, `/utxos` | planned, needs the index |
| `GET /api/v1/richlist`, `/distribution` | planned, needs the index |
| `GET /api/v1/stats/daily`, `/stats/producers` | planned, needs the index |
| `GET /api/v1/nodes/{collateral}` | planned, needs the index |
| `GET /api/v1/search` | planned, needs the index |

The index is an optional part of the daemon that is not built yet. Until then these endpoints answer with status 501.

## Rules

- Only `GET` and `HEAD`. Answers are JSON with `camelCase` names.
- Hashes and transaction IDs are lowercase hex in the order that explorers show.
- Amounts are strings with a whole number of zatoshis: `"810000000"` is 8.1 FLUX. The numbers of a browser are exact only up to about 90 million FLUX.
- Times are seconds since 1970.
- A list has `items` and `next`. Ask for the next page with the value of `next`, as described at each endpoint. Only `"next": null` means the end. A page may have fewer items than you asked for.
- An error has a status and a body such as `{"error":{"code":"not_found","message":"There is no such block in the chain."}}`. The code is for programs, the message for people.

| Status | Code | Meaning |
| --- | --- | --- |
| 400 | `bad_request` | The request makes no sense |
| 404 | `not_found` | There is no such block, or no such address in this API |
| 405 | `method_not_allowed` | Not `GET` or `HEAD` |
| 501 | `index_disabled` | It needs the index |
| 503 | `index_building` | The index is not complete yet (planned) |
| 503 | `syncing` | The node is still downloading blocks |
| 503 | `unavailable`, `busy` | Try again in a moment |

Every answer has an `ETag`. Send it back in `If-None-Match` and you get status 304 without a body while nothing has changed. All answers change with each block, about every 30 seconds.

## Shapes that appear in several answers

```ts
type Zat = string;                 // zatoshis
type Tier = "cumulus" | "nimbus" | "stratus";
type TxKind = "coinbase" | "transfer" | "app" | "shielded" | "start" | "confirm";

interface NodeRef {
  collateral: string;              // "txid:vout"
  tier: Tier | null;
  ip: string | null;               // as the chain says it, with a port if it is not the usual one
  address: string | null;          // where the node is paid
}

interface Payout {
  role: Tier | "dev" | "fund" | "miner";
  address: string | null;
  value: Zat;
  node?: NodeRef;
}
```

Each transaction counts as one kind:

| Kind | Meaning |
| --- | --- |
| `coinbase` | The first transaction, which pays the reward |
| `start`, `confirm` | A FluxNode starts, or shows that it is alive. They move no coins |
| `app` | It pays FluxOS to register or change an app: it pays one of the three addresses for that, and its last output carries a message of 64 characters |
| `shielded` | It has a shielded part |
| `transfer` | Everything else |

The role of a payout is `fund` for the single payments that the rules name: the exchange and foundation funds and the ten swap pools of 2021 and 2022.

A `NodeRef` is filled from what the transaction says and from the list of nodes as it is now. A node that is gone has `null` where nothing is known. The index will remember it.

## `GET /api/v1/status`

```ts
{
  network: "main";
  height: number; hash: string; time: number;   // the last block
  headers: number;                              // the height that the peers have
  synced: boolean;                              // whether this node has all of it
  supply: { transparent: Zat; sprout: Zat; sapling: Zat };
  nodes: { cumulus: number; nimbus: number; stratus: number };
  nextPayees: { cumulus?: NodeRef; nimbus?: NodeRef; stratus?: NodeRef };
  version: string;
}
```

`nodes` and `nextPayees` are zero and empty until the node is within 128 blocks of its peers.

## `GET /api/v1/blocks?before={height}&limit={1..100}`

The blocks below `before`, newest first, or the newest ones without it. `limit` is 25 if you leave it out. `next` is the value for `before` on the next page.

```ts
{ items: BlockSummary[]; next: string | null }

interface BlockSummary {
  height: number; hash: string; time: number; size: number;
  type: "pow" | "pon";             // mined, or made by a node
  txCount: number;
  kinds: Record<TxKind, number>;
  transferred: Zat;                // all transparent outputs except the coinbase, change included
  fees: Zat | null;                // what the coinbase takes on top of the subsidy, null if it takes less
  reward: Zat;                     // the coinbase
  producer: NodeRef | null;        // null for mined blocks
  payouts: Payout[];               // the outputs of the coinbase
}
```

`payouts[].node` is there if the node that was paid has not been paid again since then, which is true for the last few hundred blocks. The index will know it for all blocks.

## `GET /api/v1/blocks/{height or hash}`

```ts
BlockSummary & {
  version: number; previousHash: string | null; nextHash: string | null;
  merkleRoot: string; saplingRoot: string; bits: string; confirmations: number;
  signature: string | null;        // of the node that made the block, DER in hex
  producerPubKey: string | null;   // null without the index
  header: string;                  // the serialized header in hex, so that you can check the block yourself
  txs: { txid: string; kind: TxKind; value: Zat; inputs: number; outputs: number; node?: NodeRef }[];
}
```

A copy of a block may be five minutes old if more than 100 blocks follow it. Work out the confirmations from the height in `status` instead of keeping the ones in here.

## `GET /api/v1/nodes`

All confirmed FluxNodes, tier by tier and in the order of the next payments. It has about 7,000 entries and 2.5 MB, so keep a copy and use the `ETag`.

```ts
{
  height: number;
  nodes: {
    collateral: string; tier: Tier; ip: string; address: string | null; pubkey: string; amount: Zat;
    added: number; confirmed: number; lastConfirmed: number; lastPaid: number;   // heights
    rank: number;                  // the place in the queue of its tier, 0 is next
  }[];
}
```

## `GET /api/v1/events`

What happens from now on, as Server-Sent Events:

```
event: block
data: {"block":{...},"confirms":[...],"starts":[...]}

event: reorg
data: {"from":3233980,"to":3233978}
```

`block` has a `BlockSummary` and a `NodeRef` for each node that was confirmed or started in it. `reorg` says that the blocks above the height `to` were replaced. The new ones follow as events of their own.

If the node was behind, it tells no more than the last 16 blocks. When you see a gap in the heights, ask `/api/v1/blocks` for the rest. The same goes for the time after you connect again. A comment line every 15 seconds shows that the connection is alive. At most 32 clients can follow, so a website should follow once and pass the events on.

## Planned

These need the index. Their shapes can still change until they are live.

```ts
// GET /api/v1/tx/{txid}, for start and confirm transactions too
{
  txid: string; version: number; kind: TxKind; size: number;
  block: { height: number; hash: string; time: number }; confirmations: number;
  inputs: { coinbase?: string; txid?: string; vout?: number; address: string | null; value: Zat | null }[];
  outputs: {
    n: number; value: Zat; address: string | null;
    type: "p2pkh" | "p2sh" | "p2pk" | "opreturn" | "nonstandard";
    data?: string;                                       // what an opreturn output carries, in hex
    spentBy?: { txid: string; height: number } | null;
  }[];
  shielded: null | {
    saplingBalance: Zat; saplingSpends: number; saplingOutputs: number;
    joinSplits: number; sproutIn: Zat; sproutOut: Zat;
  };
  fluxnode: null | {
    type: "start" | "confirm"; collateral: string; ip: string | null; tier: Tier | null;
    updateType: "initial" | "update" | null; signTime: number | null; benchmarkTime: number | null;
  };
  fee: Zat | null;
}

// GET /api/v1/address/{address}
{
  address: string; balance: Zat; received: Zat; sent: Zat; txCount: number; utxoCount: number | null;
  firstSeen: { height: number; time: number } | null; lastSeen: { height: number; time: number } | null;
  rank: number | null;                                   // the place in the rich list
}

// GET /api/v1/address/{address}/txs?cursor=&limit=, newest first. delta is negative if the address spent.
{ txid: string; height: number; time: number; kind: TxKind; delta: Zat; counterparties: string[] }

// GET /api/v1/address/{address}/utxos?cursor=&limit=
{ txid: string; vout: number; value: Zat; height: number; coinbase: boolean }

// GET /api/v1/richlist?cursor=&limit=
{ rank: number; address: string; balance: Zat; txCount: number | null }

// GET /api/v1/distribution
{
  addresses: number;                                     // with a balance
  buckets: { min: Zat; max: Zat | null; count: number; total: Zat }[];
  top: { n: number; total: Zat }[];
}

// GET /api/v1/stats/daily?from=2026-01-01&to=2026-01-31, one row per day in UTC
{
  date: string; blocks: number; missedSlots: number | null; size: number;
  txs: Record<TxKind, number>; transferred: Zat; fees: Zat; minted: Zat;
  supply: { transparent: Zat; sprout: Zat; sapling: Zat };
  activeAddresses: number; newAddresses: number;
  nodes: { cumulus: number; nimbus: number; stratus: number };
}

// GET /api/v1/stats/producers?blocks={1..100000}
{ collateral: string; tier: Tier | null; address: string | null; ip: string | null; blocks: number }

// GET /api/v1/nodes/{collateral}: the entry of the list of nodes, and
{ producedBlocks: number[]; payouts: { height: number; time: number; value: Zat }[] }

// GET /api/v1/search?q=
{ type: "block" | "tx" | "address" | "node"; id: string }
```

`status` gets the field `index: { height: number; ready: boolean }` with the index. There will be no unconfirmed transactions, since this daemon keeps no mempool.
