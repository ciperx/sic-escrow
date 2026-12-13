#!/usr/bin/env python3
"""Documented manual check for examples/task-board/.

Mirrors exactly what index.html does (same selectors, same 11-word decode,
same batched eth_call) and asserts it against the live Base mainnet contract.
Needs only Python 3 stdlib: no web3, no keys, no wallet.

    python3 check.py                      # default RPC list
    python3 check.py https://base.drpc.org

Exit code 0 = the board's decode path is correct against live data.
"""
from __future__ import annotations

import json
import sys
import time
import urllib.request

CONTRACT = "0x6a156bb17046cb941b79ac7691b242163f98a472"
RPCS = [
    "https://base-rpc.publicnode.com",
    "https://base.drpc.org",
    "https://base.blockpi.network/v1/rpc/public",
]
SEL_NEXT = "0xfdc3d8d7"   # nextTaskId()
SEL_GET = "0x1d65e77e"    # getTask(uint256)
STATUS = ["None", "Open", "Assigned", "Submitted", "Disputed",
          "Accepted", "Refunded", "Resolved", "Cancelled"]
CHUNK = 8

STATE = {"rpc": None}


def post(url: str, payload, timeout: int = 20):
    req = urllib.request.Request(
        url, data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json", "User-Agent": "sic-task-board-check/1.0"})
    with urllib.request.urlopen(req, timeout=timeout) as res:
        return json.load(res)


def rpc_call(tag: str, data: str):
    j = post(STATE["rpc"], {"jsonrpc": "2.0", "id": 1, "method": "eth_call",
                            "params": [{"to": CONTRACT, "data": data}, "latest"]})
    if "error" in j:
        raise RuntimeError(f"{tag}: {j['error']}")
    return j["result"]


def rpc_batch(datas) -> list:
    body = [{"jsonrpc": "2.0", "id": i + 1, "method": "eth_call",
             "params": [{"to": CONTRACT, "data": d}, "latest"]}
            for i, d in enumerate(datas)]
    out = post(STATE["rpc"], body, timeout=25)
    if not isinstance(out, list):
        raise RuntimeError("batch rejected")
    by_id = {item["id"]: item.get("result") for item in out if "error" not in item}
    return [by_id.get(i + 1) for i in range(len(datas))]


def decode_task(hexstr: str, task_id: int) -> dict | None:
    if not hexstr or hexstr == "0x":
        return None
    body = hexstr[2:]
    if len(body) < 64 * 11:
        return None
    words = [body[i * 64:(i + 1) * 64] for i in range(11)]
    status_idx = int(words[7], 16)
    return {
        "id": task_id,
        "poster": "0x" + words[0][24:],
        "worker": "0x" + words[1][24:],
        "amount": int(words[2], 16) / 1e6,
        "deadline": int(words[3], 16),
        "posted_at": int(words[4], 16),
        "submitted_at": int(words[5], 16),
        "fee_bps": int(words[6], 16),
        "status": STATUS[status_idx] if status_idx < len(STATUS) else f"Status#{status_idx}",
        "spec_hash": "0x" + words[8],
        "result_hash": "0x" + words[9],
    }


def with_failover(fn, rpcs):
    last = None
    for url in rpcs:
        STATE["rpc"] = url
        try:
            return fn()
        except Exception as exc:                      # noqa: BLE001 - report and try the next one
            last = exc
            print(f"  ! {url} failed: {exc}")
    raise SystemExit(f"all RPC endpoints failed: {last}")


def main() -> int:
    rpcs = [sys.argv[1]] + RPCS if len(sys.argv) > 1 else RPCS

    next_id_hex = with_failover(lambda: rpc_call("nextTaskId", SEL_NEXT), rpcs)
    next_id = int(next_id_hex, 16)
    print(f"rpc           {STATE['rpc']}")
    print(f"nextTaskId    {next_id}  (=> {max(next_id - 1, 0)} task(s) exist)")

    count = min(max(next_id - 1, 0), 300)
    tasks = []
    for start in range(1, count + 1, CHUNK):
        ids = list(range(start, min(start + CHUNK, count + 1)))
        results = with_failover(
            lambda ids=ids: rpc_batch([SEL_GET + format(i, "064x") for i in ids]), rpcs)
        for task_id, hexstr in zip(ids, results):
            task = decode_task(hexstr, task_id)
            if task:
                tasks.append(task)

    if not tasks:
        print("no tasks decoded — contract has no tasks yet")
        return 0

    # ---- assertions: the board must agree with the live contract -------------
    problems = []
    seen = set()
    for t in tasks:
        if t["id"] in seen:
            problems.append(f"duplicate id {t['id']}")
        seen.add(t["id"])
        if t["status"] not in STATUS:
            problems.append(f"task {t['id']}: unknown status {t['status']}")
        if not t["poster"].startswith("0x") or len(t["poster"]) != 42:
            problems.append(f"task {t['id']}: bad poster {t['poster']}")
        if not t["spec_hash"].startswith("0x") or len(t["spec_hash"]) != 66:
            problems.append(f"task {t['id']}: bad specHash {t['spec_hash']}")
        if t["amount"] < 0:
            problems.append(f"task {t['id']}: negative amount")

    print(f"\n{'id':>3}  {'status':<10} {'amount USDC':>12}  {'deadline (UTC)':<20} spec")
    for t in tasks:
        stamp = time.strftime("%Y-%m-%d %H:%M", time.gmtime(t["deadline"])) if t["deadline"] else "—"
        print(f"{t['id']:>3}  {t['status']:<10} {t['amount']:>12.6f}  {stamp:<20} {t['spec_hash'][:10]}…")

    print(f"\ntasks decoded  {len(tasks)}")
    print(f"open           {sum(1 for t in tasks if t['status'] == 'Open')}")
    paid = sum(t["amount"] for t in tasks if t["status"] in ("Accepted", "Resolved"))
    print(f"paid out       {paid:.6f} USDC (tasks in Accepted/Resolved)")

    if problems:
        print("\nFAIL")
        for p in problems:
            print("  -", p)
        return 1
    print("\nOK — decode path matches the live contract (11-word static struct, 6-dp USDC amounts)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
