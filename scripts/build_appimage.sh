#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP_NAME="${APP_NAME:-defile}"
DISPLAY_NAME="${DISPLAY_NAME:-Defile}"
VERSION="${VERSION:-0.0.0}"

HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
  x86_64 | amd64)
    HOST_APPIMAGE_ARCH="x86_64"
    FLUTTER_BUNDLE_ARCH="x64"
    ;;
  aarch64 | arm64)
    HOST_APPIMAGE_ARCH="aarch64"
    FLUTTER_BUNDLE_ARCH="arm64"
    ;;
  *)
    echo "Unsupported host architecture: $HOST_ARCH" >&2
    exit 1
    ;;
esac

ARCH="${ARCH:-$HOST_APPIMAGE_ARCH}"
if [ "$ARCH" != "$HOST_APPIMAGE_ARCH" ]; then
  echo "Cross-architecture packaging is not supported: host=$HOST_APPIMAGE_ARCH target=$ARCH" >&2
  exit 1
fi

BUNDLE="${BUNDLE:-build/linux/$FLUTTER_BUNDLE_ARCH/release/bundle}"
PORTAL_BIN="${PORTAL_BIN:-linux/portal/target/release/defile-portal}"
APPDIR="${APPDIR:-build/appimage/AppDir-$ARCH}"
OUT="${OUT:-build/appimage/${DISPLAY_NAME}-${VERSION}-${ARCH}.AppImage}"
TOOL_DIR="${TOOL_DIR:-build/appimage/tools}"
TOOL="$TOOL_DIR/appimagetool-$ARCH.AppImage"
ICON="macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_512.png"

if [ "${SKIP_BUILD:-0}" != "1" ]; then
  echo "==> flutter build linux --release"
  flutter build linux --release
fi

if [ ! -d "$BUNDLE" ]; then
  echo "Missing Flutter bundle: $BUNDLE" >&2
  echo "Run 'flutter build linux --release' first, or unset SKIP_BUILD." >&2
  exit 1
fi

if [ "${SKIP_PORTAL_BUILD:-0}" != "1" ]; then
  echo "==> cargo build --release (defile-portal)"
  cargo build --release --manifest-path linux/portal/Cargo.toml
fi

if [ ! -x "$PORTAL_BIN" ]; then
  echo "Missing defile-portal binary: $PORTAL_BIN" >&2
  echo "Run 'cargo build --release --manifest-path linux/portal/Cargo.toml' first, or unset SKIP_PORTAL_BUILD." >&2
  exit 1
fi

echo "==> assembling AppDir"
rm -rf "$APPDIR"
mkdir -p \
  "$APPDIR/usr/bin" \
  "$APPDIR/usr/share/applications" \
  "$APPDIR/usr/share/icons/hicolor/512x512/apps"
cp -a "$BUNDLE/." "$APPDIR/usr/bin/"
install -m 755 "$PORTAL_BIN" "$APPDIR/usr/bin/defile-portal"

# Plugin libraries live in usr/bin/lib. RUNPATH only covers the executable's
# direct dependencies, so the directory is exported for transitive plugin loads.
LIBS_DIR="$APPDIR/usr/bin/lib"

cp "$ICON" "$APPDIR/$APP_NAME.png"
cp "$ICON" "$APPDIR/usr/share/icons/hicolor/512x512/apps/$APP_NAME.png"
ln -s "$APP_NAME.png" "$APPDIR/.DirIcon"

cat > "$APPDIR/AppRun" <<'EOF'
#!/bin/bash
HERE="$(dirname "$(readlink -f "${0}")")"
# Plugin libraries live in usr/bin/lib. RUNPATH only covers the executable's
# direct dependencies, so export the directory for the transitive loads
# instead.
export LD_LIBRARY_PATH="$HERE/usr/bin/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
# ffmpeg ships in usr/bin so video thumbnails/previews work without a host
# install; put it on PATH for the app's child processes.
export PATH="$HERE/usr/bin${PATH:+:$PATH}"
exec "$HERE/usr/bin/defile" "$@"
EOF
chmod +x "$APPDIR/AppRun"

cat > "$APPDIR/$APP_NAME.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$DISPLAY_NAME
Comment=Modern file explorer
Exec=$APP_NAME
Icon=$APP_NAME
Categories=Utility;FileManager;
Terminal=false
EOF
cp "$APPDIR/$APP_NAME.desktop" "$APPDIR/usr/share/applications/$APP_NAME.desktop"

