#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later

# Unit tests for packaging-common/arch/prepare-aur.sh (#34).
# Runs under dash without Docker or makepkg by passing --no-srcinfo.
#
#   dash packaging-common/arch/test-prepare-aur.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
prep=$here/prepare-aur.sh
real_pb=$here/PKGBUILD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failed=0

ver=$(sed -n 's/^_ver=\(.*\)$/\1/p' "$real_pb" | head -1)
pkgver=$(printf '%s' "$ver" | tr '-' '_')
recipe_x86_64=$(sed -n 's/^artifact_name = "\(.*\)"$/\1/p' "$here/../../subplatforms/arch/x86_64/RECIPE.toml" | head -1)
[ "$recipe_x86_64" = "totaldrop-${ver}-x86_64.pkg.tar.zst" ] || {
  echo "FAIL RECIPE.toml artifact_name mismatch: got '$recipe_x86_64'" >&2
  exit 1
}
src_sha=1111111111111111111111111111111111111111111111111111111111111111
bin_sha=2222222222222222222222222222222222222222222222222222222222222222

pass_msg() { echo "ok   $1"; }
fail_msg() { echo "FAIL $1: $2"; failed=1; }

expect_fail() {
  name=$1 msg=$2
  shift 2
  if sh "$prep" "$@" > "$tmp/out" 2>&1; then
    fail_msg "$name" "unexpectedly passed"
    sed 's/^/     /' "$tmp/out"
  elif grep -qF -- "$msg" "$tmp/out"; then
    pass_msg "$name"
  else
    fail_msg "$name" "expected error containing \"$msg\""
    sed 's/^/     /' "$tmp/out"
  fi
}

# 1. Source-only AUR staging from the real PKGBUILD.
out1="$tmp/out1"
if sh "$prep" --tag "linux-v$ver" --source-sha256 "$src_sha" --out "$out1" --no-srcinfo > "$tmp/out" 2>&1; then
  if grep -qxF "sha256sums=('$src_sha')" "$out1/totaldrop/PKGBUILD" &&
     ! grep -qF "SKIP" "$out1/totaldrop/PKGBUILD" &&
     [ ! -e "$out1/totaldrop-bin" ]; then
    pass_msg "source-only staging stamps sha256 and removes SKIP"
  else
    fail_msg "source-only staging" "unexpected PKGBUILD contents"
  fi
else
  fail_msg "source-only staging" "command failed"
  sed 's/^/     /' "$tmp/out"
fi

# 2. Both totaldrop and totaldrop-bin via SHA256SUMS using RECIPE.toml artifact name.
cat > "$tmp/SHA256SUMS" <<EOF
aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  totaldrop_${ver}-1_amd64.deb
$bin_sha  $recipe_x86_64
bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb  totaldrop-${ver}-x86_64.flatpak
EOF

out2="$tmp/out2"
if sh "$prep" --tag "linux-v$ver" --source-sha256 "$src_sha" \
  --sha256sums "$tmp/SHA256SUMS" --out "$out2" --no-srcinfo > "$tmp/out" 2>&1; then
  bin_pb="$out2/totaldrop-bin/PKGBUILD"
  if grep -qxF "pkgname=totaldrop-bin" "$bin_pb" &&
     grep -qxF "_ver=$ver" "$bin_pb" &&
     grep -qxF "arch=('x86_64')" "$bin_pb" &&
     grep -qxF "provides=('totaldrop')" "$bin_pb" &&
     grep -qxF "conflicts=('totaldrop')" "$bin_pb" &&
     grep -qxF "sha256sums_x86_64=('$bin_sha')" "$bin_pb" &&
     grep -qF 'totaldrop-$_ver-$CARCH.pkg.tar.zst' "$bin_pb" &&
     grep -qE "'(gcc-libs|libgcc' 'libstdc\+\+)' 'glibc'" "$bin_pb" &&
     grep -qE "'(python-nautilus|nautilus-python):" "$bin_pb" &&
     grep -qF 'mv "$pkgdir/usr/share/licenses/totaldrop" "$pkgdir/usr/share/licenses/$pkgname"' "$bin_pb" &&
     ! grep -qF "SKIP" "$bin_pb"; then
    pass_msg "SHA256SUMS staging writes totaldrop and totaldrop-bin PKGBUILDs matching RECIPE.toml"
  else
    fail_msg "SHA256SUMS staging" "missing expected lines in totaldrop-bin/PKGBUILD"
    sed 's/^/     /' "$bin_pb"
  fi
