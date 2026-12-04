#!/usr/bin/env bash

# Local dev setup: writes a gitignored .npmrc with your Nexus credentials.
#
# Credentials are taken from, in order:
#   1. NEXUS_USER / NEXUS_PASSWORD / NEXUS_URL already set in the environment
#   2. nexus.env in the repo root (gitignored; copy nexus.env.example)
#   3. an interactive prompt
#
# Re-run any time your credentials change.

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'; NC='\033[0m'
log() { echo -e "${YELLOW}$*${NC}"; }
ok()  { echo -e "${GREEN}✓ $*${NC}"; }
die() { echo -e "${RED}x $*${NC}" >&2; exit 1; }

ROOT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )

NPMRC_FILE="$ROOT_DIR/.npmrc"
ENV_FILE="$ROOT_DIR/nexus.env"   # not .env: CRA loads .env into every start/build/test

cd "$ROOT_DIR"

# ---------------------------------------------------------------------------
# Refuse to write credentials into a file git would commit
# ---------------------------------------------------------------------------
if git ls-files --error-unmatch .npmrc >/dev/null 2>&1; then
    die ".npmrc is tracked by git; run 'git rm --cached .npmrc' first"
fi
git check-ignore -q .npmrc || die ".npmrc is not gitignored; add it to .gitignore first"

# ---------------------------------------------------------------------------
# Load NEXUS_USER / NEXUS_PASSWORD from nexus.env (real env vars take precedence).
# Parsed rather than sourced so $, backticks, spaces and = in the password
# are taken literally and nothing in the file is executed.
# ---------------------------------------------------------------------------
load_env_file()
{
    local line key value dq='^"(.*)"$' sq="^'(.*)'$"
    [[ -f "$1" ]] || return 0
    git check-ignore -q "$1" || die "$1 is not gitignored (or is tracked); refusing to use it"
    log "Reading credentials from ${1##*/}..."
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"             # tolerate CRLF line endings
        line="${line#export }"           # tolerate 'export KEY=value'
        [[ "$line" == *=* ]] || continue
        key="${line%%=*}"
        value="${line#*=}"
        case "$key" in NEXUS_URL|NEXUS_USER|NEXUS_PASSWORD) ;; *) continue ;; esac
        if [[ $value =~ $dq || $value =~ $sq ]]; then value="${BASH_REMATCH[1]}"; fi
        if [[ -z "${!key:-}" ]]; then printf -v "$key" '%s' "$value"; fi
    done < "$1"
}
load_env_file "$ENV_FILE"

# ---------------------------------------------------------------------------
# Prompt for anything still missing
# ---------------------------------------------------------------------------
NEXUS_USER="${NEXUS_USER:-}"
NEXUS_PASSWORD="${NEXUS_PASSWORD:-}"
NEXUS_URL="${NEXUS_URL:-}"
[[ -n "$NEXUS_URL" ]] || read -rp "Nexus registry (host/path, no https://): " NEXUS_URL
NEXUS_URL="${NEXUS_URL#https://}"; NEXUS_URL="${NEXUS_URL%/}"
[[ -n "$NEXUS_URL" ]] || die "Nexus URL is required"
[[ -n "$NEXUS_USER" ]]     || read -rp "Nexus username: " NEXUS_USER
[[ -n "$NEXUS_PASSWORD" ]] || { read -rsp "Nexus password: " NEXUS_PASSWORD; echo; }
[[ -n "$NEXUS_USER" && -n "$NEXUS_PASSWORD" ]] || die "Username and password are required"

auth="$(printf '%s:%s' "$NEXUS_USER" "$NEXUS_PASSWORD" | base64 | tr -d '\n')"
unset NEXUS_PASSWORD

# ---------------------------------------------------------------------------
# Write .npmrc, readable only by you
# ---------------------------------------------------------------------------
rm -f "$NPMRC_FILE"                # so the new file is created fresh with the umask below
(
    umask 077
    {
        echo "@hmxlabs:registry=https://${NEXUS_URL}/"
        echo "//${NEXUS_URL}/:_auth=${auth}"
    } > "$NPMRC_FILE"
)
ok "Wrote $NPMRC_FILE"

# ---------------------------------------------------------------------------
# Check the credentials work (npm picks up the project .npmrc from here)
# ---------------------------------------------------------------------------
log "Checking access to Nexus..."
if ! version="$(npm view @hmxlabs/navbar version)"; then
    die "Could not read @hmxlabs/navbar from Nexus; check the credentials in ${ENV_FILE##*/} and re-run"
fi
ok "Nexus credentials work (@hmxlabs/navbar latest: $version)"