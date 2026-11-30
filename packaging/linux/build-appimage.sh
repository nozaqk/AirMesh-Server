#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-1.4.0}"
STAGE_DIR="${2:-dist/stage-linux}"
OUT_DIR="${3:-dist}"
APPIMAGETOOL_BIN="${APPIMAGETOOL:-appimagetool}"
APPDIR="$(mktemp -d)"
trap 'rm -rf "$APPDIR"' EXIT

if ! command -v "$APPIMAGETOOL_BIN" >/dev/null 2>&1; then
  echo "appimagetool is required on PATH (or set APPIMAGETOOL=/path/to/appimagetool)" >&2
  exit 1
fi
if [ ! -x "$STAGE_DIR/desktop/airmesh-server-desktop" ]; then
  echo "Expected built Qt desktop binary at $STAGE_DIR/desktop/airmesh-server-desktop" >&2
  exit 1
fi

mkdir -p \
  "$APPDIR/usr/bin" \
  "$APPDIR/usr/lib/airmesh-server" \
  "$APPDIR/usr/share/icons/hicolor/128x128/apps" \
  "$OUT_DIR"

cp -a "$STAGE_DIR/runtime" "$APPDIR/usr/lib/airmesh-server/runtime"
cp -a "$STAGE_DIR/server" "$APPDIR/usr/lib/airmesh-server/server"
cp -a "$STAGE_DIR/desktop" "$APPDIR/usr/lib/airmesh-server/desktop"
chmod 0755 "$APPDIR/usr/lib/airmesh-server/desktop/airmesh-server-desktop"
if [ -f "$APPDIR/usr/lib/airmesh-server/desktop/airmesh-server-desktop.bin" ]; then
  chmod 0755 "$APPDIR/usr/lib/airmesh-server/desktop/airmesh-server-desktop.bin"
fi
ln -s ../lib/airmesh-server/desktop/airmesh-server-desktop "$APPDIR/usr/bin/airmesh-server-desktop"

cp packaging/icons/app-icon.png "$APPDIR/airmesh-server.png"
cp packaging/icons/app-icon.png "$APPDIR/usr/share/icons/hicolor/128x128/apps/airmesh-server.png"

cat > "$APPDIR/airmesh-server.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=AirMesh Server
Exec=airmesh-server-desktop
Icon=airmesh-server
Categories=Network;System;
Terminal=false
EOF

cat > "$APPDIR/AppRun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(dirname "$(readlink -f "${0}")")"

SYSTEMD_ACTIVE=0
if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet airmesh-server.service 2>/dev/null; then
  SYSTEMD_ACTIVE=1
fi

if [[ "$SYSTEMD_ACTIVE" -eq 0 ]]; then
  export AIRMESH_DATA_DIR="${AIRMESH_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/airmesh-server}"
  export AIRMESH_USE_OS_DATA_DIR="true"
  mkdir -p "$AIRMESH_DATA_DIR" "$AIRMESH_DATA_DIR/logs"
  chmod 0700 "$AIRMESH_DATA_DIR" || true

  ENV_FILE="$AIRMESH_DATA_DIR/server.env"
  if [[ ! -f "$ENV_FILE" ]] || ! grep -Eq '^AIRMESH_TOKEN_SECRET=.{32,}$' "$ENV_FILE"; then
    if command -v openssl >/dev/null 2>&1; then
      SECRET="$(openssl rand -base64 48 | tr -d '\r\n')"
    else
      SECRET="$(head -c 48 /dev/urandom | base64 | tr -d '\r\n')"
    fi
    cat > "$ENV_FILE" <<ENVEOF
AIRMESH_TOKEN_SECRET=${SECRET}
AIRMESH_HOST=0.0.0.0
AIRMESH_PORT=8787
AIRMESH_DISPLAY_NAME=AirMesh Local Server
AIRMESH_USE_OS_DATA_DIR=true
AIRMESH_DATA_DIR=${AIRMESH_DATA_DIR}
AIRMESH_DEPLOYMENT_MODE=self-hosted
AIRMESH_NETWORK_MODE=lan
ENVEOF
    chmod 0600 "$ENV_FILE" || true
  fi

  export DOTENV_CONFIG_PATH="$ENV_FILE"
  NODE_BIN="$HERE/usr/lib/airmesh-server/runtime/bin/node"
  SERVER_ENTRY="$HERE/usr/lib/airmesh-server/server/src/server.js"
  if [[ ! -S "$AIRMESH_DATA_DIR/airmesh-admin.sock" && -x "$NODE_BIN" && -f "$SERVER_ENTRY" ]]; then
    nohup "$NODE_BIN" "$SERVER_ENTRY" \
      >> "$AIRMESH_DATA_DIR/logs/appimage-stdout.log" \
      2>> "$AIRMESH_DATA_DIR/logs/appimage-stderr.log" &
  fi
fi

exec "$HERE/usr/bin/airmesh-server-desktop" "$@"
EOF
chmod 0755 "$APPDIR/AppRun"

OUT_APPIMAGE="${OUT_DIR}/AirMesh-Server-${VERSION}-linux-x86_64.AppImage"
ARCH=x86_64 "$APPIMAGETOOL_BIN" "$APPDIR" "$OUT_APPIMAGE"
echo "Built ${OUT_APPIMAGE}"
