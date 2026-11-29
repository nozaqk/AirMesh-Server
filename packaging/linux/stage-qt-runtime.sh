#!/usr/bin/env bash
set -euo pipefail

DESKTOP_BIN="${1:?Usage: stage-qt-runtime.sh <desktop-binary> <stage-desktop-dir>}"
STAGE_DESKTOP_DIR="${2:?Usage: stage-qt-runtime.sh <desktop-binary> <stage-desktop-dir>}"

if [[ ! -f "$DESKTOP_BIN" ]]; then
  echo "Desktop binary not found: $DESKTOP_BIN" >&2
  exit 1
fi

mkdir -p "$STAGE_DESKTOP_DIR/lib" "$STAGE_DESKTOP_DIR/plugins" "$STAGE_DESKTOP_DIR/qml"
cp -f "$DESKTOP_BIN" "$STAGE_DESKTOP_DIR/airmesh-server-desktop.bin"
chmod 0755 "$STAGE_DESKTOP_DIR/airmesh-server-desktop.bin"

QT_ROOT=""
if [[ -n "${Qt6_DIR:-}" && -d "${Qt6_DIR}" ]]; then
  if [[ -d "${Qt6_DIR}/lib" && -d "${Qt6_DIR}/plugins" ]]; then
    QT_ROOT="${Qt6_DIR}"
  elif [[ -d "${Qt6_DIR}/../../../plugins" ]]; then
    QT_ROOT="$(cd "${Qt6_DIR}/../../.." && pwd)"
  fi
fi

if [[ -z "$QT_ROOT" ]] && command -v qtpaths6 >/dev/null 2>&1; then
  QT_PREFIX="$(qtpaths6 --query QT_INSTALL_PREFIX 2>/dev/null || true)"
  if [[ -n "$QT_PREFIX" && -d "$QT_PREFIX" ]]; then
    QT_ROOT="$QT_PREFIX"
  fi
fi

if [[ -z "$QT_ROOT" ]] && command -v qmake6 >/dev/null 2>&1; then
  QT_PREFIX="$(qmake6 -query QT_INSTALL_PREFIX 2>/dev/null || true)"
  if [[ -n "$QT_PREFIX" && -d "$QT_PREFIX" ]]; then
    QT_ROOT="$QT_PREFIX"
  fi
fi

if [[ -n "$QT_ROOT" ]]; then
  QT_LIB_DIR="$QT_ROOT/lib"
  QT_PLUGINS_DIR="$QT_ROOT/plugins"
  QT_QML_DIR="$QT_ROOT/qml"

  for plugin_group in \
    platforms \
    xcbglintegrations \
    egldeviceintegrations \
    wayland-shell-integration \
    wayland-graphics-integration-client \
    wayland-decoration-client \
    platformthemes \
    platforminputcontexts \
    imageformats \
    iconengines \
    tls \
    networkinformation; do
    if [[ -d "$QT_PLUGINS_DIR/$plugin_group" ]]; then
      cp -a "$QT_PLUGINS_DIR/$plugin_group" "$STAGE_DESKTOP_DIR/plugins/"
    fi
  done

  for qml_module in QtQuick QtQml QtCore QtNetwork; do
    if [[ -d "$QT_QML_DIR/$qml_module" ]]; then
      cp -a "$QT_QML_DIR/$qml_module" "$STAGE_DESKTOP_DIR/qml/"
    fi
  done

  for extra_glob in \
    "libQt6XcbQpa.so*" \
    "libQt6DBus.so*" \
    "libQt6OpenGL.so*" \
    "libQt6Svg.so*" \
    "libQt6WaylandClient.so*" \
    "libQt6WaylandEglClientHwIntegration.so*" \
    "libQt6WlShellIntegration.so*" \
    "libicudata.so*" \
    "libicui18n.so*" \
    "libicuuc.so*"; do
    for candidate in "$QT_LIB_DIR"/$extra_glob; do
      if [[ -e "$candidate" ]]; then
        cp -a "$candidate" "$STAGE_DESKTOP_DIR/lib/"
      fi
    done
  done

  copy_ldd_qt_deps() {
    local target="$1"
    while IFS= read -r resolved; do
      [[ -z "$resolved" || ! -f "$resolved" ]] && continue
      local base
      base="$(basename "$resolved")"
      if [[ "$base" == libQt6* || "$base" == libicu* ]]; then
        local stem="${base%%.so*}.so*"
        for match in "$(dirname "$resolved")"/$stem; do
          if [[ -e "$match" && ! -e "$STAGE_DESKTOP_DIR/lib/$(basename "$match")" ]]; then
            cp -a "$match" "$STAGE_DESKTOP_DIR/lib/"
          fi
        done
      fi
    done < <(LD_LIBRARY_PATH="$QT_LIB_DIR:${LD_LIBRARY_PATH:-}" ldd "$target" 2>/dev/null | awk '/=> \// { print $3 }')
  }

  copy_ldd_qt_deps "$STAGE_DESKTOP_DIR/airmesh-server-desktop.bin"
  for pass in 1 2 3; do
    while IFS= read -r -d '' so_file; do
      copy_ldd_qt_deps "$so_file"
    done < <(find "$STAGE_DESKTOP_DIR/plugins" "$STAGE_DESKTOP_DIR/qml" "$STAGE_DESKTOP_DIR/lib" -type f -name '*.so*' -print0)
  done
fi

cat > "$STAGE_DESKTOP_DIR/airmesh-server-desktop" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="${HERE}/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
export QT_PLUGIN_PATH="${HERE}/plugins${QT_PLUGIN_PATH:+:${QT_PLUGIN_PATH}}"
export QML2_IMPORT_PATH="${HERE}/qml${QML2_IMPORT_PATH:+:${QML2_IMPORT_PATH}}"
exec "${HERE}/airmesh-server-desktop.bin" "$@"
EOF
chmod 0755 "$STAGE_DESKTOP_DIR/airmesh-server-desktop"
