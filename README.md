# Hermes

A self-hosted AI stack, run with Podman Compose on a single NVIDIA GPU machine.

Four services cooperate:

| Service    | Image                                | Role                                                                 |
|------------|--------------------------------------|----------------------------------------------------------------------|
| `hermes`   | built from `./hermes`                | Agent gateway: webapp + Telegram bot. Web UI on port `9120`. Custom image bakes nix + gh. |
| `qengine`  | `ghcr.io/bpx03/qengine:vision`       | Local OpenAI-compatible inference server (vision enabled), GPU-backed. |
| `opencode` | built from `./opencode`              | OpenCode ACP sidecar exposing a free cloud model catalog as an OpenAI-compatible API. |
| `orca`     | `ghcr.io/mradam/orca-ide:latest`     | Headless Orca IDE server: web client + desktop-app pairing on port `6768`. |

```
                 ┌────────────┐
  :9120 ───────► │   hermes   │
                 └──┬──────┬──┘
        qengine-net │      │ opencode-net
           ┌────────▼──┐  ┌▼───────────────┐
           │  qengine  │  │    opencode    │
           │   :8085   │  │  sidecar :4097 │
           └─────┬─────┘  └────────────────┘
                 │
           NVIDIA GPU (CDI)

  :6768 ───────► ┌───────┐
                 │ orca  │  headless Orca IDE server: browser web client
                 └───────┘  + desktop-app pairing (state in ./orca)
```

