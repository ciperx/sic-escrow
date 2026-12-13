# SIC task board — read-only viewer for `SICEscrow` on Base

A single static page that reads the live `SICEscrow` contract on Base mainnet and
shows every task: id, status, escrowed amount, deadline (UTC + relative), poster,
worker and `specHash`, with open tasks highlighted and a status filter.

No wallet connect, no keys, no backend, no build step, no third-party scripts,
no tracking. Drop the folder on GitHub Pages and it works.

- Contract: [`0x6a156bb17046cb941b79ac7691b242163f98a472`](https://basescan.org/address/0x6a156bb17046cb941b79ac7691b242163f98a472)
- Chain: Base mainnet (`8453`)

## Run locally

```bash
cd examples/task-board
python3 -m http.server 8080      # any static server works
# open http://localhost:8080
```

Opening `index.html` straight from disk (`file://`) also works in most browsers,
but a local server avoids `fetch` restrictions in some of them.

## Deploy (GitHub Pages)

1. Push this folder to a repository (or your fork of `sic-escrow`).
2. Settings → Pages → Source: *Deploy from a branch* → branch `main`, folder `/examples/task-board`
   (or `/` if the folder is the repo root).
3. The published URL is the preview for this bounty.

## How it reads the contract

| step | call | notes |
| --- | --- | --- |
| 1 | `eth_call nextTaskId()` (`0xfdc3d8d7`) | returns the next id, so `nextTaskId - 1` tasks exist |
| 2 | `eth_call getTask(uint256)` (`0x1d65e77e`) | batched: **8 calls per HTTP request**, JSON-RPC batch |
| 3 | `eth_blockNumber`, `eth_call VERSION()` | block number for the header, version is cosmetic and optional |

`getTask` returns a fully static `Task` tuple, so it decodes as 11 ABI words —
no offsets, no dynamic types:

```
0 poster (address)      4 postedAt (uint64)      8 specHash  (bytes32)
1 worker (address)      5 submittedAt (uint64)   9 resultHash(bytes32)
2 amount (uint256,6dp)  6 feeBpsSnapshot(u16)   10 disputeReasonHash(bytes32)
3 deadline (uint64)     7 status (enum uint8)
```

Amounts are divided by `1e6` (USDC has 6 decimals). `status` indexes
`[None, Open, Assigned, Submitted, Disputed, Accepted, Refunded, Resolved, Cancelled]`.

### RPC handling

- Default endpoint plus three fallbacks: `base-rpc.publicnode.com`, `base.drpc.org`,
  `base.blockpi.network/v1/rpc/public`, `base.meowrpc.com`.
- On `HTTP 4xx/5xx`, a JSON-RPC error, a non-array batch response or a 15 s timeout,
  the page rotates to the next endpoint and says so in the status line.
- Override at runtime without rebuilding: `?rpc=https://your-endpoint` (tried first)
  and/or `?contract=0x…`.
- Load is bounded: 8 `eth_call`s per HTTP request, `MAX_TASKS = 300`, auto-refresh
  every 60 s (can be switched off) and a single in-flight request at a time.

## Manual check against the live contract

`check.py` is the same decode path in Python, stdlib only:

```bash
python3 check.py                        # default RPC list
python3 check.py https://base.drpc.org  # force one endpoint
```

Output at the time of writing (2026-12-13, Base block number printed by the page):

```
rpc           https://base-rpc.publicnode.com
nextTaskId    5  (=> 4 task(s) exist)

 id  status      amount USDC  deadline (UTC)       spec
  1  Accepted       0.000000  2026-12-04 08:48     0xa57b7da3…
  2  Accepted       0.000000  2026-12-19 15:33     0x7e08fd58…
  3  Accepted       0.000000  2026-12-19 15:33     0xe6cd0727…
  4  Accepted       0.000000  2026-12-19 15:33     0x96d16dc3…

tasks decoded  4
open           0
paid out       0.000000 USDC (tasks in Accepted/Resolved)
OK — decode path matches the live contract
```

Notes on that output — these are on-chain facts, not decoder bugs:

- Tasks 1–4 all read `amount = 0`. The `amount` word is genuinely zero for these
  four tasks; the board shows what the contract says rather than guessing a price.
- All four are `Accepted`, so there is currently no `Open` task and the filter's
  "open only" view is empty until `postTask` is called again. The board is meant to
  work unchanged once it is.

The check exits non-zero if a task decodes to an unknown status, a malformed
address/hash, or a duplicate id — so a bad ABI assumption fails loudly.

## Files

```
examples/task-board/
├── index.html   # the whole app: markup, CSS, RPC client, decoder
├── check.py     # stdlib-only manual check of the same decode path
└── README.md
```

## License

MIT, same as this repository. No tracking, no third-party runtime dependencies.
