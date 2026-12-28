FROM ghcr.io/anomalyco/opencode:latest

USER root

RUN apk add --no-cache nodejs

WORKDIR /workspace

CMD ["node", "/opt/acp-sidecar/server.mjs"]