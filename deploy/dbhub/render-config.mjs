// Builds DBHub's dbhub.toml from DBHUB_<ID>_<FIELD> variables in deploy/.env,
// so .env is the only place where databases are configured.
// Runs once in the dbhub_config service before dbhub_mcp starts.
import { writeFileSync, renameSync, mkdirSync } from "node:fs";
import { dirname } from "node:path";

const OUT = process.argv[2] ?? "/config/dbhub.toml";
const FIELDS = ["TYPE", "HOST", "PORT", "DATABASE", "USER", "PASSWORD", "DESCRIPTION",
  "SSLMODE", "MAX_ROWS", "READONLY", "QUERY_TIMEOUT", "CONNECTION_TIMEOUT"];
const VAR = new RegExp(`^DBHUB_([A-Z0-9_]+?)_(${FIELDS.join("|")})$`);
const REQUIRED = ["HOST", "DATABASE", "USER", "PASSWORD"];

// Group variables by source id.
const sources = new Map();
for (const [key, value] of Object.entries(process.env)) {
  const m = key.match(VAR);
  if (!m || value === undefined || value === "") continue;
  const id = m[1].toLowerCase();
  if (!sources.has(id)) sources.set(id, {});
  sources.get(id)[m[2]] = value;
}

// TOML basic strings accept JSON string escaping.
const str = (v) => JSON.stringify(String(v));
const int = (v, field, id) => {
  if (!/^\d+$/.test(v)) throw new Error(`DBHUB_${id.toUpperCase()}_${field} must be a number, got "${v}"`);
  return v;
};

const blocks = [];
const errors = [];
for (const [id, f] of [...sources].sort(([a], [b]) => a.localeCompare(b))) {
  const missing = REQUIRED.filter((k) => !f[k]);
  if (missing.length) {
    errors.push(`${id}: missing ${missing.map((k) => `DBHUB_${id.toUpperCase()}_${k}`).join(", ")}`);
    continue;
  }
  try {
    const type = (f.TYPE ?? "mysql").toLowerCase();
    const lines = [
      "[[sources]]",
      `id = ${str(id)}`,
      `description = ${str(f.DESCRIPTION ?? `${id} (${type})`)}`,
      `type = ${str(type)}`,
      `host = ${str(f.HOST)}`,
      ...(f.PORT ? [`port = ${int(f.PORT, "PORT", id)}`] : []),
      `database = ${str(f.DATABASE)}`,
      `user = ${str(f.USER)}`,
      `password = ${str(f.PASSWORD)}`,
      ...(f.SSLMODE ? [`sslmode = ${str(f.SSLMODE)}`] : []),
      // An unreachable database only fails its own tool calls.
      "lazy = true",
      `connection_timeout = ${int(f.CONNECTION_TIMEOUT ?? "10", "CONNECTION_TIMEOUT", id)}`,
      `query_timeout = ${int(f.QUERY_TIMEOUT ?? "30", "QUERY_TIMEOUT", id)}`,
      "",
      "[[tools]]",
      'name = "execute_sql"',
      `source = ${str(id)}`,
      `readonly = ${(f.READONLY ?? "true").toLowerCase() === "false" ? "false" : "true"}`,
      `max_rows = ${int(f.MAX_ROWS ?? "200", "MAX_ROWS", id)}`,
      "",
      "[[tools]]",
      'name = "search_objects"',
      `source = ${str(id)}`,
    ];
    blocks.push(lines.join("\n"));
  } catch (e) {
    errors.push(`${id}: ${e.message}`);
  }
}

// A broken entry is skipped, not fatal: failing here would block `docker compose up` for the whole stack.
// bootstrap.sh prints these lines.
for (const e of errors) console.log(`DBHub config: SKIPPED ${e}`);

// DBHub refuses to start without a source.
if (!blocks.length) {
  blocks.push([
    "[[sources]]",
    'id = "placeholder"',
    'description = "Empty in-memory placeholder, not a real database. Add DBHUB_<ID>_* settings to .env."',
    'dsn = "sqlite:///:memory:"',
    "",
    "[[tools]]",
    'name = "execute_sql"',
    'source = "placeholder"',
    "readonly = true",
    "max_rows = 200",
  ].join("\n"));
}

const toml = "# Generated from DBHUB_* variables in deploy/.env by render-config.mjs. Do not edit.\n\n"
  + blocks.join("\n\n") + "\n";
mkdirSync(dirname(OUT), { recursive: true });
// Write then rename, so DBHub's hot reload never sees a half-written file.
writeFileSync(`${OUT}.tmp`, toml, { mode: 0o600 });
renameSync(`${OUT}.tmp`, OUT);
const ok = blocks.length && !toml.includes('id = "placeholder"')
  ? [...sources.keys()].filter((id) => !errors.some((e) => e.startsWith(`${id}:`))).sort() : [];
console.log(`DBHub config: databases ${ok.length ? ok.join(", ") : "none (placeholder only)"}`);
