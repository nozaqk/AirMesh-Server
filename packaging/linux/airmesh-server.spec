%global _build_id_links none
%global __provides_exclude_from ^/opt/airmesh-server/.*$
%global __requires_exclude_from ^/opt/airmesh-server/.*$

Name:           airmesh-server
Version:        %{?pkg_version}%{!?pkg_version:1.3.8}
Release:        1%{?dist}
Summary:        AirMesh local-first communication server and native admin dashboard
License:        Proprietary
URL:            https://github.com/nozaqk/AirMesh-Server
Requires:       openssl, shadow-utils, systemd

%description
AirMesh Server bundles the Node.js runtime, native SQLite/Argon2 modules,
systemd background service, and native Qt 6 admin dashboard.
User data under /var/lib/airmesh-server is preserved across upgrades and uninstalls.

%install
mkdir -p %{buildroot}/opt/airmesh-server
mkdir -p %{buildroot}/usr/lib/systemd/system
mkdir -p %{buildroot}/usr/bin
mkdir -p %{buildroot}/usr/share/applications
mkdir -p %{buildroot}/usr/share/icons/hicolor/128x128/apps

cp -a %{_sourcedir}/stage-linux/runtime %{buildroot}/opt/airmesh-server/runtime
cp -a %{_sourcedir}/stage-linux/server %{buildroot}/opt/airmesh-server/server
cp -a %{_sourcedir}/stage-linux/desktop %{buildroot}/opt/airmesh-server/desktop
chmod 0755 %{buildroot}/opt/airmesh-server/desktop/airmesh-server-desktop
if [ -f %{buildroot}/opt/airmesh-server/desktop/airmesh-server-desktop.bin ]; then
  chmod 0755 %{buildroot}/opt/airmesh-server/desktop/airmesh-server-desktop.bin
fi
cp %{_sourcedir}/airmesh-server.service %{buildroot}/usr/lib/systemd/system/airmesh-server.service
cp %{_sourcedir}/app-icon.png %{buildroot}/usr/share/icons/hicolor/128x128/apps/airmesh-server.png
ln -s /opt/airmesh-server/desktop/airmesh-server-desktop %{buildroot}/usr/bin/airmesh-server-desktop

cat > %{buildroot}/usr/bin/airmesh-admin <<'EOF'
#!/usr/bin/env bash
exec /opt/airmesh-server/runtime/bin/node /opt/airmesh-server/server/bin/airmesh-admin.js "$@"
EOF
chmod 0755 %{buildroot}/usr/bin/airmesh-admin

cat > %{buildroot}/usr/share/applications/airmesh-server.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=AirMesh Server
Comment=Manage your local AirMesh Server appliance
Exec=/usr/bin/airmesh-server-desktop
Icon=airmesh-server
Terminal=false
Categories=Network;System;
EOF

%post
if ! getent group airmesh >/dev/null 2>&1; then
  groupadd --system airmesh
fi
if ! id -u airmesh >/dev/null 2>&1; then
  useradd --system --gid airmesh --home-dir /var/lib/airmesh-server --shell /sbin/nologin airmesh
fi
if [ -n "${SUDO_USER:-}" ] && [ "${SUDO_USER}" != "root" ] && id -u "${SUDO_USER}" >/dev/null 2>&1; then
  usermod -a -G airmesh "${SUDO_USER}" || true
fi
mkdir -p /var/lib/airmesh-server /var/lib/airmesh-server/logs
chown -R airmesh:airmesh /var/lib/airmesh-server
chmod 0750 /var/lib/airmesh-server
if [ ! -f /var/lib/airmesh-server/server.env ] || ! grep -Eq '^AIRMESH_TOKEN_SECRET=.{32,}$' /var/lib/airmesh-server/server.env; then
  SECRET="$(openssl rand -base64 48 | tr -d '\r\n')"
  cat > /var/lib/airmesh-server/server.env <<ENV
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
chown airmesh:airmesh /var/lib/airmesh-server/server.env
chmod 0600 /var/lib/airmesh-server/server.env
systemctl daemon-reload >/dev/null 2>&1 || true
systemctl enable airmesh-server.service >/dev/null 2>&1 || true
systemctl restart airmesh-server.service >/dev/null 2>&1 || true

%preun
if [ "$1" -eq 0 ]; then
  systemctl stop airmesh-server.service >/dev/null 2>&1 || true
  systemctl disable airmesh-server.service >/dev/null 2>&1 || true
fi

%files
/opt/airmesh-server
/usr/bin/airmesh-server-desktop
/usr/bin/airmesh-admin
/usr/lib/systemd/system/airmesh-server.service
/usr/share/applications/airmesh-server.desktop
/usr/share/icons/hicolor/128x128/apps/airmesh-server.png
