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

  # Webapp replaces the deprecated standalone dashboard: the gateway serves
  # it itself on webapp.host:webapp.port (compose publishes 9120).
  if [ "$(hermes config get webapp.enabled 2>/dev/null || echo false)" != "true" ]; then
    echo "[bootstrap] enabling gateway webapp on 0.0.0.0:9120"
    hermes config set webapp '{"enabled":true,"host":"0.0.0.0","port":9120}'
  fi

  # Webapp sign-in credentials from .env (via container environment).
  if [ -n "${HERMES_DASHBOARD_BASIC_AUTH_PASSWORD:-}" ]; then
    printf '%s\n' "$HERMES_DASHBOARD_BASIC_AUTH_PASSWORD" | \
      hermes webapp password \
        --username "${HERMES_DASHBOARD_BASIC_AUTH_USERNAME:-admin}" \
        --password-stdin >/dev/null
  fi

  # Agent sessions should work in the shared workspace mount (/workspace),
  # not the gateway's install dir (/opt/hermes, where terminal.cwd "." would
  # resolve). Only touched while cwd is still the stock "." / unset.
  case "$(hermes config get terminal.cwd 2>/dev/null || echo .)" in
    .|"")
      echo "[bootstrap] terminal.cwd=/workspace"
      hermes config set terminal.cwd /workspace
      ;;
  esac

  # Tool subprocesses (the agent's terminal) default to HOME=$HERMES_HOME/home
  # inside containers, which sees neither the git identity nor the gh credential
  # store bootstrap writes to /opt/data. Force the real OS home (/opt/data).
  case "$(hermes config get terminal.home_mode 2>/dev/null || echo auto)" in
    auto|"")
      echo "[bootstrap] terminal home_mode=real"
      hermes config set terminal.home_mode real
      ;;
  esac

  # Forward GH_TOKEN into agent terminal sessions (the local-backend equivalent
  # of docker_forward_env; credential-suffixed names only travel this route).
  case "$(hermes config get terminal.env_passthrough 2>/dev/null || echo '[]')" in
    *GH_TOKEN*) ;;
    "[]"|"")
      echo "[bootstrap] forwarding GH_TOKEN to terminal tools"
      hermes config set terminal.env_passthrough '["GH_TOKEN"]'
      ;;
    *)
      echo "[bootstrap] terminal.env_passthrough customized; leaving as-is"
      ;;
  esac

  # Default inference routes to the local QEngine endpoint. The stock default
  # (provider "auto", anthropic/claude-opus-4.6) resolves to nothing without
  # API keys, which makes Telegram/CLI messages fail with "not connected to
  # any AI provider". Only touched while provider is still the stock "auto".
  case "$(hermes config get model.provider 2>/dev/null || echo auto)" in
    auto|"")
      MODEL="${HERMES_DEFAULT_MODEL:-qwen4-35b-a3b-qengine}"
      echo "[bootstrap] defaulting model to qengine/$MODEL"
      hermes config set model.provider qengine
      hermes config set model.default "$MODEL"
      ;;
  esac
fi

# --- Git identity + push auth -------------------------------------------
# gh is baked into the image (Debian package). It doubles as the credential
# helper, so `git push` authenticates with $GH_TOKEN automatically. Identity
# comes from .env (GIT_USER_NAME / GIT_USER_EMAIL) via the container env.
git config --global user.name "${GIT_USER_NAME:-Hermes Agent}"
git config --global user.email "${GIT_USER_EMAIL:-noreply@nodomain.none}"
git config --global credential.helper '!gh auth git-credential'
# Host-mounted repos (UID 1000) look like foreign ownership to the container.
git config --global safe.directory '*'

# Persist the gh token in the credential store (hosts.yml) as well as the env
# var: agent shell tools may run with a scrubbed environment, and then
# GH_TOKEN is invisible — without this, `gh auth status` reports "not
# logged in" inside the agent. We write the store directly because
# `gh auth login` rejects tokens missing the read:org scope (this PAT lacks
# it). Add read:org to the PAT to switch back to `gh auth login`.
if [ -n "${GH_TOKEN:-}" ]; then
  mkdir -p "$HOME/.config/gh"
  printf 'github.com:\n    oauth_token: %s\n' "$GH_TOKEN" \
    > "$HOME/.config/gh/hosts.yml"
  chmod 600 "$HOME/.config/gh/hosts.yml"
fi

exec hermes "$@"
