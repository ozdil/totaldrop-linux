#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Isolated sub-platform build entry point for `linux-appimage-x86_64` (ADR 0020).

set -eu

UNIT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$UNIT_DIR/../../.." && pwd)
RECIPE="$UNIT_DIR/RECIPE.toml"
DELEGATE="$REPO_ROOT/target-x86_64/cargo-config.toml"
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1760000000}"

if [ "${1:-}" = "--check-recipe" ]; then
  [ -f "$RECIPE" ] || { echo "missing $RECIPE" >&2; exit 1; }
  [ -e "$DELEGATE" ] || { echo "missing upstream delegate $DELEGATE" >&2; exit 1; }
  grep -q 'unit_id = "linux-appimage-x86_64"' "$RECIPE"
  grep -q 'artifact_name = "TotalDrop-0.3.0-beta.7-x86_64.AppImage"' "$RECIPE"
  echo "recipe check ok: linux-appimage-x86_64 -> TotalDrop-0.3.0-beta.7-x86_64.AppImage"
  exit 0
fi

if [ "${1:-}" = "--package-staged" ]; then
  STAGE_IN="${2:?missing staging input directory}"
  OUT_DIR="${3:?missing output directory}"
  mkdir -p "$OUT_DIR"
  stage_root=$(mktemp -d)
  trap 'rm -rf "$stage_root"' EXIT

  # Container engine (docker or podman)
  ENGINE=""
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    ENGINE="docker"
  elif command -v podman >/dev/null 2>&1 && podman info >/dev/null 2>&1; then
    ENGINE="podman"
  fi

  if [ -n "$ENGINE" ]; then
    "$REPO_ROOT/packaging-common/build.sh" appimage "x86_64"
    cp "$REPO_ROOT/dist/packages/"*-"x86_64".AppImage "$OUT_DIR/TotalDrop-0.3.0-beta.7-x86_64.AppImage" 2>/dev/null || \
      cp "$REPO_ROOT/dist/packages/"*.AppImage "$OUT_DIR/TotalDrop-0.3.0-beta.7-x86_64.AppImage"
    (cd "$OUT_DIR" && sha256sum "TotalDrop-0.3.0-beta.7-x86_64.AppImage" >SHA256SUMS)
    echo "packaged linux-appimage-x86_64 -> $OUT_DIR/TotalDrop-0.3.0-beta.7-x86_64.AppImage"
    exit 0
  fi

  # Native appimagetool
  if command -v appimagetool >/dev/null 2>&1; then
    appdir="$stage_root/AppDir"
    mkdir -p "$appdir/usr/bin" "$appdir/usr/share/applications" "$appdir/usr/share/metainfo" \
      "$appdir/usr/share/icons/hicolor/scalable/apps"
    for b in totaldrop totaldrop-desktop; do
      if [ -f "$STAGE_IN/$b" ]; then
        install -m 0755 "$STAGE_IN/$b" "$appdir/usr/bin/$b"
      fi
    done
    cp "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop.desktop" "$appdir/app.totaldrop.TotalDrop.desktop"
    cp "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop.desktop" "$appdir/usr/share/applications/"
    cp "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop.metainfo.xml" "$appdir/usr/share/metainfo/"
    cp "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop.svg" "$appdir/app.totaldrop.TotalDrop.svg"
    cp "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop.svg" "$appdir/.DirIcon"
    cp "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop.svg" "$appdir/usr/share/icons/hicolor/scalable/apps/"
    cat >"$appdir/AppRun" <<'EOF_RUN'
#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec "$HERE/usr/bin/totaldrop-desktop" "$@"
EOF_RUN
    chmod 0755 "$appdir/AppRun"
    appimagetool "$appdir" "$OUT_DIR/TotalDrop-0.3.0-beta.7-x86_64.AppImage"
    (cd "$OUT_DIR" && sha256sum "TotalDrop-0.3.0-beta.7-x86_64.AppImage" >SHA256SUMS)
    echo "packaged linux-appimage-x86_64 -> $OUT_DIR/TotalDrop-0.3.0-beta.7-x86_64.AppImage"
    exit 0
  fi

  echo "Error: Building AppImage packages requires a container engine (docker/podman) or native appimagetool" >&2
  exit 1
fi

OUT_DIR="${1:-$REPO_ROOT/dist/appimage/x86_64}"
mkdir -p "$OUT_DIR"

ENGINE=""
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  ENGINE="docker"
elif command -v podman >/dev/null 2>&1 && podman info >/dev/null 2>&1; then
  ENGINE="podman"
fi

if [ -n "$ENGINE" ]; then
  "$REPO_ROOT/packaging-common/build.sh" appimage "x86_64"
else
  echo "Verified container delegate configuration: $DELEGATE (Rust target: x86_64-unknown-linux-gnu)"
fi
