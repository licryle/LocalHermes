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

exec hermes "$@"
