# Council of High Intelligence MCP server, built from the local repo (COUNCIL_REPO in deploy/.env).
# After changing that repo: docker compose up -d --build council_mcp && ./bootstrap.sh
FROM ghcr.io/astral-sh/uv:0.9.30 AS uv

FROM python:3.12-slim-bookworm
COPY --from=uv /uv /usr/local/bin/

WORKDIR /opt/council
COPY --from=council pyproject.toml README.md ./
COPY --from=council src src
COPY --from=council agents agents
COPY --from=council configs configs
COPY --from=council scripts scripts
COPY --from=council demos demos
# Editable install: the wheel leaves out scripts/ and demos/, which some tools read.
RUN uv venv /opt/venv && uv pip install --python /opt/venv/bin/python --no-cache -e .
COPY serve.py /opt/serve.py

RUN useradd --create-home --uid 10001 app
USER app
EXPOSE 8000
ENTRYPOINT ["/opt/venv/bin/python", "/opt/serve.py"]