- **qengine** serves local models from `./qengine/models` (override with `QENGINE_MODELS_DIR`).
- **opencode** runs the [OpenCode](https://opencode.ai) agent over ACP and exposes
  `/v1/models` and `/v1/chat/completions` (including streamed reasoning/thinking)
  on port `4097` inside the compose network. Callers must pick a model from
  `/v1/models`; there is no default.
- **hermes** discovers both endpoints automatically on first boot (see below)
  and lets you select any model from the dashboard or via Telegram.
- **orca** runs a headless [Orca](https://github.com/stablyai/orca) IDE server
  (web client + desktop-app pairing on port `6768`); see below.

## Requirements

- Linux with an NVIDIA GPU and working drivers.
- Podman with the CDI nvidia spec available.
- Nix (optional, but recommended): `flake.nix` provides a dev shell with
  `podman-compose` and `nvidia-container-toolkit`.

## Setup

1. Enter the dev shell (loads podman-compose and fixes the CDI nvidia spec):

   ```sh
   direnv allow        # or: nix develop
   ```

2. Create `.env` with at least:

   ```sh
   HOST_UID=$(id -u)
   HOST_GID=$(id -g)

   # Hermes dashboard basic auth
   HERMES_DASHBOARD_BASIC_AUTH_USERNAME=admin
   HERMES_DASHBOARD_BASIC_AUTH_PASSWORD=<pick one>

   # Hermes Telegram bot (optional)
   TELEGRAM_BOT_TOKEN=<bot token>
   TELEGRAM_USER_ID=<your telegram user id>

   # QEngine
   QENGINE_MODELS_DIR=/path/to/models   # defaults to ./qengine/models
   QE_MODEL=Qwen4-35B-A3B-QE-KF
   ```

3. Put your GGUF/model files in `$QENGINE_MODELS_DIR` (default `./qengine/models`).

4. Start the stack:

   ```sh
   podman-compose up -d --build
   ```

   The `opencode` image is built from `./opencode/Dockerfile` on first run.

## Environment variables

| Variable | Service | Default | Description |
|---|---|---|---|
| `HOST_UID` / `HOST_GID` | hermes, orca | – | UID/GID the hermes process runs as; passed to orca as `PUID`/`PGID`. |
| `HERMES_PORT` | hermes | `9120` | Dashboard/gateway port (bound to 127.0.0.1). |
| `HERMES_DASHBOARD_BASIC_AUTH_USERNAME` / `_PASSWORD` | hermes | – | Basic auth for the web dashboard. |
| `TELEGRAM_BOT_TOKEN`, `TELEGRAM_USER_ID` | hermes | – | Telegram bot credentials. |
| `QENGINE_PORT` | qengine | `8085` | OpenAI-compatible API port. |
| `QENGINE_METRICS_PORT` | qengine | `9395` | Prometheus metrics port. |
| `QE_GPUS` | qengine | `0` | CUDA device index. |
| `QE_MODEL` | qengine | `Qwen4-35B-A3B-QE-KF` | Model directory name under the models dir. |
| `QENGINE_MODELS_DIR` | qengine | `./qengine/models` | Host directory with model files. |
| `QENGINE_MAX_CTX` | qengine | unset | Context per conversation, passed to the server as `--max-ctx` (token counts accept `262144`, `512K`, `1M` forms). Unset: the engine fits the context to the GPU memory itself. |
| `ADAPTER_API_KEY` | opencode | empty | If set, `/v1/*` on the sidecar requires `Authorization: Bearer <key>`. |
| `OPENCODE_PASSWORD` | opencode | empty | Passed through to the OpenCode agent. |
| `ORCA_PORT` | orca | `6768` | Orca server port (bound to 127.0.0.1). |
| `ORCA_PAIRING_ADDRESS` | orca | `127.0.0.1` | Address embedded in the desktop-app pairing URL. |

## Hermes provider bootstrap

`hermes/bootstrap.sh` runs before the gateway starts (compose mounts it as
`/opt/bootstrap.sh`). On first boot it registers two custom endpoints in
`./hermes/data/config.yaml` if they are missing:

- `providers.qengine` → `http://qengine:8085/v1`
- `providers.opencode-free` → `http://opencode:4097/v1`

Both use `discover_models: true`, so the model lists come from each endpoint's
`/v1/models`. No default model is set — pick one in the webapp or via the
`hermes` CLI.

It also enables the gateway Webapp (`webapp.enabled: true` on `0.0.0.0:9120`,
which replaces the deprecated standalone dashboard) and sets its sign-in
credentials from `HERMES_DASHBOARD_BASIC_AUTH_USERNAME` /
`HERMES_DASHBOARD_BASIC_AUTH_PASSWORD`. The script is idempotent: existing
entries and any user edits to `config.yaml` are left untouched.

## Orca headless IDE server

`orca` runs the official Orca runtime headless using the community image
`ghcr.io/mradam/orca-ide`: repos, terminals, tabs and agent sessions live in
the container while you connect from a browser or the Orca desktop app.

Two local entry points, both served on port `6768` (bound to 127.0.0.1):

1. **Browser web client** — open `http://127.0.0.1:${ORCA_PORT:-6768}/`.
   The container serves it itself; nothing to configure.
2. **Desktop app** — copy the pairing URL printed by `podman logs orca` and
   paste it into **Settings → Remote Orca Servers → Add Server**. The server
   side is automatic (`ORCA_PAIRING_ADDRESS`); the desktop app needs this
   one-time manual paste — there is no way to register a server from here.

> **Warning:** the pairing URL grants full shell access to the container.
> Keep the port on `127.0.0.1` (the default); only move it to a LAN/tailnet
> address (set `ORCA_PAIRING_ADDRESS` to match) on a private network.

The image bundles `gh` but no agent CLIs. Install them once as the `orca`
user — they persist on the `./orca` volume across image updates:

```sh
podman exec -it -u orca orca bash -l
gh auth login
# e.g. curl -fsSL https://claude.ai/install.sh | bash
```

`./workspace` is mounted into the container at `/home/orca/workspace`.

## Notes

- All published ports bind to `127.0.0.1`; the services talk to each other over
  the internal `opencode-net` / `qengine-net` networks.
- `.envrc` rewrites `/etc/cdi/nvidia.yaml` into `.cdi/nvidia.yaml` because the
  system spec can reference a garbage-collected nvidia-ctk path; `containers.conf`
  points the engine at that directory.
- `./hermes/` holds the Hermes image build (`Dockerfile`, `bootstrap.sh`);
  `./hermes/data/` is the persistent state volume
  (config, logs, sessions). `./workspace/` is the shared workspace mounted
  into hermes, opencode and orca.
- The sidecar health check hits `http://127.0.0.1:4097/health` inside the
  container; the port is not published to the host.
- `./orca/` holds the Orca server state (repos, credentials, installed agent
  CLIs) and is gitignored. There is no keyring in the container, so secrets
  are stored unencrypted on that volume — protect it.