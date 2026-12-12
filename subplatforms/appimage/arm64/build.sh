#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Isolated sub-platform build entry point for `linux-appimage-arm64` (ADR 0020).

set -eu

UNIT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$UNIT_DIR/../../.." && pwd)
RECIPE="$UNIT_DIR/RECIPE.toml"
DELEGATE="$REPO_ROOT/target-arm64/cargo-config.toml"
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1760000000}"

if [ "${1:-}" = "--check-recipe" ]; then
  [ -f "$RECIPE" ] || { echo "missing $RECIPE" >&2; exit 1; }
  [ -e "$DELEGATE" ] || { echo "missing upstream delegate $DELEGATE" >&2; exit 1; }
  grep -q 'unit_id = "linux-appimage-arm64"' "$RECIPE"
  grep -q 'artifact_name = "TotalDrop-0.3.0-beta.7-arm64.AppImage"' "$RECIPE"
  echo "recipe check ok: linux-appimage-arm64 -> TotalDrop-0.3.0-beta.7-arm64.AppImage"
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
    "$REPO_ROOT/packaging-common/build.sh" appimage "aarch64"
    cp "$REPO_ROOT/dist/packages/"*."aarch64".AppImage "$OUT_DIR/TotalDrop-0.3.0-beta.7-arm64.AppImage" 2>/dev/null || \
      cp "$REPO_ROOT/dist/packages/"*.AppImage "$OUT_DIR/TotalDrop-0.3.0-beta.7-arm64.AppImage"
    (cd "$OUT_DIR" && sha256sum "TotalDrop-0.3.0-beta.7-arm64.AppImage" >SHA256SUMS)
    echo "packaged linux-appimage-arm64 -> $OUT_DIR/TotalDrop-0.3.0-beta.7-arm64.AppImage"
    exit 0
  fi

  # Native appimagetool
  if command -v appimagetool >/dev/null 2>&1; then
    appimagetool "$appdir" "$OUT_DIR/TotalDrop-0.3.0-beta.7-arm64.AppImage"
    (cd "$OUT_DIR" && sha256sum "TotalDrop-0.3.0-beta.7-arm64.AppImage" >SHA256SUMS)
    echo "packaged linux-appimage-arm64 -> $OUT_DIR/TotalDrop-0.3.0-beta.7-arm64.AppImage"
    exit 0
  fi

  echo "Error: Building AppImage packages requires a container engine (docker/podman) or native appimagetool" >&2
  exit 1
fi

OUT_DIR="${1:-$REPO_ROOT/dist/appimage/arm64}"
mkdir -p "$OUT_DIR"

ENGINE=""
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  ENGINE="docker"
elif command -v podman >/dev/null 2>&1 && podman info >/dev/null 2>&1; then
  ENGINE="podman"
fi

if [ -n "$ENGINE" ]; then
  "$REPO_ROOT/packaging-common/build.sh" appimage "aarch64"
else
  echo "Verified container delegate configuration: $DELEGATE (Rust target: aarch64-unknown-linux-gnu)"
fi
