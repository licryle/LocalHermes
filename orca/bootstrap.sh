#!/bin/sh
set -eu

export HOME=/home/orca
export PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin"

setpriv --reuid orca --regid orca --init-groups -- \
    env \
      HOME=/home/orca \
      PATH="$PATH" \
      GIT_USER_NAME="${GIT_USER_NAME:?Missing GIT_USER_NAME}" \
      GIT_USER_EMAIL="${GIT_USER_EMAIL:?Missing GIT_USER_EMAIL}" \
      GH_TOKEN="${GH_TOKEN:-}" \
      sh -c '
        git config --global user.name "$GIT_USER_NAME"
        git config --global user.email "$GIT_USER_EMAIL"

        if [ -n "$GH_TOKEN" ]; then
            printf "%s" "$GH_TOKEN" |
                gh auth login --hostname github.com --with-token
            gh auth setup-git
        fi
      '

echo "[bootstrap] Git identity and GitHub configured."