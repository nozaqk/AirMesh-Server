#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-1.3.6}"
STAGE_DIR="${2:-dist/stage-linux}"
OUT_DIR="${3:-dist}"
ARCH="${DEB_ARCH:-amd64}"
PKG_NAME="airmesh-server"
BUILD_ROOT="$(mktemp -d)"
trap 'rm -rf "$BUILD_ROOT"' EXIT

if [ ! -x "$STAGE_DIR/runtime/bin/node" ]; then
  echo "Expected bundled Node runtime at $STAGE_DIR/runtime/bin/node" >&2
  exit 1
fi
if [ ! -f "$STAGE_DIR/server/src/server.js" ]; then
  echo "Expected staged server at $STAGE_DIR/server/src/server.js" >&2
  exit 1
fi
if [ ! -x "$STAGE_DIR/desktop/airmesh-server-desktop" ]; then
  echo "Expected built Qt desktop binary at $STAGE_DIR/desktop/airmesh-server-desktop" >&2
  exit 1
fi

mkdir -p \
  "$BUILD_ROOT/DEBIAN" \
  "$BUILD_ROOT/opt/airmesh-server" \
  "$BUILD_ROOT/lib/systemd/system" \
  "$BUILD_ROOT/usr/bin" \
  "$BUILD_ROOT/usr/share/applications" \
  "$BUILD_ROOT/usr/share/icons/hicolor/128x128/apps" \
  "$OUT_DIR"

cp -a "$STAGE_DIR/runtime" "$BUILD_ROOT/opt/airmesh-server/runtime"
cp -a "$STAGE_DIR/server" "$BUILD_ROOT/opt/airmesh-server/server"
cp -a "$STAGE_DIR/desktop" "$BUILD_ROOT/opt/airmesh-server/desktop"
chmod 0755 "$BUILD_ROOT/opt/airmesh-server/desktop/airmesh-server-desktop"
if [ -f "$BUILD_ROOT/opt/airmesh-server/desktop/airmesh-server-desktop.bin" ]; then
  chmod 0755 "$BUILD_ROOT/opt/airmesh-server/desktop/airmesh-server-desktop.bin"
fi
cp packaging/linux/airmesh-server.service "$BUILD_ROOT/lib/systemd/system/airmesh-server.service"
cp packaging/icons/app-icon.png "$BUILD_ROOT/usr/share/icons/hicolor/128x128/apps/airmesh-server.png"
ln -s /opt/airmesh-server/desktop/airmesh-server-desktop "$BUILD_ROOT/usr/bin/airmesh-server-desktop"

cat > "$BUILD_ROOT/usr/bin/airmesh-admin" <<'EOF'
#!/usr/bin/env bash
exec /opt/airmesh-server/runtime/bin/node /opt/airmesh-server/server/bin/airmesh-admin.js "$@"
EOF
chmod 0755 "$BUILD_ROOT/usr/bin/airmesh-admin"

cat > "$BUILD_ROOT/usr/share/applications/airmesh-server.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=AirMesh Server
Comment=Manage your local AirMesh Server appliance
Exec=/usr/bin/airmesh-server-desktop
Icon=airmesh-server
Terminal=false
Categories=Network;System;
EOF

cat > "$BUILD_ROOT/DEBIAN/control" <<EOF
Package: ${PKG_NAME}
Version: ${VERSION}
Section: net
Priority: optional
Architecture: ${ARCH}
Maintainer: AirMesh Engineering <support@airmesh.local>
Depends: adduser, openssl, systemd, libxcb-cursor0 | libxcb1, libxkbcommon-x11-0 | libxkbcommon0, libgl1, libegl1, libfontconfig1, libdbus-1-3
Description: AirMesh local-first communication server and native admin dashboard
 Bundles the AirMesh Server runtime, background systemd service, and native Qt
 desktop dashboard for managing private LAN/hotspot messaging without internet.
EOF

cat > "$BUILD_ROOT/DEBIAN/postinst" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

if ! id -u airmesh >/dev/null 2>&1; then
  adduser --system --group --home /var/lib/airmesh-server --no-create-home airmesh
fi
if [ -n "${SUDO_USER:-}" ] && id -u "$SUDO_USER" >/dev/null 2>&1; then
  usermod -a -G airmesh "$SUDO_USER" || true
fi

mkdir -p /var/lib/airmesh-server /var/lib/airmesh-server/logs
chown -R airmesh:airmesh /var/lib/airmesh-server
chmod 0750 /var/lib/airmesh-server

ENV_FILE="/var/lib/airmesh-server/server.env"
NEEDS_ENV=0
if [ ! -f "$ENV_FILE" ]; then
  NEEDS_ENV=1
elif ! grep -Eq '^AIRMESH_TOKEN_SECRET=.{32,}$' "$ENV_FILE"; then
  NEEDS_ENV=1
fi

if [ "$NEEDS_ENV" -eq 1 ]; then
  SECRET="$(openssl rand -base64 48 | tr -d '\r\n')"
  cat > "$ENV_FILE" <<ENV
AIRMESH_TOKEN_SECRET=${SECRET}
AIRMESH_HOST=0.0.0.0
AIRMESH_PORT=8787
AIRMESH_DISPLAY_NAME=AirMesh Local Server
AIRMESH_USE_OS_DATA_DIR=true
AIRMESH_DATA_DIR=/var/lib/airmesh-server
AIRMESH_IPC_SOCKET_MODE=0660
AIRMESH_ENROLLMENT_FILE_MODE=0640
AIRMESH_DEPLOYMENT_MODE=self-hosted
AIRMESH_NETWORK_MODE=lan
ENV
fi
chown airmesh:airmesh "$ENV_FILE"
chmod 0600 "$ENV_FILE"

if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  systemctl daemon-reload || true
  systemctl enable airmesh-server.service || true
  systemctl restart airmesh-server.service || true
fi
EOF

cat > "$BUILD_ROOT/DEBIAN/prerm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

if [ "${1:-}" = "remove" ] && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  systemctl stop airmesh-server.service || true
  systemctl disable airmesh-server.service || true
fi
EOF

chmod 0755 "$BUILD_ROOT/DEBIAN/postinst" "$BUILD_ROOT/DEBIAN/prerm"
OUT_DEB="${OUT_DIR}/AirMesh-Server-${VERSION}-linux-${ARCH}.deb"
dpkg-deb --build --root-owner-group "$BUILD_ROOT" "$OUT_DEB"
echo "Built ${OUT_DEB}"
