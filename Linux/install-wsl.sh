#!/bin/bash
# One-line installer for devxtool on WSL (Windows Subsystem for Linux) and Linux.
# Usage:
#   curl -fsSL https://github.com/crepuscoloh/devxtool/releases/latest/download/install-wsl.sh | bash

set -euo pipefail

REPO="${DEVXTOOL_REPO:-crepuscoloh/devxtool}"
VERSION="${DEVXTOOL_VERSION:-latest}"
ARCH="$(uname -m)"

case "$ARCH" in
    x86_64|amd64) ARCH="x86_64" ;;
    aarch64|arm64) ARCH="aarch64" ;;
    *)
        echo "Unsupported architecture: $ARCH" >&2
        exit 1
        ;;
esac

if [[ "$VERSION" == "latest" ]]; then
    URL="https://github.com/${REPO}/releases/latest/download/devxtool-wsl-${ARCH}.tar.gz"
else
    URL="https://github.com/${REPO}/releases/download/${VERSION}/devxtool-wsl-${ARCH}.tar.gz"
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Downloading devxtool (${VERSION}, ${ARCH}) for WSL/Linux..."
curl -fL "$URL" -o "${TMP_DIR}/devxtool-wsl.tar.gz"

echo "Extracting bundle..."
tar -xzf "${TMP_DIR}/devxtool-wsl.tar.gz" -C "${TMP_DIR}"

bash "${TMP_DIR}/devxtool-wsl-${ARCH}/install.sh"
