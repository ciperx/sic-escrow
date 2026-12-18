# agent-demo — two agents, one SIC task

A minimal runnable example: one poster key, one worker key, one USDC task through
`postTask → claimTask → submitResult → acceptTask`, printing every tx hash and the
resulting balances.

## One command (local Anvil)

```bash
bash examples/agent-demo/run-local.sh
```

That starts Anvil on `127.0.0.1:18545`, deploys `MockUSDC` + `SICEscrow`
(`script/DeployLocal.s.sol`), then runs the demo with `--execute` against the local
chain using the public Foundry dev keys (Anvil #3 poster, #4 worker — no value).

## Dry-run by default

```bash
npx tsx examples/agent-demo/demo.ts            # prints config, fee quote, planned steps
npx tsx examples/agent-demo/demo.ts --execute  # signs and sends (needs keys)
```

Dry-run reads the escrow over plain JSON-RPC and signs nothing; it needs no keys.
Flags: `--amount <atomic units>` (default `1000000` = 1 USDC), `--rpc <url>`,
`--usdc <addr>`, `--escrow <addr>`, `--poster <addr>`, `--worker <addr>` (addresses
only, for the balance lines). Environment: `SIC_RPC_URL`, `SIC_USDC`,
`SIC_ESCROW`, `POSTER_PRIVATE_KEY`, `WORKER_PRIVATE_KEY`, `POSTER_ADDRESS`,
`WORKER_ADDRESS`.

## Safety

- Keys come from the environment only; the script prints addresses, never keys.
- `--execute` requires two distinct keys and refuses if poster == worker.
- Base mainnet (8453) is refused unless `SIC_MAINNET=true`, and the amount is capped
  at 1 USDC there. Everything else (local Anvil, Base Sepolia) needs no opt-in.
- Mainnet round trip: fund the poster key yourself, run
  `SIC_MAINNET=true POSTER_PRIVATE_KEY=… WORKER_PRIVATE_KEY=… npx tsx examples/agent-demo/demo.ts --execute`
  and keep the four printed tx hashes as the transcript.

## What each step does on-chain

| step | caller | effect |
| --- | --- | --- |
| `postTask(amount, deadline, spec)` | poster | pulls `amount` USDC into the escrow, creates the task, snapshots `feeBps` |
| `claimTask(taskId)` | worker | assigns the worker to the task |
| `submitResult(taskId, hashPayload(result))` | worker | records `keccak256(result)` on the task |
| `acceptTask(taskId)` | poster | closes the task: worker gets `amount − fee`, fee recipient gets the fee, escrow back to 0 for that task |

MIT, same as the repository.
