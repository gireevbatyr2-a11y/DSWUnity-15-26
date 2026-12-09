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
#   ARCHS   — comma-separated arm64,arm64e (default: arm64,arm64e — universal,
#             same as the macOS CI product)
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
IFS=',' read -ra ARCH_LIST <<< "${ARCHS:-arm64,arm64e}"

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
  echo "[cc] $ARCH xpc_shim.m"
  "$CLANG" -target "$TR" -isysroot "$SDK" -x objective-c -std=gnu17 \
    "${COMMON_FLAGS[@]}" -fvisibility=hidden \
    -c "$ROOT/scripts/xpcshim/xpc_shim.m" -o "$OBJ/$ARCH/xpc_shim.o" \
    || { echo "FATAL: xpc shim compile failed"; exit 1; }
done

cd "$ROOT"
# Per-arch link (objects of different arches must never enter one link line)
rm -rf "$BUILD/bin"; mkdir -p "$BUILD/bin"
for ARCH in "${ARCH_LIST[@]}"; do
  echo "[ld] $ARCH"
  mkdir -p "$BUILD/bin/$ARCH"
  "$CLANG" -target "$ARCH-apple-ios$MINOS" -isysroot "$SDK" \
    -fobjc-link-runtime -dead_strip \
    -framework Foundation -framework UIKit -framework CoreGraphics \
    -framework CoreFoundation -framework QuartzCore -framework AVFAudio \
    -framework IOSurface \
    -Wl,-undefined,dynamic_lookup \
    "$OBJ/$ARCH"/*.o \
    "$XPF_DYLIB" \
    -o "$BUILD/bin/$ARCH/BlackSword" || { echo "FATAL: link failed ($ARCH)"; exit 1; }
  # Mark the arm64e slice with CPU_SUBTYPE_PTRAUTH_ABI (0x80000002) before
  # signing; otherwise XNU grade_arm64e_binary() rejects the "unversioned
  # arm64e slice" and iOS runs arm64, where user-space pacia is a NOP
  # (BUG-068: no valid PAC signature -> no SpringBoard channel / no overlay).
  if [ "$ARCH" = "arm64e" ]; then
    python3 "$(dirname "$0")/patch_arm64e.py" "$BUILD/bin/$ARCH/BlackSword"
  fi
  ldid -S"$ENTITLE" "$BUILD/bin/$ARCH/BlackSword"
done
if [ "${#ARCH_LIST[@]}" -gt 1 ]; then
  python3 - "$BUILD/bin" "${ARCH_LIST[@]}" <<'PYEOF'
import sys, struct
outdir = sys.argv[1]; archs = sys.argv[2:]
bins = [open(f"{outdir}/{a}/BlackSword", 'rb').read() for a in archs]
# fat_arch entry = 5 x uint32 (20 B): cputype, cpusubtype, offset, size, align(shift)
entries = []
for a, b in zip(archs, bins):
    cputype, cpusub = {'arm64': (0x0100000C, 0), 'arm64e': (0x0100000C, 0x80000002)}[a]
    entries.append((cputype, cpusub, b))
align_shift = 14  # 2^14 = 16 KB page alignment
offset = 8 + 20 * len(entries)
headers = b''
offsets = []
for cputype, cpusub, b in entries:
    pad = (-offset) % (1 << align_shift)
    offsets.append(offset + pad)
    headers += struct.pack('>IIIII', cputype, cpusub, offset + pad, len(b), align_shift)
    offset += pad + len(b)
buf = bytearray(struct.pack('>II', 0xCAFEBABE, len(entries)) + headers)
for off, b in zip(offsets, bins):
    buf.extend(b'\x00' * (off - len(buf)))
    buf.extend(b)
for off, b in zip(offsets, bins):
    m, _ = struct.unpack_from('<II', buf, off)
    if m not in (0xFEEDFACF, 0xFEEDFACE):
        raise SystemExit('FATAL: fat slice at %d is not a valid Mach-O (magic=%08x)' % (off, m))
open(f'{outdir}/BlackSword', 'wb').write(bytes(buf))
print('[lipo] ' + str(len(entries)) + ' slices: ' + ', '.join(f'{a}:{len(b)}B@{o}' for a, b, o in zip(archs, bins, offsets)))
PYEOF
else
  cp "$BUILD/bin/${ARCH_LIST[0]}/BlackSword" "$BUILD/bin/BlackSword"
fi
APP_BIN="$BUILD/bin/BlackSword"

# Bundle
cp "$APP_BIN" "$APP/BlackSword"
cp "$ROOT/Cofi/Info.plist" "$APP/Info.plist"

# Bundle completeness parity with the Mac CI build: loose icon PNGs,
# PkgInfo, and the CFBundlePrimaryIcon entry Xcode normally injects.
cp "$ROOT/Cofi/Assets.xcassets/AppIcon.appiconset/icon-ios-60x60@2x.png" "$APP/"
cp "$ROOT/Cofi/Assets.xcassets/AppIcon.appiconset/icon-ios-76x76@2x.png" "$APP/"
printf 'APPL????\n' > "$APP/PkgInfo"
cp "$ROOT/Cofi/AppIconAlternates/Cofi-Classic@2x.png" "$APP/Cofi-Classic@2x.png"
cp "$ROOT/Cofi/AppIconAlternates/Cofi-Classic@3x.png" "$APP/Cofi-Classic@3x.png"
python3 - "$APP/Info.plist" <<'PYPATCH'
import plistlib, sys
path = sys.argv[1]
with open(path, 'rb') as fh:
    pl = plistlib.load(fh)
icons = pl.setdefault('CFBundleIcons', {})
icons['CFBundlePrimaryIcon'] = {
    'CFBundleIconFiles': ['AppIcon60x60'],
    'CFBundleIconName': 'AppIcon',
}
with open(path, 'wb') as fh:
    plistlib.dump(pl, fh)
PYPATCH
cp -R "$ROOT/Cofi/PrebuiltUI/Base.lproj" "$APP/Base.lproj"
cp "$ROOT/Cofi/PrebuiltUI/Assets.car" "$APP/Assets.car"
cp "$XPF_DYLIB" "$APP/libxpf.dylib"
ldid -S "$APP/libxpf.dylib"

rm -rf "$BUILD/ipa"
mkdir -p "$BUILD/ipa/Payload"
cp -R "$APP" "$BUILD/ipa/Payload/"
(cd "$BUILD/ipa" && zip -qry "$BUILD/BlackSword-linux.ipa" Payload)

echo "OK: $BUILD/BlackSword-linux.ipa"
ls -la "$BUILD/BlackSword-linux.ipa"
