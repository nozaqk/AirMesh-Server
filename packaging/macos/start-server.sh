#!/usr/bin/env bash
set -euo pipefail
umask 077

RESOURCES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NODE_BIN="$RESOURCES_DIR/runtime/bin/node"
SERVER_ENTRY="$RESOURCES_DIR/server/src/server.js"
DATA_DIR="$HOME/Library/Application Support/AirMeshServer"
ENV_FILE="$DATA_DIR/server.env"

if [[ ! -x "$NODE_BIN" ]]; then
  echo "Bundled Node.js runtime is missing: $NODE_BIN" >&2
  exit 1
fi
if [[ ! -f "$SERVER_ENTRY" ]]; then
  echo "AirMesh Server entry point is missing: $SERVER_ENTRY" >&2
  exit 1
fi

mkdir -p "$DATA_DIR" "$DATA_DIR/logs"
chmod 700 "$DATA_DIR"

NEEDS_ENV=0
if [[ ! -f "$ENV_FILE" ]]; then
  NEEDS_ENV=1
elif ! grep -Eq '^AIRMESH_TOKEN_SECRET=.{32,}$' "$ENV_FILE"; then
  NEEDS_ENV=1
fi

if [[ "$NEEDS_ENV" -eq 1 ]]; then
  TOKEN_SECRET="$(/usr/bin/openssl rand -base64 48 | /usr/bin/tr -d '\r\n')"
  if [[ ${#TOKEN_SECRET} -lt 32 ]]; then
    echo "Could not generate a sufficiently strong Server token secret." >&2
    exit 1
  fi

  cat > "$ENV_FILE" <<ENVEOF
AIRMESH_TOKEN_SECRET=$TOKEN_SECRET
AIRMESH_USE_OS_DATA_DIR=true
AIRMESH_DATA_DIR=$DATA_DIR
AIRMESH_HOST=0.0.0.0
AIRMESH_PORT=8787
AIRMESH_DISPLAY_NAME=AirMesh Local Server
AIRMESH_DEPLOYMENT_MODE=self-hosted
AIRMESH_NETWORK_MODE=lan
ENVEOF
fi

chmod 600 "$ENV_FILE"
export DOTENV_CONFIG_PATH="$ENV_FILE"
export AIRMESH_USE_OS_DATA_DIR="true"
export AIRMESH_DATA_DIR="$DATA_DIR"
exec "$NODE_BIN" "$SERVER_ENTRY"
