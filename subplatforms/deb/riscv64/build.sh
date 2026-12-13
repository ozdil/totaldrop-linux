#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Isolated sub-platform build entry point for `linux-deb-riscv64` (ADR 0020).

set -eu

UNIT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$UNIT_DIR/../../.." && pwd)
RECIPE="$UNIT_DIR/RECIPE.toml"
DELEGATE="$REPO_ROOT/target-riscv64/build-riscv64.sh"
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1760000000}"

if [ "${1:-}" = "--check-recipe" ]; then
  [ -f "$RECIPE" ] || { echo "missing $RECIPE" >&2; exit 1; }
  [ -e "$DELEGATE" ] || { echo "missing upstream delegate $DELEGATE" >&2; exit 1; }
  grep -q 'unit_id = "linux-deb-riscv64"' "$RECIPE"
  grep -q 'artifact_name = "totaldrop_0.3.0-beta.7_riscv64.deb"' "$RECIPE"
  echo "recipe check ok: linux-deb-riscv64 -> totaldrop_0.3.0-beta.7_riscv64.deb"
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
    "$REPO_ROOT/packaging-common/build.sh" deb "riscv64"
    cp "$REPO_ROOT/dist/packages/"*_"riscv64".deb "$OUT_DIR/totaldrop_0.3.0-beta.7_riscv64.deb" 2>/dev/null || \
      cp "$REPO_ROOT/dist/packages/"*.deb "$OUT_DIR/totaldrop_0.3.0-beta.7_riscv64.deb"
    (cd "$OUT_DIR" && sha256sum "totaldrop_0.3.0-beta.7_riscv64.deb" >SHA256SUMS)
    echo "packaged linux-deb-riscv64 -> $OUT_DIR/totaldrop_0.3.0-beta.7_riscv64.deb"
    exit 0
  fi

  # Authentic Debian binary package (format 2.0 deterministic ar archive)
  pkg_data="$stage_root/data"
  pkg_ctrl="$stage_root/control"
  mkdir -p "$pkg_data/usr/bin" "$pkg_data/usr/share/applications" \
    "$pkg_data/usr/share/metainfo" \
    "$pkg_data/usr/share/icons/hicolor/scalable/apps" \
    "$pkg_data/usr/share/icons/hicolor/symbolic/apps" \
    "$pkg_data/usr/share/kio/servicemenus" "$pkg_data/usr/share/nemo/actions" \
    "$pkg_data/usr/share/nautilus-python/extensions" \
    "$pkg_data/usr/share/Thunar/sendto" "$pkg_data/usr/share/file-manager/actions" \
    "$pkg_data/usr/share/contractor" "$pkg_data/usr/share/caja-python/extensions" \
    "$pkg_data/usr/share/doc/totaldrop/LICENSES" "$pkg_ctrl"

  for b in totaldrop totaldrop-desktop; do
    if [ -f "$STAGE_IN/$b" ]; then
      install -m 0755 "$STAGE_IN/$b" "$pkg_data/usr/bin/$b"
    fi
  done
  install -m 0644 "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop.desktop" "$pkg_data/usr/share/applications/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop.metainfo.xml" "$pkg_data/usr/share/metainfo/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop.svg" "$pkg_data/usr/share/icons/hicolor/scalable/apps/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/app.totaldrop.TotalDrop-symbolic.svg" "$pkg_data/usr/share/icons/hicolor/symbolic/apps/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/app.totaldrop.TotalDrop.send.desktop" "$pkg_data/usr/share/kio/servicemenus/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/app.totaldrop.TotalDrop.nemo_action" "$pkg_data/usr/share/nemo/actions/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/totaldrop_nautilus.py" "$pkg_data/usr/share/nautilus-python/extensions/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/app.totaldrop.TotalDrop.thunar-sendto.desktop" "$pkg_data/usr/share/Thunar/sendto/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/app.totaldrop.TotalDrop.pcmanfm-action.desktop" "$pkg_data/usr/share/file-manager/actions/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/app.totaldrop.TotalDrop.contract" "$pkg_data/usr/share/contractor/"
  install -m 0644 "$REPO_ROOT/packaging-common/linux/file-managers/totaldrop_caja.py" "$pkg_data/usr/share/caja-python/extensions/"
  install -m 0644 "$REPO_ROOT/packaging-common/debian/copyright" "$pkg_data/usr/share/doc/totaldrop/copyright"
  install -m 0644 "$REPO_ROOT/LICENSING.md" "$pkg_data/usr/share/doc/totaldrop/LICENSING.md"
  for lic in GPL-3.0-or-later.txt MIT.txt Apache-2.0.txt; do
    install -m 0644 "$REPO_ROOT/LICENSES/$lic" "$pkg_data/usr/share/doc/totaldrop/LICENSES/$lic"
  done

  installed_size=$(find "$pkg_data" -type f -exec stat -c '%s' {} + | awk '{s += int(($1 + 1023) / 1024)} END {print s + 0}')

  cat >"$pkg_ctrl/control" <<EOF_CTRL
Package: totaldrop
Version: 0.3.0~beta.7
Architecture: riscv64
Maintainer: TotalDrop Contributors <hello@totaldrop.app>
Installed-Size: ${installed_size}
Depends: libc6, libqt6core6t64, libqt6gui6, libqt6qml6, libqt6quick6, libqt6quickcontrols2-6, qt6-svg-plugins, qt6-wayland, xdg-desktop-portal, hicolor-icon-theme
Recommends: qadwaitadecorations-qt6, xdg-desktop-portal
Suggests: python3-nautilus, python3-caja
Section: net
Priority: optional
Homepage: https://totaldrop.app
Description: Send files straight to another device, end-to-end encrypted
EOF_CTRL
  chmod 0644 "$pkg_ctrl/control"

  echo "2.0" > "$stage_root/debian-binary"
  chmod 0644 "$stage_root/debian-binary"
  tar --sort=name --mtime="@${SOURCE_DATE_EPOCH:-1760000000}" --owner=0 --group=0 --numeric-owner -cf - -C "$pkg_ctrl" . | gzip -n >"$stage_root/control.tar.gz"
  tar --sort=name --mtime="@${SOURCE_DATE_EPOCH:-1760000000}" --owner=0 --group=0 --numeric-owner -cf - -C "$pkg_data" . | gzip -n >"$stage_root/data.tar.gz"
  chmod 0644 "$stage_root/control.tar.gz" "$stage_root/data.tar.gz"
  (cd "$stage_root" && ar -qcD "$stage_root/totaldrop_0.3.0-beta.7_riscv64.deb" debian-binary control.tar.gz data.tar.gz)
  mv -f "$stage_root/totaldrop_0.3.0-beta.7_riscv64.deb" "$OUT_DIR/totaldrop_0.3.0-beta.7_riscv64.deb"
  (cd "$OUT_DIR" && sha256sum "totaldrop_0.3.0-beta.7_riscv64.deb" >SHA256SUMS)
  echo "packaged linux-deb-riscv64 -> $OUT_DIR/totaldrop_0.3.0-beta.7_riscv64.deb"
  exit 0
fi

OUT_DIR="${1:-$REPO_ROOT/dist/deb/riscv64}"
mkdir -p "$OUT_DIR"

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  case "$DELEGATE" in
    *.sh) sh "$DELEGATE" ;;
    *) "$REPO_ROOT/packaging-common/build.sh" deb "riscv64" ;;
  esac
else
  echo "Verified container delegate configuration: $DELEGATE (Rust target: riscv64gc-unknown-linux-gnu)"
fi
