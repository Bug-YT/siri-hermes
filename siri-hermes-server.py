#!/usr/bin/env python3
"""Tiny localhost HTTP bridge: Siri Shortcut -> Hermes Agent.

Only 127.0.0.1 is bound, every /ask request needs a bearer token, and no
query or answer is logged. Python stdlib only; POSIX-sh setup installs it.
"""

import argparse
import hmac
import json
import os
import re
import shutil
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
MAX_BODY = 1_000_000
MAX_QUERY = 4000


def load_config(path):
    config = {"PORT": "8765", "TOKEN": "", "TIMEOUT": "240", "HERMES_BIN": ""}
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            config[key.strip().upper()] = value.strip()
    if not config["TOKEN"]:
        raise SystemExit("config has no TOKEN")
    return config


def find_hermes(config):
    candidate = config.get("HERMES_BIN", "")
    if candidate:
        return candidate
    found = shutil.which("hermes")
    if found:
        return found
    home = config.get("HERMES_HOME") or os.path.expanduser("~/.hermes")
    for relative in (
        "hermes-agent/.hermes/bin/hermes",
        "bin/hermes",
    ):
        candidate = os.path.join(home, relative)
        if os.access(candidate, os.X_OK):
            return candidate
    for candidate in (
        os.path.expanduser("~/.local/bin/hermes"),
        "/opt/homebrew/bin/hermes",
        "/usr/local/bin/hermes",
    ):
        if os.access(candidate, os.X_OK):
            return candidate
    return ""


def ask_hermes(query, config):
    hermes = find_hermes(config)
    if not hermes:
        return "", "hermes executable not found"
    home = config.get("HERMES_HOME") or os.path.expanduser("~")
    env = os.environ.copy()
    env["PATH"] = os.pathsep.join(
        [
            env.get("PATH", ""),
            os.path.expanduser("~/.local/bin"),
            os.path.expanduser("~/.hermes/hermes-agent/.hermes/bin"),
            "/opt/homebrew/bin",
            "/usr/local/bin",
        ]
    )
    try:
        timeout = int(config.get("TIMEOUT", "240"))
    except ValueError:
        timeout = 240
    try:
        result = subprocess.run(
            [hermes, "chat", "--in", home, "-q", query, "--oneshot", "-Q", "--format", "text"],
            cwd=home,
            env=env,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return "", "hermes timed out after %d seconds" % timeout
    except OSError as exc:
        return "", "could not start hermes: %s" % exc
    answer = ANSI.sub("", result.stdout + result.stderr).replace("\r", "").strip()
    if result.returncode != 0:
        return answer or "", "hermes exited with status %d" % result.returncode
    return answer, ""


def make_handler(config):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            pass  # never log questions or answers

        def reply(self, status, payload):
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            if self.path.split("?", 1)[0] == "/health":
                self.reply(200, {"ok": True, "service": "siri-hermes"})
            else:
                self.reply(404, {"ok": False, "answer": "Unknown endpoint."})

        def do_POST(self):
            if self.path.split("?", 1)[0] != "/ask":
                self.reply(404, {"ok": False, "answer": "Unknown endpoint."})
                return
            auth = self.headers.get("Authorization", "")
            expected = "Bearer " + config["TOKEN"]
            if not hmac.compare_digest(auth, expected):
                self.reply(401, {"ok": False, "answer": "Token ungültig."})
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                length = -1
            if length < 0 or length > MAX_BODY:
                self.reply(413, {"ok": False, "answer": "Request zu gross."})
                return
            raw = self.rfile.read(length)
            try:
                data = json.loads(raw.decode("utf-8"))
                query = data.get("query") or data.get("text") or ""
            except (UnicodeDecodeError, json.JSONDecodeError, AttributeError):
                query = raw.decode("utf-8", "replace").strip()
            query = " ".join(query.split())
            if not query:
                self.reply(400, {"ok": False, "answer": "Keine Frage erhalten."})
                return
            if len(query) > MAX_QUERY:
                self.reply(413, {"ok": False, "answer": "Frage zu lang."})
                return
            answer, error = ask_hermes(query, config)
            if error:
                self.reply(200, {"ok": False, "answer": error + (" " + answer if answer else "")})
            else:
                self.reply(200, {"ok": True, "answer": answer})

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", required=True, help="path to config file")
    parser.add_argument("--host", default="127.0.0.1", help="bind address (localhost only by default)")
    parser.add_argument("--port", type=int, default=0, help="override PORT from config")
    args = parser.parse_args()

    config = load_config(args.config)
    config["HERMES_HOME"] = os.environ.get("HERMES_HOME") or os.path.expanduser("~/.hermes")
    port = args.port or int(config.get("PORT", "8765"))
    server = ThreadingHTTPServer((args.host, port), make_handler(config))
    server.serve_forever()


if __name__ == "__main__":
    main()