else
  fail_msg "SHA256SUMS staging" "command failed"
  sed 's/^/     /' "$tmp/out"
fi

# 3. Idempotency: re-running into the same directory produces identical files.
cp "$out2/totaldrop/PKGBUILD" "$tmp/snap_src"
cp "$out2/totaldrop-bin/PKGBUILD" "$tmp/snap_bin"
if sh "$prep" --tag "linux-v$ver" --source-sha256 "$src_sha" \
  --sha256sums "$tmp/SHA256SUMS" --out "$out2" --no-srcinfo > /dev/null 2>&1 &&
  cmp -s "$tmp/snap_src" "$out2/totaldrop/PKGBUILD" &&
  cmp -s "$tmp/snap_bin" "$out2/totaldrop-bin/PKGBUILD"; then
  pass_msg "idempotent re-run produces identical PKGBUILDs"
else
  fail_msg "idempotent re-run" "output differed"
fi

# 4. Direct --bin-sha256 mode.
out3="$tmp/out3"
if sh "$prep" --tag "linux-v$ver" --source-sha256 "$src_sha" \
  --bin-sha256 "$bin_sha" --out "$out3" --no-srcinfo > /dev/null 2>&1 &&
  grep -qxF "sha256sums_x86_64=('$bin_sha')" "$out3/totaldrop-bin/PKGBUILD"; then
  pass_msg "--bin-sha256 mode works"
else
  fail_msg "--bin-sha256 mode" "unexpected output"
fi

# 5. Parentheses inside quoted optdepends descriptions do not truncate the array.
sed "s/in the Nautilus menu')/in the Nautilus (GNOME Files) menu')/" "$real_pb" > "$tmp/paren.PKGBUILD"
out4="$tmp/out4"
if sh "$prep" --pkgbuild "$tmp/paren.PKGBUILD" --tag "linux-v$ver" \
  --source-sha256 "$src_sha" --bin-sha256 "$bin_sha" --out "$out4" --no-srcinfo > /dev/null 2>&1 &&
  grep -qF "in the Nautilus (GNOME Files) menu')" "$out4/totaldrop-bin/PKGBUILD"; then
  pass_msg "quoted parentheses in optdepends preserved"
else
  fail_msg "quoted parentheses in optdepends" "array truncated"
fi

# 6. Error validation cases.
expect_fail "missing --tag" "--tag is required" \
  --source-sha256 "$src_sha" --out "$tmp/e1" --no-srcinfo

expect_fail "wrong tag prefix" "must start with 'linux-v'" \
  --tag "v$ver" --source-sha256 "$src_sha" --out "$tmp/e2" --no-srcinfo

expect_fail "shell chars in tag" "invalid version in --tag" \
  --tag "linux-v0.3.0;id" --source-sha256 "$src_sha" --out "$tmp/e3" --no-srcinfo

expect_fail "tag version mismatch with PKGBUILD" "version mismatch" \
  --tag "linux-v9.9.9" --source-sha256 "$src_sha" --out "$tmp/e4" --no-srcinfo

expect_fail "SKIP rejected as source-sha256" "forbids 'SKIP'" \
  --tag "linux-v$ver" --source-sha256 SKIP --out "$tmp/e5" --no-srcinfo

expect_fail "uppercase hex rejected" "64 lowercase hex" \
  --tag "linux-v$ver" --source-sha256 "$(printf '%s' "$src_sha" | tr '1' 'A')" --out "$tmp/e6" --no-srcinfo

