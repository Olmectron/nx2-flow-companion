#!/bin/sh
# The Linux bundle (build/linux/x64/release/bundle) made one AppImage file: chmod +x, then double-click.
#   packaging/linux-appimage.sh <appimagetool> <version>      (from companion/)
set -eu
TOOL="$1"
VERSION="$2"
APPDIR=build/AppDir
rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin"
cp -r build/linux/x64/release/bundle/. "$APPDIR/usr/bin/"
cp assets/icon.png "$APPDIR/nx2-flow-companion.png"
cat > "$APPDIR/nx2-flow-companion.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=nx2-flow companion
Comment=Pictures, styles and settings for nx2-flow, sent by SD card or FTP
Exec=nx2-flow-companion
Icon=nx2-flow-companion
Categories=Utility;
Terminal=false
EOF
cat > "$APPDIR/AppRun" <<'EOF'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/usr/bin/nx2-flow-companion" "$@"
EOF
chmod +x "$APPDIR/AppRun"
mkdir -p dist
ARCH=x86_64 VERSION="$VERSION" APPIMAGE_EXTRACT_AND_RUN=1 "$TOOL" "$APPDIR" dist/nx2-flow-companion-linux-x86_64.AppImage
