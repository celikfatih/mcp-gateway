"""Starts alpaca-mcp-server over Streamable HTTP for the gateway.

Replaces the package CLI for two reasons: the CLI can't add allowed hosts (its DNS-rebinding
guard rejects the gateway's Host "alpaca_mcp" with 421), and it exits without keys, which
would make the container crash-loop until ALPACA_API_KEY/ALPACA_SECRET_KEY are set.
"""
import os
import sys
import time

if not (os.environ.get("ALPACA_API_KEY") and os.environ.get("ALPACA_SECRET_KEY")):
    print("alpaca_mcp: ALPACA_API_KEY / ALPACA_SECRET_KEY not set in deploy/.env; idle until they are.", flush=True)
    while True:
        time.sleep(3600)

from alpaca_mcp_server.server import build_server

mode = "paper" if os.environ.get("ALPACA_PAPER_TRADE", "true").lower() != "false" else "LIVE"
print(f"alpaca_mcp: {mode} account, toolsets={os.environ.get('ALPACA_TOOLSETS', 'all')}", flush=True)
sys.stdout.flush()

build_server().run(
    transport="streamable-http",
    host="0.0.0.0",
    port=8000,
    host_origin_protection=True,
    allowed_hosts=["alpaca_mcp"],
)
