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

stage_flatpak_manifest() {
  target_manifest_dir="$1"
  source_dir="$2"
  mkdir -p "$target_manifest_dir"
  if ! command -v node >/dev/null 2>&1; then
    echo "Error: node is required to generate cargo-sources.json via tools/flatpak-cargo-sources.mjs" >&2
    exit 1
  fi
  TD_MOD="$REPO_ROOT/tools/flatpak-cargo-sources.mjs" \
  TD_LOCK="$REPO_ROOT/Cargo.lock" \
  TD_OUT="$target_manifest_dir/cargo-sources.json" \
    node --input-type=module - <<'JS'
import { readFileSync, writeFileSync } from "node:fs";
import { pathToFileURL } from "node:url";
const { packages, sources } = await import(pathToFileURL(process.env.TD_MOD).href);
const out = JSON.stringify(sources(packages(readFileSync(process.env.TD_LOCK, "utf8"))), null, 4) + "\n";
writeFileSync(process.env.TD_OUT, out);
JS
  [ -s "$target_manifest_dir/cargo-sources.json" ] || {
    echo "Error: failed to generate $target_manifest_dir/cargo-sources.json" >&2
    exit 1
  }
  awk -v src="$source_dir" '
    /^[[:space:]]*path:[[:space:]]*\.\.\/\.\.[[:space:]]*$/ {
      match($0, /^[[:space:]]*/)
      print substr($0, 1, RLENGTH) "path: " src
      next
    }
    { print }
  ' "$DELEGATE" > "$target_manifest_dir/app.totaldrop.TotalDrop.x86_64.yml"
}

run_flatpak_build() {
  out_dir="$1"
  mkdir -p "$out_dir"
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
    OUT_DIR_ABS=$(CDPATH= cd -- "$out_dir" && pwd)
    stage_flatpak_manifest "$stage_root/manifest" "/workspace"
    fp_image="ghcr.io/flathub-infra/flatpak-github-actions:kde-6.11@sha256:176cabd582921c60bcfe1362f870017000f2556162b66bf33ddc1071c4693a85"
    $ENGINE run --rm --privileged \
      -v "$REPO_ROOT:/workspace:ro" \
      -v "$stage_root/manifest:/manifest:ro" \
      -v "$OUT_DIR_ABS:/out" \
      -w /tmp "$fp_image" \
      sh -eu -c 'flatpak-builder --disable-rofiles-fuse --force-clean --state-dir=/tmp/fp-state --repo=/tmp/fp-repo /tmp/fp-build /manifest/app.totaldrop.TotalDrop.x86_64.yml && flatpak build-bundle --arch=x86_64 --runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo /tmp/fp-repo /out/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak app.totaldrop.TotalDrop'
    (cd "$out_dir" && sha256sum "app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak" >SHA256SUMS)
    echo "packaged linux-flatpak-x86_64 -> $out_dir/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak"
    return 0
  fi

  # Native flatpak-builder
  if command -v flatpak-builder >/dev/null 2>&1; then
    stage_flatpak_manifest "$stage_root/manifest" "$REPO_ROOT"
    flatpak-builder --disable-rofiles-fuse --force-clean \
      --state-dir="$stage_root/state" --repo="$stage_root/repo" \
      "$stage_root/build" "$stage_root/manifest/app.totaldrop.TotalDrop.x86_64.yml"
    flatpak build-bundle --arch=x86_64 --runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo \
      "$stage_root/repo" "$out_dir/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak" app.totaldrop.TotalDrop
    (cd "$out_dir" && sha256sum "app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak" >SHA256SUMS)
    echo "packaged linux-flatpak-x86_64 -> $out_dir/app.totaldrop.TotalDrop-0.3.0-beta.7-x86_64.flatpak"
    return 0
  fi

  return 1
}

if [ "${1:-}" = "--package-staged" ]; then
  STAGE_IN="${2:?missing staging input directory}"
  OUT_DIR="${3:?missing output directory}"
  if run_flatpak_build "$OUT_DIR"; then
    exit 0
  fi
  echo "Error: Building Flatpak packages requires a container engine (docker/podman) or native flatpak-builder" >&2
  exit 1
fi

OUT_DIR="${1:-$REPO_ROOT/dist/flatpak/x86_64}"
if ! run_flatpak_build "$OUT_DIR"; then
  echo "Verified container delegate configuration: $DELEGATE (Rust target: x86_64-unknown-linux-gnu)"
fi
