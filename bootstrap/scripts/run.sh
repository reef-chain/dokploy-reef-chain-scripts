#!/usr/bin/env bash

set -euo pipefail

NODE_BIN="${NODE_BIN:-reef-node}"
CHAIN_TEMPLATE="${CHAIN_TEMPLATE:-testnet-new}"
OUTPUT_DIR="${OUTPUT_DIR:-/output}"
SPEC_PORT="${PORT:-8000}"
BOOTNODE_P2P_PORT="${P2P_PORT:-30335}"
BOOTNODE_BASE_PATH="${BOOTNODE_BASE_PATH:-/tmp/bootnode}"
BOOTNODE_NODE_KEY_FILE="${BOOTNODE_NODE_KEY_FILE:-/tmp/bootnode_node_key.txt}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

for var in V1_ADDR V1_SEED V2_ADDR V2_SEED V3_ADDR V3_SEED; do
	if [ -z "${!var:-}" ]; then
		echo "Missing required environment variable: $var" >&2
		exit 1
	fi
done

mkdir -p "$OUTPUT_DIR"
chmod -R 777 "$OUTPUT_DIR"

echo "Generating base chain spec from ${CHAIN_TEMPLATE}..."
"$NODE_BIN" build-spec --chain "$CHAIN_TEMPLATE" --disable-default-bootnode > "$OUTPUT_DIR/local-chain-spec.json"

chmod +x "$SCRIPT_DIR/update-spec.sh"
"$SCRIPT_DIR/update-spec.sh" \
	--v1_addr "$V1_ADDR" --v1_sec "$V1_SEED" \
	--v2_addr "$V2_ADDR" --v2_sec "$V2_SEED" \
	--v3_addr "$V3_ADDR" --v3_sec "$V3_SEED" \
	--input "$OUTPUT_DIR/local-chain-spec.json" \
	--output "$OUTPUT_DIR/local-chain-spec-updated.json"

echo "Generating raw chain spec..."
"$NODE_BIN" build-spec \
	--chain "$OUTPUT_DIR/local-chain-spec-updated.json" \
	--disable-default-bootnode \
	--raw > "$OUTPUT_DIR/local-chain-spec-raw.json"

echo "Generating bootnode key..."
"$NODE_BIN" key generate-node-key --chain local > "$BOOTNODE_NODE_KEY_FILE"
BOOTNODE_PEER_ID=$("$NODE_BIN" key inspect-node-key --file "$BOOTNODE_NODE_KEY_FILE" 2>/dev/null | tail -n1 | tr -d '\r')

if [ -z "$BOOTNODE_PEER_ID" ]; then
	echo "Failed to derive bootnode peer id" >&2
	exit 1
fi

printf '%s\n' "$BOOTNODE_PEER_ID" > "$OUTPUT_DIR/bootnode_node_key.txt"
printf '%s\n' "$BOOTNODE_PEER_ID" > "$OUTPUT_DIR/bootnode_peer_id.txt"

echo "Starting spec file server on port ${SPEC_PORT}..."
cd "$OUTPUT_DIR"
python3 -m http.server "$SPEC_PORT" --bind 0.0.0.0 >/tmp/bootnode-spec-server.log 2>&1 &
SPEC_SERVER_PID=$!

cleanup() {
	kill "$SPEC_SERVER_PID" 2>/dev/null || true
}

trap cleanup EXIT

echo "Starting bootnode on port ${BOOTNODE_P2P_PORT}..."
exec "$NODE_BIN" \
	--base-path "$BOOTNODE_BASE_PATH" \
	--chain "$OUTPUT_DIR/local-chain-spec-raw.json" \
	--port "$BOOTNODE_P2P_PORT" \
	--node-key-file "$BOOTNODE_NODE_KEY_FILE" \
	--name Bootnode \
	--no-telemetry