expect_fail "short sha256 rejected" "64 lowercase hex" \
  --tag "linux-v$ver" --source-sha256 "deadbeef" --out "$tmp/e7" --no-srcinfo

expect_fail "SKIP rejected as bin-sha256" "forbids 'SKIP'" \
  --tag "linux-v$ver" --source-sha256 "$src_sha" --bin-sha256 SKIP --out "$tmp/e8" --no-srcinfo

expect_fail "mutually exclusive bin flags" "mutually exclusive" \
  --tag "linux-v$ver" --source-sha256 "$src_sha" --bin-sha256 "$bin_sha" \
  --sha256sums "$tmp/SHA256SUMS" --out "$tmp/e9" --no-srcinfo

# SHA256SUMS failure cases.
printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  totaldrop_%s-1_amd64.deb\n' "$ver" > "$tmp/no-arch.sums"
expect_fail "SHA256SUMS missing Arch package" "no x86_64 Arch package found" \
  --tag "linux-v$ver" --source-sha256 "$src_sha" --sha256sums "$tmp/no-arch.sums" --out "$tmp/e10" --no-srcinfo

printf 'not-a-valid-checksum-line\n' > "$tmp/bad.sums"
expect_fail "malformed SHA256SUMS line" "malformed SHA256SUMS line 1" \
  --tag "linux-v$ver" --source-sha256 "$src_sha" --sha256sums "$tmp/bad.sums" --out "$tmp/e11" --no-srcinfo

cat > "$tmp/dup.sums" <<EOF
$bin_sha  $recipe_x86_64
$bin_sha  $recipe_x86_64
EOF
expect_fail "duplicate SHA256SUMS entry" "duplicate entry in SHA256SUMS" \
  --tag "linux-v$ver" --source-sha256 "$src_sha" --sha256sums "$tmp/dup.sums" --out "$tmp/e12" --no-srcinfo

cat > "$tmp/old-fmt.sums" <<EOF
$bin_sha  totaldrop-${pkgver}-1-x86_64.pkg.tar.zst
EOF
expect_fail "legacy pkgrel Arch filename rejected" "no x86_64 Arch package found" \
  --tag "linux-v$ver" --source-sha256 "$src_sha" --sha256sums "$tmp/old-fmt.sums" --out "$tmp/e13" --no-srcinfo

