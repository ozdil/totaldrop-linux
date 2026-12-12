#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later

# Check that every place naming a version, toolchain pin, base image digest,
# Qt resource flag, license, or target triple inside totaldrop-linux agrees.
#
# 1. Linux desktop app version: ui-qt6-wayland/Cargo.toml, common/target/
#    subplatform Arch PKGBUILDs, Alpine APKBUILD, Fedora & openSUSE RPM specs,
#    Debian changelog, Snapcraft recipe, and newest AppStream metainfo release.
#    RPM, Debian, and AppStream write pre-releases with "~" (0.3.0~beta.7) so
#    they sort before the final release; Alpine writes "_" without the dot
#    (0.3.0_beta7). With a tag argument (linux-v0.3.0-beta.7), the tag must
#    match too, and the shipped CLI version is checked via check-cli-version.sh.
#
# 2. Rust toolchain, rustup-init & container image pins: every container,
#    build script, Flatpak manifest, Snap recipe, and subplatform script across
#    packaging-common/, target-{x86_64,arm64,riscv64}/, and subplatforms/ pins
#    the exact channel in rust-toolchain.toml, identical rustup-init hashes,
#    and matching @sha256-pinned base images.
#
# 3. Reproducible Qt resources & SPDX license: every recipe exports
#    CXX_QT_AUTORCC_OPTIONS=--format-version:1:--no-zstd in the required
#    sections, both RPM specs ship identical %files lists, and every recipe
#    declares the exact same SPDX license expression.
#
#   packaging-common/check-versions.sh [linux-vX.Y.Z[-pre]]
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
status=0
fail() {
  echo "$1" >&2
  status=1
}
same() {
  [ "$2" = "$3" ] || fail "mismatch: $1 says '$2', expected '$3'"
}

cargo=$(sed -n 's/^version = "\(.*\)"/\1/p' "$root/ui-qt6-wayland/Cargo.toml" | head -1)
[ -n "$cargo" ] || { echo "no version in ui-qt6-wayland/Cargo.toml" >&2; exit 1; }
tilde=$(printf %s "$cargo" | sed 's/-/~/')
apk_ver=$(printf %s "$cargo" | sed -E 's/-([A-Za-z]+)\.([0-9]+)$/_\1\2/; s/-/_/g')

for pkgbuild in \
  packaging-common/arch/PKGBUILD \
  target-x86_64/arch/PKGBUILD \
  target-arm64/arch/PKGBUILD \
  subplatforms/arch/x86_64/PKGBUILD \
  subplatforms/arch/arm64/PKGBUILD \
  subplatforms/arch/riscv64/PKGBUILD; do
  [ -f "$root/$pkgbuild" ] || { fail "$pkgbuild: missing"; continue; }
  same "$pkgbuild" "$(sed -n 's/^_ver=\(.*\)$/\1/p' "$root/$pkgbuild" | head -1)" "$cargo"
done
same "target-x86_64/arch/PKGBUILD (arch)" \
  "$(sed -n 's/^arch=(\(.*\))$/\1/p' "$root/target-x86_64/arch/PKGBUILD" | head -1)" "'x86_64'"
same "target-arm64/arch/PKGBUILD (arch)" \
  "$(sed -n 's/^arch=(\(.*\))$/\1/p' "$root/target-arm64/arch/PKGBUILD" | head -1)" "'aarch64'"
same "subplatforms/arch/x86_64/PKGBUILD (arch)" \
  "$(sed -n 's/^arch=(\(.*\))$/\1/p' "$root/subplatforms/arch/x86_64/PKGBUILD" | head -1)" "'x86_64'"
same "subplatforms/arch/arm64/PKGBUILD (arch)" \
  "$(sed -n 's/^arch=(\(.*\))$/\1/p' "$root/subplatforms/arch/arm64/PKGBUILD" | head -1)" "'aarch64'"
same "subplatforms/arch/riscv64/PKGBUILD (arch)" \
  "$(sed -n 's/^arch=(\(.*\))$/\1/p' "$root/subplatforms/arch/riscv64/PKGBUILD" | head -1)" "'riscv64'"

same "packaging-common/alpine/APKBUILD (_ver)" \
  "$(sed -n 's/^_ver=\(.*\)$/\1/p' "$root/packaging-common/alpine/APKBUILD" | head -1)" "$cargo"
same "packaging-common/alpine/APKBUILD (pkgver)" \
  "$(sed -n 's/^pkgver=\(.*\)$/\1/p' "$root/packaging-common/alpine/APKBUILD" | head -1)" "$apk_ver"

