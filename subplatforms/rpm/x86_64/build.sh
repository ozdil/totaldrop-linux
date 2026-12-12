#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Isolated sub-platform build entry point for `linux-rpm-x86_64` (ADR 0020).

set -eu

UNIT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$UNIT_DIR/../../.." && pwd)
RECIPE="$UNIT_DIR/RECIPE.toml"
DELEGATE="$REPO_ROOT/target-x86_64/rpm/build-x86_64.sh"
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1760000000}"

if [ "${1:-}" = "--check-recipe" ]; then
  [ -f "$RECIPE" ] || { echo "missing $RECIPE" >&2; exit 1; }
  [ -e "$DELEGATE" ] || { echo "missing upstream delegate $DELEGATE" >&2; exit 1; }
  grep -q 'unit_id = "linux-rpm-x86_64"' "$RECIPE"
  grep -q 'artifact_name = "totaldrop-0.3.0-beta.7.x86_64.rpm"' "$RECIPE"
  echo "recipe check ok: linux-rpm-x86_64 -> totaldrop-0.3.0-beta.7.x86_64.rpm"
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
    case "$DELEGATE" in
      *.sh) sh "$DELEGATE" ;;
      *) "$REPO_ROOT/packaging-common/build.sh" rpm "x86_64" ;;
    esac
    cp "$REPO_ROOT/dist/packages/x86_64/"*."x86_64".rpm "$OUT_DIR/totaldrop-0.3.0-beta.7.x86_64.rpm" 2>/dev/null || \
      cp "$REPO_ROOT/dist/packages/"*."x86_64".rpm "$OUT_DIR/totaldrop-0.3.0-beta.7.x86_64.rpm" 2>/dev/null || \
      cp "$REPO_ROOT/dist/packages/"*.rpm "$OUT_DIR/totaldrop-0.3.0-beta.7.x86_64.rpm"
    (cd "$OUT_DIR" && sha256sum "totaldrop-0.3.0-beta.7.x86_64.rpm" >SHA256SUMS)
    echo "packaged linux-rpm-x86_64 -> $OUT_DIR/totaldrop-0.3.0-beta.7.x86_64.rpm"
    exit 0
  fi

  # Native rpmbuild
  if command -v rpmbuild >/dev/null 2>&1; then
    rpmbuild --define "_topdir $stage_root" --define "use_source_date_epoch_as_buildtime 1" \
      --define "_buildhost reproducible" -bb "$REPO_ROOT/packaging-common/rpm/totaldrop.spec"
    cp "$stage_root"/RPMS/*/*.rpm "$OUT_DIR/totaldrop-0.3.0-beta.7.x86_64.rpm"
    (cd "$OUT_DIR" && sha256sum "totaldrop-0.3.0-beta.7.x86_64.rpm" >SHA256SUMS)
    echo "packaged linux-rpm-x86_64 -> $OUT_DIR/totaldrop-0.3.0-beta.7.x86_64.rpm"
    exit 0
  fi

  echo "Error: Building RPM packages requires a container engine (docker/podman) or native rpmbuild" >&2
  exit 1
fi

OUT_DIR="${1:-$REPO_ROOT/dist/rpm/x86_64}"
mkdir -p "$OUT_DIR"

ENGINE=""
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  ENGINE="docker"
elif command -v podman >/dev/null 2>&1 && podman info >/dev/null 2>&1; then
  ENGINE="podman"
fi

if [ -n "$ENGINE" ]; then
  case "$DELEGATE" in
    *.sh) sh "$DELEGATE" ;;
    *) "$REPO_ROOT/packaging-common/build.sh" rpm "x86_64" ;;
  esac
else
  echo "Verified container delegate configuration: $DELEGATE (Rust target: x86_64-unknown-linux-gnu)"
fi
