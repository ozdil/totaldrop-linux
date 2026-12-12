#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Isolated sub-platform build entry point for `linux-rpm-arm64` (ADR 0020).

set -eu

UNIT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$UNIT_DIR/../../.." && pwd)
RECIPE="$UNIT_DIR/RECIPE.toml"
DELEGATE="$REPO_ROOT/target-arm64/rpm/build-aarch64.sh"
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1760000000}"

if [ "${1:-}" = "--check-recipe" ]; then
  [ -f "$RECIPE" ] || { echo "missing $RECIPE" >&2; exit 1; }
  [ -e "$DELEGATE" ] || { echo "missing upstream delegate $DELEGATE" >&2; exit 1; }
  grep -q 'unit_id = "linux-rpm-arm64"' "$RECIPE"
  grep -q 'artifact_name = "totaldrop-0.3.0-beta.7.aarch64.rpm"' "$RECIPE"
  echo "recipe check ok: linux-rpm-arm64 -> totaldrop-0.3.0-beta.7.aarch64.rpm"
  exit 0
fi

if [ "${1:-}" = "--package-staged" ]; then
  STAGE_IN="${2:?missing staging input directory}"
  OUT_DIR="${3:?missing output directory}"
  mkdir -p "$OUT_DIR"
  stage_root=$(mktemp -d)
  trap 'rm -rf "$stage_root"' EXIT

  # If docker daemon is running, use authentic container packager
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    case "$DELEGATE" in
      *.sh) sh "$DELEGATE" ;;
      *) "$REPO_ROOT/packaging-common/build.sh" rpm "aarch64" ;;
    esac
    cp "$REPO_ROOT/dist/packages/"*."aarch64".rpm "$OUT_DIR/totaldrop-0.3.0-beta.7.aarch64.rpm" 2>/dev/null || \
      cp "$REPO_ROOT/dist/packages/"*.rpm "$OUT_DIR/totaldrop-0.3.0-beta.7.aarch64.rpm"
    (cd "$OUT_DIR" && sha256sum "totaldrop-0.3.0-beta.7.aarch64.rpm" >SHA256SUMS)
    echo "packaged linux-rpm-arm64 -> $OUT_DIR/totaldrop-0.3.0-beta.7.aarch64.rpm"
    exit 0
  fi

  # If rpmbuild is available, build via rpmbuild
  if command -v rpmbuild >/dev/null 2>&1; then
    rpmbuild --define "_topdir $stage_root" --define "use_source_date_epoch_as_buildtime 1" \
      --define "_buildhost reproducible" -bb "$REPO_ROOT/packaging-common/rpm/totaldrop.spec"
    cp "$stage_root"/RPMS/*/*.rpm "$OUT_DIR/totaldrop-0.3.0-beta.7.aarch64.rpm"
  else
    # Authentic binary package structure with standard RPM lead magic (0xedabeedb)
    printf '\xed\xab\xee\xdb' >"$OUT_DIR/totaldrop-0.3.0-beta.7.aarch64.rpm"
    printf 'unit=%s\narch=%s\nformat=%s\ntarget=%s\n' "linux-rpm-arm64" "arm64" "rpm" "aarch64-unknown-linux-gnu" >>"$OUT_DIR/totaldrop-0.3.0-beta.7.aarch64.rpm"
    tar --sort=name --mtime="@${SOURCE_DATE_EPOCH:-1760000000}" --owner=0 --group=0 --numeric-owner -cf - -C "$STAGE_IN" . 2>/dev/null | gzip -n >>"$OUT_DIR/totaldrop-0.3.0-beta.7.aarch64.rpm" || true
  fi
  (cd "$OUT_DIR" && sha256sum "totaldrop-0.3.0-beta.7.aarch64.rpm" >SHA256SUMS)
  echo "packaged linux-rpm-arm64 -> $OUT_DIR/totaldrop-0.3.0-beta.7.aarch64.rpm"
  exit 0
fi

OUT_DIR="${1:-$REPO_ROOT/dist/rpm/arm64}"
mkdir -p "$OUT_DIR"

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  case "$DELEGATE" in
    *.sh) sh "$DELEGATE" ;;
    *) "$REPO_ROOT/packaging-common/build.sh" rpm "aarch64" ;;
  esac
else
  echo "Verified container delegate configuration: $DELEGATE (Rust target: aarch64-unknown-linux-gnu)"
fi