for spec in packaging-common/rpm/totaldrop.spec packaging-common/rpm/totaldrop-opensuse.spec; do
  [ -f "$root/$spec" ] || { fail "$spec: missing"; continue; }
  same "$spec (Version)" \
    "$(sed -n 's/^Version:[[:space:]]*\(.*\)$/\1/p' "$root/$spec" | head -1)" "$tilde"
  same "$spec (upstream_version)" \
    "$(sed -n 's/^%global upstream_version[[:space:]]*\(.*\)$/\1/p' "$root/$spec" | head -1)" "$cargo"
done
same packaging-common/debian/changelog \
  "$(sed -n '1s/^[^(]*(\([^)]*\)).*/\1/p' "$root/packaging-common/debian/changelog" | sed 's/-[0-9][0-9]*$//')" "$tilde"
same packaging-common/linux/app.totaldrop.TotalDrop.metainfo.xml \
  "$(sed -n 's/.*<release version="\([^"]*\)".*/\1/p' "$root/packaging-common/linux/app.totaldrop.TotalDrop.metainfo.xml" | head -1)" "$tilde"

# yaml_top_scalar KEY FILE: read a single top-level YAML scalar (rejecting
# duplicate keys, mismatched quotes, and trailing non-comment text).
yaml_top_scalar() {
  awk -v key="$1" -v q="'" '
    $0 ~ "^" key ":([[:space:]]|$)" {
      count++
      v = $0
      sub("^" key ":[[:space:]]*", "", v)
      c1 = substr(v, 1, 1)
      if (c1 == "\"") {
        out = ""; closed = 0; i = 2; n = length(v)
        while (i <= n) {
          c = substr(v, i, 1)
          if (c == "\\" && i < n) {
            out = out substr(v, i, 2); i += 2
          } else if (c == "\"") {
            closed = 1; i++; break
          } else {
            out = out c; i++
          }
        }
        rest = substr(v, i)
        if (!closed || (rest !~ /^[[:space:]]*$/ && rest !~ /^[[:space:]]+#/)) {
          err = "malformed quoted value"
        } else {
          val = out
        }
      } else if (c1 == q) {
        out = ""; closed = 0; i = 2; n = length(v)
        while (i <= n) {
          if (substr(v, i, 2) == q q) {
            out = out q; i += 2
          } else if (substr(v, i, 1) == q) {
            closed = 1; i++; break
          } else {
            out = out substr(v, i, 1); i++
          }
        }
        rest = substr(v, i)
        if (!closed || (rest !~ /^[[:space:]]*$/ && rest !~ /^[[:space:]]+#/)) {
          err = "malformed quoted value"
        } else {
          val = out
        }
      } else {
        sub(/[[:space:]]+#.*$/, "", v)
        sub(/[[:space:]]+$/, "", v)
        val = v
      }
    }
    END {
      if (count == 0) { print "missing key"; exit 1 }
      if (count > 1) { print "duplicate key"; exit 1 }
      if (err != "") { print err; exit 1 }
      print val
    }
  ' "$2"
}

snap=packaging-common/snap/snapcraft.yaml
if [ -f "$root/$snap" ]; then
  if snap_ver=$(yaml_top_scalar version "$root/$snap"); then
    same "$snap (version)" "$snap_ver" "$cargo"
  else
    fail "$snap (version): $snap_ver"
  fi
  want_grade=devel
  case "$cargo" in
    *-* | 0.*) want_grade=devel ;;
    [1-9]*) want_grade=stable ;;
  esac
  if snap_grade=$(yaml_top_scalar grade "$root/$snap"); then
    same "$snap (grade)" "$snap_grade" "$want_grade"
  else
    fail "$snap (grade): $snap_grade"
  fi
else
  fail "$snap: missing"
fi

if [ $# -ge 1 ]; then
  same "tag $1" "${1#linux-v}" "$cargo"
  "$root/packaging-common/check-cli-version.sh" || status=1
fi

# Per-CPU-architecture Cargo target triples.
same "target-x86_64/cargo-config.toml (target)" \
  "$(sed -n 's/^target = "\(.*\)"/\1/p' "$root/target-x86_64/cargo-config.toml" | head -1)" \
  "x86_64-unknown-linux-gnu"
same "target-arm64/cargo-config.toml (target)" \
  "$(sed -n 's/^target = "\(.*\)"/\1/p' "$root/target-arm64/cargo-config.toml" | head -1)" \
  "aarch64-unknown-linux-gnu"
same "target-riscv64/cargo-config.toml (target)" \
  "$(sed -n 's/^target = "\(.*\)"/\1/p' "$root/target-riscv64/cargo-config.toml" | head -1)" \
  "riscv64gc-unknown-linux-gnu"

rust=$(sed -n 's/^channel = "\(.*\)"/\1/p' "$root/rust-toolchain.toml" | head -1)
[ -n "$rust" ] || fail "no channel in rust-toolchain.toml"
for f in \
  .github/workflows/ci.yml \
  packaging-common/build.sh \
  packaging-common/cli/build-linux-cli.sh \
  packaging-common/containers/arch.Dockerfile \
  packaging-common/containers/arch-cross.Dockerfile \
  packaging-common/containers/alpine.Dockerfile \
  packaging-common/containers/alpine-cross.Dockerfile \
  packaging-common/containers/debian.Dockerfile \
  packaging-common/containers/debian-cross.Dockerfile \
  packaging-common/containers/cli-linux.Dockerfile \
  packaging-common/containers/fedora.Dockerfile \
  packaging-common/containers/fedora-cross.Dockerfile \
  packaging-common/containers/opensuse.Dockerfile \
  packaging-common/containers/opensuse-cross.Dockerfile \
  packaging-common/containers/appimage.Dockerfile \
  target-x86_64/deb/Dockerfile \
  target-x86_64/deb/build-amd64.sh \
  target-x86_64/rpm/Dockerfile \
  target-x86_64/rpm/build-x86_64.sh \
  target-arm64/deb/Dockerfile \
  target-arm64/deb/build-arm64.sh \
  target-arm64/rpm/Dockerfile \
  target-arm64/rpm/build-aarch64.sh \
  target-riscv64/build-riscv64.sh \
  subplatforms/arch/x86_64/PKGBUILD \
  subplatforms/arch/arm64/PKGBUILD \
  subplatforms/arch/riscv64/PKGBUILD; do
  [ -f "$root/$f" ] || { fail "$f: missing"; continue; }
  vs=$(grep -oE "(RUSTUP_TOOLCHAIN([=:] *[\"']?|:-)|TOTALDROP_RUST=|rust-version: *[\"']?|--default-toolchain |toolchain install )[0-9]+\.[0-9]+\.[0-9]+" "$root/$f" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+$' || true)
  [ -n "$vs" ] || fail "$f: no Rust pin found"
  for v in $vs; do
    same "$f (Rust)" "$v" "$rust"
  done
done

# Every Flatpak manifest builds the same Rust release archive.
for fp in \
  packaging-common/flatpak/app.totaldrop.TotalDrop.yml \
  target-x86_64/flatpak/app.totaldrop.TotalDrop.x86_64.yml \
  target-arm64/flatpak/app.totaldrop.TotalDrop.aarch64.yml; do
  [ -f "$root/$fp" ] || { fail "$fp: missing"; continue; }
  fp_rust=$(grep -oE 'static\.rust-lang\.org/dist/rust-[0-9]+\.[0-9]+\.[0-9]+-' "$root/$fp" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | sort -u || true)
  [ -n "$fp_rust" ] || fail "$fp: no Rust pin found"
  for v in $fp_rust; do
    same "$fp (Rust)" "$v" "$rust"
  done
done

# The Snap builds the same Rust archive and SHA-256 checksums as the Flatpak.
if [ -f "$root/$snap" ]; then
  fp_rust_sha() {
    awk -v arch="$1" -v q="'" '
      $0 ~ "static\\.rust-lang\\.org/dist/rust-[0-9]+\\.[0-9]+\\.[0-9]+-" arch "-unknown-linux-gnu\\.tar\\.xz" { want = 1; next }
      want && /^[[:space:]]*sha256:[[:space:]]*/ {
        v = $0; sub(/^[[:space:]]*sha256:[[:space:]]*/, "", v)
        c1 = substr(v, 1, 1)
        if (c1 == "\"" || c1 == q) {
          v = substr(v, 2); p = index(v, c1)
          if (p > 0) {
            rest = substr(v, p + 1)
            if (rest ~ /^[[:space:]]*$/ || rest ~ /^[[:space:]]+#/) {
              print substr(v, 1, p - 1); exit
            }
          }
          exit
        }
        sub(/[[:space:]]+#.*$/, "", v); sub(/[[:space:]]+$/, "", v); print v; exit
      }
    ' "$root/packaging-common/flatpak/app.totaldrop.TotalDrop.yml"
  }
  snap_rust_scan() {
    awk -v q="'" '
      function parse_sh_rhs(v,    c1, i, n, out, closed, rest) {
        c1 = substr(v, 1, 1)
        if (c1 == "\"" || c1 == q) {
          out = ""; closed = 0; i = 2; n = length(v)
          while (i <= n) {
            if (c1 == "\"" && substr(v, i, 1) == "\\" && i < n) {
              out = out substr(v, i, 2); i += 2
            } else if (substr(v, i, 1) == c1) {
              closed = 1; i++; break
            } else {
              out = out substr(v, i, 1); i++
            }
          }
          rest = substr(v, i)
          if (!closed || (rest !~ /^[[:space:]]*$/ && rest !~ /^[[:space:]]+#/) || out ~ /[[:space:]]/) return "<invalid>"
          return out
        }
        sub(/[[:space:]]+#.*$/, "", v)
        sub(/[[:space:]]+$/, "", v)
        if (v == "" || index(v, q) > 0 || v ~ /[[:space:];&|"`]/ || v ~ /\$\(/) return "<invalid>"
        return v
      }
      /^[[:space:]]*(#.*)?$/ { next }
      /^parts:[[:space:]]*(#.*)?$/ { inparts = 1; pind = -1; part = ""; in_case = 0; arm = ""; next }
      /^[^[:space:]]/ { inparts = 0; pind = -1; part = ""; in_case = 0; arm = "" }
      !inparts { next }
      {
        match($0, /^ */); ind = RLENGTH
        if (pind < 0) pind = ind
        if (ind == pind && $0 ~ "^ *[\"" q "]?[A-Za-z0-9_-]+[\"" q "]?:[[:space:]]*(#.*)?$") {
          part = $0
          sub(/^ */, "", part); sub(/:.*$/, "", part); gsub("[\"" q "]", "", part)
          in_case = 0; arm = ""
          next
        }
      }
      part != "rust" { next }
      /^[[:space:]]*case[[:space:]]/ { in_case = 1; arm = "other"; next }
      /^[[:space:]]*esac([[:space:];#]|$)/ { in_case = 0; arm = ""; next }
      in_case && /^[[:space:]]*x86_64\)[[:space:]]*(#.*)?$/ { arm = "x86_64"; next }
      in_case && /^[[:space:]]*aarch64\)[[:space:]]*(#.*)?$/ { arm = "aarch64"; next }
      in_case && /^[[:space:]]*[^[:space:])]+\)[[:space:]]*(#.*)?$/ { arm = "other"; next }
      in_case && /^[[:space:]]*;;([[:space:]#]|$)/ { arm = "other"; next }
      /(^|[^A-Za-z0-9_])rust_ver=/ {
        if ($0 ~ /^[[:space:]]*(export[[:space:]]+)?rust_ver=/) {
          v = $0; sub(/^[[:space:]]*(export[[:space:]]+)?rust_ver=/, "", v)
          print "R " parse_sh_rhs(v)
        } else {
          print "R <invalid>"
        }
      }
      /(^|[^A-Za-z0-9_])sum=/ {
        bucket = (arm == "x86_64" || arm == "aarch64") ? arm : "other"
        if ($0 ~ /^[[:space:]]*(export[[:space:]]+)?sum=/) {
          v = $0; sub(/^[[:space:]]*(export[[:space:]]+)?sum=/, "", v)
          print "S " bucket " " parse_sh_rhs(v)
        } else {
          print "S " bucket " <invalid>"
        }
      }
    ' "$root/$snap"
  }
  snap_rust_scan_out=$(snap_rust_scan)
  snap_rust_cnt=0
  snap_sha_x86_64_cnt=0 snap_sha_x86_64=
  snap_sha_aarch64_cnt=0 snap_sha_aarch64=
  snap_sha_other_cnt=0
  while IFS=" " read -r kind a b; do
    case $kind in
      R)
        snap_rust_cnt=$((snap_rust_cnt + 1))
        same "$snap (Rust)" "${a}${b:+ $b}" "$rust"
        ;;
      S)
        case $a in
          x86_64)
            snap_sha_x86_64_cnt=$((snap_sha_x86_64_cnt + 1))
            snap_sha_x86_64=$b
            ;;
          aarch64)
            snap_sha_aarch64_cnt=$((snap_sha_aarch64_cnt + 1))
            snap_sha_aarch64=$b
            ;;
          *)
            snap_sha_other_cnt=$((snap_sha_other_cnt + 1))
            ;;
        esac
        ;;
    esac
  done <<EOF
$snap_rust_scan_out
EOF
  [ "$snap_rust_cnt" -ge 1 ] || fail "$snap: no Rust pin found"
  for arch in x86_64 aarch64; do
    fp_sha=$(fp_rust_sha "$arch")
    [ -n "$fp_sha" ] || { fail "packaging-common/flatpak/app.totaldrop.TotalDrop.yml: no Rust $arch sha256 found"; continue; }
    if [ "$arch" = x86_64 ]; then
      cnt=$snap_sha_x86_64_cnt val=$snap_sha_x86_64
    else
      cnt=$snap_sha_aarch64_cnt val=$snap_sha_aarch64
    fi
    if [ "$cnt" -ne 1 ]; then
      fail "$snap (Rust $arch sha256): expected 1 sum= assignment, found $cnt"
    else
      same "$snap (Rust $arch sha256)" "$val" "$fp_sha"
    fi
  done
  if [ "$snap_sha_other_cnt" -ne 0 ]; then
    fail "$snap (Rust sha256): unexpected sum= assignment outside x86_64/aarch64 arms"
  fi
fi

# Container base images: every Dockerfile pins a 64-hex @sha256 digest and
# sibling native/cross/per-arch Dockerfiles and subplatform scripts share it.
base_image_from() {
  sed -nE "s|^FROM[[:space:]]+(--platform=[^[:space:]]+[[:space:]]+)?($2[^[:space:]#]*).*|\2|p" "$root/$1" | head -1
}

base=$(base_image_from packaging-common/containers/arch.Dockerfile "archlinux:")
if [ -z "$base" ]; then
  fail "no archlinux FROM in packaging-common/containers/arch.Dockerfile"
else
  printf '%s' "$base" | grep -qE '@sha256:[0-9a-f]{64}$' ||
    fail "packaging-common/containers/arch.Dockerfile: image '$base' must pin a @sha256 digest"
  same "packaging-common/containers/arch-cross.Dockerfile (base)" \
    "$(base_image_from packaging-common/containers/arch-cross.Dockerfile "archlinux:")" "$base"
fi

fp_df=packaging-common/containers/flatpak.Dockerfile
fp_manifest=packaging-common/flatpak/app.totaldrop.TotalDrop.yml
fp_base=$(base_image_from "$fp_df" "ghcr\\.io/flathub-infra/flatpak-github-actions:")
fp_runtime=$(sed -n 's/^runtime-version:[[:space:]]*//p' "$root/$fp_manifest" | head -1 |
  sed "s/[[:space:]]*#.*$//; s/[[:space:]]*$//; s/^[\"']//; s/[\"']$//")
[ -n "$fp_runtime" ] || fail "no runtime-version in $fp_manifest"
if [ -z "$fp_base" ]; then
  fail "no flatpak-github-actions FROM in $fp_df"
else
  printf '%s' "$fp_base" | grep -qE '@sha256:[0-9a-f]{64}$' ||
    fail "$fp_df: image '$fp_base' must pin a @sha256 digest"
  fp_tag=${fp_base#ghcr.io/flathub-infra/flatpak-github-actions:}
  fp_tag=${fp_tag%@sha256:*}
  [ -n "$fp_runtime" ] && same "$fp_df (tag)" "$fp_tag" "kde-$fp_runtime"
  for sub_fp in subplatforms/flatpak/x86_64/build.sh subplatforms/flatpak/arm64/build.sh; do
    [ -f "$root/$sub_fp" ] || { fail "$sub_fp: missing"; continue; }
    sub_imgs=$(sed -n 's/^[[:space:]]*fp_image="\([^"]*\)".*/\1/p' "$root/$sub_fp")
    [ -n "$sub_imgs" ] || fail "$sub_fp: no fp_image pin found"
    while IFS= read -r simg; do
      [ -n "$simg" ] || continue
      same "$sub_fp (fp_image)" "$simg" "$fp_base"
    done <<EOF
$sub_imgs
EOF
  done
fi

deb_base=$(base_image_from packaging-common/containers/debian.Dockerfile "debian:")
ci_deb=$(sed -n 's/^ *container: *\(debian:[^ ]*\).*/\1/p' "$root/.github/workflows/ci.yml" | head -1)
if [ -z "$deb_base" ]; then
  fail "no debian FROM in packaging-common/containers/debian.Dockerfile"
else
  printf '%s' "$deb_base" | grep -qE '@sha256:[0-9a-f]{64}$' ||
    fail "packaging-common/containers/debian.Dockerfile: image '$deb_base' must pin a @sha256 digest"
  same ".github/workflows/ci.yml (container)" "$ci_deb" "$deb_base"
  for df in \
    packaging-common/containers/appimage.Dockerfile \
    packaging-common/containers/debian-cross.Dockerfile \
    packaging-common/containers/cli-linux.Dockerfile \
    target-x86_64/deb/Dockerfile \
    target-arm64/deb/Dockerfile; do
    same "$df (base)" "$(base_image_from "$df" "debian:")" "$deb_base"
  done
fi

appimage_rt_ver=$(sed -n 's/^ARG APPIMAGE_RUNTIME_VERSION=\(.*\)$/\1/p' "$root/packaging-common/containers/appimage.Dockerfile" | head -1)
printf '%s' "$appimage_rt_ver" | grep -qE '^[0-9]{8}$' ||
  fail "packaging-common/containers/appimage.Dockerfile: APPIMAGE_RUNTIME_VERSION '$appimage_rt_ver' must be a fixed YYYYMMDD release tag"
for rt_arch in X86_64 AARCH64 ARMHF; do
  rt_sha=$(sed -n "s/^ARG APPIMAGE_RUNTIME_SHA256_$rt_arch=\(.*\)\$/\1/p" "$root/packaging-common/containers/appimage.Dockerfile" | head -1)
  printf '%s' "$rt_sha" | grep -qE '^[0-9a-f]{64}$' ||
    fail "packaging-common/containers/appimage.Dockerfile: APPIMAGE_RUNTIME_SHA256_$rt_arch must be a 64-hex sha256"
done

fed_base=$(base_image_from packaging-common/containers/fedora.Dockerfile "fedora:")
if [ -z "$fed_base" ]; then
  fail "no fedora FROM in packaging-common/containers/fedora.Dockerfile"
else
  printf '%s' "$fed_base" | grep -qE '@sha256:[0-9a-f]{64}$' ||
    fail "packaging-common/containers/fedora.Dockerfile: image '$fed_base' must pin a @sha256 digest"
  for df in \
    packaging-common/containers/fedora-cross.Dockerfile \
    target-x86_64/rpm/Dockerfile \
    target-arm64/rpm/Dockerfile; do
    same "$df (base)" "$(base_image_from "$df" "fedora:")" "$fed_base"
  done
fi

suse_base=$(base_image_from packaging-common/containers/opensuse.Dockerfile "opensuse/tumbleweed:")
if [ -z "$suse_base" ]; then
  fail "no opensuse/tumbleweed FROM in packaging-common/containers/opensuse.Dockerfile"
else
  printf '%s' "$suse_base" | grep -qE '@sha256:[0-9a-f]{64}$' ||
    fail "packaging-common/containers/opensuse.Dockerfile: image '$suse_base' must pin a @sha256 digest"
  same "packaging-common/containers/opensuse-cross.Dockerfile (base)" \
    "$(base_image_from packaging-common/containers/opensuse-cross.Dockerfile "opensuse/tumbleweed:")" "$suse_base"
fi

alpine_base=$(base_image_from packaging-common/containers/alpine.Dockerfile "alpine:")
if [ -z "$alpine_base" ]; then
  fail "no alpine FROM in packaging-common/containers/alpine.Dockerfile"
else
  printf '%s' "$alpine_base" | grep -qE '@sha256:[0-9a-f]{64}$' ||
    fail "packaging-common/containers/alpine.Dockerfile: image '$alpine_base' must pin a @sha256 digest"
  same "packaging-common/containers/alpine-cross.Dockerfile (base)" \
    "$(base_image_from packaging-common/containers/alpine-cross.Dockerfile "alpine:")" "$alpine_base"
fi

# Every glibc Dockerfile pins the same rustup-init release and checksums, and
# Alpine native/cross containers pin the same musl rustup-init release and sums.
rustup_args() { grep -E '^ARG RUSTUP_(VERSION|SHA256_[A-Z0-9_]+)=' "$root/$1" | sort; }
rustup_ver() { sed -n 's/^ARG RUSTUP_VERSION=\(.*\)$/\1/p' "$root/$1" | head -1; }
rustup_deb=$(rustup_args packaging-common/containers/debian.Dockerfile)
[ -n "$rustup_deb" ] || fail "packaging-common/containers/debian.Dockerfile: no RUSTUP_* ARGs"
for df in \
  packaging-common/containers/debian-cross.Dockerfile \
  packaging-common/containers/cli-linux.Dockerfile \
  packaging-common/containers/fedora.Dockerfile \
  packaging-common/containers/fedora-cross.Dockerfile \
  packaging-common/containers/opensuse.Dockerfile \
  packaging-common/containers/opensuse-cross.Dockerfile \
  packaging-common/containers/appimage.Dockerfile \
  target-x86_64/deb/Dockerfile \
  target-x86_64/rpm/Dockerfile \
  target-arm64/deb/Dockerfile \
  target-arm64/rpm/Dockerfile; do
  same "$df (RUSTUP_* ARGs)" "$(rustup_args "$df")" "$rustup_deb"
done
rustup_alpine=$(rustup_args packaging-common/containers/alpine.Dockerfile)
[ -n "$rustup_alpine" ] || fail "packaging-common/containers/alpine.Dockerfile: no RUSTUP_* ARGs"
same "packaging-common/containers/alpine.Dockerfile (RUSTUP_VERSION)" \
  "$(rustup_ver packaging-common/containers/alpine.Dockerfile)" \
  "$(rustup_ver packaging-common/containers/debian.Dockerfile)"
same "packaging-common/containers/alpine-cross.Dockerfile (RUSTUP_* ARGs)" \
  "$(rustup_args packaging-common/containers/alpine-cross.Dockerfile)" "$rustup_alpine"

# Deterministic Qt resources (#252, #266): cxx-qt invokes rcc with an empty
# environment, so format 1 (--format-version:1:--no-zstd) strips modification
# timestamps from embedded Qt resources across dpkg-buildpackage, rpmbuild,
# makepkg, abuild, Flatpak, AppImage, Snap, and RISC-V builds alike.
rcc=--format-version:1:--no-zstd
rcc_values() {
  mode=other
  case $1 in
    *.yml) mode=flatpak set_re='^[[:space:]]+CXX_QT_AUTORCC_OPTIONS:' ;;
    */snapcraft.yaml) mode=snap set_re='^ +- +CXX_QT_AUTORCC_OPTIONS:' ;;
    */rules) set_re='^export[[:space:]]+CXX_QT_AUTORCC_OPTIONS[[:space:]]*:?=' ;;
    *) set_re='^[[:space:]]*export[[:space:]]+CXX_QT_AUTORCC_OPTIONS=' ;;
  esac
  awk -v q="'" -v envind=-1 -v bind=-1 -v bchild=-1 -v pind=-1 -v beind=-1 -v bechild=-1 -v set_re="$set_re" -v mode="$mode" '
    /^[[:space:]]*#/ { next }
    /^%(prep|build|install|check|files|description|package|changelog|pre|post|preun|postun)([[:space:]]|$)/ { sec = $1 }
    /^[A-Za-z_][A-Za-z0-9_]*\(\)/ { sec = $1 }
    mode == "flatpak" && !/^[[:space:]]*$/ {
      match($0, /^ */); ind = RLENGTH
      if (/^ *- name:/) { mod = (ind == 2 ? $3 : "") }
      if (envind >= 0 && ind <= envind) envind = -1
      if (bind >= 0 && ind <= bind) bind = -1
      if (/^ +build-options:[[:space:]]*$/) { bind = ind; bchild = -1; next }
      if (bind >= 0 && bchild < 0) bchild = ind
      if (bind >= 0 && ind == bchild && /^ +env:[[:space:]]*$/) { envind = ind; next }
    }
    mode == "snap" && !/^[[:space:]]*$/ {
      if (/^parts:[[:space:]]*(#.*)?$/) { inparts = 1; pind = -1; part = ""; beind = -1; bechild = -1; next }
      if (/^[^[:space:]]/) { inparts = 0; pind = -1; part = ""; beind = -1; bechild = -1 }
      if (inparts) {
        match($0, /^ */); ind = RLENGTH
        if (pind < 0) pind = ind
        if (ind == pind && $0 ~ "^ *[\"" q "]?[A-Za-z0-9_-]+[\"" q "]?:[[:space:]]*(#.*)?$") {
          part = $0
          sub(/^ */, "", part); sub(/:.*$/, "", part); gsub("[\"" q "]", "", part)
          beind = -1; bechild = -1
          next
        }
        if (beind >= 0) {
          if (ind < beind || (ind == beind && $0 !~ /^ *- /)) {
            beind = -1; bechild = -1
          } else if (bechild < 0) {
            bechild = ind
          } else if (ind < bechild) {
            beind = -1; bechild = -1
          }
        }
        if (part != "" && ind == pind + 2 && /^ +build-environment:[[:space:]]*(#.*)?$/) {
          beind = ind; bechild = -1; next
        }
      }
    }
    /CXX_QT_AUTORCC_OPTIONS[[:space:]]*(:|[:?]?=)/ {
      if (mode == "flatpak") {
        counts = ($0 ~ set_re) && (mod == "totaldrop" && envind >= 0)
      } else if (mode == "snap") {
        counts = ($0 ~ set_re) && (part == "totaldrop" && beind >= 0 && ind == bechild)
      } else {
        counts = ($0 ~ set_re)
      }
      v = $0
      sub(/.*CXX_QT_AUTORCC_OPTIONS[[:space:]]*(:|[:?]?=)[[:space:]]*/, "", v)
      sub(/[[:space:]]+#.*$/, "", v)
      gsub("[\"" q "]", "", v)
      sub(/[[:space:]]+$/, "", v)
      print (!counts ? "+" : sec == "" ? "-" : sec) " " v
    }
  ' "$1"
}

check_rcc() {
  f=$1 want=$2
  [ -f "$root/$f" ] || { fail "$f: missing"; return 0; }
  got=$(rcc_values "$root/$f")
  secs=$(printf '%s\n' "$got" | cut -d' ' -f1 | grep -v '^+$' | sort -u | tr '\n' ' ' | sed 's/ $//' || true)
  if [ -n "$secs" ]; then
    same "$f (CXX_QT_AUTORCC_OPTIONS set in)" "$secs" "$want"
  else
    fail "$f: CXX_QT_AUTORCC_OPTIONS not set"
  fi
  [ -n "$got" ] || return 0
  while read -r _ v; do
    same "$f (CXX_QT_AUTORCC_OPTIONS)" "$v" "$rcc"
  done <<EOF
$got
EOF
}

check_rcc packaging-common/debian/rules "-"
check_rcc packaging-common/rpm/totaldrop.spec "%build %check"
check_rcc packaging-common/rpm/totaldrop-opensuse.spec "%build %check"
check_rcc packaging-common/arch/PKGBUILD "build() check()"
check_rcc target-x86_64/arch/PKGBUILD "build() check()"
check_rcc target-arm64/arch/PKGBUILD "build() check()"
check_rcc subplatforms/arch/x86_64/PKGBUILD "build() check()"
check_rcc subplatforms/arch/arm64/PKGBUILD "build() check()"
check_rcc subplatforms/arch/riscv64/PKGBUILD "build() check()"
check_rcc packaging-common/alpine/APKBUILD "build() check()"
check_rcc packaging-common/flatpak/app.totaldrop.TotalDrop.yml "-"
check_rcc target-x86_64/flatpak/app.totaldrop.TotalDrop.x86_64.yml "-"
check_rcc target-arm64/flatpak/app.totaldrop.TotalDrop.aarch64.yml "-"
check_rcc packaging-common/appimage/build.sh "-"
check_rcc packaging-common/snap/snapcraft.yaml "-"
check_rcc target-riscv64/build-riscv64.sh "-"

# One SPDX license expression across RPM specs, AppStream metainfo, Arch
# PKGBUILDs, Alpine APKBUILD, and Snapcraft recipe; both RPM specs ship the
# exact same %files list.
license=$(sed -n 's/^License:[[:space:]]*//p' "$root/packaging-common/rpm/totaldrop.spec" | head -1)
[ -n "$license" ] || fail "packaging-common/rpm/totaldrop.spec: no License"
suse_license=$(sed -n 's/^License:[[:space:]]*//p' "$root/packaging-common/rpm/totaldrop-opensuse.spec" | head -1)
same "packaging-common/rpm/totaldrop-opensuse.spec (License)" "$suse_license" "$license"
rpm_files() {
  awk '
    /^%files([[:space:]]|$)/ { in_f = 1; next }
    /^%(prep|build|install|check|description|package|changelog|pre|post|preun|postun)([[:space:]]|$)/ { if (in_f) exit }
    in_f {
      sub(/[[:space:]]+$/, "")
      if ($0 == "" || $0 ~ /^[[:space:]]*#/) next
      gsub(/%\{_metainfodir\}/, "%{_datadir}/metainfo")
      print
    }
  ' "$root/$1"
}
rpm_spec_files=$(rpm_files packaging-common/rpm/totaldrop.spec)
[ -n "$rpm_spec_files" ] || fail "packaging-common/rpm/totaldrop.spec: empty %files section"
same "packaging-common/rpm/totaldrop-opensuse.spec (%files)" \
  "$(rpm_files packaging-common/rpm/totaldrop-opensuse.spec)" "$rpm_spec_files"

meta_license=$(sed -n 's/.*<project_license>\(.*\)<\/project_license>.*/\1/p' \
  "$root/packaging-common/linux/app.totaldrop.TotalDrop.metainfo.xml" | head -1)
same "packaging-common/linux/app.totaldrop.TotalDrop.metainfo.xml (project_license)" "$meta_license" "$license"

for pkgbuild in \
  packaging-common/arch/PKGBUILD \
  target-x86_64/arch/PKGBUILD \
  target-arm64/arch/PKGBUILD \
  subplatforms/arch/x86_64/PKGBUILD \
  subplatforms/arch/arm64/PKGBUILD \
  subplatforms/arch/riscv64/PKGBUILD; do
  arch_license=$(sed -n 's/^license=(\(.*\))[[:space:]]*$/\1/p' "$root/$pkgbuild" | head -1 |
    awk -v q="'" '{
      n = split($0, a, q)
      for (i = 2; i <= n; i += 2) {
        it = a[i]
        if (it ~ / /) it = "(" it ")"
        out = out (out == "" ? "" : " AND ") it
      }
      print out
    }')
  same "$pkgbuild (license)" "$arch_license" "$license"
done

if [ -f "$root/$snap" ]; then
  if snap_license=$(yaml_top_scalar license "$root/$snap"); then
    same "$snap (license)" "$snap_license" "$license"
  else
    fail "$snap (license): $snap_license"
  fi
fi
alpine_license=$(sed -n 's/^license="\(.*\)"[[:space:]]*$/\1/p' "$root/packaging-common/alpine/APKBUILD" | head -1)
same "packaging-common/alpine/APKBUILD (license)" "$alpine_license" "$license"

[ $status -eq 0 ] && echo "versions agree: $cargo; Rust $rust; arches x86_64, arm64, riscv64"
exit $status
