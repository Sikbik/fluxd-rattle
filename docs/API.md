# The explorer API

A public, read-only API for block explorers and other websites. It has its own port and is off until you switch it on:

```sh
fluxd-rattle run --data /var/lib/fluxd --api 127.0.0.1:8124 --index on
curl http://127.0.0.1:8124/api/v1/status
```

In a container, set `FLUXD_API` and `FLUXD_INDEX` instead (the image sets the first one to `0.0.0.0:8124`). There is no login and no encryption, since everything here is public. A website should put its own server in front, which also takes care of HTTPS, compression and rate limits.

The API is separate from the [JSON-RPC interface](EXPLORER.md), which needs a login and speaks the language of the C++ node.

| Endpoint | What it tells | Needs the index |
| --- | --- | --- |
| [`GET /api/v1/status`](#get-apiv1status) | The state of the node and of the network | |
| [`GET /api/v1/blocks`](#get-apiv1blocksbeforeheightlimit1100) | A list of blocks | |
| [`GET /api/v1/blocks/{height or hash}`](#get-apiv1blocksheight-or-hash) | One block with its transactions | |
| [`GET /api/v1/nodes`](#get-apiv1nodes) | All FluxNodes that there are now | |
| [`GET /api/v1/events`](#get-apiv1events) | New blocks as they come | |
| [`GET /api/v1/tx/{txid}`](#get-apiv1txtxid) | One transaction, and who spent its outputs | yes |
| [`GET /api/v1/address/{address}`](#get-apiv1addressaddress) | Balance and activity of an address | yes |
| [`GET /api/v1/address/{address}/txs`](#get-apiv1addressaddresstxsrewardsonlynonecursorlimit1100) | Its transactions | yes |
| [`GET /api/v1/address/{address}/txs?with={address}`](#get-apiv1addressaddresstxswithaddresscursorlimit1100) | What went between two addresses | yes |
| [`GET /api/v1/address/{address}/utxos`](#get-apiv1addressaddressutxoscursorlimit1100) | Its unspent outputs | yes |
| [`GET /api/v1/address/{address}/counterparties`](#get-apiv1addressaddresscounterpartiescursorlimit1100) | With whom it dealt, and how much | yes |
| [`GET /api/v1/counterparties`](#get-apiv1counterpartiesofaddressaddresslimit1100) | The same for many addresses at once | yes |
| [`GET /api/v1/address/{address}/graph`](#get-apiv1addressaddressgraphhops14fanout1100directioninoutbothbusymonthson) | The addresses around it, up to 4 steps away | yes |
| [`GET /api/v1/address/{address}/balance`](#get-apiv1addressaddressbalancepoints1500) | What it had over time | yes |
| [`GET /api/v1/richlist`](#get-apiv1richlistcursorlimit1100) | The richest addresses | yes |
| [`GET /api/v1/distribution`](#get-apiv1distribution) | How the coins are spread | yes |
| [`GET /api/v1/stats/daily`](#get-apiv1statsdailyfromto) | Figures for each day | yes |
| [`GET /api/v1/stats/producers`](#get-apiv1statsproducersblocks1100000) | Which nodes made the last blocks | yes |
| [`GET /api/v1/nodes/{collateral}`](#get-apiv1nodescollateral) | The history of one node | yes |
| [`GET /api/v1/search`](#get-apiv1searchq) | What a text may refer to | yes |

## The index

`--index on` makes the daemon keep an index of all addresses, transactions and nodes. It is made from the blocks alone, in the folder `index` beside them, and can be deleted at any time.

* It takes about 1.2 GB on the disk.
* The daemon makes it once the chain is complete. On a desktop computer that takes 65 seconds with 24 threads and two and a half minutes with 2. For that time the daemon takes up to 700 MB of memory with 24 threads. In a container with 2 processors it was 512 MB of 1 GB, and 394 MB of 512, where it took a minute longer. After that the index needs about 50 MB, and a few milliseconds for each new block.
* A restart goes on where it was. When blocks are replaced, the index goes back with the chain.

Until it is ready, the endpoints that need it answer with status 503, and the [status](#get-apiv1status) tells how far it is. Without `--index on` they answer with status 501.

## Rules

- Only `GET` and `HEAD`. Answers are JSON with `camelCase` names.
- Hashes and transaction IDs are lowercase hex in the order that explorers show.
- Amounts are strings with a whole number of zatoshis: `"810000000"` is 8.1 FLUX. The numbers of a browser are exact only up to about 90 million FLUX.
- Times are seconds since 1970.
- A list that comes in pages has `items` and `next`. For the next page, ask again with the value of `next`, as described at each endpoint. Only `"next": null` means the end. A page may have fewer items than you asked for.
- An error has a status and a body such as `{"error":{"code":"not_found","message":"There is no such block in the chain."}}`. The code is for programs, the message for people.

| Status | Code | Meaning |
| --- | --- | --- |
| 400 | `bad_request` | The request makes no sense |
| 404 | `not_found` | There is no such thing in the chain, or no such address in this API |
| 405 | `method_not_allowed` | Not `GET` or `HEAD` |
| 501 | `index_disabled` | It needs the index, which is off |
| 503 | `index_building` | The index is not complete yet |
| 503 | `syncing` | The node is still downloading blocks |
| 503 | `unavailable`, `busy` | Try again in a moment |

Every answer has an `ETag`. Send it back in `If-None-Match` and you get status 304 without a body while nothing has changed. All answers change with each block, about every 30 seconds.

The daemon keeps no mempool, so a transaction is there once it is in a block.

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
  node?: NodeRef;                  // the node that is paid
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

The role of a payout follows from its amount, because the rules fix the share of each tier. What is left over in a mined block belongs to the miner, usually the first output, for some pools the last one. `fund` stands for the single payments that the rules name: the exchange and foundation funds and the ten swap pools of 2021 and 2022.

A `NodeRef` is filled from what the transaction says and from the list of nodes as it is now. A start tells the address, but neither the tier nor the IP address, so those are `null` until the node has confirmed. The index remembers what was known of a node when it left the list. Without the index such a node has `null` for what is not known.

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
  index?: { height: number; ready: boolean };   // only if the index is on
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

The blocks do not say which node a payment is for. The index knows it for all blocks. Without the index, `payouts[].node` is there only if that node has not been paid again since then, which is true for the last few hundred blocks.

## `GET /api/v1/blocks/{height or hash}`

```ts
BlockSummary & {
  version: number; previousHash: string | null; nextHash: string | null;
  merkleRoot: string; saplingRoot: string; bits: string; confirmations: number;
  signature: string | null;        // of the node that made the block, DER in hex
  producerPubKey: string | null;   // the key for this signature, null without the index
  header: string;                  // the serialized header in hex, so that you can check the block yourself
  txs: { txid: string; kind: TxKind; value: Zat; inputs: number; outputs: number; node?: NodeRef }[];
}
```

A copy of a block may be five minutes old if more than 100 blocks follow it. Work out the confirmations from the height in `status` instead of keeping the ones in here.

## `GET /api/v1/nodes`

All confirmed FluxNodes, tier by tier and in the order of the next payments. It has about 7,000 entries and 2.8 MB, so keep a copy and use the `ETag`.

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

Every other endpoint knows a block by the time that its event arrives.

## `GET /api/v1/tx/{txid}`

Any transaction of the chain, those of nodes too.

```ts
{
  txid: string; version: number; kind: TxKind; size: number;
  block: { height: number; hash: string; time: number }; confirmations: number;
  inputs: {
    coinbase?: string;                                   // what the coinbase carries, in hex
    txid?: string; vout?: number;                        // the output that is spent
    address: string | null; value: Zat | null;           // both null for a coinbase
  }[];
  outputs: {
    n: number; value: Zat; address: string | null;
    type: "p2pkh" | "p2sh" | "p2pk" | "opreturn" | "nonstandard";
    data?: string;                                       // what an opreturn output carries, in hex
    spentBy: { txid: string; height: number } | null;
  }[];
  shielded: null | {
    saplingBalance: Zat;                                 // positive if it leaves the Sapling pool
    saplingSpends: number; saplingOutputs: number;
    joinSplits: number; sproutIn: Zat; sproutOut: Zat;   // what enters and what leaves the Sprout pool
  };
  fluxnode: null | {
    type: "start" | "confirm"; collateral: string; ip: string | null; tier: Tier | null;
    updateType: "initial" | "update" | null;             // null for a start
    signTime: number; benchmarkTime: number | null;
  };
  fee: Zat | null;                                       // null for a coinbase and for nodes
}
```

A copy may be five minutes old if more than 100 blocks follow the transaction and all of its outputs are spent.

## `GET /api/v1/address/{address}`

```ts
{
  address: string; balance: Zat; received: Zat; sent: Zat;
  txCount: number; utxoCount: number;
  firstSeen: { height: number; time: number } | null;    // null if nobody has used it
  lastSeen: { height: number; time: number } | null;
  rank: number | null;                                   // the place in the rich list, 1 is the richest
}
```

`received` counts everything that ever arrived, change too. A valid address that nobody has used is not an error, and has zeros.

## `GET /api/v1/address/{address}/txs?rewards={only|none}&cursor=&limit={1..100}`

The transactions of an address, newest first, 25 if you name no limit. `next` is the value for `cursor` on the next page. It stays good while new blocks arrive.

With `rewards=only` you get what new blocks paid to the address, for a node or for the block itself, and with `rewards=none` everything else. Such a page can be short, and in a long row of the others even empty. There is more as long as `next` is not `null`.

```ts
{ items: AddressTx[]; next: string | null }

interface AddressTx {
  txid: string; height: number; time: number; kind: TxKind;
  delta: Zat;                      // what the address got less what it spent
  counterparties: string[];        // up to 4 addresses on the other side
}
```

## `GET /api/v1/address/{address}/txs?with={address}&cursor=&limit={1..100}`

What went between two addresses: the transactions in which one of them gave something to the other one, newest first. Who gives and who gets follows the rule that is described [below](#get-apiv1addressaddresscounterpartiescursorlimit1100).

```ts
{
  received: Zat; sent: Zat;        // everything the first address ever got from the second one, and gave to it
  txCount: number;                 // in how many transactions, which is also how many items all pages have
  firstSeen: { height: number; time: number } | null; lastSeen: { height: number; time: number } | null;
  items: (AddressTx & {
    received: Zat; sent: Zat;      // the same for this transaction. One of the two is 0
  })[];
  next: string | null;
}
```

If they never had to do with each other, the sums are 0 and there are no items. Rewards come from nobody, so `rewards` doesn't go together with `with`.

## `GET /api/v1/address/{address}/utxos?cursor=&limit={1..100}`

What the address can spend, newest first. The pages work in the same way.

```ts
{ items: { txid: string; vout: number; value: Zat; height: number; coinbase: boolean }[]; next: string | null }
```

## `GET /api/v1/address/{address}/counterparties?cursor=&limit={1..100}`

With whom the address dealt in its whole history, those with the largest sums first. There are 25 on a page if you name no limit. Block rewards come from nobody and don't count.

```ts
interface Counterparties {
  total: number;                   // how many counterparties it has
  items: {
    address: string;
    received: Zat; sent: Zat;      // what the address got from this one, and what it gave to it
    txCount: number;               // the transactions in which one gave to the other
    firstSeen: { height: number; time: number }; lastSeen: { height: number; time: number };
  }[];
  next: string | null;
  txs: number; complete: boolean;  // for older clients: all transactions of the address, and true
}
```

No transaction says who pays whom, so the sums follow a rule. An address gives if a transaction takes more from it than it pays back to it, and gets if it is the other way round. If several give, each counts for its share of what all of them give. So change doesn't count, and fees are in no sum. Coins that go into a shielded pool or come out of one have no counterparty.

## `GET /api/v1/counterparties?of={address},{address},...&limit={1..100}`

The same for up to 200 addresses at once, in the order of the request. It saves a page that shows many of them as many requests.

```ts
({ address: string } & Counterparties)[]    // each with what the endpoint for one address says
```

This is always the first page. For more of one address, take its `next` to the endpoint for that address.

## `GET /api/v1/address/{address}/graph?hops={1..4}&fanout={1..100}&direction={in|out|both}&busy=&months=on`

The addresses around this one, step by step: with whom it dealt, with whom those dealt, and so on, for 2 `hops` if you name no number. Each address brings along its `fanout` counterparties with the largest sums, 10 if you name no number. The fanout can differ from step to step: with `fanout=36,8,4,3` the address itself brings 36, each of those brings 8, and so on. If there are more steps than numbers, the last number holds for the rest. With `direction=in` only the money that came in counts for this choice, so you get to those it came from. With `direction=out` you get to those it went to.

```ts
{
  nodes: {                         // the nearest first
    address: string;
    hop: number;                   // how many steps it is away. The address itself has 0
    balance: Zat; txCount: number;
    counterparties: number;        // all that it has, not only those in the graph
    expanded: boolean;             // whether it has brought its counterparties along
  }[];
  edges: {
    from: string; to: string;
    value: Zat; txCount: number;   // everything that from ever gave to to, in this direction
    firstSeen: { height: number; time: number }; lastSeen: { height: number; time: number };   // of the two, in either direction
    months?: { month: string; value: Zat; txCount: number }[];   // with months=on
  }[];
  complete: boolean;
}
```

The edges are all that ever went between any two of these addresses, in both directions, whatever the `direction` of the search. A large graph can have more than 10,000 of them.

With `months=on` each edge also tells how much that was in each month, the oldest first, such as `{"month":"2026-12","value":"810000000","txCount":2}`. Months in which nothing went along the edge are left out, and the others add up to exactly the `value` and the `txCount` of the edge. They are months in UTC and change with the first block of a new one. This takes a few times as long, since the daemon reads the whole history of these addresses.

An address with more than 500 counterparties, such as an exchange or a pool, brings nobody along and has `expanded: false`, or every graph would be full of strangers. Set another limit with `busy`, which goes up to 1000000. The limit doesn't hold for the address that you ask about. Those at the last step bring nobody along either. A graph has at most 1,000 addresses. An address for whose counterparties there is no room brings none of them, the search goes on with the next one, and `complete` is `false`.

## `GET /api/v1/address/{address}/balance?points={1..500}`

What the address had over time, the oldest first, at up to 100 points if you name no number.

```ts
{
  complete: boolean;               // whether no change is left out
  items: { height: number; time: number; balance: Zat }[];
}
```

Each item is the balance after this block, and it lasted until the next item. If the address has more transactions than `points`, the time from the first to the last one is cut into so many equal parts, and the last block of each part counts. There is no item for a part in which nothing happened. The last item is always the balance that the address has now.

## `GET /api/v1/richlist?cursor=&limit={1..100}`

All addresses with a balance, the richest first.

```ts
{ items: { rank: number; address: string; balance: Zat; txCount: number }[]; next: string | null }
```

## `GET /api/v1/distribution`

```ts
{
  addresses: number;                                     // with a balance
  buckets: { min: Zat; max: Zat | null; count: number; total: Zat }[];   // from min to less than max
  top: { n: number; total: Zat }[];                      // what the richest 10, 100, 1,000 and 10,000 have
}
```

## `GET /api/v1/stats/daily?from=&to=`

One row for each day in UTC, as a plain list. `from` and `to` are dates such as `2026-12-22`, and both days are part of the answer. Without them it has all days since January 2018, about 1.4 MB. The last day is not over yet.

```ts
{
  date: string; blocks: number;
  missedSlots: number | null;                            // null in the years of mining
  size: number;
  txs: { total: number } & Record<TxKind, number>;
  transferred: Zat; fees: Zat; minted: Zat;
  supply: { transparent: Zat; sprout: Zat; sapling: Zat };   // at the end of the day
  activeAddresses: number; newAddresses: number;
  nodes: { cumulus: number; nimbus: number; stratus: number };   // at the end of the day
}[]
```

The days follow the chain. A day begins with the first block whose time lies in it. The blocks after that one belong to it, even if the clock of a miner was a little behind.

A missed slot is a time of 30 seconds in which no node made a block. It counts for the day of the next block. Some slots have two blocks, so a day can have 2,880 blocks and missed slots all the same.

## `GET /api/v1/stats/producers?blocks={1..100000}`

The nodes that made the last blocks, the busiest first, as a plain list. Without a number it looks at 2,880 blocks, about one day.

```ts
(NodeRef & { blocks: number })[]
```

## `GET /api/v1/nodes/{collateral}`

Everything about one node, also if it left long ago. The colon in `txid:vout` may be written as `%3A`.

```ts
{
  collateral: string; tier: Tier | null; ip: string | null; address: string | null;
  pubkey: string | null; amount: Zat | null;
  added: number | null; confirmed: number | null; lastConfirmed: number | null; lastPaid: number | null;
  rank: number | null;                                   // null if it is not in the list
  left: number | null;                                   // the height at which it left the list
  producedBlocks: number[];                              // heights
  payouts: { height: number; time: number; value: Zat }[];
}
```

If the node is in the list, this is how it is now, and `left` is `null`. If it is gone, this is how it was in the end. A height of 0 means that it never happened. All fields but the collateral are `null` for a node that was started and not heard of since then.

## `GET /api/v1/search?q=`

What a text may refer to, as a plain list with up to 20 entries. An empty list means that nothing was found.

```ts
{ type: "block" | "tx" | "address" | "node"; id: string }[]
```

It takes the height or the hash of a block, a transaction ID, an address, the collateral of a node (`txid:vout` or only the transaction ID), and the IP address of a node with or without its port. The `id` is what the other endpoints take.
