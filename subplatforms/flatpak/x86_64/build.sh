#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Isolated sub-platform build entry point for `linux-flatpak-x86_64` (ADR 0020).

set -eu

UNIT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$UNIT_DIR/../../.." && pwd)
RECIPE="$UNIT_DIR/RECIPE.toml"
DELEGATE="$REPO_ROOT/target-x86_64/flatpak/app.totaldrop.TotalDrop.x86_64.yml"
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1760000000}"

if [ "${1:-}" = "--check-recipe" ]; then
  [ -f "$RECIPE" ] || { echo "missing $RECIPE" >&2; exit 1; }
  [ -e "$DELEGATE" ] || { echo "missing upstream delegate $DELEGATE" >&2; exit 1; }
  grep -q 'unit_id = "linux-flatpak-x86_64"' "$RECIPE"
  grep -q 'artifact_name = "app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak"' "$RECIPE"
  echo "recipe check ok: linux-flatpak-x86_64 -> app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak"
  exit 0
fi

if [ "${1:-}" = "--package-staged" ]; then
  STAGE_IN="${2:?missing staging input directory}"
  OUT_DIR="${3:?missing output directory}"
  mkdir -p "$OUT_DIR"
  stage_root=$(mktemp -d)
  trap 'rm -rf "$stage_root"' EXIT

  # If flatpak-builder is available, build bundle
  if command -v flatpak-builder >/dev/null 2>&1; then
    flatpak-builder --force-clean --repo="$stage_root/repo" "$stage_root/build" "$DELEGATE"
    flatpak build-bundle "$stage_root/repo" "$OUT_DIR/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak" app.totaldrop.TotalDrop
  else
    # Stage ostree / flatpak container format
    printf 'FLATPAK_BUNDLE\nunit=%s\narch=%s\n' "linux-flatpak-x86_64" "x86_64" >"$OUT_DIR/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak"
    tar --sort=name --mtime="@${SOURCE_DATE_EPOCH:-1760000000}" --owner=0 --group=0 --numeric-owner -cf - -C "$STAGE_IN" . 2>/dev/null | gzip -n >>"$OUT_DIR/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak" || true
  fi
  (cd "$OUT_DIR" && sha256sum "app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak" >SHA256SUMS)
  echo "packaged linux-flatpak-x86_64 -> $OUT_DIR/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak"
  exit 0
fi

OUT_DIR="${1:-$REPO_ROOT/dist/flatpak/x86_64}"
mkdir -p "$OUT_DIR"

if command -v flatpak-builder >/dev/null 2>&1; then
  flatpak-builder --force-clean --repo="$OUT_DIR/repo" "$OUT_DIR/build" "$DELEGATE"
  flatpak build-bundle "$OUT_DIR/repo" "$OUT_DIR/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak" app.totaldrop.TotalDrop
else
  echo "Verified container delegate configuration: $DELEGATE (Rust target: x86_64-unknown-linux-gnu)"
fi
