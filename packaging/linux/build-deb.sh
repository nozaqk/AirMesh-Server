#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-1.2.0}"
STAGE_DIR="${2:-dist/stage-linux}"
OUT_DIR="${3:-dist}"
ARCH="${DEB_ARCH:-amd64}"
PKG_NAME="bitvoid-server"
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
if [ ! -x "$STAGE_DIR/desktop/bitvoid-server-desktop" ]; then
  echo "Expected built Qt desktop binary at $STAGE_DIR/desktop/bitvoid-server-desktop" >&2
  exit 1
fi

mkdir -p \
  "$BUILD_ROOT/DEBIAN" \
  "$BUILD_ROOT/opt/bitvoid-server" \
  "$BUILD_ROOT/lib/systemd/system" \
  "$BUILD_ROOT/usr/bin" \
  "$BUILD_ROOT/usr/share/applications" \
  "$BUILD_ROOT/usr/share/icons/hicolor/128x128/apps" \
  "$OUT_DIR"

cp -a "$STAGE_DIR/runtime" "$BUILD_ROOT/opt/bitvoid-server/runtime"
cp -a "$STAGE_DIR/server" "$BUILD_ROOT/opt/bitvoid-server/server"
cp -a "$STAGE_DIR/desktop" "$BUILD_ROOT/opt/bitvoid-server/desktop"
chmod 0755 "$BUILD_ROOT/opt/bitvoid-server/desktop/bitvoid-server-desktop"
if [ -f "$BUILD_ROOT/opt/bitvoid-server/desktop/bitvoid-server-desktop.bin" ]; then
  chmod 0755 "$BUILD_ROOT/opt/bitvoid-server/desktop/bitvoid-server-desktop.bin"
fi
cp packaging/linux/bitvoid-server.service "$BUILD_ROOT/lib/systemd/system/bitvoid-server.service"
cp packaging/icons/app-icon.png "$BUILD_ROOT/usr/share/icons/hicolor/128x128/apps/bitvoid-server.png"
ln -s /opt/bitvoid-server/desktop/bitvoid-server-desktop "$BUILD_ROOT/usr/bin/bitvoid-server-desktop"

cat > "$BUILD_ROOT/usr/bin/bitvoid-admin" <<'EOF'
#!/usr/bin/env bash
exec /opt/bitvoid-server/runtime/bin/node /opt/bitvoid-server/server/bin/bitvoid-admin.js "$@"
EOF
chmod 0755 "$BUILD_ROOT/usr/bin/bitvoid-admin"

cat > "$BUILD_ROOT/usr/share/applications/bitvoid-server.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=AirMesh Server
Comment=Manage your local AirMesh Server appliance
Exec=/usr/bin/bitvoid-server-desktop
Icon=bitvoid-server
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

if ! id -u bitvoid >/dev/null 2>&1; then
  adduser --system --group --home /var/lib/bitvoid-server --no-create-home bitvoid
fi
if [ -n "${SUDO_USER:-}" ] && id -u "$SUDO_USER" >/dev/null 2>&1; then
  usermod -a -G bitvoid "$SUDO_USER" || true
fi

mkdir -p /var/lib/bitvoid-server /var/lib/bitvoid-server/logs
chown -R bitvoid:bitvoid /var/lib/bitvoid-server
chmod 0750 /var/lib/bitvoid-server

ENV_FILE="/var/lib/bitvoid-server/server.env"
NEEDS_ENV=0
if [ ! -f "$ENV_FILE" ]; then
  NEEDS_ENV=1
elif ! grep -Eq '^BITVOID_TOKEN_SECRET=.{32,}$' "$ENV_FILE"; then
  NEEDS_ENV=1
fi

if [ "$NEEDS_ENV" -eq 1 ]; then
  SECRET="$(openssl rand -base64 48 | tr -d '\r\n')"
  cat > "$ENV_FILE" <<ENV
BITVOID_TOKEN_SECRET=${SECRET}
BITVOID_HOST=0.0.0.0
BITVOID_PORT=8787
BITVOID_DISPLAY_NAME=AirMesh Local Server
BITVOID_USE_OS_DATA_DIR=true
BITVOID_DATA_DIR=/var/lib/bitvoid-server
BITVOID_IPC_SOCKET_MODE=0660
BITVOID_ENROLLMENT_FILE_MODE=0640
BITVOID_DEPLOYMENT_MODE=self-hosted
BITVOID_NETWORK_MODE=lan
ENV
fi
chown bitvoid:bitvoid "$ENV_FILE"
chmod 0600 "$ENV_FILE"

if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  systemctl daemon-reload || true
  systemctl enable bitvoid-server.service || true
  systemctl restart bitvoid-server.service || true
fi
EOF

cat > "$BUILD_ROOT/DEBIAN/prerm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

if [ "${1:-}" = "remove" ] && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  systemctl stop bitvoid-server.service || true
  systemctl disable bitvoid-server.service || true
fi
EOF

chmod 0755 "$BUILD_ROOT/DEBIAN/postinst" "$BUILD_ROOT/DEBIAN/prerm"
OUT_DEB="${OUT_DIR}/AirMesh-Server-${VERSION}-linux-${ARCH}.deb"
dpkg-deb --build --root-owner-group "$BUILD_ROOT" "$OUT_DEB"
echo "Built ${OUT_DEB}"
