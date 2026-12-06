#!/usr/bin/env bash
# kcverify.sh — acquire + symbolicate a kernelcache for offsets verification.
#
# WARNING: downloads 6-8 GB per firmware. Run on a machine with disk space;
# never inside a small/ephemeral sandbox.
#
# Usage:
#   ./kcverify.sh --device iPhone13,2 --version 16.6 --build 20G75 \
#                 [--workdir ~/kcverify-work] [--skip-download]
set -euo pipefail

DEVICE=""; VERSION=""; BUILD=""; WORKDIR="$HOME/kcverify-work"; SKIP=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --device) DEVICE="$2"; shift 2;;
    --version) VERSION="$2"; shift 2;;
    --build) BUILD="$2"; shift 2;;
    --workdir) WORKDIR="$2"; shift 2;;
    --skip-download) SKIP=1; shift;;
    *) echo "unknown arg $1" >&2; exit 1;;
  esac
done
[[ -n "$DEVICE" && -n "$VERSION" && -n "$BUILD" ]] || { echo "need --device --version --build" >&2; exit 1; }

if ! command -v ipsw >/dev/null 2>&1; then
  echo "installing blacktop/ipsw CLI..."
  curl -fsSL https://raw.githubusercontent.com/blacktop/ipsw/main/install.sh | bash
fi

mkdir -p "$WORKDIR"; cd "$WORKDIR"
IPSW_FILE="${WORKDIR}/${DEVICE}_${VERSION}_${BUILD}.ipsw"

if [[ $SKIP -eq 0 && ! -f "$IPSW_FILE" ]]; then
  ipsw download ipsw --device "$DEVICE" --version "$VERSION" --confirm --output "$WORKDIR"
  mv "${WORKDIR}"/iPhone*,"${VERSION}"*.ipsw "$IPSW_FILE" 2>/dev/null || true
fi

ipsw extract "$IPSW_FILE" --kernelcache --output "$WORKDIR"
KC="$(find "$WORKDIR" -maxdepth 2 -name 'kernelcache*' -newer /dev/null | head -1)"
[[ -n "$KC" ]] || { echo "kernelcache not found" >&2; exit 1; }
echo "kernelcache: $KC"

ipsw macho info "$KC" > "${WORKDIR}/macho_info.txt" 2>&1 || true
ipsw macho sym "$KC" > "${WORKDIR}/symbols.txt" 2>&1 || true

HERE="$(cd "$(dirname "$0")" && pwd)"
python3 "$HERE/verify_checklist.py" \
  --kc "$KC" --sym "${WORKDIR}/symbols.txt" \
  --device "$DEVICE" --build "$BUILD" \
  --out "$HERE/reports/${DEVICE}_${BUILD}.json"
echo "done — fill offsets_checklist.md from reports/"
