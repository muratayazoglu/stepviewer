#!/bin/bash
# Builds OpenCASCADE (LGPL-2.1) as one replaceable, universal OCCT.framework.
#
#   scripts/build-occt.sh             arm64 + x86_64 (App Store build)
#   ARCHS=arm64 scripts/build-occt.sh quick local build
#
# The framework holds only OpenCASCADE code. Anyone can rebuild it from a
# modified source tree with this script and swap it into the app bundle,
# which is what the LGPL asks for.
set -euo pipefail

VERSION=8.0.2
TAG=V8_0_2
SHA256=4b3ecaa559cd4f772a8a763668ca692bf79a36b05c41e8871139eb8d4625de9c
MIN_MACOS=14.0
ARCHS="${ARCHS:-arm64 x86_64}"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC_DIR="$ROOT/ThirdParty/src"
SRC="$SRC_DIR/OCCT-${TAG#V}"
WORK="$ROOT/ThirdParty/build"
FRAMEWORK="$ROOT/ThirdParty/OCCT.framework"
HEADERS="$ROOT/ThirdParty/occt-include"
TARBALL="$SRC_DIR/occt-$TAG.tar.gz"

if [ ! -d "$SRC" ]; then
  mkdir -p "$SRC_DIR"
  [ -f "$TARBALL" ] || curl -fL -o "$TARBALL" \
    "https://github.com/Open-Cascade-SAS/OCCT/archive/refs/tags/$TAG.tar.gz"
  echo "$SHA256  $TARBALL" | shasum -a 256 -c -
  tar xzf "$TARBALL" -C "$SRC_DIR"
fi

DYLIBS=()
for ARCH in $ARCHS; do
  B="$WORK/$ARCH"
  if [ ! -f "$B/build.ninja" ]; then
    # Exceptions stay on in release: they are what turns a malformed STEP
    # file into an error message instead of a crash.
    cmake -S "$SRC" -B "$B" -G Ninja \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
      -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_MACOS" \
      -DBUILD_LIBRARY_TYPE=Static \
      -DBUILD_RELEASE_DISABLE_EXCEPTIONS=OFF \
      -DBUILD_MODULE_ApplicationFramework=OFF \
      -DBUILD_MODULE_DataExchange=OFF \
      -DBUILD_MODULE_Draw=OFF \
      -DBUILD_MODULE_FoundationClasses=OFF \
      -DBUILD_MODULE_ModelingAlgorithms=OFF \
      -DBUILD_MODULE_ModelingData=OFF \
      -DBUILD_MODULE_Visualization=OFF \
      -DBUILD_ADDITIONAL_TOOLKITS="TKDESTEP;TKMesh;TKPrim;TKBO" \
      -DUSE_FREETYPE=OFF -DUSE_TK=OFF -DUSE_XLIB=OFF -DUSE_TBB=OFF \
      -DUSE_OPENGL=OFF -DUSE_GLES2=OFF \
      -DBUILD_DOC_Overview=OFF \
      -DCMAKE_INSTALL_PREFIX="$WORK/install-$ARCH"
  fi
  cmake --build "$B" --parallel "$JOBS"

  LIBS=()
  while IFS= read -r L; do LIBS+=("$L"); done < <(find "$B" -name 'libTK*.a' | sort)
  clang++ -dynamiclib -arch "$ARCH" -mmacosx-version-min="$MIN_MACOS" \
    -install_name "@rpath/OCCT.framework/Versions/A/OCCT" \
    -compatibility_version 8.0 -current_version "$VERSION" \
    -Wl,-all_load "${LIBS[@]}" \
    -framework AppKit -framework IOKit -framework CoreFoundation -lobjc \
    -o "$WORK/OCCT-$ARCH"
  strip -x "$WORK/OCCT-$ARCH"
  DYLIBS+=("$WORK/OCCT-$ARCH")
done

rm -rf "$HEADERS"; mkdir -p "$HEADERS"
FIRST="${ARCHS%% *}"
# The build tree holds one-line forwarders with absolute paths. Replace them
# with the real headers so the result does not depend on the source tree.
cp -RL "$WORK/$FIRST/include/opencascade/." "$HEADERS/"
find "$SRC/src" -type f \( -name '*.hxx' -o -name '*.lxx' -o -name '*.gxx' -o -name '*.pxx' -o -name '*.h' \) \
  -exec cp {} "$HEADERS/" \;

rm -rf "$FRAMEWORK"
mkdir -p "$FRAMEWORK/Versions/A/Resources"
lipo -create "${DYLIBS[@]}" -output "$FRAMEWORK/Versions/A/OCCT"
cp "$SRC/LICENSE_LGPL_21.txt" "$SRC/OCCT_LGPL_EXCEPTION.txt" "$FRAMEWORK/Versions/A/Resources/"
cat > "$FRAMEWORK/Versions/A/Resources/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>OCCT</string>
  <key>CFBundleIdentifier</key><string>org.opencascade.OCCT</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>OCCT</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleSupportedPlatforms</key><array><string>MacOSX</string></array>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
</dict></plist>
P
ln -s A "$FRAMEWORK/Versions/Current"
ln -s Versions/Current/OCCT "$FRAMEWORK/OCCT"
ln -s Versions/Current/Resources "$FRAMEWORK/Resources"
codesign --force --sign - "$FRAMEWORK/Versions/A"
lipo -info "$FRAMEWORK/Versions/A/OCCT"
du -sh "$FRAMEWORK"
