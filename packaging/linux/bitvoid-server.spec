%global _build_id_links none
%global __provides_exclude_from ^/opt/bitvoid-server/.*$
%global __requires_exclude_from ^/opt/bitvoid-server/.*$

Name:           bitvoid-server
Version:        %{?pkg_version}%{!?pkg_version:1.2.0}
Release:        1%{?dist}
Summary:        AirMesh local-first communication server and native admin dashboard
License:        Proprietary
URL:            https://github.com/nozaqk/AirMesh-Server
Requires:       openssl, shadow-utils, systemd

%description
AirMesh Server bundles the Node.js runtime, native SQLite/Argon2 modules,
systemd background service, and native Qt 6 admin dashboard.
User data under /var/lib/bitvoid-server is preserved across upgrades and uninstalls.

%install
mkdir -p %{buildroot}/opt/bitvoid-server
mkdir -p %{buildroot}/usr/lib/systemd/system
mkdir -p %{buildroot}/usr/bin
mkdir -p %{buildroot}/usr/share/applications
mkdir -p %{buildroot}/usr/share/icons/hicolor/128x128/apps

cp -a %{_sourcedir}/stage-linux/runtime %{buildroot}/opt/bitvoid-server/runtime
cp -a %{_sourcedir}/stage-linux/server %{buildroot}/opt/bitvoid-server/server
cp -a %{_sourcedir}/stage-linux/desktop %{buildroot}/opt/bitvoid-server/desktop
chmod 0755 %{buildroot}/opt/bitvoid-server/desktop/bitvoid-server-desktop
if [ -f %{buildroot}/opt/bitvoid-server/desktop/bitvoid-server-desktop.bin ]; then
  chmod 0755 %{buildroot}/opt/bitvoid-server/desktop/bitvoid-server-desktop.bin
fi
cp %{_sourcedir}/bitvoid-server.service %{buildroot}/usr/lib/systemd/system/bitvoid-server.service
cp %{_sourcedir}/app-icon.png %{buildroot}/usr/share/icons/hicolor/128x128/apps/bitvoid-server.png
ln -s /opt/bitvoid-server/desktop/bitvoid-server-desktop %{buildroot}/usr/bin/bitvoid-server-desktop

cat > %{buildroot}/usr/bin/bitvoid-admin <<'EOF'
#!/usr/bin/env bash
exec /opt/bitvoid-server/runtime/bin/node /opt/bitvoid-server/server/bin/bitvoid-admin.js "$@"
EOF
chmod 0755 %{buildroot}/usr/bin/bitvoid-admin

cat > %{buildroot}/usr/share/applications/bitvoid-server.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=AirMesh Server
Comment=Manage your local AirMesh Server appliance
Exec=/usr/bin/bitvoid-server-desktop
Icon=bitvoid-server
Terminal=false
Categories=Network;System;
EOF

%post
if ! getent group bitvoid >/dev/null 2>&1; then
  groupadd --system bitvoid
fi
if ! id -u bitvoid >/dev/null 2>&1; then
  useradd --system --gid bitvoid --home-dir /var/lib/bitvoid-server --shell /sbin/nologin bitvoid
fi
if [ -n "${SUDO_USER:-}" ] && [ "${SUDO_USER}" != "root" ] && id -u "${SUDO_USER}" >/dev/null 2>&1; then
  usermod -a -G bitvoid "${SUDO_USER}" || true
fi
mkdir -p /var/lib/bitvoid-server /var/lib/bitvoid-server/logs
chown -R bitvoid:bitvoid /var/lib/bitvoid-server
chmod 0750 /var/lib/bitvoid-server
if [ ! -f /var/lib/bitvoid-server/server.env ] || ! grep -Eq '^BITVOID_TOKEN_SECRET=.{32,}$' /var/lib/bitvoid-server/server.env; then
  SECRET="$(openssl rand -base64 48 | tr -d '\r\n')"
  cat > /var/lib/bitvoid-server/server.env <<ENV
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
chown bitvoid:bitvoid /var/lib/bitvoid-server/server.env
chmod 0600 /var/lib/bitvoid-server/server.env
systemctl daemon-reload >/dev/null 2>&1 || true
systemctl enable bitvoid-server.service >/dev/null 2>&1 || true
systemctl restart bitvoid-server.service >/dev/null 2>&1 || true

%preun
if [ "$1" -eq 0 ]; then
  systemctl stop bitvoid-server.service >/dev/null 2>&1 || true
  systemctl disable bitvoid-server.service >/dev/null 2>&1 || true
fi

%files
/opt/bitvoid-server
/usr/bin/bitvoid-server-desktop
/usr/bin/bitvoid-admin
/usr/lib/systemd/system/bitvoid-server.service
/usr/share/applications/bitvoid-server.desktop
/usr/share/icons/hicolor/128x128/apps/bitvoid-server.png