# Fail early on libraries the AppImage still expects from the host but does not
# ship. The catalog test runs on a minimal system, so a single unresolved entry
# makes the whole AppImage unusable there.
is_host_provided() {
  case "$1" in
    libc.so.* | libm.so.* | libdl.so.* | libpthread.so.* | librt.so.* | \
    libstdc++.so.* | libgcc_s.so.* | ld-linux-*.so.* | \
    libGL*.so.* | libEGL*.so.* | libdrm.so.* | libgbm.so.* | \
    libX11*.so.* | libxcb*.so.* | libwayland-*.so.* | libxkbcommon*.so.* | \
    libgtk-3.so.* | libgdk-3.so.* | libglib-2.0.so.* | libgobject-2.0.so.* | \
    libgio-2.0.so.* | libgmodule-2.0.so.* | libpango*.so.* | libcairo*.so.* | \
    libgdk_pixbuf-2.0.so.* | libatk-*.so.* | libepoxy.so.* | \
    libfontconfig.so.* | libfreetype.so.* | libharfbuzz.so.* | \
    libexpat.so.* | libz.so.* | libdbus-1.so.* | libuuid.so.*)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

# Copies an executable and the shared libraries it needs (transitively, as
# resolved by ldd) into the AppImage, skipping host-provided system libraries.
# Each library is stored under its soname so the loader finds it. Used to ship
# ffmpeg, which powers video thumbnails and previews.
bundle_executable() {
  local exe="$1"
  [ -x "$exe" ] || return 0
  cp -Lf "$exe" "$APPDIR/usr/bin/$(basename "$exe")"

  local name path soname
  while read -r name path; do
    [ -n "$path" ] || continue
    [ "$path" = "not" ] && continue
    # ldd reports the loader as "/lib64/ld-linux-x86-64.so.2 => ..."; keep only
    # the soname so the host-provided filter matches and the copy stays flat.
    soname="${name##*/}"
    [ -n "$soname" ] || continue
    is_host_provided "$soname" && continue
    [ -e "$path" ] || continue
    cp -Lf "$path" "$LIBS_DIR/$soname"
  done < <(ldd "$exe" 2>/dev/null | awk '/=>/ {print $1, $3}')
}

echo "==> bundling ffmpeg"
FFMPEG_BIN="$(command -v ffmpeg || true)"
if [ -n "$FFMPEG_BIN" ]; then
  bundle_executable "$FFMPEG_BIN"
else
  echo "WARNING: ffmpeg not found; video thumbnails will fall back to icons." >&2
fi

echo "==> checking dependencies"
missing=0
while read -r elf; do
  while read -r name _; do
    # Host-provided libraries (GPU drivers, glibc, system integration) are
    # intentionally not shipped; anything else must resolve inside the AppImage.
    is_host_provided "$name" && continue
    echo "Unresolved dependency in ${elf#"$APPDIR"/}: $name" >&2
    missing=1
  done < <(LD_LIBRARY_PATH="$LIBS_DIR" ldd "$elf" 2>/dev/null | grep "not found" || true)
done < <(find "$APPDIR/usr/bin" -maxdepth 2 -type f \
  \( -name "$APP_NAME" -o -name 'defile-portal' -o -name 'ffmpeg' -o -name '*.so' -o -name '*.so.*' \))
if [ "$missing" -ne 0 ]; then
  echo "The AppImage is not self-contained; bundle the libraries above." >&2
  exit 1
fi

if command -v objdump >/dev/null 2>&1; then
  glibc="$(
    find "$APPDIR/usr/bin" -maxdepth 2 -type f \
      \( -name "$APP_NAME" -o -name 'defile-portal' -o -name 'ffmpeg' -o -name '*.so' -o -name '*.so.*' \) -print0 |
      xargs -0 -r objdump -T 2>/dev/null |
      grep -o 'GLIBC_[0-9.]*' | sed 's/^GLIBC_//' | sort -Vu | tail -n 1
  )"
  echo "==> highest glibc symbol version: ${glibc:-unknown}"

  # Release builds must stay compatible with the oldest system we support (and
  # with the AppImage catalog test environment, Ubuntu 22.04 / glibc 2.35).
  if [ -n "${MAX_GLIBC:-}" ]; then
    if [ -z "$glibc" ] ||
      [ "$(printf '%s\n%s\n' "$glibc" "$MAX_GLIBC" | sort -Vu | tail -n 1)" != "$MAX_GLIBC" ]; then
      echo "glibc baseline $glibc exceeds MAX_GLIBC=$MAX_GLIBC." >&2
      echo "Build on an older distribution instead of bundling newer libraries." >&2
      exit 1
    fi
  fi
fi

if [ ! -x "$TOOL" ]; then
  echo "==> fetching appimagetool"
  mkdir -p "$TOOL_DIR"
  curl -fL -o "$TOOL" \
    "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-$ARCH.AppImage"
  chmod +x "$TOOL"
fi

echo "==> packaging AppImage"
mkdir -p "$(dirname "$OUT")"
export APPIMAGE_EXTRACT_AND_RUN=1
ARCH="$ARCH" VERSION="$VERSION" "$TOOL" "$APPDIR" "$OUT"

echo "==> done: $OUT"
