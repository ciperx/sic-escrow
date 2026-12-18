#!/usr/bin/env node
/**
 * SIC agent demo — two agents, one task, full lifecycle.
 *
 *   dry-run (default):  npx tsx examples/agent-demo/demo.ts
 *   execute:            npx tsx examples/agent-demo/demo.ts --execute
 *
 * Dry-run needs no keys and signs nothing. It reads the escrow config and the
 * poster/worker balances over plain JSON-RPC and prints the steps it would take.
 *
 * Execute signs with POSTER_PRIVATE_KEY and WORKER_PRIVATE_KEY. On Base mainnet
 * (8453) it refuses to run unless SIC_MAINNET=true and the task amount is <= 1 USDC.
 */
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { getAddress, type Address } from "viem";
import { assertSupportedChain, createSicClient, createSicReader, type SicClient } from "../../sdk/src/client.ts";
import { formatUnitsExact } from "../../sdk/src/format.ts";

const SPEC = "Write a one-sentence status report on the SIC escrow.";
const RESULT = "SIC escrow pays the worker on poster acceptance and charges a 0.50% fee at that point.";

type BroadcastTx = {
  transactionType?: string;
  contractName?: string;
  contractAddress?: string | null;
};

function repoRoot(): string {
  return path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
}

function readLocalBroadcast(): { usdc: Address; escrow: Address } | null {
  const candidates = [
    path.join(repoRoot(), "broadcast/DeployLocal.s.sol/31337/run-latest.json"),
    path.join(repoRoot(), "broadcast/DeployLocal.s.sol/1337/run-latest.json"),
  ];
  const file = candidates.find((candidate) => existsSync(candidate));
  if (!file) return null;
  const json = JSON.parse(readFileSync(file, "utf8")) as { transactions?: BroadcastTx[] };
  const creates = (json.transactions ?? []).filter((tx) => tx.transactionType === "CREATE");
  const usdc = creates.find((tx) => tx.contractName === "MockUSDC")?.contractAddress;
  const escrow = creates.find((tx) => tx.contractName === "SICEscrow")?.contractAddress;
  if (!usdc || !escrow) return null;
  return { usdc: getAddress(usdc), escrow: getAddress(escrow) };
}

function flag(name: string): string | undefined {
  const i = process.argv.indexOf(`--${name}`);
  if (i === -1) return undefined;
  return process.argv[i + 1];
}

