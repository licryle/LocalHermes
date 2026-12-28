# Custom Hermes image: base agent image + nix + gh CLI from Debian,
# baked in so agents can build/test flake-based projects (nix develop -c ...)
# and manage GitHub issues without runtime downloads.
FROM docker.io/nousresearch/hermes-agent:stable

# --- nix + gh (Debian packages) -----------------------------------------
# sandbox = false is required: nested sandboxes fail under rootless podman.
# build-users-group is empty (single-user style, no daemon): the nix CLI
# operates directly on /nix, owned by UID 1000 — the hermes user after the
# image's stage2 hook remaps it to $HERMES_UID.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends nix-bin gh; \
    rm -rf /var/lib/apt/lists/*; \
    mkdir -p /etc/nix /nix; \
    printf '%s\n' \
        'sandbox = false' \
        'build-users-group =' \
        'experimental-features = nix-command flakes' \
        > /etc/nix/nix.conf; \
    chown -R 1000:1000 /nix