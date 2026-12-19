#!/bin/bash
# selftest/run.sh — offline tests for the harness itself (no gateway needed).
# Locks: env-over-.env precedence, thinking-level schema, manifest-candidate
# filtering, the HTTP timeout on every curl in tests/, and context checks
# staying off for a stock workspace unless OPENCLAW_STRICT_WORKSPACE=true.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0
# Why the guards: FIX prefixes every fixture path (including a stub bin/ put first
# on PATH); if mktemp failed and FIX were empty, fixtures would land in /repo, /oc,
# /bin. Abort instead, and expand it as ${FIX:?} everywhere below.
FIX=$(mktemp -d) || { echo "FATAL: mktemp -d failed" >&2; exit 1; }
if [[ -z "$FIX" || "$FIX" == "/" || ! -d "$FIX" ]]; then
  echo "FATAL: unsafe temp dir '$FIX'" >&2
  exit 1
fi
trap 'rm -rf "${FIX:?}"' EXIT

ok()  { PASS=$((PASS + 1)); echo "  PASS: $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

echo "1. .env precedence"
mkdir -p "${FIX:?}/repo/lib"
cp "$REPO_DIR/lib/config.sh" "${FIX:?}/repo/lib/"
printf 'OPENCLAW_GATEWAY_URL="http://from-dotenv:1"\nOPENCLAW_SSH_HOST="dotenv-host"\n' > "${FIX:?}/repo/.env"
got=$(env -i PATH="$PATH" HOME="$HOME" OPENCLAW_GATEWAY_URL="http://from-env:2" \
  /bin/bash -c "source '${FIX:?}/repo/lib/config.sh'; echo \"\$OPENCLAW_GATEWAY_URL|\$OPENCLAW_SSH_HOST\"")
# Regression: .env was sourced last and clobbered values passed in the environment.
[[ "$got" == "http://from-env:2|dotenv-host" ]] && ok "env var overrides .env; unset vars still come from .env" \
  || bad "precedence wrong: '$got'"
got=$(env -i PATH="$PATH" HOME="$HOME" /bin/bash -c "source '${FIX:?}/repo/lib/config.sh'; echo \"\$OPENCLAW_GATEWAY_URL|\$OPENCLAW_HTTP_TIMEOUT\"")
[[ "$got" == "http://from-dotenv:1|30" ]] && ok ".env applies when env is unset; HTTP timeout defaults to 30" \
  || bad ".env-only load wrong: '$got'"

echo "1b. OPENCLAW_HTTP_TIMEOUT validation (interpolated into host_exec commands)"
cp "$REPO_DIR/lib/transport.sh" "${FIX:?}/repo/lib/"
for bad_value in "5; touch ${FIX:?}/pwned;" 'abc' '0' '00' '-5' '12345' '30 '; do
  # Exercise the real sink: interpolate into a host_exec command (sh -c, no SSH host).
  got=$(env -i PATH="$PATH" HOME="$HOME" OPENCLAW_HTTP_TIMEOUT="$bad_value" \
    /bin/bash -c "source '${FIX:?}/repo/lib/config.sh'; source '${FIX:?}/repo/lib/transport.sh'
      OPENCLAW_SSH_HOST=''
      host_exec \"echo \${OPENCLAW_HTTP_TIMEOUT}\"" 2>"${FIX:?}/warn")
  if [[ "$got" == "30" ]] && grep -q 'OPENCLAW_HTTP_TIMEOUT must be' "${FIX:?}/warn" && [[ ! -e "${FIX:?}/pwned" ]]; then
    ok "rejects '$bad_value' -> default 30 with warning"
  else
    bad "OPENCLAW_HTTP_TIMEOUT='$bad_value' gave '$got'"
  fi
done
for good_value in 1 45 9999 007; do
  got=$(env -i PATH="$PATH" HOME="$HOME" OPENCLAW_HTTP_TIMEOUT="$good_value" \
    /bin/bash -c "source '${FIX:?}/repo/lib/config.sh'; echo \"\$OPENCLAW_HTTP_TIMEOUT\"" 2>/dev/null)
  [[ "$got" == "$((10#$good_value))" ]] && ok "accepts '$good_value' as $((10#$good_value))" || bad "valid '$good_value' gave '$got'"
done

echo "2. Thinking levels match OpenClaw 2026.9 (ALL_THINKING_LEVELS)"
for section in agents cron; do
  if python3 -c "
import json, sys
levels = json.load(open(sys.argv[1]))[sys.argv[2]]['thinking_levels']
want = ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'adaptive', 'max', 'ultra']
sys.exit(0 if levels == want else 1)" "$REPO_DIR/docs-schema.json" "$section"; then
    ok "$section.thinking_levels includes adaptive/max/ultra"
  else
    bad "$section.thinking_levels out of date"
  fi
