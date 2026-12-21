# stdio -> Streamable HTTP bridge for @lcaliani/graylog-mcp-server (Node).
# Everything is installed at build time, so container starts are fast and offline-safe.
# Bump versions here, then: docker compose build graylog_mcp && docker compose up -d graylog_mcp
FROM ghcr.io/astral-sh/uv:0.9.30 AS uv

FROM node:22-bookworm-slim
COPY --from=uv /uv /uvx /usr/local/bin/

ENV UV_PYTHON_INSTALL_DIR=/opt/python \
    NPM_CONFIG_UPDATE_NOTIFIER=false

# ContextForge stdio bridge (must match the gateway version)
RUN uv venv --python 3.12 /opt/translate \
 && uv pip install --python /opt/translate/bin/python --no-cache mcp-contextforge-gateway==1.1.1

# The MCP server itself, pinned (source reviewed: only calls the configured Graylog URLs)
RUN npm install -g --omit=dev @lcaliani/graylog-mcp-server@1.0.4 && npm cache clean --force

# The bridge keeps running (answering 500) if the MCP server dies, e.g. when it runs out of memory.
# This wrapper stops the bridge too, so Docker's restart policy brings both back.
RUN printf '#!/bin/sh\n"$@"\necho "MCP server exited with code $?, stopping the bridge" >&2\nkill -TERM "$PPID"\n' \
      > /usr/local/bin/stop-bridge-on-exit && chmod +x /usr/local/bin/stop-bridge-on-exit

USER node
EXPOSE 9000
ENTRYPOINT ["/opt/translate/bin/python", "-m", "mcpgateway.translate", \
            "--stdio", "stop-bridge-on-exit graylog-mcp-server", \
            "--expose-streamable-http", "--host", "0.0.0.0", "--port", "9000", "--stateless"]
