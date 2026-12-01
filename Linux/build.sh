#!/bin/bash

set -euo pipefail
shopt -s nullglob

cd "$(dirname "$0")"

if ! command -v fusermount &>/dev/null; then
    # Docker and many WSL setups don't have FUSE
    export APPIMAGE_EXTRACT_AND_RUN=1
fi

rm -rf staging/tmp
mkdir -p staging/tmp staging/linuxdeploy

swift build --package-path .. -c release --product devxtool
bin="$(swift build --package-path .. -c release --show-bin-path)"
strip "${bin}/devxtool"

curr_arch="$(uname -m)"
curr_git_info="$(curl -fsSL https://api.github.com/repos/linuxdeploy/linuxdeploy/git/refs/tags/continuous || true)"

if [[ -n "$curr_git_info" ]]; then
    if [[ -f staging/linuxdeploy/git.json ]]; then
        if ! cmp -s staging/linuxdeploy/git.json <(echo "$curr_git_info"); then
            echo "[info] Updating linuxdeploy"
            rm -rf staging/linuxdeploy/linuxdeploy.AppImage
        fi
    else
        echo "[info] Downloading linuxdeploy"
        rm -rf staging/linuxdeploy/linuxdeploy.AppImage
    fi
fi

if [[ ! -f staging/linuxdeploy/linuxdeploy.AppImage ]]; then
    curl -fSL "https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-${curr_arch}.AppImage" \
        -o staging/linuxdeploy/linuxdeploy.AppImage
    chmod +x staging/linuxdeploy/linuxdeploy.AppImage
    if [[ -n "$curr_git_info" ]]; then
        echo "$curr_git_info" > staging/linuxdeploy/git.json
    fi
fi

mkdir -p staging/tmp/AppDir/usr/bin
find "${bin}"/ -maxdepth 2 \( -name '*.resources' -o -name '*.bundle' \) -print0 \
    | xargs -0 -r -I {} cp -a {} "${PWD}/staging/tmp/AppDir/usr/bin/"

export LINUXDEPLOY_OUTPUT_VERSION="${XTOOL_VERSION:-unversioned}"
export LDAI_OUTPUT="staging/tmp/devxtool-${curr_arch}.AppImage"
export LDAI_UPDATE_INFORMATION="gh-releases-zsync|crepuscoloh|devxtool|latest|devxtool-${curr_arch}.AppImage.zsync"

./staging/linuxdeploy/linuxdeploy.AppImage \
    --appdir staging/tmp/AppDir \
    --output appimage \
    -e "${bin}/devxtool" \
    -d appimage.desktop \
    -i xtool.png

mkdir -p packages
mv -f "staging/tmp/devxtool-${curr_arch}.AppImage" packages/
if [[ -f "./devxtool-${curr_arch}.AppImage.zsync" ]]; then
    mv -f "./devxtool-${curr_arch}.AppImage.zsync" packages/
fi

# Build WSL / no-FUSE portable bundle directly from the self-contained AppDir
wsl_stage="staging/tmp/devxtool-wsl-${curr_arch}"
mkdir -p "${wsl_stage}"
cp -a staging/tmp/AppDir "${wsl_stage}/runtime"
ln -sf devxtool "${wsl_stage}/runtime/usr/bin/xtool"

cat > "${wsl_stage}/install.sh" <<'EOF'
#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INSTALL_ROOT="${DEVXTOOL_INSTALL_DIR:-/usr/local/lib/devxtool}"
BIN_DIR="${DEVXTOOL_BIN_DIR:-/usr/local/bin}"

SUDO=""
if [[ ! -w "$(dirname "$INSTALL_ROOT")" || ! -w "$BIN_DIR" ]]; then
    if command -v sudo &>/dev/null; then
        SUDO="sudo"
    fi
fi

echo "Installing devxtool to ${INSTALL_ROOT}..."
$SUDO rm -rf "${INSTALL_ROOT}"
$SUDO mkdir -p "${INSTALL_ROOT}" "${BIN_DIR}"
$SUDO cp -a "${SCRIPT_DIR}/runtime/." "${INSTALL_ROOT}/"

$SUDO tee "${BIN_DIR}/devxtool" >/dev/null <<WRAPPER
#!/bin/bash
exec "${INSTALL_ROOT}/AppRun" "\$@"
WRAPPER
$SUDO chmod +x "${BIN_DIR}/devxtool"
$SUDO ln -fs "${BIN_DIR}/devxtool" "${BIN_DIR}/xtool"

echo "Installed successfully!"
echo "  - Run 'devxtool doctor' to verify your WSL/Linux environment"
echo "  - Run 'devxtool ui' to launch the graphical interface in your browser"
EOF
chmod +x "${wsl_stage}/install.sh"

tar -czf "packages/devxtool-wsl-${curr_arch}.tar.gz" -C "staging/tmp" "devxtool-wsl-${curr_arch}"
cp -f install-wsl.sh packages/install-wsl.sh

(
    cd packages
    sha256sum "devxtool-${curr_arch}.AppImage" "devxtool-wsl-${curr_arch}.tar.gz" install-wsl.sh > SHA256SUMS.txt
)

rm -rf staging/tmp

echo "[info] Built packages:"
ls -lh packages/