done

echo "3. Plugin manifest check ignores non-plugin dirs"
ext="${FIX:?}/oc/extensions"
mkdir -p "$ext/good" "$ext/node_modules/dep" "$ext/framework/lib" "$ext/broken"
echo '{"id": "good", "configSchema": {"type": "object"}}' > "$ext/good/openclaw.plugin.json"
echo '{"name": "broken"}' > "$ext/broken/package.json"
out=$(env -i PATH="$PATH" HOME="$HOME" OPENCLAW_NATIVE=true OPENCLAW_MAC_CONFIG_DIR="${FIX:?}/oc" \
  OPENCLAW_GATEWAY_URL= /bin/bash -c "
    cd '$REPO_DIR'
    source lib/output.sh; source lib/config.sh; source lib/transport.sh; source tests/plugins.sh
    GATEWAY_LOGS=''
    test_plugins" 2>&1)
manifest_line=$(echo "$out" | grep -E 'manifest' | head -1)
# Regression: node_modules/ and framework/ (no manifest, no package.json) were reported as broken plugins.
if [[ "$manifest_line" == *"broken: missing manifest"* && "$manifest_line" != *node_modules* && "$manifest_line" != *framework* ]]; then
  ok "only the real plugin candidate without a manifest is flagged"
else
  bad "manifest check output: '$manifest_line'"
fi

echo "5. Native version probe ignores OPENCLAW_CONTAINER"
mkdir -p "${FIX:?}/bin"
cat > "${FIX:?}/bin/openclaw" <<'STUB'
#!/bin/bash
# Mimics the real CLI: an exported OPENCLAW_CONTAINER redirects it into a container.
if [ -n "${OPENCLAW_CONTAINER:-}" ]; then echo "No running container matched" >&2; exit 1; fi
echo "OpenClaw 2026.9.8 (fc23bc8)"
STUB
chmod +x "${FIX:?}/bin/openclaw"
out=$(env -i PATH="${FIX:?}/bin:$PATH" HOME="$HOME" OPENCLAW_NATIVE=true OPENCLAW_CONTAINER=openclaw-gateway \
  OPENCLAW_MAC_CONFIG_DIR="${FIX:?}/oc" OPENCLAW_GATEWAY_URL= /bin/bash -c "
    cd '$REPO_DIR'
    source lib/output.sh; source lib/config.sh; source lib/transport.sh; source tests/core.sh
    GATEWAY_INSPECT=''; GATEWAY_STATS=''
    test_core" 2>&1)
# Regression: the exported container name broke `openclaw --version` in native mode.
[[ "$out" == *"Version: 2026.9.8"* ]] && ok "native mode reads the CLI version with OPENCLAW_CONTAINER exported" \
  || bad "native version probe: $(echo "$out" | grep -i version)"

echo "6. Channel liveness keeps the token out of curl argv"
cat > "${FIX:?}/bin/curl" <<'STUB'
#!/bin/bash
printf '%s\n' "$@" > "$CURL_ARGV"
cat > "$CURL_STDIN"
echo '{"ok": true}'
STUB
chmod +x "${FIX:?}/bin/curl"
res=$(echo '{"channels": {"slack": {"botToken": "xoxb-SELFTEST-SENTINEL"}}}' | \
  CURL_ARGV="${FIX:?}/argv" CURL_STDIN="${FIX:?}/stdin" PATH="${FIX:?}/bin:$PATH" python3 "$REPO_DIR/lib/channel-liveness.py" slack)
# Regression: the bot token was passed as `-H "Authorization: Bearer <token>"` (visible in ps).
if [[ "$res" == "ok" ]] && ! grep -q SENTINEL "${FIX:?}/argv" && grep -q 'Authorization: Bearer xoxb-SELFTEST-SENTINEL' "${FIX:?}/stdin"; then
  ok "token sent via stdin header (-H @-), absent from argv"
else
  bad "liveness token handling: res='$res' argv=$(tr '\n' ' ' < "${FIX:?}/argv" 2>/dev/null)"
fi

echo "4. Every curl in tests/ is time-bounded"
unbounded=$(grep -n 'curl ' "$REPO_DIR"/tests/*.sh | grep -v -- '--max-time' || true)
[[ -z "$unbounded" ]] && ok "all curl calls carry --max-time" || bad "unbounded curl calls:"$'\n'"$unbounded"

echo "7. No curl call carries a second, hard-coded --max-time"
dupes=$(grep -n -- '--max-time' "$REPO_DIR"/tests/*.sh | awk -F'--max-time' 'NF > 2' || true)
# Regression: custom-provider.sh had `--max-time "$OPENCLAW_HTTP_TIMEOUT" ... --max-time 30`; curl uses the last one.
[[ -z "$dupes" ]] && ok "every curl uses only the shared timeout" || bad "duplicate --max-time:"$'\n'"$dupes"

echo "8. No secret is interpolated into a curl argv (static scan)"
# Flags shell lines passing a *KEY/*TOKEN/*SECRET/*PASS variable via -H/--header/
# -u/--user/--oauth2-bearer or a ?key=/&token= query, and Python curl argv lists
# whose -H value is not a string literal (e.g. "-H", prefix + token).
secret_argv_scan() {  # secret_argv_scan FILE... -> prints offending file:line, if any
  grep -n -i -E \
    -e '(-H|--header|-u|--user|--oauth2-bearer)[ =]+"?[^"]*\$\{?[A-Za-z_]*(key|token|secret|pass)' \
    -e '[?&][a-z_]*(key|token|secret)=\$' \
    -e '"(-H|--header|-u|--user)",[[:space:]]*[^"[:space:]]' \
    "$@" 2>/dev/null | grep -v -E '^([^:]+:)?[0-9]+:[[:space:]]*#' || true  # ignore comment lines
}
cat > "${FIX:?}/old-provider.sh" <<'OLD'
    base_code=$(curl -s -o /dev/null \
        -H "x-api-key: $OPENCLAW_CUSTOM_PROVIDER_KEY" \
        "$URL")
OLD
printf '%s\n' 'auth=$(curl -s -H "Authorization: Bearer $slack_token" https://x)' \
  'curl -s "https://api.example/v1?api_key=$API_KEY"' 'curl -u "$USER_NAME:$DB_PASS" https://x' \
  '["curl", "-s", "-H", auth_prefix + cred, url],' >> "${FIX:?}/old-provider.sh"
hits=$(secret_argv_scan "${FIX:?}/old-provider.sh" | wc -l | tr -d ' ')
[[ "$hits" == "5" ]] && ok "scanner flags all 5 known secret-in-argv shapes" || bad "scanner found ${hits}/5 known shapes"
scan_files=()
while IFS= read -r f; do scan_files+=("$f"); done < <(cd "$REPO_DIR" && find . \( -name '*.sh' -o -name '*.py' \) -not -path './.git/*' -not -path './selftest/*' | sort)
found=$(cd "$REPO_DIR" && secret_argv_scan "${scan_files[@]}")
[[ -z "$found" ]] && ok "no secret in curl argv across ${#scan_files[@]} scripts (incl. tests/local)" \
  || bad "secret interpolated into curl argv:"$'\n'"$found"

echo "9. Custom-provider probe sends the key on stdin, not argv (behavioural)"
ODD_MODEL='we"ird\model'  # contains a double quote and a backslash
mkdir -p "${FIX:?}/cpbin" "${FIX:?}/cp"
cat > "${FIX:?}/cpbin/curl" <<'STUB'
#!/bin/bash
n=0; for f in "$CP_DIR"/argv.*; do [ -e "$f" ] && n=$((n + 1)); done
printf '%s\n' "$@" > "$CP_DIR/argv.$n"
cat > "$CP_DIR/stdin.$n"
prev=""; for a in "$@"; do [ "$prev" = "-d" ] && printf '%s' "$a" > "$CP_DIR/body.$n"; prev="$a"; done
printf '200'
STUB
chmod +x "${FIX:?}/cpbin/curl"
out=$(env -i PATH="${FIX:?}/cpbin:$PATH" HOME="$HOME" CP_DIR="${FIX:?}/cp" \
  OPENCLAW_CUSTOM_PROVIDER_NAME=selftest OPENCLAW_CUSTOM_PROVIDER_URL=http://stub.invalid/v1/messages \
  OPENCLAW_CUSTOM_PROVIDER_KEY=sk-SELFTEST-SENTINEL OPENCLAW_CUSTOM_PROVIDER_MODELS="model-a,${ODD_MODEL}" \
  /bin/bash -c "
    cd '$REPO_DIR'
    source lib/output.sh; source lib/config.sh; source tests/custom-provider.sh
    test_custom_provider" 2>&1)
calls=0; for f in "${FIX:?}"/cp/argv.*; do [ -e "$f" ] && calls=$((calls + 1)); done
[[ "$calls" == "3" ]] && ok "probe made 3 requests (endpoint + 2 models)" || bad "expected 3 curl calls, got ${calls}: $out"
if ! grep -q SENTINEL "${FIX:?}"/cp/argv.* && [[ $(grep -l 'x-api-key: sk-SELFTEST-SENTINEL' "${FIX:?}"/cp/stdin.* | wc -l | tr -d ' ') == "$calls" ]]; then
  ok "API key absent from every curl argv and sent via stdin header"
else
  bad "API key leaked into argv or missing from stdin"
fi
# Regression: the model name was spliced into the JSON body unescaped.
if python3 -c 'import json, sys; b = json.load(open(sys.argv[1])); sys.exit(0 if b["model"] == sys.argv[2] else 1)' "${FIX:?}/cp/body.2" "$ODD_MODEL" 2>/dev/null; then
  ok "model name with quote/backslash yields a valid JSON body"
else
  bad "invalid JSON body for odd model name: $(cat "${FIX:?}/cp/body.2" 2>/dev/null)"
fi

echo "10. Context optimization stays off for a stock workspace unless opted in"
stock="${FIX:?}/stock-oc"
mkdir -p "$stock/workspace"
printf 'bootstrap\n' > "$stock/workspace/BOOTSTRAP.md"
printf 'readme\n' > "$stock/workspace/README.md"
printf 'agents\n' > "$stock/workspace/AGENTS.md"
printf '%s\n' '{"agents":{"defaults":{"humanDelay":{"minMs":800,"maxMs":2500}}}}' > "$stock/openclaw.json"

lean="${FIX:?}/lean-oc"
mkdir -p "$lean/workspace"
for f in AGENTS.md CLAUDE.md SOUL.md TOOLS.md IDENTITY.md USER.md HEARTBEAT.md MEMORY.md; do
  printf 'ok\n' > "$lean/workspace/$f"
done
printf '%s\n' '{"agents":{"defaults":{"humanDelay":{"minMs":0,"maxMs":0}}}}' > "$lean/openclaw.json"

# Copy the harness so this machine's .env cannot turn the flag on.
ctx_repo="${FIX:?}/ctxrepo"
mkdir -p "$ctx_repo/lib" "$ctx_repo/tests"
cp "$REPO_DIR/lib/output.sh" "$REPO_DIR/lib/config.sh" "$REPO_DIR/lib/transport.sh" "$ctx_repo/lib/"
cp "$REPO_DIR/tests/context.sh" "$ctx_repo/tests/"

default_flag=$(env -i PATH="$PATH" HOME="$HOME" /bin/bash -c "source '$ctx_repo/lib/config.sh'; printf '%s' \"\$OPENCLAW_STRICT_WORKSPACE\"")
[[ "$default_flag" == "false" ]] && ok "OPENCLAW_STRICT_WORKSPACE defaults to false" \
  || bad "strict-workspace default is '$default_flag'"

# $2 is the flag value. "-" means unset it before config.sh applies the default.
run_context() {
  local cfg="$1" strict="$2" section="$3"
  env -i PATH="$PATH" HOME="$HOME" \
    OPENCLAW_NATIVE=true \
    OPENCLAW_MAC_CONFIG_DIR="$cfg" \
    OPENCLAW_GATEWAY_URL= \
    OPENCLAW_STRICT_WORKSPACE="$strict" \
    OPENCLAW_MAX_WORKSPACE_MD_FILES=10 \
    OPENCLAW_MAX_WORKSPACE_MD_BYTES=8000 \
    OPENCLAW_MAX_BOOTSTRAP_TOKENS=2000 \
    OPENCLAW_FRAMEWORK_MD_FILES='AGENTS.md,CLAUDE.md,SOUL.md,TOOLS.md,IDENTITY.md,USER.md,HEARTBEAT.md,MEMORY.md' \
    OC_SECTION="$section" \
    OC_CONFIG_FILE="$cfg/openclaw.json" \
    OC_REPO="$ctx_repo" \
    /bin/bash -c '
      if [ "$OPENCLAW_STRICT_WORKSPACE" = "-" ]; then unset OPENCLAW_STRICT_WORKSPACE; fi
      source "$OC_REPO/lib/output.sh"
      source "$OC_REPO/lib/config.sh"
      source "$OC_REPO/lib/transport.sh"
      source "$OC_REPO/tests/context.sh"
      SECTION_FILTER="$OC_SECTION"
      GATEWAY_CONFIG=$(cat "$OC_CONFIG_FILE")
      test_context
      printf "COUNTS:%s:%s:%s\n" "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"
    '
}

out=$(run_context "$stock" - "")
counts=$(printf '%s\n' "$out" | grep '^COUNTS:' | tail -1)
if [[ "$counts" == "COUNTS:0:0:0" && "$out" != *"Context Optimization"* && "$out" != *"✗"* ]]; then
  ok "unset flag does not fail BOOTSTRAP.md, README.md, or a non-zero humanDelay"
else
  bad "default context run: ${counts:-missing} $(printf '%s' "$out" | tr '\n' ' ')"
fi

out=$(env -i PATH="$PATH" HOME="$HOME" \
  OPENCLAW_NATIVE=false \
  OPENCLAW_SSH_HOST= \
  OPENCLAW_DOCKER_BIN= \
  OPENCLAW_GATEWAY_URL= \
  OPENCLAW_STRICT_WORKSPACE=true \
  OC_SECTION=context \
  OC_CONFIG_FILE="$stock/openclaw.json" \
  OC_REPO="$ctx_repo" \
  /bin/bash -c '
    source "$OC_REPO/lib/output.sh"
    source "$OC_REPO/lib/config.sh"
    source "$OC_REPO/lib/transport.sh"
    source "$OC_REPO/tests/context.sh"
    SECTION_FILTER="$OC_SECTION"
    GATEWAY_CONFIG=$(cat "$OC_CONFIG_FILE")
    test_context
    printf "COUNTS:%s:%s:%s\n" "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"
  ')
counts=$(printf '%s\n' "$out" | grep '^COUNTS:' | tail -1)
if [[ "$counts" == "COUNTS:0:0:0" && "$out" == *"needs container access"* && "$out" != *"✗"* ]]; then
  ok "--section context without container access explains the prerequisite"
else
  bad "no-access hint: ${counts:-missing} $(printf '%s' "$out" | tr '\n' ' ')"
fi

out=$(run_context "$stock" false context)
counts=$(printf '%s\n' "$out" | grep '^COUNTS:' | tail -1)
if [[ "$counts" == "COUNTS:0:0:0" && "$out" == *"Set OPENCLAW_STRICT_WORKSPACE=true"* && "$out" != *"✗"* ]]; then
  ok "--section context explains the opt-in when the flag is off"
else
  bad "section hint: ${counts:-missing} $(printf '%s' "$out" | tr '\n' ' ')"
fi

out=$(run_context "$stock" TRUE "")
counts=$(printf '%s\n' "$out" | grep '^COUNTS:' | tail -1)
if [[ "$counts" == "COUNTS:0:0:0" && "$out" != *"Context Optimization"* ]]; then
  ok "only the exact value true enables context checks"
else
  bad "TRUE should not enable context checks: ${counts:-missing}"
fi

out=$(run_context "$stock" true "")
counts=$(printf '%s\n' "$out" | grep '^COUNTS:' | tail -1)
if [[ "$counts" == "COUNTS:4:4:0" \
  && "$out" == *"README.md in workspace root"* \
  && "$out" == *"BOOTSTRAP.md in workspace root"* \
  && "$out" == *"humanDelay:"* \
  && "$out" == *"Stale docs in workspace: BOOTSTRAP.md README.md"* ]]; then
  ok "opt-in still fails a stock workspace (README, BOOTSTRAP, humanDelay, extra docs)"
else
  bad "opt-in stock workspace: ${counts:-missing} $(printf '%s' "$out" | tr '\n' ' ')"
fi

out=$(run_context "$lean" true "")
counts=$(printf '%s\n' "$out" | grep '^COUNTS:' | tail -1)
if [[ "$counts" == "COUNTS:8:0:0" && "$out" == *"Context Optimization (8 tests)"* && "$out" != *"✗"* ]]; then
  ok "opt-in passes a lean workspace with humanDelay 0/0"
else
  bad "lean workspace: ${counts:-missing} $(printf '%s' "$out" | tr '\n' ' ')"
fi

echo ""
echo "Results: ${PASS}/$((PASS + FAIL)) passed, ${FAIL} failed"
[[ $FAIL -eq 0 ]]
