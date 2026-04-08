#!/usr/bin/env bash

set -euo pipefail

NODE_BIN="${NODE_BIN:-reef-node}"
VALIDATOR_BASE_PATH="${VALIDATOR_BASE_PATH:-/tmp/validator1}"
NODE_KEY_FILE="${NODE_KEY_FILE:-/tmp/validator_node_key.txt}"
CHAIN_FILE="${CHAIN_FILE:-/tmp/local-chain-spec-raw.json}"
PEER_ID_FILE="${PEER_ID_FILE:-/tmp/bootnode_peer_id.txt}"
BOOTNODE_P2P_PORT="${BOOTNODE_P2P_PORT:-30335}"

for var in SPEC_URL BOOTNODE_NODE_KEY BOOTNODE_IP V1SEED VALIDATOR_NAME P2P_PORT; do
	if [ -z "${!var:-}" ]; then
		echo "Missing required environment variable: $var" >&2
		exit 1
	fi
done

wget -q -O "$CHAIN_FILE" "$SPEC_URL" || {
	echo "Failed to download spec from $SPEC_URL" >&2
	exit 1
}

wget -q -O "$PEER_ID_FILE" "$BOOTNODE_NODE_KEY" || {
	echo "Failed to download bootnode peer id from $BOOTNODE_NODE_KEY" >&2
	exit 1
}

BOOTNODE_PEER_ID=$(tr -d '\r\n' < "$PEER_ID_FILE")
if [ -z "$BOOTNODE_PEER_ID" ]; then
	echo "Bootnode peer id file is empty" >&2
	exit 1
fi

BOOTNODE_MULTIADDR="/ip4/$BOOTNODE_IP/tcp/$BOOTNODE_P2P_PORT/p2p/$BOOTNODE_PEER_ID"

mkdir -p "$VALIDATOR_BASE_PATH"
chmod 700 "$VALIDATOR_BASE_PATH"

"$NODE_BIN" key insert --base-path "$VALIDATOR_BASE_PATH" --chain "$CHAIN_FILE" \
	--scheme Sr25519 --suri "$V1SEED//babe" --key-type babe
"$NODE_BIN" key insert --base-path "$VALIDATOR_BASE_PATH" --chain "$CHAIN_FILE" \
	--scheme Ed25519 --suri "$V1SEED//grandpa" --key-type gran
"$NODE_BIN" key insert --base-path "$VALIDATOR_BASE_PATH" --chain "$CHAIN_FILE" \
	--scheme Sr25519 --suri "$V1SEED//im_online" --key-type imon
"$NODE_BIN" key insert --base-path "$VALIDATOR_BASE_PATH" --chain "$CHAIN_FILE" \
	--scheme Sr25519 --suri "$V1SEED//authority_discovery" --key-type audi

"$NODE_BIN" key generate-node-key --chain local > "$NODE_KEY_FILE"
chmod 600 "$NODE_KEY_FILE"

exec "$NODE_BIN" \
	--base-path "$VALIDATOR_BASE_PATH" \
	--chain "$CHAIN_FILE" \
	--port "$P2P_PORT" \
	--node-key-file "$NODE_KEY_FILE" \
	--bootnodes "$BOOTNODE_MULTIADDR" \
	--validator \
	--name "$VALIDATOR_NAME" \
	--no-telemetry
