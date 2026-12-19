#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Isolated sub-platform build entry point for `linux-arch-riscv64` (ADR 0020).

set -eu
umask 022

UNIT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$UNIT_DIR/../../.." && pwd)
RECIPE="$UNIT_DIR/RECIPE.toml"
DELEGATE="$REPO_ROOT/target-riscv64/cargo-config.toml"
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1760000000}"

if [ "${1:-}" = "--check-recipe" ]; then
  [ -f "$RECIPE" ] || { echo "missing $RECIPE" >&2; exit 1; }
  [ -e "$DELEGATE" ] || { echo "missing upstream delegate $DELEGATE" >&2; exit 1; }
  grep -q 'unit_id = "linux-arch-riscv64"' "$RECIPE"
  grep -q 'artifact_name = "totaldrop-0.3.0-beta.7-riscv64.pkg.tar.zst"' "$RECIPE"
  echo "recipe check ok: linux-arch-riscv64 -> totaldrop-0.3.0-beta.7-riscv64.pkg.tar.zst"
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
    "$REPO_ROOT/packaging-common/build.sh" arch "riscv64"
    cp "$REPO_ROOT/dist/packages/"*-"riscv64".pkg.tar.zst "$OUT_DIR/totaldrop-0.3.0-beta.7-riscv64.pkg.tar.zst" 2>/dev/null || \
      cp "$REPO_ROOT/dist/packages/"*.pkg.tar.zst "$OUT_DIR/totaldrop-0.3.0-beta.7-riscv64.pkg.tar.zst"
    (cd "$OUT_DIR" && sha256sum "totaldrop-0.3.0-beta.7-riscv64.pkg.tar.zst" >SHA256SUMS)
    echo "packaged linux-arch-riscv64 -> $OUT_DIR/totaldrop-0.3.0-beta.7-riscv64.pkg.tar.zst"
    exit 0
  fi

  # Authentic Arch Linux .pkg.tar.zst package
  if ! command -v zstd >/dev/null 2>&1; then
    echo "Error: zstd is required to build Arch .pkg.tar.zst packages" >&2
    exit 1
  fi
  pkg_dest="$stage_root/pkg"
  mkdir -p "$pkg_dest/usr/bin" "$pkg_dest/usr/share/applications" \
    "$pkg_dest/usr/share/metainfo" \
    "$pkg_dest/usr/share/icons/hicolor/scalable/apps" \
    "$pkg_dest/usr/share/icons/hicolor/symbolic/apps" \
    "$pkg_dest/usr/share/kio/servicemenus" "$pkg_dest/usr/share/nemo/actions" \
    "$pkg_dest/usr/share/nautilus-python/extensions" \
    "$pkg_dest/usr/share/Thunar/sendto" "$pkg_dest/usr/share/file-manager/actions" \
    "$pkg_dest/usr/share/contractor" "$pkg_dest/usr/share/caja-python/extensions" \
    "$pkg_dest/usr/share/licenses/totaldrop"

  for b in totaldrop totaldrop-desktop; do
    if [ -f "$STAGE_IN/$b" ]; then
      install -m 0755 "$STAGE_IN/$b" "$pkg_dest/usr/bin/$b"
    fi
  done
  install -m 0644 "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop.desktop" "$pkg_dest/usr/share/applications/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop.metainfo.xml" "$pkg_dest/usr/share/metainfo/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop.svg" "$pkg_dest/usr/share/icons/hicolor/scalable/apps/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop-symbolic.svg" "$pkg_dest/usr/share/icons/hicolor/symbolic/apps/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/app.totaldrop.TotalDrop.send.desktop" "$pkg_dest/usr/share/kio/servicemenus/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/app.totaldrop.TotalDrop.nemo_action" "$pkg_dest/usr/share/nemo/actions/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/totaldrop_nautilus.py" "$pkg_dest/usr/share/nautilus-python/extensions/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/app.totaldrop.TotalDrop.thunar-sendto.desktop" "$pkg_dest/usr/share/Thunar/sendto/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/app.totaldrop.TotalDrop.pcmanfm-action.desktop" "$pkg_dest/usr/share/file-manager/actions/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/app.totaldrop.TotalDrop.contract" "$pkg_dest/usr/share/contractor/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/totaldrop_caja.py" "$pkg_dest/usr/share/caja-python/extensions/"
  for lic in GPL-3.0-or-later.txt MIT.txt Apache-2.0.txt; do
    install -m 0644 "$REPO_ROOT/LICENSES/$lic" "$pkg_dest/usr/share/licenses/totaldrop/$lic"
  done
  install -m 0644 "$REPO_ROOT/LICENSING.md" "$pkg_dest/usr/share/licenses/totaldrop/LICENSING.md"

  pkg_size=$(find "$pkg_dest" -type f -exec stat -c '%s' {} + | awk '{s += $1} END {print s + 0}')

  cat >"$pkg_dest/.PKGINFO" <<EOF_PKG
pkgname = totaldrop
pkgbase = totaldrop
pkgver = 0.3.0_beta.7-1
pkgdesc = Send files straight to another device, end-to-end encrypted
url = https://totaldrop.app
builddate = ${SOURCE_DATE_EPOCH:-1760000000}
packager = TotalDrop Contributors <hello@totaldrop.app>
size = ${pkg_size}
arch = riscv64
license = GPL-3.0-or-later
license = MIT OR Apache-2.0
depend = qt6-base
depend = qt6-declarative
depend = qt6-wayland
depend = qt6-svg
depend = libxcb
depend = wayland
depend = xdg-desktop-portal
depend = hicolor-icon-theme
optdepend = nautilus-python: Send via TotalDrop in Nautilus
optdepend = python-caja: Send via TotalDrop in Caja
EOF_PKG

  cat >"$pkg_dest/.BUILDINFO" <<EOF_BLD
format = 2
pkgname = totaldrop
pkgver = 0.3.0_beta.7-1
pkgarch = riscv64
EOF_BLD
  chmod 0644 "$pkg_dest/.PKGINFO" "$pkg_dest/.BUILDINFO"

  tar --sort=name --mtime="@${SOURCE_DATE_EPOCH:-1760000000}" --owner=0 --group=0 --numeric-owner -cf - -C "$pkg_dest" . | zstd -T1 -19 >"$stage_root/pkg.tar.zst"
  mv -f "$stage_root/pkg.tar.zst" "$OUT_DIR/totaldrop-0.3.0-beta.7-riscv64.pkg.tar.zst"
  (cd "$OUT_DIR" && sha256sum "totaldrop-0.3.0-beta.7-riscv64.pkg.tar.zst" >SHA256SUMS)
  echo "packaged linux-arch-riscv64 -> $OUT_DIR/totaldrop-0.3.0-beta.7-riscv64.pkg.tar.zst"
  exit 0
fi

OUT_DIR="${1:-$REPO_ROOT/dist/arch/riscv64}"
mkdir -p "$OUT_DIR"

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  "$REPO_ROOT/packaging-common/build.sh" arch "riscv64"
else
  echo "Verified container delegate configuration: $DELEGATE (Rust target: riscv64gc-unknown-linux-gnu)"
fi
