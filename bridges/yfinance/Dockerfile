# stdio -> Streamable HTTP bridge for yfmcp (github.com/narumiruna/yfinance-mcp), Python.
# Everything is installed at build time, so container starts are fast and offline-safe.
# Bump versions here, then: docker compose up -d --build yfinance_mcp && ./bootstrap.sh
FROM ghcr.io/astral-sh/uv:0.9.30 AS uv

FROM python:3.12-slim-bookworm
COPY --from=uv /uv /uvx /usr/local/bin/

# Two separate venvs so the bridge's and the server's dependencies can't conflict.
# ContextForge stdio bridge (must match the gateway version)
RUN uv venv /opt/translate \
 && uv pip install --python /opt/translate/bin/python --no-cache mcp-contextforge-gateway==1.1.1
# The MCP server itself, pinned. Public Yahoo Finance data, no API key.
RUN uv venv /opt/yfmcp \
 && uv pip install --python /opt/yfmcp/bin/python --no-cache yfmcp==0.14.1

# The bridge keeps running (answering 500) if the MCP server dies, e.g. when it runs out of memory.
# This wrapper stops the bridge too, so Docker's restart policy brings both back.
RUN printf '#!/bin/sh\n"$@"\necho "MCP server exited with code $?, stopping the bridge" >&2\nkill -TERM "$PPID"\n' \
      > /usr/local/bin/stop-bridge-on-exit && chmod +x /usr/local/bin/stop-bridge-on-exit

RUN useradd --create-home --uid 10001 app
USER app
# matplotlib (charts) and yfinance write caches under $HOME; both are tmpfs in compose.
ENV MPLCONFIGDIR=/tmp/matplotlib
EXPOSE 9000
ENTRYPOINT ["/opt/translate/bin/python", "-m", "mcpgateway.translate", \
            "--stdio", "stop-bridge-on-exit /opt/yfmcp/bin/yfmcp", \
            "--expose-streamable-http", "--host", "0.0.0.0", "--port", "9000", "--stateless"]
