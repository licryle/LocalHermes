#!/bin/sh
# First-boot bootstrap: register the local QEngine and OpenCode ACP endpoints
# in /opt/data/config.yaml if missing, then exec Hermes.
set -eu

CONFIG=/opt/data/config.yaml

if [ -f "$CONFIG" ]; then
  if ! hermes config get providers.qengine >/dev/null 2>&1; then
    echo "[bootstrap] adding QEngine endpoint"
    hermes config set providers.qengine '{"name":"QEngine Local","base_url":"http://qengine:8085/v1","discover_models":true}'
  fi

  if ! hermes config get providers.opencode-free >/dev/null 2>&1; then
    echo "[bootstrap] adding OpenCode endpoint"
    hermes config set providers.opencode-free '{"name":"OpenCode Free Cloud","base_url":"http://opencode:4097/v1","discover_models":true}'
  fi
fi

# --- GitHub CLI + git identity (idempotent) -------------------------------
# Installs gh so agent skills (backlog-triage, issue-workflow) and workers can
# manage issues and push. Skipped when gh is already on PATH.
if ! command -v gh >/dev/null 2>&1; then
  GH_VERSION=2.108.0
  echo "[bootstrap] installing gh $GH_VERSION"
  if curl -fsSL "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_amd64.tar.gz" -o /tmp/gh.tar.gz; then
    tar -xzf /tmp/gh.tar.gz -C /tmp
    mkdir -p /opt/data/bin
    install "/tmp/gh_${GH_VERSION}_linux_amd64/bin/gh" /opt/data/bin/gh
    rm -rf /tmp/gh.tar.gz "/tmp/gh_${GH_VERSION}_linux_amd64"
  else
    echo "[bootstrap] WARNING: gh download failed; GitHub skills will not work"
  fi
fi

# Git identity + push auth: gh doubles as the credential helper, so `git
# push` authenticates with $GH_TOKEN automatically. Identity comes from .env
# (GIT_USER_NAME / GIT_USER_EMAIL) via the container environment.
git config --global user.name "${GIT_USER_NAME:-Hermes Agent}"
git config --global user.email "${GIT_USER_EMAIL:-noreply@nodomain.none}"
git config --global credential.helper '!gh auth git-credential'
# Host-mounted repos (UID 1000) look like foreign ownership to the container.
git config --global safe.directory '*'

exec hermes "$@"
