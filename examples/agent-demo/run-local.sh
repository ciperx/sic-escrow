#!/usr/bin/env bash
# Local run: Anvil + DeployLocal.s.sol + examples/agent-demo/demo.ts --execute
# Uses the public Foundry development keys (Anvil #3 poster, #4 worker) — no value.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

if [[ -d "${HOME}/.foundry/bin" ]]; then
  export PATH="${HOME}/.foundry/bin:${PATH}"
fi

PORT="${SIC_DEMO_PORT:-18545}"
RPC="http://127.0.0.1:${PORT}"
DEPLOYER_KEY="0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80" # Anvil #0, public

if timeout 1 bash -c "echo >/dev/tcp/127.0.0.1/${PORT}" 2>/dev/null; then
  echo "Port ${PORT} is already in use (set SIC_DEMO_PORT to another port)." >&2
  exit 1
fi

ANVIL_PID=""
cleanup() {
  if [[ -n "${ANVIL_PID}" ]] && kill -0 "${ANVIL_PID}" 2>/dev/null; then
    kill "${ANVIL_PID}" 2>/dev/null || true
    wait "${ANVIL_PID}" 2>/dev/null || true
  fi
}
trap cleanup EXIT

anvil --host 127.0.0.1 --port "${PORT}" --chain-id 31337 --silent > /tmp/sic-agent-demo-anvil.log 2>&1 &
ANVIL_PID=$!

for _ in $(seq 1 50); do
  cast chain-id --rpc-url "${RPC}" >/dev/null 2>&1 && break
  sleep 0.1
done

PRIVATE_KEY="${DEPLOYER_KEY}" forge script script/DeployLocal.s.sol:DeployLocal \
  --rpc-url "${RPC}" --broadcast --non-interactive >/dev/null

if [[ ! -d sdk/node_modules ]]; then
  npm install --prefix sdk --no-fund --no-audit >/dev/null
fi

export SIC_RPC_URL="${RPC}"
export POSTER_PRIVATE_KEY="0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6"
export WORKER_PRIVATE_KEY="0x47e179ec197488593b187f80a00eb0da91f1b9d0b13f8733639f19c30a34926a"

export POSTER_ADDRESS="0x90F79bf6EB2c4f870365E785982E1f101E93b906"
export WORKER_ADDRESS="0x15d34AAf54267DB7D7c367839AAf71A00a2C6A65"

cd sdk
npx tsx ../examples/agent-demo/demo.ts --execute "$@"
