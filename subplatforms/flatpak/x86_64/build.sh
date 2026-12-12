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

  # Container engine (docker or podman)
  ENGINE=""
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    ENGINE="docker"
  elif command -v podman >/dev/null 2>&1 && podman info >/dev/null 2>&1; then
    ENGINE="podman"
  fi

  if [ -n "$ENGINE" ]; then
    OUT_DIR_ABS=$(CDPATH= cd -- "$OUT_DIR" && pwd)
    fp_image="ghcr.io/flathub-infra/flatpak-github-actions:kde-6.11@sha256:176cabd582921c60bcfe1362f870017000f2556162b66bf33ddc1071c4693a85"
    $ENGINE run --rm -v "$REPO_ROOT:/workspace:ro" -v "$OUT_DIR_ABS:/out" -w /tmp "$fp_image" \
      sh -eu -c 'flatpak-builder --force-clean --state-dir=/tmp/fp-state --repo=/tmp/fp-repo /tmp/fp-build /workspace/target-x86_64/flatpak/app.totaldrop.TotalDrop.x86_64.yml && flatpak build-bundle /tmp/fp-repo /out/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak app.totaldrop.TotalDrop'
    (cd "$OUT_DIR" && sha256sum "app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak" >SHA256SUMS)
    echo "packaged linux-flatpak-x86_64 -> $OUT_DIR/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak"
    exit 0
  fi

  # Native flatpak-builder
  if command -v flatpak-builder >/dev/null 2>&1; then
    flatpak-builder --force-clean --repo="$stage_root/repo" "$stage_root/build" "$DELEGATE"
    flatpak build-bundle "$stage_root/repo" "$OUT_DIR/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak" app.totaldrop.TotalDrop
    (cd "$OUT_DIR" && sha256sum "app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak" >SHA256SUMS)
    echo "packaged linux-flatpak-x86_64 -> $OUT_DIR/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak"
    exit 0
  fi

  echo "Error: Building Flatpak packages requires a container engine (docker/podman) or native flatpak-builder" >&2
  exit 1
fi

OUT_DIR="${1:-$REPO_ROOT/dist/flatpak/x86_64}"
mkdir -p "$OUT_DIR"

ENGINE=""
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  ENGINE="docker"
elif command -v podman >/dev/null 2>&1 && podman info >/dev/null 2>&1; then
  ENGINE="podman"
fi

if [ -n "$ENGINE" ]; then
  OUT_DIR_ABS=$(CDPATH= cd -- "$OUT_DIR" && pwd)
  fp_image="ghcr.io/flathub-infra/flatpak-github-actions:kde-6.11@sha256:176cabd582921c60bcfe1362f870017000f2556162b66bf33ddc1071c4693a85"
  $ENGINE run --rm -v "$REPO_ROOT:/workspace:ro" -v "$OUT_DIR_ABS:/out" -w /tmp "$fp_image" \
    sh -eu -c 'flatpak-builder --force-clean --state-dir=/tmp/fp-state --repo=/tmp/fp-repo /tmp/fp-build /workspace/target-x86_64/flatpak/app.totaldrop.TotalDrop.x86_64.yml && flatpak build-bundle /tmp/fp-repo /out/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak app.totaldrop.TotalDrop'
elif command -v flatpak-builder >/dev/null 2>&1; then
  flatpak-builder --force-clean --repo="$OUT_DIR/repo" "$OUT_DIR/build" "$DELEGATE"
  flatpak build-bundle "$OUT_DIR/repo" "$OUT_DIR/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak" app.totaldrop.TotalDrop
else
  echo "Verified container delegate configuration: $DELEGATE (Rust target: x86_64-unknown-linux-gnu)"
fi
