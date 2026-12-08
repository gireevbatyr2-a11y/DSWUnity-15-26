#!/usr/bin/env bash
# linux-build.sh — build the BlackSword IPA on Linux with the theos toolchain.
#
# Reproduces the xcodebuild device build (Release, MinOS 15.0) without macOS
# runners: any Linux box or ubuntu CI job with the theos toolchain + an
# iPhoneOS SDK produces the IPA in ~2-4 minutes. UI compilation artifacts
# (storyboardc nibs + Assets.car) are prebuilt from a macOS run and committed
# under Cofi/PrebuiltUI/ — regenerate them ONLY when a storyboard or asset
# catalog changes.
#
# Env:
#   THEOS   — theos root (default /opt/theos); needs toolchain/linux/iphone
#             and sdks/iPhoneOS*.sdk
#   ARCHS   — comma-separated arm64,arm64e (default: arm64)
#   ENTITLE — entitlements file (default Cofi/TrollStore.entitlements)
set -euo pipefail

THEOS="${THEOS:-/opt/theos}"
CLANG="$THEOS/toolchain/linux/iphone/bin/clang"
SDK="$(ls -d "$THEOS"/sdks/iPhoneOS*.sdk 2>/dev/null | sort -V | tail -1)"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENTITLE="${ENTITLE:-$ROOT/Cofi/TrollStore.entitlements}"
XPF_DYLIB="${XPF_DYLIB:-$ROOT/Cofi/XPF/prebuilt/libxpf.dylib}"
BUILD="$ROOT/build-linux"
OBJ="$BUILD/obj"
APP="$BUILD/BlackSword.app"

[ -x "$CLANG" ] || { echo "FATAL: clang not found at $CLANG (set THEOS)"; exit 1; }
[ -d "$SDK" ]   || { echo "FATAL: no iPhoneOS SDK under $THEOS/sdks"; exit 1; }
[ -f "$ENTITLE" ] || { echo "FATAL: entitlements missing: $ENTITLE"; exit 1; }
[ -d "$ROOT/Cofi/PrebuiltUI" ] || { echo "FATAL: Cofi/PrebuiltUI missing (compiled UI artifacts)"; exit 1; }
command -v ldid >/dev/null || { echo "FATAL: ldid not in PATH"; exit 1; }

rm -rf "$OBJ" "$APP"
mkdir -p "$OBJ" "$APP"

MINOS="${MINOS:-15.0}"
IFS=',' read -ra ARCH_LIST <<< "${ARCHS:-arm64}"

COMMON_FLAGS=(-fmessage-length=0 -Werror=return-type -fstrict-aliasing
  -fobjc-arc -fobjc-weak -fno-modules
  -I"$ROOT/Cofi" -I"$ROOT/Cofi/kexploit" -I"$ROOT/Cofi/XPF/src" -I"$ROOT/Cofi/XPF/external/ChOma/include" -I"$ROOT/scripts/xpcshim"
  -Wno-deprecated-declarations -Wno-unguarded-availability
  -DDEBUG=0 -DNDEBUG -D_DARWIN_C_SOURCE=1 -include "$ROOT/scripts/linux-mach-compat.h" -O2 -g0)

for ARCH in "${ARCH_LIST[@]}"; do
  TR="$ARCH-apple-ios$MINOS"
  mkdir -p "$OBJ/$ARCH"
  cd "$ROOT/Cofi"
  find . -path ./XPF -prune -o \( -name '*.m' -o -name '*.mm' \) -print \
    | sed 's|^\./||' | sort > "$OBJ/$ARCH/sources.txt"
  while IFS= read -r REL; do
    SRC="$ROOT/Cofi/$REL"
    case "$REL" in
      *.mm) LANGF=(-x objective-c++ -std=gnu++2a) ;;
      *.m)  LANGF=(-x objective-c   -std=gnu17)   ;;
      *) continue ;;
    esac
    BASE="${REL//\//_}"; OUT="$OBJ/$ARCH/${BASE%.*}.o"
    echo "[cc] $ARCH $REL"
    "$CLANG" -target "$TR" -isysroot "$SDK" "${LANGF[@]}" "${COMMON_FLAGS[@]}" \
      -fvisibility=hidden -fvisibility-inlines-hidden \
      -c "$SRC" -o "$OUT" || { echo "FATAL: compile failed: $REL"; exit 1; }
  done < "$OBJ/$ARCH/sources.txt"
  if [ "$ARCH" = "${ARCH_LIST[0]}" ]; then
    echo "[cc] $ARCH xpc_shim.m"
    "$CLANG" -target "$TR" -isysroot "$SDK" -x objective-c -std=gnu17 \
      "${COMMON_FLAGS[@]}" -fvisibility=hidden \
      -c "$ROOT/scripts/xpcshim/xpc_shim.m" -o "$OBJ/$ARCH/xpc_shim.o" \
      || { echo "FATAL: xpc shim compile failed"; exit 1; }
  fi
done

cd "$ROOT"
echo "[ld] $APP/BlackSword"
ldargs=()
for ARCH in "${ARCH_LIST[@]}"; do
  ldargs+=("$OBJ/$ARCH"/*.o)
done
"$CLANG" -target "arm64-apple-ios$MINOS" -isysroot "$SDK" \
  -fobjc-link-runtime -dead_strip \
  -framework Foundation -framework UIKit -framework CoreGraphics \
  -framework CoreFoundation -framework QuartzCore -framework AVFAudio \
  -framework IOSurface \
  -Wl,-undefined,dynamic_lookup \
  "${ldargs[@]}" \
  "$XPF_DYLIB" \
  -o "$APP/BlackSword" || { echo "FATAL: link failed"; exit 1; }

# Bundle
cp "$ROOT/Cofi/Info.plist" "$APP/Info.plist"
cp -R "$ROOT/Cofi/PrebuiltUI/Base.lproj" "$APP/Base.lproj"
cp "$ROOT/Cofi/PrebuiltUI/Assets.car" "$APP/Assets.car"
cp "$XPF_DYLIB" "$APP/libxpf.dylib"
ldid -S"$ENTITLE" "$APP/BlackSword"
ldid -S "$APP/libxpf.dylib"

rm -rf "$BUILD/ipa"
mkdir -p "$BUILD/ipa/Payload"
cp -R "$APP" "$BUILD/ipa/Payload/"
(cd "$BUILD/ipa" && zip -qry "$BUILD/BlackSword-linux.ipa" Payload)

echo "OK: $BUILD/BlackSword-linux.ipa"
ls -la "$BUILD/BlackSword-linux.ipa"
