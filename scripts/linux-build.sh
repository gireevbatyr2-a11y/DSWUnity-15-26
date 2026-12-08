#!/usr/bin/env bash
# linux-build.sh — build the BlackSword IPA on Linux with the theos toolchain.
#
# Replaces the macOS runner: any Linux box (or ubuntu CI job) with the theos
# toolchain and an iPhoneOS SDK produces the IPA in ~4 minutes. The XPF dylib
# is the committed universal binary; UI artifacts (storyboardc nibs +
# Assets.car) come from Cofi/PrebuiltUI and only need regenerating when a
# storyboard or the asset catalog changes.
#
# Env:
#   THEOS     — theos root (default /opt/theos); needs toolchain/linux/iphone
#               and sdks/iPhoneOS*.sdk
#   ARCHS     — comma-separated, default arm64,arm64e
#   ENTITLE   — entitlements file (default Cofi/TrollStore.entitlements)
#   XPF_DYLIB — prebuilt libxpf (default Cofi/XPF/prebuilt/libxpf.dylib)
#   MINOS     — deployment target (default 15.0)
set -euo pipefail

THEOS="${THEOS:-/opt/theos}"
CLANG="$THEOS/toolchain/linux/iphone/bin/clang"
LIPO="$(ls "$THEOS"/toolchain/linux/iphone/bin/llvm-lipo 2>/dev/null || true)"
SDK="$(ls -d "$THEOS"/sdks/iPhoneOS*.sdk 2>/dev/null | sort -V | tail -1)"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENTITLE="${ENTITLE:-$ROOT/Cofi/TrollStore.entitlements}"
XPF_DYLIB="${XPF_DYLIB:-$ROOT/Cofi/XPF/prebuilt/libxpf.dylib}"
BUILD="$ROOT/build-linux"
OBJ="$BUILD/obj"
APP="$BUILD/BlackSword.app"
MINOS="${MINOS:-15.0}"
ARCHS="${ARCHS:-arm64,arm64e}"

[ -x "$CLANG" ] || { echo "FATAL: clang not found at $CLANG (set THEOS)"; exit 1; }
[ -n "$LIPO" ] && [ -x "$LIPO" ] || { echo "FATAL: llvm-lipo not found next to clang"; exit 1; }
[ -d "$SDK" ] || { echo "FATAL: no iPhoneOS SDK under $THEOS/sdks"; exit 1; }
[ -f "$ENTITLE" ] || { echo "FATAL: entitlements missing: $ENTITLE"; exit 1; }
[ -f "$XPF_DYLIB" ] || { echo "FATAL: prebuilt libxpf missing: $XPF_DYLIB"; exit 1; }
[ -d "$ROOT/Cofi/PrebuiltUI" ] || { echo "FATAL: Cofi/PrebuiltUI missing (compiled UI artifacts)"; exit 1; }
command -v ldid >/dev/null || { echo "FATAL: ldid not in PATH"; exit 1; }
command -v python3 >/dev/null || { echo "FATAL: python3 not in PATH"; exit 1; }

rm -rf "$OBJ" "$APP"
mkdir -p "$OBJ" "$APP"

IFS=',' read -ra ARCH_LIST <<< "$ARCHS"

COMMON_FLAGS=(-fmessage-length=0 -Werror=return-type -fstrict-aliasing
  -fobjc-arc -fobjc-weak -fno-modules
  -I"$ROOT/Cofi" -I"$ROOT/Cofi/kexploit" -I"$ROOT/Cofi/XPF/src"
  -I"$ROOT/Cofi/XPF/external/ChOma/include" -I"$ROOT/scripts/xpcshim"
  -Wno-deprecated-declarations -Wno-unguarded-availability
  -DDEBUG=0 -DNDEBUG -D_DARWIN_C_SOURCE=1
  -include "$ROOT/scripts/linux-mach-compat.h" -O2 -g0)

SOURCES=()
while IFS= read -r REL; do SOURCES+=("$REL"); done < <(
  cd "$ROOT/Cofi" && find . -path ./XPF -prune -o \( -name '*.m' -o -name '*.mm' \) -print \
    | sed 's|^\./||' | sort
)
echo "[src] ${#SOURCES[@]} translation units x ${#ARCH_LIST[@]} arch(es)"

