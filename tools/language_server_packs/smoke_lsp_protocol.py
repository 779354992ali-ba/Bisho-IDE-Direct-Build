#!/usr/bin/env python3
"""Exercise real Language Server Protocol startup and shutdown for a packaged server."""
import argparse
import json
import os
import selectors
import subprocess
import sys
import time
from pathlib import Path


def frame(message):
    payload = json.dumps(message, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return b"Content-Length: " + str(len(payload)).encode("ascii") + b"\r\n\r\n" + payload


class LspReader:
    def __init__(self, stream):
        self.stream = stream
        self.buffer = bytearray()
        self.selector = selectors.DefaultSelector()
        self.selector.register(stream, selectors.EVENT_READ)

    def read_message(self, timeout=30):
        deadline = time.monotonic() + timeout
        while True:
            marker = self.buffer.find(b"\r\n\r\n")
            if marker >= 0:
                header = self.buffer[:marker].decode("ascii", errors="strict")
                lengths = [line.split(":", 1)[1].strip() for line in header.split("\r\n")
                           if line.lower().startswith("content-length:")]
                if len(lengths) != 1:
                    raise RuntimeError("missing or duplicate Content-Length in server response")
                length = int(lengths[0])
                end = marker + 4 + length
                if len(self.buffer) >= end:
                    payload = bytes(self.buffer[marker + 4:end])
                    del self.buffer[:end]
                    return json.loads(payload.decode("utf-8"))
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not self.selector.select(remaining):
                raise TimeoutError("timed out waiting for LSP response")
            chunk = os.read(self.stream.fileno(), 65536)
            if not chunk:
                raise RuntimeError("LSP server closed stdout before replying")
            self.buffer.extend(chunk)

    def response(self, request_id, timeout=45):
        deadline = time.monotonic() + timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError(f"timed out waiting for JSON-RPC response id {request_id}")
            message = self.read_message(remaining)
            # Servers may emit logMessage, diagnostics, progress and other
            # notifications before answering a request. They are not responses.
            if message.get("id") == request_id and ("result" in message or "error" in message):
                return message


def send(process, message):
    process.stdin.write(frame(message))
    process.stdin.flush()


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
    command = [str(server), *args.arg]
    process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, bufsize=0)
    reader = LspReader(process.stdout)
    try:
        send(process, {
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
        })
        initialize_response = reader.response(1)
        if "error" in initialize_response:
            raise RuntimeError(f"initialize request failed: {initialize_response['error']}")
        capabilities = initialize_response.get("result", {}).get("capabilities")
        if not isinstance(capabilities, dict):
            raise RuntimeError("initialize response omitted server capabilities")

        send(process, {"jsonrpc": "2.0", "method": "initialized", "params": {}})
        send(process, {
            "jsonrpc": "2.0", "method": "textDocument/didOpen",
            "params": {"textDocument": {
                "uri": (root / "smoke.txt").as_uri(),
                "languageId": "plaintext", "version": 1, "text": "Bisho LSP smoke test\n",
            }},
        })
        send(process, {"jsonrpc": "2.0", "id": 2, "method": "shutdown", "params": None})
        shutdown_response = reader.response(2)
        if "error" in shutdown_response:
            raise RuntimeError(f"shutdown request failed: {shutdown_response['error']}")
        send(process, {"jsonrpc": "2.0", "method": "exit", "params": None})
        process.stdin.close()
        try:
            return_code = process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            process.kill()
            raise RuntimeError(f"LSP server did not exit after shutdown: {command}")
        if return_code != 0:
            stderr = process.stderr.read().decode("utf-8", errors="replace")[-6000:]
            raise RuntimeError(f"LSP server exited with status {return_code}: {stderr}")
        print(f"LSP_PROTOCOL_OK {server.name}: initialize + didOpen + shutdown")
    except Exception as error:
        if process.poll() is None:
            process.kill()
        process.wait()
        stderr = process.stderr.read().decode("utf-8", errors="replace")[-6000:]
        if stderr:
            sys.stderr.write(stderr)
        raise SystemExit(str(error)) from error
    finally:
        reader.selector.close()


if __name__ == "__main__":
    main()
