#!/usr/bin/env bash

# Publish script for npm packages
# Pushes to the internal npm repo if this version isn't already on there.
#
# This repo is public, so nothing that identifies the internal registry is
# committed here. These must be set in the environment (GitHub Actions secrets in CI):
#   NEXUS_URL           registry host and path, no https://, no trailing slash
#   NEXUS_USER                Nexus user to publish as
#   NEXUS_PASSWORD_OP_REF     1Password reference to that user's password (op://...)
#   OP_SERVICE_ACCOUNT_TOKEN  1Password service account token

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m' # No colour

ROOT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )
cd "$ROOT_DIR"

# Workflow logs on a public repo are public. GitHub masks secret values as given,
# but not values derived from them (the bare host, the base64 auth) or values read
# at run time (the password from 1Password), so mask those explicitly.
mask() {
    if [ "${GITHUB_ACTIONS:-}" = "true" ] && [ -n "$1" ]; then
        echo "::add-mask::$1"
    fi
}

if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
    MODE="ci"
else
    MODE="local"
fi

if [ "$MODE" = "ci" ]; then
    MISSING=""
    for VAR in NEXUS_URL NEXUS_USER NEXUS_PASSWORD_OP_REF OP_SERVICE_ACCOUNT_TOKEN; do
        [ -n "${!VAR:-}" ] || MISSING="${MISSING} ${VAR}"
    done
    if [ -n "$MISSING" ]; then
        echo -e "${RED}x Missing required environment variables:${MISSING}${NC}"
        exit 1
    fi

    REPO_URL="${NEXUS_URL#https://}"   # tolerate a scheme
    REPO_URL="${REPO_URL%/}"           # tolerate a trailing slash
    mask "$REPO_URL"
    mask "${REPO_URL%%/*}"             # the host on its own, e.g. "getaddrinfo ENOTFOUND <host>"

    # Keep these as shell variables but stop exporting them, so no child process inherits them
    export -n NEXUS_URL NEXUS_USER NEXUS_PASSWORD_OP_REF
else
    # Local: use the .npmrc that localsetup.sh writes from nexus.env.
    # npm reads a project .npmrc ahead of NPM_CONFIG_USERCONFIG, so CI's temp config
    # would be overridden by it anyway.
    if [ ! -s .npmrc ]; then
        echo -e "${RED}x No .npmrc (or it is empty). Run ./localsetup.sh first${NC}"
        exit 1
    fi
    # The package is built from the working tree, so don't publish uncommitted changes
    if [ -n "$(git status --porcelain)" ]; then
        echo -e "${RED}x You have uncommitted changes. Commit or stash them before publishing${NC}"
        exit 1
    fi
fi



PKG_NAME="$(node -p "require('./package.json').name")"
PKG_VERSION="$(node -p "require('./package.json').version")"


# Build before any credentials are in the environment.
# env -u strips the 1Password token so build tools (rollup and its plugins) can't read it.
echo -e "${YELLOW}[1/4] Building ${PKG_NAME}@${PKG_VERSION}...${NC}"
if ! env -u OP_SERVICE_ACCOUNT_TOKEN npm run build; then
    echo -e "${RED}x Build failed${NC}"
    exit 1
fi


# Get Nexus credentials
if [ "$MODE" = "ci" ]; then
    echo -e "${YELLOW}[2/4] Reading Nexus credentials from 1Password...${NC}"
    if ! NEXUSPASSWORD="$(op read "$NEXUS_PASSWORD_OP_REF")" || [ -z "$NEXUSPASSWORD" ]; then
        echo -e "${RED}x Unable to read the Nexus password from 1Password. Aborting${NC}"
        echo -e "${RED}  Check NEXUS_PASSWORD_OP_REF and that the service account can read its vault${NC}"
        exit 1
    fi
    mask "$NEXUSPASSWORD"

    # Once the Nexus creds are obtained the OP service token is not needed
    unset OP_SERVICE_ACCOUNT_TOKEN


    # base64 of user:password for npm's _auth
    NEXUS_AUTH="$(printf '%s:%s' "$NEXUS_USER" "$NEXUSPASSWORD" | base64 | tr -d '\n')"
    unset NEXUSPASSWORD
    mask "$NEXUS_AUTH"
    export NEXUS_AUTH

    # Temp npm user config, removed on exit.
    NPMRC_TMP="$(mktemp)"
    trap 'rm -f "$NPMRC_TMP"' EXIT
    {
        echo "@hmxlabs:registry=https://${REPO_URL}/"
        echo "//${REPO_URL}/:_auth=\${NEXUS_AUTH}"
    } > "$NPMRC_TMP"
    export NPM_CONFIG_USERCONFIG="$NPMRC_TMP"
else
    echo -e "${YELLOW}[2/4] using Nexus credentials from .npmrc (written by localsetup.sh)${NC}"
fi


# Fail early with a clear message if this version is already on Nexus
# (Nexus would reject it anyway, but with a less obvious E400).
# npm view exits 1 both for "not found" (E404) and for network/auth errors, so only E404 means "not published".
echo -e "${YELLOW}[3/4] Checking ${PKG_NAME}@${PKG_VERSION} is not already on Nexus...${NC}"
if VIEW_OUT="$(npm view "${PKG_NAME}@${PKG_VERSION}" version 2>&1)"; then
    echo -e "${RED}x ${PKG_NAME}@${PKG_VERSION} is already on Nexus. Bump the version in package.json${NC}"
    exit 1
elif ! grep -q "E404" <<< "$VIEW_OUT"; then
    echo -e "${RED}x Could not check Nexus for ${PKG_NAME}@${PKG_VERSION}:${NC}"
    echo "$VIEW_OUT"
    exit 1
fi


# Publish package to nexus. --ignore-scripts: dist/ was built in the first step, and no
# lifecycle scripts should run while NEXUS_AUTH is in the env
echo -e "${YELLOW}[4/4] Publishing package to Nexus...${NC}"
if ! npm publish --ignore-scripts; then
    echo -e "${RED}x Failed to publish to Nexus${NC}"
    exit 1
fi
echo -e "${GREEN}✓ Successfully published ${PKG_NAME}@${PKG_VERSION}${NC}"