SLICES=()
for ARCH in "${ARCH_LIST[@]}"; do
  TR="$ARCH-apple-ios$MINOS"
  OUTDIR="$OBJ/$ARCH"
  mkdir -p "$OUTDIR"
  PIDS=()
  for REL in "${SOURCES[@]}"; do
    SRC="$ROOT/Cofi/$REL"
    case "$REL" in
      *.mm) LANGF=(-x objective-c++ -std=gnu++2a) ;;
      *.m)  LANGF=(-x objective-c   -std=gnu17) ;;
      *) continue ;;
    esac
    BASE="${REL//\//_}"; OUT="$OUTDIR/${BASE%.*}.o"
    # Keep four compilers busy; a 2-core runner still benefits from the overlap
    # of parse and codegen phases.
    while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n; done
    "$CLANG" -target "$TR" -isysroot "$SDK" "${LANGF[@]}" "${COMMON_FLAGS[@]}" \
      -fvisibility=hidden -fvisibility-inlines-hidden -c "$SRC" -o "$OUT" &
    PIDS+=($!)
  done
  for pid in "${PIDS[@]}"; do
    wait "$pid" || { echo "FATAL: compile failed for $ARCH"; exit 1; }
  done

  echo "[cc] $ARCH xpc_shim.m"
  "$CLANG" -target "$TR" -isysroot "$SDK" -x objective-c -std=gnu17 \
    "${COMMON_FLAGS[@]}" -fvisibility=hidden \
    -c "$ROOT/scripts/xpcshim/xpc_shim.m" -o "$OUTDIR/xpc_shim.o"

  echo "[ld] $ARCH"
  "$CLANG" -target "$TR" -isysroot "$SDK" \
    -fobjc-link-runtime -dead_strip \
    -framework Foundation -framework UIKit -framework CoreGraphics \
    -framework CoreFoundation -framework QuartzCore -framework AVFAudio \
    -framework IOSurface \
    -Wl,-undefined,dynamic_lookup \
    "$OUTDIR"/*.o "$XPF_DYLIB" \
    -o "$BUILD/BlackSword.$ARCH" || { echo "FATAL: link failed for $ARCH"; exit 1; }
  SLICES+=("$BUILD/BlackSword.$ARCH")
done

echo "[lipo] ${ARCH_LIST[*]}"
if [ "${#SLICES[@]}" -gt 1 ]; then
  "$LIPO" -create "${SLICES[@]}" -output "$APP/BlackSword"
else
  cp "${SLICES[0]}" "$APP/BlackSword"
fi
chmod 0755 "$APP/BlackSword"

# ld64.lld writes the arm64e slice with cpusubtype 2; Xcode writes 0x80000002.
# Without the PTRAUTH_ABI flag dyld runs the arm64 slice and __arm64e__ code
# paths (notably __xpaci) vanish — see scripts/fix-arm64e-subtype.py.
python3 "$ROOT/scripts/fix-arm64e-subtype.py" "$APP/BlackSword" \
  || { echo "FATAL: could not stamp the arm64e ABI subtype"; exit 1; }

cp "$ROOT/Cofi/Info.plist" "$APP/Info.plist"
cp -R "$ROOT/Cofi/PrebuiltUI/Base.lproj" "$APP/Base.lproj"
cp "$ROOT/Cofi/PrebuiltUI/Assets.car" "$APP/Assets.car"
cp "$XPF_DYLIB" "$APP/libxpf.dylib"
printf 'APPL????' > "$APP/PkgInfo"

# actool writes the app icon out of the asset catalog as loose PNGs whose names
# the Info.plist references (CFBundleIconFiles). Without them iOS has no icon
# to show and renders the app blank, even though Assets.car contains AppIcon.
ICONSET="$ROOT/Cofi/Assets.xcassets/AppIcon.appiconset"
cp "$ICONSET/icon-ios-60x60@2x.png"   "$APP/AppIcon60x60@2x.png"
cp "$ICONSET/icon-ios-76x76@2x.png"   "$APP/AppIcon76x76@2x~ipad.png"
ALT="$ROOT/Cofi/AppIconAlternates"
cp "$ALT/Cofi-Classic@2x.png" "$APP/BlackSword-Classic@2x.png"
cp "$ALT/Cofi-Classic@3x.png" "$APP/BlackSword-Classic@3x.png"
cp "$ALT/preview-classic.png" "$APP/preview-classic.png"
cp "$ALT/preview-modern.png"  "$APP/preview-modern.png"

echo "[sign] ldid"
ldid -S"$ENTITLE" "$APP/BlackSword"
ldid -S "$APP/libxpf.dylib"
ldid -e "$APP/BlackSword" > "$BUILD/entitlements.plist"

IPA_NAME="${IPA_NAME:-BlackSword-linux}"
IPA="$BUILD/$IPA_NAME.ipa"

rm -rf "$BUILD/ipa"
mkdir -p "$BUILD/ipa/Payload"
cp -R "$APP" "$BUILD/ipa/Payload/"
python3 - "$BUILD/ipa" "$IPA" <<'PY'
import os, sys, zipfile
src, dst = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zf:
    for root, _, files in os.walk(src):
        for name in sorted(files):
            full = os.path.join(root, name)
            zf.write(full, os.path.relpath(full, src))
print("packed", dst)
PY

echo "[verify]"
EXPECT_ARGS=()
for ARCH in "${ARCH_LIST[@]}"; do EXPECT_ARGS+=(--expect-arch "$ARCH"); done
python3 "$ROOT/scripts/verify-ipa.py" "$IPA" \
  "${EXPECT_ARGS[@]}" --entitlements "$BUILD/entitlements.plist" \
  || { echo "FATAL: IPA verification failed"; exit 1; }

# A zip holding a folder that holds the IPA: unzip on the phone, tap the .ipa.
DIST_ROOT="$BUILD/dist"
DIST="$DIST_ROOT/$IPA_NAME"
rm -rf "$DIST_ROOT"
mkdir -p "$DIST"
cp "$IPA" "$DIST/"
python3 - "$DIST_ROOT" "$BUILD/$IPA_NAME.zip" "$IPA_NAME" <<'PY'
import os, sys, zipfile
root, dst, folder = sys.argv[1], sys.argv[2], sys.argv[3]
base = os.path.join(root, folder)
with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zf:
    for name in sorted(os.listdir(base)):
        full = os.path.join(base, name)
        if os.path.isfile(full):
            zf.write(full, os.path.join(folder, name))
print("packed", dst)
PY

echo "OK: $IPA"
ls -la "$IPA" "$BUILD/$IPA_NAME.zip"