# Broken source PKGBUILD missing sha256sums placeholder block / SKIP.
awk '
  in_ph { if ($0 == "fi") { in_ph = 0; print "sha256sums=(\047deadbeef\047)" }; next }
  /^if \[\[ "\$\{TOTALDROP_SOURCE_SHA256:-\}"/ { in_ph = 1; next }
  /^sha256sums=\(\047SKIP\047\)$/ { print "sha256sums=(\047deadbeef\047)"; next }
  { print }
' "$real_pb" > "$tmp/no-placeholder.PKGBUILD"
expect_fail "source PKGBUILD without checksum placeholder" "expected exactly one sha256sums" \
  --pkgbuild "$tmp/no-placeholder.PKGBUILD" --tag "linux-v$ver" --source-sha256 "$src_sha" --out "$tmp/e14" --no-srcinfo

# Legacy sha256sums=('SKIP') fixture still stages cleanly.
awk '
  in_ph { if ($0 == "fi") { in_ph = 0; print "sha256sums=(\047SKIP\047)" }; next }
  /^if \[\[ "\$\{TOTALDROP_SOURCE_SHA256:-\}"/ { in_ph = 1; next }
  { print }
' "$real_pb" > "$tmp/legacy-skip.PKGBUILD"
if sh "$prep" --pkgbuild "$tmp/legacy-skip.PKGBUILD" --tag "linux-v$ver" --source-sha256 "$src_sha" --out "$tmp/out-legacy" --no-srcinfo > "$tmp/out" 2>&1 &&
   grep -qxF "sha256sums=('$src_sha')" "$tmp/out-legacy/totaldrop/PKGBUILD" &&
   ! grep -qF "SKIP" "$tmp/out-legacy/totaldrop/PKGBUILD"; then
  pass_msg "legacy SKIP PKGBUILD fixture stages cleanly"
else
  fail_msg "legacy SKIP PKGBUILD fixture" "unexpected failure"
  sed 's/^/     /' "$tmp/out"
fi

# 7. Multi-arch 4-arch SHA256SUMS (x86_64, aarch64, armv7h, riscv64).
arm64_sha=3333333333333333333333333333333333333333333333333333333333333333
armv7_sha=4444444444444444444444444444444444444444444444444444444444444444
riscv_sha=5555555555555555555555555555555555555555555555555555555555555555
cat > "$tmp/multi.sums" <<EOF
$bin_sha  totaldrop-${ver}-x86_64.pkg.tar.zst
$arm64_sha  totaldrop-${ver}-aarch64.pkg.tar.zst
$armv7_sha  totaldrop-${ver}-armv7h.pkg.tar.zst
$riscv_sha  totaldrop-${ver}-riscv64.pkg.tar.zst
EOF
out_multi="$tmp/out_multi"
if sh "$prep" --tag "linux-v$ver" --source-sha256 "$src_sha" \
  --sha256sums "$tmp/multi.sums" --out "$out_multi" --no-srcinfo > "$tmp/out" 2>&1; then
  mb="$out_multi/totaldrop-bin/PKGBUILD"
  if grep -qxF "arch=('x86_64' 'aarch64' 'armv7h' 'riscv64')" "$mb" &&
     grep -qxF "sha256sums_x86_64=('$bin_sha')" "$mb" &&
     grep -qxF "sha256sums_aarch64=('$arm64_sha')" "$mb" &&
     grep -qxF "sha256sums_armv7h=('$armv7_sha')" "$mb" &&
     grep -qxF "sha256sums_riscv64=('$riscv_sha')" "$mb" &&
     grep -qF "bsdtar --no-same-owner" "$mb"; then
    pass_msg "multi-arch 4-arch SHA256SUMS generates per-arch sources and checksums"
  else
    fail_msg "multi-arch 4-arch SHA256SUMS" "missing expected per-arch lines"
    sed 's/^/     /' "$mb"
  fi
else
  fail_msg "multi-arch 4-arch SHA256SUMS" "command failed"
  sed 's/^/     /' "$tmp/out"
fi

# 8. --no-srcinfo rerun removes stale .SRCINFO files.
printf 'stale srcinfo\n' > "$out_multi/totaldrop/.SRCINFO"
printf 'stale bin srcinfo\n' > "$out_multi/totaldrop-bin/.SRCINFO"
if sh "$prep" --tag "linux-v$ver" --source-sha256 "$src_sha" \
  --sha256sums "$tmp/multi.sums" --out "$out_multi" --no-srcinfo > "$tmp/out" 2>&1 &&
   [ ! -e "$out_multi/totaldrop/.SRCINFO" ] &&
   [ ! -e "$out_multi/totaldrop-bin/.SRCINFO" ]; then
  pass_msg "--no-srcinfo rerun removes stale .SRCINFO files"
else
  fail_msg "--no-srcinfo stale .SRCINFO cleanup" "stale .SRCINFO remained"
fi

# 9. Source-only rerun into an existing --out removes stale totaldrop-bin output.
if sh "$prep" --tag "linux-v$ver" --source-sha256 "$src_sha" \
  --out "$out_multi" --no-srcinfo > "$tmp/out" 2>&1; then
  if [ -f "$out_multi/totaldrop/PKGBUILD" ] && [ ! -e "$out_multi/totaldrop-bin" ]; then
    pass_msg "source-only rerun removes stale totaldrop-bin output"
  else
    fail_msg "source-only rerun cleanup" "stale totaldrop-bin directory remained"
  fi
else
  fail_msg "source-only rerun cleanup" "command failed"
  sed 's/^/     /' "$tmp/out"
fi

exit "$failed"
