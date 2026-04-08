#!/usr/bin/env bash

set -euo pipefail

NODE_BIN="${NODE_BIN:-reef-node}"
REVIVE_BIN="${REVIVE_BIN:-eth-rpc}"
OUTPUT_DIR="${OUTPUT_DIR:-/workspace/download}"
SPEC_FILE="${SPEC_FILE:-/tmp/local-chain-spec-raw.json}"
SPEC_HTTP_PORT="${SPEC_HTTP_PORT:-8001}"
ETH_RPC_PORT="${ETH_RPC_PORT:-8545}"
RPC_NODE_P2P_PORT="${RPC_NODE_P2P_PORT:-30337}"
RPC_NODE_WS_PORT="${RPC_NODE_WS_PORT:-9944}"

for var in v1addr v2addr v3addr v1sec v2sec v3sec specgenurl; do
	if [ -z "${!var:-}" ]; then
		echo "Missing required environment variable: $var" >&2
		exit 1
	fi
done

cleanup() {
	kill "${TAIL_PID:-}" 2>/dev/null || true
	if [ "${#PIDS[@]}" -gt 0 ]; then
		kill "${PIDS[@]}" 2>/dev/null || true
	fi
}

insert_keys() {
	local base_path="$1"
	local seed="$2"

	"$NODE_BIN" key insert --base-path "$base_path" --chain "$SPEC_FILE" --scheme Sr25519 --suri "$seed//babe" --key-type babe
	"$NODE_BIN" key insert --base-path "$base_path" --chain "$SPEC_FILE" --scheme Ed25519 --suri "$seed//grandpa" --key-type gran
	"$NODE_BIN" key insert --base-path "$base_path" --chain "$SPEC_FILE" --scheme Sr25519 --suri "$seed//im_online" --key-type imon
	"$NODE_BIN" key insert --base-path "$base_path" --chain "$SPEC_FILE" --scheme Sr25519 --suri "$seed//authority_discovery" --key-type audi
}

start_logged() {
	local log_file="$1"
	shift

	"$@" >"$log_file" 2>&1 &
	PIDS+=("$!")
}

trap cleanup EXIT

rm -rf /tmp/validator1 /tmp/validator2 /tmp/validator3 /tmp/rpc-node /tmp/bootnode /tmp/*.txt "$SPEC_FILE" "$OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR"

RAW_URL=$(curl -fsS \
	"${specgenurl}/generate?v1addr=${v1addr}&v1seed=${v1sec}&v2addr=${v2addr}&v2seed=${v2sec}&v3addr=${v3addr}&v3seed=${v3sec}" \
	| python3 -c 'import json,sys; print(json.load(sys.stdin)["raw_spec_url"])')

for _ in $(seq 1 10); do
	if wget -q -O "$SPEC_FILE" "$RAW_URL"; then
		break
	fi
	sleep 1
done

if [ ! -s "$SPEC_FILE" ]; then
	echo "Failed to download raw spec from ${RAW_URL}" >&2
	exit 1
fi

cp "$SPEC_FILE" "$OUTPUT_DIR/local-chain-spec-raw.json"

"$NODE_BIN" key generate-node-key --chain local > /tmp/bootnode_node_key.txt
"$NODE_BIN" key generate-node-key --chain local > /tmp/v1_node_key.txt
"$NODE_BIN" key generate-node-key --chain local > /tmp/v2_node_key.txt
"$NODE_BIN" key generate-node-key --chain local > /tmp/v3_node_key.txt
"$NODE_BIN" key generate-node-key --chain local > /tmp/rpc_node_key.txt

BOOTNODE_PEER_ID=$("$NODE_BIN" key inspect-node-key --file /tmp/bootnode_node_key.txt 2>/dev/null | tail -n1 | tr -d '\r')
if [ -z "$BOOTNODE_PEER_ID" ]; then
	echo "Failed to derive bootnode peer id" >&2
	exit 1
fi

printf '%s\n' "$BOOTNODE_PEER_ID" > "$OUTPUT_DIR/bootnode_node_key.txt"

insert_keys /tmp/validator1 "$v1sec"
insert_keys /tmp/validator2 "$v2sec"
insert_keys /tmp/validator3 "$v3sec"

python3 -m http.server "$SPEC_HTTP_PORT" --bind 0.0.0.0 --directory "$OUTPUT_DIR" >/tmp/spec-server.log 2>&1 &
PIDS=("$!")

BOOTNODE_MULTIADDR="/ip4/127.0.0.1/tcp/30335/p2p/$BOOTNODE_PEER_ID"

start_logged /tmp/bootnode.log \
	"$NODE_BIN" \
	--base-path /tmp/bootnode \
	--chain "$SPEC_FILE" \
	--port 30335 \
	--node-key-file /tmp/bootnode_node_key.txt \
	--name Bootnode \
	--no-telemetry

start_logged /tmp/validator1.log \
	"$NODE_BIN" \
	--base-path /tmp/validator1 \
	--chain "$SPEC_FILE" \
	--port 30333 \
	--node-key-file /tmp/v1_node_key.txt \
	--bootnodes "$BOOTNODE_MULTIADDR" \
	--validator \
	--name Validator1 \
	--no-telemetry

start_logged /tmp/validator2.log \
	"$NODE_BIN" \
	--base-path /tmp/validator2 \
	--chain "$SPEC_FILE" \
	--port 30334 \
	--node-key-file /tmp/v2_node_key.txt \
	--bootnodes "$BOOTNODE_MULTIADDR" \
	--validator \
	--name Validator2 \
	--no-telemetry

start_logged /tmp/validator3.log \
	"$NODE_BIN" \
	--base-path /tmp/validator3 \
	--chain "$SPEC_FILE" \
	--port 30336 \
	--node-key-file /tmp/v3_node_key.txt \
	--bootnodes "$BOOTNODE_MULTIADDR" \
	--validator \
	--name Validator3 \
	--no-telemetry

start_logged /tmp/rpc-node.log \
	"$NODE_BIN" \
	--base-path /tmp/rpc-node \
	--chain "$SPEC_FILE" \
	--port "$RPC_NODE_P2P_PORT" \
	--node-key-file /tmp/rpc_node_key.txt \
	--bootnodes "$BOOTNODE_MULTIADDR" \
	--rpc-external \
	--rpc-port "$RPC_NODE_WS_PORT" \
	--rpc-cors all \
	--rpc-methods Unsafe \
	--rpc-max-connections 10000 \
	--pruning archive \
	--name rpc-node \
	--no-telemetry

start_logged /tmp/eth-rpc.log \
	"$REVIVE_BIN" \
	--node-rpc-url "ws://127.0.0.1:${RPC_NODE_WS_PORT}" \
	--rpc-port "$ETH_RPC_PORT" \
	--rpc-cors all \
	--rpc-external \
	--rpc-methods Unsafe

tail -F /tmp/spec-server.log /tmp/bootnode.log /tmp/validator1.log /tmp/validator2.log /tmp/validator3.log /tmp/rpc-node.log /tmp/eth-rpc.log &
TAIL_PID=$!

wait -n "${PIDS[@]}"
STATUS=$?
exit "$STATUS"
