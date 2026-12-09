#!/usr/bin/env python3
"""Tiny Ory Kratos registration web hook: rejects users younger than MIN_AGE (default 16).

Kratos calls POST /registration with {"traits": {...}} before saving the identity. We answer
200 to allow it, or 400 with a Kratos "messages" body to block it and show the error on the
birthdate field. Standard library only, so the container needs no build step.
"""
import json
import os
from datetime import date, datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MIN_AGE = int(os.environ.get("MIN_AGE", "16"))


def age_on(born: date, today: date) -> int:
    return today.year - born.year - ((today.month, today.day) < (born.month, born.day))


def check(traits: dict, today: date):
    """Return None if OK, else an error text."""
    raw = (traits or {}).get("birthdate")
    if not raw:
        return "Date of birth is required."
    try:
        born = date.fromisoformat(raw)
    except (TypeError, ValueError):
        return "Date of birth must be a valid date (YYYY-MM-DD)."
    if born > today or born.year < 1900:
        return "Date of birth is not valid."
    if age_on(born, today) < MIN_AGE:
        return f"You must be at least {MIN_AGE} years old to use VeroMaps."
    return None


def block(text: str) -> dict:
    return {
        "messages": [
            {
                "instance_ptr": "#/traits/birthdate",
                "messages": [{"id": 4000001, "text": text, "type": "error", "context": {}}],
            }
        ]
    }


class Handler(BaseHTTPRequestHandler):
    def _send(self, code: int, body: dict):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self._send(200, {"status": "ok", "min_age": MIN_AGE})

    def do_POST(self):
        try:
            length = int(self.headers.get("Content-Length", "0"))
            payload = json.loads(self.rfile.read(length) or b"{}")
        except (ValueError, json.JSONDecodeError):
            return self._send(400, block("Invalid request."))
        error = check(payload.get("traits"), datetime.now(timezone.utc).date())
        if error:
            return self._send(400, block(error))
        self._send(200, {})

    def log_message(self, fmt, *args):  # no traits/PII in logs
        print("age-gate:", fmt % args, flush=True)


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
