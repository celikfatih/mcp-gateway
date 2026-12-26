# Local ContextForge MCP Gateway

A central gateway for the company's MCP servers. Clients such as Claude Code connect to **one URL**. Adding, removing or regrouping MCP servers happens in the gateway, so client configs never change.

- Gateway: IBM ContextForge **v1.1.1** (prebuilt image `ghcr.io/ibm/mcp-context-forge:v1.1.1`)
- Stack: nginx, gateway, PgBouncer, **Postgres 18**, **Redis**, plus the new Web UI. This is the full production-style stack, derived from upstream's `docker-compose.yml` and trimmed to the services we run.
- Entry points:
  - **http://localhost:8080**, for MCP clients and the API (nginx)
  - **http://localhost:3001**, the Web UI

```
Claude Code ──HTTP+Bearer──▶ nginx :8080 ──▶ gateway ──▶ graylog_mcp  (Node graylog-mcp, stdio bridge)
                                                 ├──▶ yfinance_mcp (Python yfmcp, stdio bridge)
                                                 ├──▶ alpaca_mcp   (Alpaca Trading API, native HTTP, paper + read-only by default)
                                                 ├──▶ stitch.googleapis.com (Google Stitch UI design, remote)
                                                 ├──▶ council_mcp  (Council of High Intelligence, native HTTP, built from a local repo)
                                                 ├──▶ serena_mcp   (Serena code navigation, native HTTP, reads your local repos)
                                                 ├──▶ dbhub_mcp    (DBHub, many named SQL databases, native HTTP)
                                                 ├──▶ mongodb_mcp  (official MongoDB MCP, native HTTP)
                                                 ├──▶ jenkins_test_mcp  (mcp-jenkins → test Jenkins, native HTTP)
                                                 └──▶ jenkins_prod_mcp  (mcp-jenkins → prod Jenkins, native HTTP)
                                   gateway ──▶ PgBouncer ──▶ Postgres   ·   Redis (cache)
Browser ──▶ web_ui :3001 ──▶ gateway                 (web_ui_redis: UI sessions)
```

## Layout

| Path | What |
|---|---|
| `deploy/docker-compose.yml` | The whole stack (Compose project name `contextforge`) |
| `deploy/.env` | All secrets and settings, including every SQL database for DBHub. The single place for values. **chmod 600, git-ignored.** |
| `deploy/.env.claude-token` | 90-day API token for Claude Code (git-ignored) |
| `deploy/bootstrap.sh` | Registers our MCP servers and rebuilds `company-tools`. Safe to re-run. |
| `deploy/dbhub/render-config.mjs` | Builds DBHub's config from the `DBHUB_*` settings in `.env` |
| `deploy/nginx/` | nginx image (config copied from upstream `infra/nginx`) |
| `bridges/graylog/Dockerfile` | Image for the Graylog MCP server: Node + the stdio→HTTP bridge |
| `bridges/alpaca/` | Image for the Alpaca MCP server (`serve.py` starts it for the gateway) |
| `bridges/council/` | Image for the council MCP server, built from the `council-of-high-intelligence` repo |
| `bridges/serena/` | Image for the Serena MCP server: official image plus an adapter that takes the project per call |
| `bridges/yfinance/Dockerfile` | Image for the Yahoo Finance MCP server: Python + the stdio→HTTP bridge |

Gateway plugins and the server catalog come from inside the image. The repo copies were identical, so nothing is mounted.

## Day-to-day

Run all commands from `deploy/`. If `docker` isn't found, run `export PATH="$HOME/.docker/bin:$PATH"` first.

| Task | Command |
|---|---|
| Start | `docker compose up -d` |
| Status | `docker compose ps` |
| Logs | `docker compose logs -f gateway` |
| Stop (keep data) | `docker compose down` |
| Wipe everything (DB too) | `docker compose down -v`, then `docker compose up -d && ./bootstrap.sh --token` |
| Re-register servers / rebuild `company-tools` | `./bootstrap.sh` |
| Health | `curl localhost:8080/health` |