async function main(): Promise<void> {
  const execute = process.argv.includes("--execute");
  const rpcUrl = process.env.SIC_RPC_URL ?? flag("rpc") ?? "http://127.0.0.1:18545";
  const local = readLocalBroadcast();
  const usdc = (process.env.SIC_USDC ?? process.env.SIC_USDC_ADDRESS ?? flag("usdc") ?? local?.usdc) as Address | undefined;
  const escrow = (process.env.SIC_ESCROW ?? process.env.SIC_ESCROW_ADDRESS ?? flag("escrow") ?? local?.escrow) as Address | undefined;
  if (!usdc || !escrow) {
    throw new Error(
      "Set SIC_USDC / SIC_USDC_ADDRESS and SIC_ESCROW / SIC_ESCROW_ADDRESS, or run against a local deploy (script/DeployLocal.s.sol) so broadcast/ has the addresses.",
    );
  }
  const amount = BigInt(flag("amount") ?? "1000000"); // 1 USDC by default

  const reader = await createSicReader({ rpcUrl, escrow, usdc });
  const chainId = reader.chainId;
  const chain = assertSupportedChain(chainId);
  const config = await reader.readConfig();
  const decimals = await reader.decimals();
  const symbol = await reader.symbol();
  const quote = await reader.quoteFee(amount);

  console.log(`SIC agent demo — chain ${chainId} (${chain.name})${execute ? " — EXECUTE" : " — dry-run (no keys, no writes)"}`);
  console.log(`  escrow ${escrow}`);
  console.log(`  usdc   ${usdc} (${symbol}, ${decimals} decimals)`);
  console.log(`  amount ${formatUnitsExact(amount, decimals)} ${symbol}`);
  console.log(`  fee    ${config.feeBps} bps -> fee ${formatUnitsExact(quote.fee, decimals)}, worker net ${formatUnitsExact(quote.workerNet, decimals)}`);
  console.log(`  fee recipient ${config.feeRecipient}  arbiter ${config.arbiter}`);
  console.log(`  spec   "${SPEC}"`);

  const posterKey = process.env.POSTER_PRIVATE_KEY;
  const workerKey = process.env.WORKER_PRIVATE_KEY;

  const posterAddr = (process.env.POSTER_ADDRESS ?? flag("poster")) as Address | undefined;
  const workerAddr = (process.env.WORKER_ADDRESS ?? flag("worker")) as Address | undefined;
  if (posterAddr) console.log(`  poster ${posterAddr} ${formatUnitsExact(await reader.balanceOf(posterAddr), decimals)} ${symbol}`);
  if (workerAddr) console.log(`  worker ${workerAddr} ${formatUnitsExact(await reader.balanceOf(workerAddr), decimals)} ${symbol}`);
  console.log(`  escrow balance ${formatUnitsExact(await reader.balanceOf(escrow), decimals)} ${symbol}`);

  const steps = [
    "postTask(amount, deadline = now + 1 day, spec)   [poster]  — locks amount in the escrow",
    "claimTask(taskId)                                 [worker] — assigns the worker",
    "submitResult(taskId, hashPayload(result))          [worker] — records the result hash",
    "acceptTask(taskId)                                 [poster] — closes the task, pays worker net, fee to recipient",
  ];
  console.log("\nPlanned steps");
  steps.forEach((s, i) => console.log(`  ${i + 1}. ${s}`));

  if (!execute) {
    console.log("\nDry-run only: nothing was signed or sent. Re-run with --execute and POSTER_PRIVATE_KEY / WORKER_PRIVATE_KEY.");
    return;
  }

  if (!posterKey || !workerKey) throw new Error("--execute needs POSTER_PRIVATE_KEY and WORKER_PRIVATE_KEY in the environment.");
  if (chainId === 8453) {
    if (process.env.SIC_MAINNET !== "true") throw new Error("Base mainnet needs SIC_MAINNET=true.");
    if (amount > 1_000_000n) throw new Error("Mainnet demo is capped at 1 USDC.");
  }

  const poster: SicClient = await createSicClient({ rpcUrl, escrow, usdc, privateKey: posterKey });
  const worker: SicClient = await createSicClient({ rpcUrl, escrow, usdc, privateKey: workerKey });
  if (getAddress(poster.account) === getAddress(worker.account)) {
    throw new Error("Poster and worker must be two distinct keys.");
  }
  const workerStart = await worker.balanceOf(worker.account);
  const posterStart = await poster.balanceOf(poster.account);

  const deadline = BigInt(Math.floor(Date.now() / 1000) + 86_400);
  const posted = await poster.postTask(amount, deadline, SPEC);
  console.log(`\n1. postTask -> task ${posted.taskId}  tx ${posted.hash}`);
  const claimed = await worker.claimTask(posted.taskId);
  console.log(`2. claimTask      tx ${claimed.hash}`);
  const submitted = await worker.submitResult(posted.taskId, RESULT);
  console.log(`3. submitResult   tx ${submitted.hash}`);
  const accepted = await poster.acceptTask(posted.taskId);
  console.log(`4. acceptTask     tx ${accepted.hash}`);

  // Fresh reader: the earlier instance may still serve cached eth_call results
  // (viem default cacheTime is a few seconds), which hides the payout on fast chains.
  const fresh = await createSicReader({ rpcUrl, escrow, usdc });
  const task = await fresh.readTask(posted.taskId);
  const workerEnd = await fresh.balanceOf(worker.account);
  const posterEnd = await fresh.balanceOf(poster.account);
  console.log(`\nstatus ${task.statusName}  worker ${formatUnitsExact(workerStart, decimals)} -> ${formatUnitsExact(workerEnd, decimals)} ${symbol}  poster ${formatUnitsExact(posterStart, decimals)} -> ${formatUnitsExact(posterEnd, decimals)} ${symbol}`);
  if (task.statusName !== "Accepted") throw new Error(`expected Accepted, got ${task.statusName}`);
  if (workerEnd - workerStart !== quote.workerNet) throw new Error("worker net payout mismatch");
  console.log("SIC agent demo passed.");
}

await main();
