# Hermes

A self-hosted AI stack, run with Podman Compose on a single NVIDIA GPU machine.

Three services cooperate:

| Service    | Image                                | Role                                                                 |
|------------|--------------------------------------|----------------------------------------------------------------------|
| `hermes`   | built from `./hermes`                | Agent gateway: webapp + Telegram bot. Web UI on port `9120`. Custom image bakes nix + gh. |
| `qengine`  | `ghcr.io/bpx03/qengine:vision`       | Local OpenAI-compatible inference server (vision enabled), GPU-backed. |
| `opencode` | built from `./opencode`              | OpenCode ACP sidecar exposing a free cloud model catalog as an OpenAI-compatible API. |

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
```

- **qengine** serves local models from `./qengine/models` (override with `QENGINE_MODELS_DIR`).
- **opencode** runs the [OpenCode](https://opencode.ai) agent over ACP and exposes
  `/v1/models` and `/v1/chat/completions` (including streamed reasoning/thinking)
  on port `4097` inside the compose network. Callers must pick a model from
  `/v1/models`; there is no default.
- **hermes** discovers both endpoints automatically on first boot (see below)
  and lets you select any model from the dashboard or via Telegram.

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
| `HOST_UID` / `HOST_GID` | hermes | – | UID/GID the hermes process runs as. |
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

## Notes

- All published ports bind to `127.0.0.1`; the services talk to each other over
  the internal `opencode-net` / `qengine-net` networks.
- `.envrc` rewrites `/etc/cdi/nvidia.yaml` into `.cdi/nvidia.yaml` because the
  system spec can reference a garbage-collected nvidia-ctk path; `containers.conf`
  points the engine at that directory.
- `./hermes/` holds the Hermes image build (`Dockerfile`, `bootstrap.sh`);
  `./hermes/data/` is the persistent state volume
  (config, logs, sessions). `./workspace/` is the shared workspace mounted
  into both hermes and opencode.
- The sidecar health check hits `http://127.0.0.1:4097/health` inside the
  container; the port is not published to the host.