- **Web UI: http://localhost:3001** (v0.3.1). Log in with `PLATFORM_ADMIN_EMAIL` / `PLATFORM_ADMIN_PASSWORD` from `deploy/.env`.
- Legacy Admin UI (deprecated): http://localhost:8080/admin. It's still on as a fallback, with the same login. Below, "UI → X" means the matching page in either UI.
- API docs: http://localhost:8080/docs

## Current inventory

| Kind | Name | Upstream URL (inside the Docker network) |
|---|---|---|
| Gateway (stdio bridge, Node) | `graylog` | `http://graylog_mcp:9000/mcp`: [lcaliani/graylog-mcp](https://github.com/lcaliani/graylog-mcp) 1.0.4 |
| Gateway (stdio bridge, Python) | `yfinance` | `http://yfinance_mcp:9000/mcp`: [narumiruna/yfinance-mcp](https://github.com/narumiruna/yfinance-mcp) (`yfmcp` 0.14.1), public Yahoo Finance data, no key |
| Gateway (native HTTP) | `alpaca` | `http://alpaca_mcp:8000/mcp`: [alpacahq/alpaca-mcp-server](https://github.com/alpacahq/alpaca-mcp-server) 2.4.1, paper trading, trading tools off. Registered once keys are set. |
| Gateway (remote) | `stitch` | `https://stitch.googleapis.com/mcp`: Google Stitch UI design, 18 tools. Registered once `STITCH_API_KEY` is set. |
| Gateway (native HTTP) | `council` | `http://council_mcp:8000/mcp`: Council of High Intelligence 1.2.0, 18 tools, no keys. |
| Gateway (native HTTP) | `serena` | `http://serena_mcp:8000/mcp`: Serena 2.1.0, 11 read-only code navigation tools, no keys. |
| Gateway (native HTTP) | `dbhub` | `http://dbhub_mcp:8080/mcp`: [bytebase/dbhub](https://github.com/bytebase/dbhub) 2.1.0, one container for all SQL databases (MySQL, Postgres, …), read-only |
| Gateway (native HTTP) | `mongodb` | `http://mongodb_mcp:3000/mcp`: [mongodb-js/mongodb-mcp-server](https://github.com/mongodb-js/mongodb-mcp-server) 3.3.0, official image, read-only |
| Gateway (native HTTP) | `jenkins_test` | `http://jenkins_test_mcp:9887/mcp`: [lanbaoshen/mcp-jenkins](https://github.com/lanbaoshen/mcp-jenkins) 3.6.0 → test Jenkins, read-only |
| Gateway (native HTTP) | `jenkins_prod` | `http://jenkins_prod_mcp:9887/mcp`: same image → production Jenkins, read-only |
| Virtual server | **`company-tools`** | **`/servers/932b1bc307b040f0991886bfeead1047/mcp`**: what Claude Code uses. The ID is fixed by `bootstrap.sh`. |

## Adding MCP servers

### A) Remote HTTP/SSE server (SaaS or an internal service)
1. Add a `"name|https://…/mcp"` line to `GATEWAYS` in `bootstrap.sh`, then run `./bootstrap.sh`. Or use UI → MCP Servers → Add.
2. For an upstream that needs credentials, set its auth (bearer, header or OAuth) in the UI. The gateway stores the credentials encrypted with `AUTH_ENCRYPTION_SECRET`. Clients never see them.

To reach a service on this Mac, use `http://host.docker.internal:<port>/…`.

### B) Local stdio server (`uvx`, `npx`)
The gateway only connects over HTTP. Each stdio server therefore runs in its own container, where `mcpgateway.translate` exposes it at `http://<service>:9000/mcp`.

- **`uvx` (Python) servers:** add a service like this to `docker-compose.yml`, changing the name and the `--stdio` command. Pin the server's version.
  ```yaml
    my_python_mcp:
      image: ghcr.io/astral-sh/uv:python3.12-bookworm-slim
      command: [uv, run, --no-project, --with, mcp-contextforge-gateway==1.1.1,
                python, -m, mcpgateway.translate,
                --stdio, "uvx some-mcp-server==1.2.3 --some-flag",
                --expose-streamable-http, --host, 0.0.0.0, --port, '9000', --stateless]
      environment:
      - JWT_SECRET_KEY=${JWT_SECRET_KEY}
      - AUTH_ENCRYPTION_SECRET=${AUTH_ENCRYPTION_SECRET}
      - PLATFORM_ADMIN_PASSWORD=${PLATFORM_ADMIN_PASSWORD}
      - DEFAULT_USER_PASSWORD=${DEFAULT_USER_PASSWORD}
      networks: [mcpnet]
      restart: unless-stopped
  ```
  It downloads the packages on each container start. For faster, offline-safe starts, build an image instead, like `bridges/graylog/`.
- **`npx` (Node) servers:** copy `bridges/graylog/` (Node 22 + uv + translate, everything installed at build time), then add a service like `graylog_mcp`.
- **The server's own settings** (API keys, URLs) go in the service's `environment:`, with their values in `deploy/.env`. `translate` passes its environment through to the server.
- **Secrets:** `translate` loads the gateway's settings, so each bridge needs `JWT_SECRET_KEY`, `AUTH_ENCRYPTION_SECRET`, `PLATFORM_ADMIN_PASSWORD` and `DEFAULT_USER_PASSWORD`. Copy them from an existing bridge.

Then run `docker compose up -d <service>`, add it to `GATEWAYS` in `bootstrap.sh`, and run `./bootstrap.sh`.

### Graylog
1. Set these in `deploy/.env`:
   - `GRAYLOG_BASE_URL_INSTANCE_1`: as seen from a container. For a Graylog on this Mac, use `http://host.docker.internal:9000`.
   - `GRAYLOG_API_TOKEN_INSTANCE_1`: from a read-only Graylog user.
   - `GRAYLOG_LABEL_INSTANCE_1` (optional).
2. Restart the bridge:
   ```bash
   docker compose up -d graylog_mcp
   ```
3. Refresh the gateway's tool list: UI → MCP Servers → `graylog` → **Refresh**. The tool's description and `instance` choices are built from the configured instances.

More details:
- **More instances:** use `_INSTANCE_2`, `_3`, and so on. Add a matching line for each one under `graylog_mcp.environment`.
- **Upgrade:** bump the version in `bridges/graylog/Dockerfile`, then run `docker compose up -d --build graylog_mcp`.
- **Debug:** set `DEBUG=true` in the service env, then run `docker compose logs -f graylog_mcp`.

### Yahoo Finance
[narumiruna/yfinance-mcp](https://github.com/narumiruna/yfinance-mcp) (PyPI `yfmcp`), listed on mcpmarket.com as "Yahoo Finance". It only speaks stdio, so `bridges/yfinance/` builds an image with the server and the stdio→HTTP bridge in two separate Python venvs.

- **No setup needed:** it reads public Yahoo Finance data through the `yfinance` library, so there are no keys or `.env` settings.
- **15 tools** (`yfinance-yfinance-*`): quotes and company info, price history and charts (WebP images), financial statements, analyst targets, estimates and rating changes, news, search, sector rankings, screeners, options, holders, fund holdings.
- **Data caveat:** `yfinance` uses Yahoo's unofficial endpoints. Data can be delayed, Yahoo may rate-limit heavy use, and an endpoint change can break tools until `yfmcp` is updated. Yahoo's terms allow personal use; check before using the data in a product.
- **Upgrade:** bump `yfmcp==` in `bridges/yfinance/Dockerfile` and the image tag in `docker-compose.yml`, then `docker compose up -d --build yfinance_mcp && ./bootstrap.sh`.
- **Logs:** `docker compose logs -f yfinance_mcp`

### Alpaca (trading and market data)
[alpacahq/alpaca-mcp-server](https://github.com/alpacahq/alpaca-mcp-server), Alpaca's official server ([docs](https://docs.alpaca.markets/us/docs/trading-api-mcp)). It speaks Streamable HTTP itself; `bridges/alpaca/` builds it at a pinned version.

**Safe by default:** **paper trading**, and **every tool that moves money is switched off in the gateway**: placing, replacing and cancelling orders, closing positions, exercising options and changing account config. Claude can read the account, positions, orders, portfolio history and market data (stocks, crypto, options, news).

1. Set these in `deploy/.env`:
   - `ALPACA_API_KEY`, `ALPACA_SECRET_KEY`: from https://app.alpaca.markets. Paper and live accounts have different keys.
   - `ALPACA_PAPER_TRADE` (default `true`): `false` connects to the **live** account (real money).
   - `ALPACA_ALLOW_TRADING` (default `false`): `true` also switches the trading tools on.
   - `ALPACA_TOOLSETS` (optional): which groups the server loads. Default `account,trading,assets,stock-data,crypto-data,options-data,corporate-actions,news`. `trading` is needed to read positions and orders.
2. Apply it:
   ```bash
   docker compose up -d && ./bootstrap.sh
   ```

More details:
- **How trading tools are switched off:** `bootstrap.sh` keeps only tools whose name starts with `get-`, `list-`, `search-` or `fetch-`, and switches every other Alpaca tool off in the gateway. A switched-off tool can't be called at all ("Tool not found"). This is deny-by-default, so write tools added in later versions stay off too. Run `./bootstrap.sh` after every change.
- **Without keys** the container idles with a message instead of crash-looping, and `bootstrap.sh` prints `gateway alpaca: NOT reachable, skipped`. Once the keys are in `.env`, `docker compose up -d && ./bootstrap.sh` registers it.
- **Turning trading on** is a deliberate two-step choice: `ALPACA_ALLOW_TRADING=true`, and for real money also `ALPACA_PAPER_TRADE=false`. Claude Code still asks before each tool call unless you've allowed it.
- **5 documentation helpers** (`search_alpaca_docs`, `fetch_alpaca_doc` and similar) and `update_account_config` are also refused by ContextForge's global description policy (shell-like characters). That policy is kept strict for this server on purpose.
- **Host check:** the server rejects unknown `Host` headers (DNS-rebinding guard). `serve.py` adds `alpaca_mcp` to its allow list; other hosts are still rejected (tested).
- **Upgrade:** bump `alpaca-mcp-server==` in `bridges/alpaca/Dockerfile` and the image tag in `docker-compose.yml`, then `docker compose up -d --build alpaca_mcp && ./bootstrap.sh`. Check the release notes: tool names changed completely between v1 and v2.
- **Logs:** `docker compose logs -f alpaca_mcp` (shows paper or LIVE and the toolsets at start).

### Google Stitch (UI design)
Google's remote server ([docs](https://stitch.google.com/docs/mcp/setup)), so there is no container. It creates and edits Stitch projects, screens and design systems.

1. In Stitch, open **Settings → API Keys → Create API Key** and put the key in `deploy/.env` as `STITCH_API_KEY`.
2. Run `./bootstrap.sh`. It should print `gateway stitch: registered` and `stitch: API key accepted`.

More details:
- **One shared account:** everyone using this gateway works in the Stitch account that owns the key. Prompts and uploaded designs go to Google.
- **Write tools are on,** including `delete_project`.
- **Key changes:** edit `.env` and re-run `./bootstrap.sh`. An empty key removes Stitch from the gateway.
- **A rejected key** shows up in Claude only as `MCP server error: Server returned an error response`. Run `./bootstrap.sh` to see whether the key is accepted.
- **Slow calls:** generating screens takes minutes. The gateway allows 300 seconds per call (`TOOL_TIMEOUT` in `.env`). If you raise it, also keep `MCPGATEWAY_POOL_RPC_FORWARD_TIMEOUT` (default 330) higher.

### Council of High Intelligence
AI personas that deliberate a decision over several rounds. The server only supplies personas, prompts, vote counting and verdicts; the Claude session does the thinking. It needs no keys.

- **Source:** the image is built from `../council-of-high-intelligence`, next to this repo. For another location, set `COUNCIL_REPO` (absolute path) in `deploy/.env`.
- **After changing that repo:** `docker compose up -d --build council_mcp && ./bootstrap.sh`. The container holds a copy, so edits don't show up by themselves.
- **Providers:** the container can't see CLIs installed on the Mac (`codex`, `gemini`, …), so routing uses Anthropic only.

### Serena (code navigation)
[oraios/serena](https://github.com/oraios/serena) finds symbols, references, implementations and compile errors through a real language server, instead of text search.

1. Set `SERENA_PROJECTS_DIR` in `deploy/.env` to the folder that contains your repos. Every sub-folder becomes a project; new repos show up by themselves.
2. Apply it:
   ```bash
   docker compose up -d --build serena_mcp && ./bootstrap.sh
   ```

More details:
- **Project per call:** every tool takes `project` (a name from `serena-list-projects`). Serena's own server has one active project shared by all clients, so parallel Claude sessions would switch each other's project. `bridges/serena/serve.py` replaces it.
- **Read-only:** repos are mounted read-only, and Serena's edit, shell and memory tools are left out. Anyone with a gateway token can read these repos, including config files in them.
- **Speed:** the first call on a project starts its language server (about 30 s for a 1,000-file service). Calls run one at a time.
- **Memory:** the last 3 projects stay loaded (`SERENA_MAX_LOADED_PROJECTS`), each with up to 1 GB of Java heap (`SERENA_JAVA_HEAP`). Raise the 5G limit in `docker-compose.yml` along with them.
- **Libraries:** taken from `~/.m2/repository` (override: `SERENA_MAVEN_REPO`), which is never written to. Missing ones are downloaded to the `serena_maven` volume. If a project shows "cannot be resolved" errors, build it once on the Mac, then `docker compose restart serena_mcp`.
- **Validation policy:** two tool descriptions contain `> ` ("depth > 0"), so `bootstrap.sh` gives the `serena` gateway its own policy without that check, as for DBHub.
- **Generated code:** Maven plugins that generate sources (e.g. `wsimport`) can't write to the read-only repo, so they show an error on `pom.xml`.
- **Upgrade:** bump the tag in `bridges/serena/Dockerfile` and `docker-compose.yml`, then run the command from step 2. `serve.py` uses Serena's internals, so check a few calls afterwards.
- **Logs:** `docker compose logs -f serena_mcp`

### SQL databases (DBHub)
[bytebase/dbhub](https://github.com/bytebase/dbhub) serves **many named databases from one container**. Databases are configured **only in `deploy/.env`**, one group of `DBHUB_<ID>_<FIELD>` variables per database. Claude gets two tools per database, named after the id:

| Tool | What it does |
|---|---|
| `dbhub-execute-sql-<id>` | Runs SQL on that database. Read-only, max 200 rows. |
| `dbhub-search-objects-<id>` | Lists schemas, tables, columns, indexes, procedures. |

Supported: MySQL, MariaDB, PostgreSQL, SQL Server.

**Adding a database:** add a group to `deploy/.env` (a commented example is at the end of the file):
```bash
DBHUB_ORDERS_TYPE=mysql
DBHUB_ORDERS_HOST=10.0.0.10
DBHUB_ORDERS_PORT=3306
DBHUB_ORDERS_DATABASE=orders
DBHUB_ORDERS_USER=mcp_readonly
DBHUB_ORDERS_PASSWORD='...'
DBHUB_ORDERS_DESCRIPTION=Order service, test env: orders, order_items, shipments
```
Then, from `deploy/`:
```bash
docker compose up -d && ./bootstrap.sh
```
`bootstrap.sh` prints which databases were loaded, e.g. `DBHub config: databases orders, payments`.

| Field | Required | Default / notes |
|---|---|---|
| `HOST`, `DATABASE`, `USER`, `PASSWORD` | yes | `HOST` as seen from a container: `host.docker.internal` for a database on this Mac |
| `TYPE` | no | `mysql`. Also `mariadb`, `postgres`, `sqlserver` |
| `PORT` | no | the type's default port |
| `DESCRIPTION` | no, but recommended | Which service, which environment, main tables. Claude uses it to pick the right database. |
| `SSLMODE` | no | `disable` or `require` |
| `MAX_ROWS` | no | `200`. Keeps results under the gateway's 1 MB limit. |
| `QUERY_TIMEOUT`, `CONNECTION_TIMEOUT` | no | `30` and `10` seconds |
| `READONLY` | no | `true`. Set `false` only if Claude should write to that database. |

- **The id** is the part between `DBHUB_` and the field name, and can contain underscores: `DBHUB_PAYMENT_SERVICE_HOST` gives tools `dbhub-execute-sql-payment-service`.
- **Changing or removing** a database works the same way: edit or delete its lines in `.env`, then `docker compose up -d && ./bootstrap.sh`.
- **Values with `$`, `#` or spaces** go in single quotes, e.g. a password `'p@ss$#1 x'`. Unquoted values with spaces (like `DESCRIPTION`) are fine.

**How it works:** `.env` is read by a one-shot `dbhub_config` service. It runs [`deploy/dbhub/render-config.mjs`](deploy/dbhub/render-config.mjs), which writes DBHub's `dbhub.toml` onto a private volume (readable only by DBHub's user) and exits. DBHub then starts with that file. Compose re-runs both whenever `.env` changes. Only `dbhub_config` sees the whole `.env`; it has no network access. DBHub itself only gets its database settings, not the gateway's secrets.

**Rules and behaviour**
- **One DB user per database, read-only, with rights only on that database.** Tested: with separate users, `execute-sql-orders` can't read the payments schema (`SELECT command denied`). `READONLY=true` also blocks writes (tested: `DELETE` is refused, and MySQL runs the query in a read-only transaction), but it is a guardrail, not a permission boundary.
- **A broken entry is skipped, not fatal.** A missing required field or a non-numeric port skips that database only. `docker compose up` and the other databases are unaffected, and `bootstrap.sh` prints e.g. `DBHub config: SKIPPED orders: DBHUB_ORDERS_PORT must be a number`.
- **An unreachable database** fails only its own tool calls (connections are lazy). The server and other databases keep working.
- **Naming:** with a single database, DBHub leaves the id off the tool names (`dbhub-execute-sql`). With two or more, every tool gets `-<id>`. With none, a harmless in-memory placeholder keeps DBHub running.
- **Validation policy:** ContextForge refuses tools whose description contains shell-like characters. DBHub's `max_rows` text contains a `;` ("200 rows; capped…"), so `bootstrap.sh` gives the `dbhub` gateway its own policy without the `;` check. All the other checks (`&&`, `||`, `$(`, `> `, `< `) stay.
- **Why not benborla/mcp-server-mysql:** it supports one MySQL server per process ("multi-DB" there means several schemas on the same server). Named connections are an open, unmerged feature request (#141).
- **Upgrade:** bump the image tag on both `dbhub_config` and `dbhub_mcp` in `docker-compose.yml`, then `docker compose up -d && ./bootstrap.sh`.
- **Logs:** `docker compose logs dbhub_config` (what was loaded or skipped), `docker compose logs -f dbhub_mcp` (sources, tools and query errors).

### MongoDB
Runs MongoDB's official image `mongodb/mongodb-mcp-server:3.3.0`. It speaks Streamable HTTP itself, so there's no stdio bridge.

1. Set these in `deploy/.env`:
   - `MONGODB_CONNECTION_STRING`: as seen from a container, e.g. `mongodb://user:pass@10.0.0.5:27017/mydb?authSource=admin`. For a MongoDB on this Mac, use `host.docker.internal` instead of `localhost`. Use a read-only DB user.
   - `MONGODB_READ_ONLY` (default `true`): only find, aggregate, count and metadata tools are exposed. Set `false` to also expose insert, update, delete and drop tools.
2. Apply it:
   ```bash
   docker compose up -d mongodb_mcp
   ```
3. If you changed `MONGODB_READ_ONLY`, the tool list changes. Run `./bootstrap.sh` (or UI → MCP Servers → `mongodb` → **Refresh**, then re-run `./bootstrap.sh` to update `company-tools`).

More details:
- Tools take a `connectionId`. The connection string from `.env` is `preconfigured`.
- **Several databases:** replace `MDB_MCP_CONNECTION_STRING` in the service env with `MDB_MCP_CONNECTION_STRINGS={"test":"mongodb://…","prod":"mongodb://…"}`. Each key becomes a `connectionId`.
- Telemetry to MongoDB is turned off. Server-side JavaScript is off by default.
- `MDB_MCP_DANGEROUS_HOST_BINDING=true` is needed to listen inside the container. No host port is published, so only the gateway can reach it.
- **Upgrade:** bump the image tag in `docker-compose.yml`, then `docker compose up -d mongodb_mcp && ./bootstrap.sh`.
- **Logs:** `docker compose logs -f mongodb_mcp`

### Jenkins (test and production)
Two containers from the same image `ghcr.io/lanbaoshen/mcp-jenkins:3.6.0`, one per Jenkins instance. Native Streamable HTTP, no bridge.

| Instance | Service | Gateway name | Tools Claude sees | `.env` settings |
|---|---|---|---|---|
| Test | `jenkins_test_mcp` | `jenkins_test` | `jenkins-test-*` (27) | `JENKINS_TEST_URL`, `JENKINS_TEST_USERNAME`, `JENKINS_TEST_PASSWORD` |
| Production | `jenkins_prod_mcp` | `jenkins_prod` | `jenkins-prod-*` (27) | `JENKINS_PROD_URL`, `JENKINS_PROD_USERNAME`, `JENKINS_PROD_PASSWORD` |

1. Fill in the settings in `deploy/.env`:
   - URL as seen from a container, no trailing slash. For a Jenkins on this Mac, use `http://host.docker.internal:<port>`.
   - Username and the user's normal password. An API token also works in the password field. Prefer a read-only user.
   - Wrap the password in single quotes if it contains `$`, `#` or spaces, e.g. `JENKINS_PROD_PASSWORD='pa$$w#rd'`.
   - Optional per instance: `JENKINS_<TEST|PROD>_TIMEOUT` (default 10 s), `JENKINS_<TEST|PROD>_VERIFY_SSL=false` for a self-signed certificate.
2. Apply it:
   ```bash
   docker compose up -d jenkins_test_mcp jenkins_prod_mcp
   ```

More details:
- **Read-only:** both services run with `--read-only`, which hides every write tool: `build_item`, `stop_build`, `cancel_queue_item`, `submit_input` and `run_groovy_script` (arbitrary code on Jenkins). The read tools cover jobs, builds, console output, test reports, queue, nodes, views and plugins.
- **Allowing builds on one instance:** remove `--read-only` from that service's `command:` in `docker-compose.yml`, run `docker compose up -d <service>`, then `./bootstrap.sh`. The Jenkins user's own permissions still apply.
- **A third instance:** copy a service block with a new name and `JENKINS_<NAME>_*` settings, add a `"jenkins_<name>|http://jenkins_<name>_mcp:9887/mcp"` line to `GATEWAYS` in `bootstrap.sh`, then `docker compose up -d` and `./bootstrap.sh`.
- **Upgrade:** bump the image tag in both services, then `docker compose up -d jenkins_test_mcp jenkins_prod_mcp && ./bootstrap.sh`.
- **Logs:** `docker compose logs -f jenkins_test_mcp` (or `jenkins_prod_mcp`)

### C) Group tools into virtual servers
A virtual server picks a subset of the tools from all gateways and exposes them at one endpoint. `bootstrap.sh` puts every tool from its `GATEWAYS` list into `company-tools`. You can also edit it in UI → Virtual Servers, but a re-run of `bootstrap.sh` rebuilds it.

## Admin token for API calls
```bash
cd deploy
ADMIN_TOKEN=$(docker compose exec -T gateway sh -c \
  'python3 -m mcpgateway.utils.create_jwt_token --username "$PLATFORM_ADMIN_EMAIL" --exp 60 --secret "$JWT_SECRET_KEY"' | tail -1)
```
`--exp` is in minutes.

## Connect Claude Code (terminal and desktop app)

Claude Code uses one config for both the terminal CLI and the **Code** tab in the Claude desktop app.

| Value | Where to get it |
|---|---|
| URL | `http://localhost:8080/servers/932b1bc307b040f0991886bfeead1047/mcp` |
| Token | `cut -d= -f2- deploy/.env.claude-token` (or create one in UI → API Tokens) |

The transport is **HTTP (Streamable HTTP)**, and the token goes in the `Authorization: Bearer <token>` header.

### Option 1: User scope (all your projects)
**With the CLI:**
```bash
claude mcp add --transport http --scope user contextforge \
  http://localhost:8080/servers/932b1bc307b040f0991886bfeead1047/mcp \
  --header "Authorization: Bearer <token>"
```

**Or by hand:** add this under the top-level `mcpServers` object in `~/.claude.json`. Close Claude Code first, because it rewrites this file while running.
```json
"contextforge": {
  "type": "http",
  "url": "http://localhost:8080/servers/932b1bc307b040f0991886bfeead1047/mcp",
  "headers": { "Authorization": "Bearer <token>" }
}
```

### Option 2: Project scope (`.mcp.json`, shareable)
```json
{
  "mcpServers": {
    "contextforge": {
      "type": "http",
      "url": "${CONTEXTFORGE_URL:-http://localhost:8080/servers/932b1bc307b040f0991886bfeead1047/mcp}",
      "headers": { "Authorization": "Bearer ${CONTEXTFORGE_TOKEN}" }
    }
  }
}
```
Each person exports `CONTEXTFORGE_TOKEN` in their shell profile. The desktop app may not inherit `~/.zshrc` variables when you launch it from the Dock. If you get a 401 there but the terminal works, use Option 1, or put the variable in the `env` block of `~/.claude/settings.json`.

### Verify
1. Start a new Claude Code session.
2. Run `/mcp`. `contextforge` should show as **connected** with all `company-tools` tools (graylog, yfinance, alpaca, council, serena, stitch, dbhub, mongodb, jenkins-test, jenkins-prod).
3. Ask something that uses a tool, e.g. "List the MongoDB connections" or "Show the last 5 minutes of Graylog test logs".

### Troubleshooting
| Symptom | Cause / fix |
|---|---|
| `401 Unauthorized` | The token is missing or wrong, or it expired or was revoked. A DB wipe also invalidates it. Run `./bootstrap.sh --token`. |
| Connection refused | The stack is down. Run `cd deploy && docker compose up -d`. |
| Connected but 0 tools | The token is scoped to public resources. Keep `company-tools` public. |
| A long call never returns | `docker compose logs gateway \| grep 'Timeout forwarding'`. If it matches, raise `MCPGATEWAY_POOL_RPC_FORWARD_TIMEOUT` above the call's duration. |
| Graylog or Yahoo Finance calls fail | The bridge restarts itself if its server dies. Look for `MCP server exited` in `docker compose logs graylog_mcp`; code 137 usually means out of memory, so raise its `memory` limit in `docker-compose.yml`. |
| New tools don't appear | Run `./bootstrap.sh`, then start a new Claude Code session. |

## Upgrading ContextForge
1. Read the upstream release notes: https://github.com/IBM/mcp-context-forge/releases
2. Set `GATEWAY_IMAGE=ghcr.io/ibm/mcp-context-forge:vX.Y.Z` in `deploy/.env`.
3. Bump `mcp-contextforge-gateway==X.Y.Z` in `bridges/graylog/Dockerfile` and `bridges/yfinance/Dockerfile` (and in any `uvx` bridge you added).
4. Compare upstream's `docker-compose.yml` for that tag with ours, mainly the gateway env vars and new required secrets. Copy over anything relevant.
5. Run `docker compose pull && docker compose up -d --build`. The `migration` service upgrades the database.

## Notes
- **Sizing:** upstream defaults target a performance rig. `.env` scales down to 1 gateway replica, 2 workers, and roughly 3 GB in total.
- **Before teammates use it:** run it on a shared host behind TLS, give each person their own token (UI → Users / API Tokens), and keep `JWT_SECRET_KEY` private.
- **Legacy UI:** to turn it off, add `MCPGATEWAY_UI_ENABLED=false` to the gateway env. Keep `MCPGATEWAY_ADMIN_API_ENABLED=true`, because the new UI and the scripts use the API.
