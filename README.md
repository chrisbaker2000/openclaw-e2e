

# OpenClaw E2E Test Suite

Post-update end-to-end tests for any [OpenClaw](https://openclaw.ai) gateway. Catches regressions after updates, config changes, or infrastructure modifications.

**102 tests** when container access, Slack, Discord, and a memory server are configured. These nine categories sum to 102: Core, Config, Cron, Plugins, Memory, Channels, Runtime, Environment, and Latency. Context adds 8 when `OPENCLAW_STRICT_WORKSPACE=true` (110). Custom-provider adds one endpoint check plus one check per configured model. Runs in under 2 minutes. Zero dependencies beyond `bash`, `curl`, and `python3`.

## Quick Start

```bash
git clone https://github.com/chrisbaker2000/openclaw-e2e.git
cd openclaw-e2e

# Interactive setup (auto-detects your deployment)
./setup.sh

# Run tests
./openclaw-test.sh
```

Or set up manually:

```bash
cp .env.example .env
# Edit .env with your gateway URL and access method
./openclaw-test.sh
```

## Sample Output

```
╔══════════════════════════════════════╗
║   OpenClaw Post-Update E2E Tests     ║
╚══════════════════════════════════════╝
Gateway:   http://localhost:18789
Container: local → openclaw-gateway

━━━ Gateway Core (7 tests) ━━━
  ✓ HTTP responds: 200
  ✓ Health status: healthy
  ✓ Version: 2026.2.27
  ✓ CPU: 2.13% (< 50%)
  ✓ Memory: 460.5MiB
  ✓ PIDs: 12 (3-100 range)
  ✓ Healthcheck: configured

━━━ Config Schema Compliance (22 tests) ━━━
  ✓ Shared config: all required sections present
  ✓ Primary model format: valid provider/model pattern
  ...

━━━ Memory Server (21 tests) ━━━
  ✓ Memory server health: OK
  ✓ Store: OPENCLAW_E2E_TEST_1772217571 (200)
  ○ Search (topic filter): server returns 500 (known bug in 0.13.x) (skipped)
  ...
```

The transcript is abbreviated and is not a current total. Section sizes are in the table below: 102 tests when container access, Slack, Discord, and a memory server are configured. Context optimization adds 8 when enabled.

Tests **skip** (not fail) when a feature isn't configured. Start with just a gateway URL and add more as needed.

## What It Tests

| Section | Tests | What It Checks |
|---------|:-----:|----------------|
| **Core** | 7 | Gateway health, HTTP response, version, resource usage |
| **Config** | 22 | Schema compliance against [official docs](https://docs.openclaw.ai) — model format, providers, auth/bind/reload modes, session settings |
| **Cron** | 13 | Delivery config, channels, schedules, session targets |
| **Plugins** | 5 | Registration, manifests, configSchema validity |
| **Memory** | 21 | Health, CRUD round-trip, structured fields, working memory |
| **Channels** | 11 | Slack/Discord connectivity, policies, modes |
| **Runtime** | 7 | Node.js version, container stability, uptime, memory limit |
| **Environment** | 11 | Error scanning, dangerous flags, security violations |
| **Context** | 8 | Opt-in (`OPENCLAW_STRICT_WORKSPACE=true`): workspace .md budgets, no README or BOOTSTRAP in the workspace root, humanDelay 0/0 |
| **Latency** | 5 | Gateway HTTP, memory search, skills compilation, startup time |
| **Custom Provider** | N | Endpoint reachability for custom providers (Anthropic direct, Bedrock, etc.) |

## Configuration

All settings live in `.env`. The only required value is your gateway URL:

```bash
OPENCLAW_GATEWAY_URL="http://localhost:18789"
```

Everything else is optional — tests skip cleanly when features aren't configured.

Variables already set in the environment take precedence over `.env`, so one-off overrides work without editing the file:

```bash
OPENCLAW_NATIVE=true OPENCLAW_GATEWAY_URL=http://localhost:18789 ./openclaw-test.sh --section core
```

### Gateway Access

Gateway access enables config validation, cron, plugin, runtime, and environment tests. Context checks also need `OPENCLAW_STRICT_WORKSPACE=true`. Choose one method:

**Method A: SSH + Docker** (gateway on a remote host — NAS, VPS, etc.)
```bash
OPENCLAW_SSH_HOST="user@host"
OPENCLAW_DOCKER_BIN="docker"
OPENCLAW_CONTAINER="openclaw-gateway"
```

**Method B: Local Docker** (gateway in Docker on this machine)
```bash
OPENCLAW_DOCKER_BIN="docker"
OPENCLAW_CONTAINER="openclaw-gateway"
```

**Method C: Native** (gateway runs directly on this machine, no Docker)
```bash
OPENCLAW_NATIVE=true
# OPENCLAW_MAC_CONFIG_DIR="$HOME/.openclaw"  # Default — change if non-standard
```
Reads config files and logs from disk. Ten tests skip because Docker inspect and stats are empty: health, CPU, memory, PIDs, healthcheck, restart count, PID limit, uptime, memory limit, and startup latency. Two more skip because native mode has no container user and cannot read the gateway process environment. With Slack, Discord, and a memory server configured, the other 90 of the 102 tests run. `OPENCLAW_STRICT_WORKSPACE=true` adds the 8 context checks (98 of 110).

**Method D: API-only** — leave all access vars empty. Runs the core HTTP check (1) and latency (5). When `OPENCLAW_MEMORY_SERVER_URL` is set, the memory section (21) runs too: 27 tests with a memory server, 6 without. Context checks need container access, so they do not run in this mode.

### Optional Features

| Feature | Config | What It Enables |
|---------|--------|-----------------|
| Memory server | `OPENCLAW_MEMORY_SERVER_URL` | 21 CRUD, health, and working memory tests |
| Slack | `OPENCLAW_SLACK_ENABLED=true` | Slack connectivity and policy checks |
| Discord | `OPENCLAW_DISCORD_ENABLED=true` | Discord connectivity and policy checks |
| Version pin | `OPENCLAW_EXPECTED_VERSION` | Fails if gateway version doesn't match |
| Custom provider | `OPENCLAW_CUSTOM_PROVIDER_*` | Tests custom providers (Bedrock, etc.) |
| Strict workspace | `OPENCLAW_STRICT_WORKSPACE=true` | 8 context-optimization checks (exact string `true`) |

### Tuning Thresholds

All thresholds have sensible defaults. Adjust for your hardware:

```bash
# Latency thresholds (milliseconds)
OPENCLAW_MAX_GATEWAY_HTTP_MS=2000     # default
OPENCLAW_MAX_MEMORY_SEARCH_MS=3000    # default
OPENCLAW_MAX_HEALTH_MS=1000           # default
OPENCLAW_MAX_SKILLS_MS=3000           # default

# Context optimization — applied only when OPENCLAW_STRICT_WORKSPACE=true
OPENCLAW_MAX_WORKSPACE_MD_FILES=10    # default
OPENCLAW_MAX_WORKSPACE_MD_BYTES=8000  # default
OPENCLAW_MAX_BOOTSTRAP_TOKENS=2000    # default

# Upper bound (seconds) on every HTTP request, so a hung server can't stall the run
OPENCLAW_HTTP_TIMEOUT=30              # default; must be an integer 1-9999, else warns and uses 30
```

See [`.env.example`](.env.example) for the full list, or [`examples/`](examples/) for deployment-specific templates.

## Running Specific Sections

```bash
./openclaw-test.sh --section core               # Single section
./openclaw-test.sh --section core,config,memory  # Multiple sections
./openclaw-test.sh --expected-version 2026.2.20  # Pin expected version
./openclaw-test.sh --gateway-url http://10.0.0.5:18789  # Override URL
```

Available sections: `core`, `config`, `cron`, `plugins`, `memory`, `channels`, `runtime`, `environment`, `context`, `latency`, `custom-provider`. `context` runs only with container access and `OPENCLAW_STRICT_WORKSPACE=true`.

## Deployment Examples

### Native install (no Docker)
```bash
OPENCLAW_GATEWAY_URL="http://localhost:18789"
OPENCLAW_NATIVE=true
OPENCLAW_MEMORY_SERVER_URL="https://memory.your-project.run.app"
OPENCLAW_SLACK_ENABLED=true
```

### Local Docker Compose
```bash
OPENCLAW_GATEWAY_URL="http://localhost:18789"
OPENCLAW_DOCKER_BIN="docker"
OPENCLAW_CONTAINER="openclaw-gateway"
OPENCLAW_SLACK_ENABLED=true
```

See [`examples/`](examples/) for ready-to-use `.env` templates:

- **[`native.env`](examples/native.env)** — Gateway running directly on this machine, no Docker
- **[`local-docker.env`](examples/local-docker.env)** — Gateway running locally via Docker Compose
- **[`remote-ssh.env`](examples/remote-ssh.env)** — Gateway on a remote host via SSH
- **[`api-only.env`](examples/api-only.env)** — Gateway reachable over HTTP, no container access

## How It Works

1. **Pre-fetch**: Caches gateway logs, config, inspect data, and stats in one batch to minimize SSH round-trips
2. **Transport layer**: Abstracts SSH+Docker, local Docker, native, and API-only access behind a unified interface (`lib/transport.sh`)
3. **Path abstraction**: Uses `_PROC_CONFIG_DIR` to resolve config paths correctly in both Docker (`/home/node/.openclaw`) and native (`~/.openclaw`) environments
4. **Schema validation**: Tests are grounded in `docs-schema.json` (extracted from official OpenClaw docs) rather than hardcoded values
5. **Graceful degradation**: Each test module checks whether its prerequisites are met and skips cleanly if not — Docker-only features (inspect, stats) skip automatically in native mode

## Harness Self-Test

`./selftest/run.sh` checks the harness itself offline (fixtures + stubs, no gateway): env-over-`.env` precedence, thinking levels in `docs-schema.json`, plugin-manifest candidate filtering, the native version probe, token handling in `lib/channel-liveness.py` and the custom-provider probe (secrets go to curl on stdin via `-H @-`, never argv — enforced by a static scan of every script incl. `tests/local/`), `OPENCLAW_HTTP_TIMEOUT` validation, that every `curl` in `tests/` carries exactly one `--max-time`, and that context optimization stays off for a stock workspace unless `OPENCLAW_STRICT_WORKSPACE=true`. New probes must pass credentials the same way.

## Adding Your Own Tests

Drop a `.sh` file in `tests/local/` (gitignored). Name your function `test_local_<filename>` and it runs automatically:

```bash
# tests/local/my-checks.sh
test_local_my_checks() {
    section "My Custom Tests (2 tests)"
    # your tests here using pass/fail/skip helpers
}
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for full guidelines.

## Requirements

- **bash** 4+ (macOS ships bash 3 — `brew install bash`)
- **curl** (for HTTP tests)
- **python3** (for JSON parsing — no `jq` dependency)
- **ssh** (only if using SSH container access)
- **docker** CLI (only if using local container access)

## Contributing

Issues and PRs welcome. When adding new tests:

1. Place them in the appropriate `tests/*.sh` module
2. Use `pass`, `fail`, or `skip` from `lib/output.sh`
3. Guard with `has_container_access` or config var checks
4. Use `container_exec` / `container_logs` from `lib/transport.sh` for gateway operations
5. Use `$_PROC_CONFIG_DIR` instead of hardcoding `/home/node/.openclaw` — this resolves correctly in all modes
6. Prefer `docs-schema.json` values over hardcoded strings

## License

MIT
