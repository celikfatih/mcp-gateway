# Alpaca Trading API MCP server (github.com/alpacahq/alpaca-mcp-server, PyPI alpaca-mcp-server).
# It serves Streamable HTTP itself, so no stdio bridge: gateway -> http://alpaca_mcp:8000/mcp
# Installed at build time, so container starts are fast and offline-safe.
# Bump the version here and the image tag in docker-compose.yml, then:
#   docker compose up -d --build alpaca_mcp && ./bootstrap.sh
FROM ghcr.io/astral-sh/uv:0.9.30 AS uv

FROM python:3.12-slim-bookworm
COPY --from=uv /uv /uvx /usr/local/bin/

RUN uv venv /opt/alpaca \
 && uv pip install --python /opt/alpaca/bin/python --no-cache alpaca-mcp-server==2.4.1

COPY serve.py /opt/serve.py

RUN useradd --create-home --uid 10001 app
USER app
EXPOSE 8000
# serve.py adds the gateway's Host to the allow list and idles (instead of crash-looping) without keys.
ENTRYPOINT ["/opt/alpaca/bin/python", "/opt/serve.py"]
