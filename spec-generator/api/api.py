import os
import subprocess
import uuid
from flask import Flask, jsonify, request, send_file

app = Flask(__name__)

OUTPUT_DIR = os.getenv("OUTPUT_DIR", "/output")
CHAIN_TEMPLATE = os.getenv("CHAIN_TEMPLATE", "testnet-new")
PORT = int(os.getenv("PORT", "8000"))


def run_command(args, stdout_path=None):
	handle = None
	stdout = subprocess.PIPE
	if stdout_path:
		handle = open(stdout_path, "w", encoding="utf-8")
		stdout = handle
	try:
		result = subprocess.run(
			args,
			check=False,
			stdout=stdout,
			stderr=subprocess.PIPE,
			text=True,
		)
	finally:
		if handle:
			handle.close()
	if result.returncode != 0:
		raise RuntimeError(result.stderr.strip() or "command failed")


@app.route("/generate", methods=["GET"])
def generate():
	required = ["v1addr", "v1seed", "v2addr", "v2seed", "v3addr", "v3seed"]
	for item in required:
		if item not in request.args:
			return jsonify({"error": f"Missing param: {item}"}), 400

	folder_id = str(uuid.uuid4())
	folder_path = os.path.join(OUTPUT_DIR, folder_id)
	os.makedirs(folder_path, exist_ok=True)

	plain_spec = os.path.join(folder_path, "local-chain-spec.json")
	updated_spec = os.path.join(folder_path, "local-chain-spec-updated.json")
	raw_spec = os.path.join(folder_path, "local-chain-spec-raw.json")

	run_command(
		[
			"reef-node",
			"build-spec",
			"--chain",
			CHAIN_TEMPLATE,
			"--disable-default-bootnode",
		],
		stdout_path=plain_spec,
	)

	run_command(
		[
			"/workspace/scripts/update-spec.sh",
			"--v1_addr",
			request.args["v1addr"],
			"--v1_sec",
			request.args["v1seed"],
			"--v2_addr",
			request.args["v2addr"],
			"--v2_sec",
			request.args["v2seed"],
			"--v3_addr",
			request.args["v3addr"],
			"--v3_sec",
			request.args["v3seed"],
			"--input",
			plain_spec,
			"--output",
			updated_spec,
		]
	)

	run_command(
		[
			"reef-node",
			"build-spec",
			"--chain",
			updated_spec,
			"--disable-default-bootnode",
			"--raw",
		],
		stdout_path=raw_spec,
	)

	return jsonify(
		{
			"id": folder_id,
			"raw_spec_url": f"http://{request.host}/download/{folder_id}/local-chain-spec-raw.json",
			"folder": folder_id,
		}
	)


@app.route("/download/<folder>/<filename>", methods=["GET"])
def download(folder, filename):
	path = os.path.join(OUTPUT_DIR, folder, filename)
	if not os.path.exists(path):
		return jsonify({"error": "File not found"}), 404
	return send_file(path, as_attachment=True)


@app.route("/health", methods=["GET"])
def health():
	return jsonify({"status": "ok"})


app.run(host="0.0.0.0", port=PORT)
