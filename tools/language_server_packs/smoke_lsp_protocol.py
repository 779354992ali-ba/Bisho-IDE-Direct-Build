#!/usr/bin/env python3
"""Exercise real Language Server Protocol startup and shutdown for a packaged server."""
import argparse
import json
import subprocess
import sys
from pathlib import Path


def frame(message):
    payload = json.dumps(message, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return b"Content-Length: " + str(len(payload)).encode("ascii") + b"\r\n\r\n" + payload


def parse_frames(data):
    messages = []
    while data:
        marker = data.find(b"\r\n\r\n")
        if marker < 0:
            raise ValueError("incomplete LSP header")
        header = data[:marker].decode("ascii", errors="strict")
        lengths = [line.split(":", 1)[1].strip() for line in header.split("\r\n")
                   if line.lower().startswith("content-length:")]
        if len(lengths) != 1:
            raise ValueError("missing or duplicate Content-Length")
        length = int(lengths[0])
        start = marker + 4
        end = start + length
        if length < 0 or end > len(data):
            raise ValueError("incomplete LSP payload")
        messages.append(json.loads(data[start:end].decode("utf-8")))
        data = data[end:]
    return messages


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--server", required=True)
    parser.add_argument("--arg", action="append", default=[])
    args = parser.parse_args()
    server = Path(args.server)
    if not server.is_file():
        raise SystemExit(f"server executable is missing: {server}")
    if not server.stat().st_mode & 0o111:
        raise SystemExit(f"server executable is not executable: {server}")

    root = Path("/tmp/bisho-lsp-protocol-smoke")
    root.mkdir(parents=True, exist_ok=True)
    uri = root.as_uri()
    initialize = {
        "jsonrpc": "2.0", "id": 1, "method": "initialize",
        "params": {
            "processId": None, "rootUri": uri,
            "clientInfo": {"name": "Bisho-LSP-package-smoke", "version": "1"},
            "capabilities": {
                "workspace": {"applyEdit": True, "workspaceFolders": True},
                "textDocument": {
                    "completion": {"completionItem": {"snippetSupport": False}},
                    "publishDiagnostics": {"relatedInformation": True},
                    "documentFormatting": {"dynamicRegistration": False},
                },
            },
            "workspaceFolders": [{"uri": uri, "name": "bisho-smoke"}],
        },
    }
    initialized = {"jsonrpc": "2.0", "method": "initialized", "params": {}}
    did_open = {
        "jsonrpc": "2.0", "method": "textDocument/didOpen",
        "params": {"textDocument": {
            "uri": (root / "smoke.txt").as_uri(),
            "languageId": "plaintext", "version": 1, "text": "Bisho LSP smoke test\n",
        }},
    }
    shutdown = {"jsonrpc": "2.0", "id": 2, "method": "shutdown", "params": None}
    exit_notification = {"jsonrpc": "2.0", "method": "exit", "params": None}
    payload = b"".join(frame(item) for item in
                       (initialize, initialized, did_open, shutdown, exit_notification))
    command = [str(server), *args.arg]
    try:
        result = subprocess.run(command, input=payload, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE, timeout=45, check=False)
    except subprocess.TimeoutExpired:
        raise SystemExit(f"LSP protocol smoke timed out: {command}")
    if result.returncode != 0:
        sys.stderr.write(result.stderr.decode("utf-8", errors="replace")[-6000:])
        raise SystemExit(f"LSP server exited with status {result.returncode}: {command}")
    try:
        messages = parse_frames(result.stdout)
    except Exception as error:
        sys.stderr.write(result.stderr.decode("utf-8", errors="replace")[-6000:])
        raise SystemExit(f"invalid LSP response framing: {error}")
    by_id = {message.get("id"): message for message in messages if "id" in message}
    for request_id in (1, 2):
        response = by_id.get(request_id)
        if response is None:
            sys.stderr.write(result.stderr.decode("utf-8", errors="replace")[-6000:])
            raise SystemExit(f"LSP server did not answer request id {request_id}")
        if "error" in response:
            raise SystemExit(f"LSP request {request_id} failed: {response['error']}")
    capabilities = by_id[1].get("result", {}).get("capabilities")
    if not isinstance(capabilities, dict):
        raise SystemExit("initialize response omitted server capabilities")
    print(f"LSP_PROTOCOL_OK {server.name}: initialize + didOpen + shutdown")


if __name__ == "__main__":
    main()
