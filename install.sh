#!/usr/bin/env zsh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

mkdir -p "$ROOT/bin"
swift build -c release
cp "$ROOT/.build/release/WizQ" "$ROOT/bin/wizq"
strip -x "$ROOT/bin/wizq"

if [[ ! -f "$ROOT/wizq.json" && -f "$ROOT/wizq.example.json" ]]; then
  cp "$ROOT/wizq.example.json" "$ROOT/wizq.json"
  echo "Created $ROOT/wizq.json - add your API keys there."
fi

BIN_DIR="/opt/homebrew/bin"
[[ -d "$BIN_DIR" && -w "$BIN_DIR" ]] || BIN_DIR="/usr/local/bin"
if [[ -d "$BIN_DIR" && -w "$BIN_DIR" ]]; then
  ln -sf "$ROOT/bin/wizq" "$BIN_DIR/wizq"
  echo "Linked $BIN_DIR/wizq -> $ROOT/bin/wizq"
  "$BIN_DIR/wizq" --setup || true
else
  echo "Built $ROOT/bin/wizq (add $ROOT/bin to PATH)"
  "$ROOT/bin/wizq" --setup || true
fi
