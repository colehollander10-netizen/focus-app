#!/bin/bash
# Build, install and launch Focus.app (the full experience: notifications, login item, Automation).
#   scripts/run.sh          make-app + open
#   scripts/run.sh --dev    `swift run` the raw binary (fast iteration; no notifications / login item)
#   scripts/run.sh --test   run FocusCore tests
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
  --dev)  swift run Focus ;;
  --test) swift test ;;
  *)      scripts/make-app.sh --open ;;
esac
