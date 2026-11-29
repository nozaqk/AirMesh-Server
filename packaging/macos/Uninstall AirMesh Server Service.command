#!/usr/bin/env bash
set -euo pipefail

PLIST_DEST="$HOME/Library/LaunchAgents/com.airmesh.server.plist"
LEGACY_PLIST="$HOME/Library/LaunchAgents/com.bitvoid.server.plist"
DOMAIN="gui/$(/usr/bin/id -u)"

# Remove the pre-rebrand LaunchAgent as well so an upgraded machine never
# leaves two background services running.
for plist in "$PLIST_DEST" "$LEGACY_PLIST"; do
  launchctl bootout "$DOMAIN" "$plist" >/dev/null 2>&1 || true
  rm -f "$plist"
done

echo "AirMesh Server background service has been removed from this macOS user."
echo "The application and all Server data have been preserved."
echo "To remove data manually, review:"
echo "  $HOME/Library/Application Support/AirMeshServer"
read -r -p "Press Return to close..."
