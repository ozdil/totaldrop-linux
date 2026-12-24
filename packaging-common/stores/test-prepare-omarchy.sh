#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later

# Unit tests for packaging-common/stores/prepare-omarchy.sh (#789).
#
#   dash packaging-common/stores/test-prepare-omarchy.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
prep=$here/prepare-omarchy.sh
real_pb=$root/packaging-common/arch/PKGBUILD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failed=0

ver=$(sed -n 's/^_ver=\(.*\)$/\1/p' "$real_pb" | head -n 1)
pkgver=$(printf '%s' "$ver" | LC_ALL=C tr '-' '_')
src_sha=1111111111111111111111111111111111111111111111111111111111111111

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

# 1. Stage pinned prerelease fixture with full JSON & regex validation.
sed 's/^_ver=.*/_ver=0.3.0-beta.7/' "$real_pb" > "$tmp/prerelease.PKGBUILD"
out1="$tmp/out1"
if sh "$prep" --pkgbuild "$tmp/prerelease.PKGBUILD" --tag "linux-v0.3.0-beta.7" \
  --source-sha256 "$src_sha" --out "$out1" --no-check > "$tmp/out" 2>&1; then
  pb="$out1/pkgbuilds/totaldrop/PKGBUILD"
  meta="$out1/pkgbuilds/totaldrop/.omarchy/package.json"
  if grep -qxF "pkgver=0.3.0_beta.7" "$pb" &&
     grep -qxF "arch=('x86_64' 'aarch64')" "$pb" &&
     grep -qxF "sha256sums=('$src_sha')" "$pb" &&
     ! grep -qF "SKIP" "$pb" &&
     grep -qF '"allow_prerelease": true' "$meta" &&
     grep -qF '"qt6-base"' "$meta" &&
     ! grep -qF '"release_ring"' "$meta" &&
     [ -s "$out1/PR_INSTRUCTIONS.md" ]; then
    pass_msg "prerelease Omarchy staging generates valid PKGBUILD and .omarchy/package.json"
  else
    fail_msg "prerelease Omarchy staging" "unexpected staged contents"
    sed 's/^/     /' "$pb"
  fi
else
  fail_msg "prerelease Omarchy staging" "command failed"
  sed 's/^/     /' "$tmp/out"
fi

# 2. Stable 1.0.0 tag omits allow_prerelease and validates regex match.
sed 's/^_ver=.*/_ver=1.0.0/' "$real_pb" > "$tmp/stable.PKGBUILD"
out2="$tmp/out2"
if sh "$prep" --pkgbuild "$tmp/stable.PKGBUILD" --tag "linux-v1.0.0" \
  --source-sha256 "$src_sha" --out "$out2" --no-check > "$tmp/out" 2>&1; then
  meta2="$out2/pkgbuilds/totaldrop/.omarchy/package.json"
  if grep -qxF "pkgver=1.0.0" "$out2/pkgbuilds/totaldrop/PKGBUILD" &&
     ! grep -qF "allow_prerelease" "$meta2"; then
    pass_msg "stable release Omarchy staging omits allow_prerelease"
  else
    fail_msg "stable release Omarchy staging" "unexpected metadata"
  fi
else
  fail_msg "stable release Omarchy staging" "command failed"
  sed 's/^/     /' "$tmp/out"
fi

# 2b. Without --docker or --no-check, validation runs by default (fails closed without tools,
# and invokes local makepkg --printsrcinfo + namcap when available).
stub_empty="$tmp/stub-no-tools"
mkdir -p "$stub_empty"
cat > "$stub_empty/docker" <<'EOF'
#!/bin/sh
exit 1
EOF
cat > "$stub_empty/id" <<'EOF'
#!/bin/sh
echo 0
EOF
chmod +x "$stub_empty/docker" "$stub_empty/id"
if PATH="$stub_empty:$PATH" sh "$prep" --pkgbuild "$tmp/stable.PKGBUILD" --tag "linux-v1.0.0" \
  --source-sha256 "$src_sha" --out "$tmp/out-default-fail" > "$tmp/out" 2>&1; then
  fail_msg "default validation without --no-check" "unexpectedly skipped validation"
elif grep -qF "makepkg/namcap validation requires" "$tmp/out"; then
  pass_msg "default validation fails closed when neither local Arch tools nor Docker image exist"
else
  fail_msg "default validation without --no-check" "unexpected error: $(cat "$tmp/out")"
fi

stub_local="$tmp/stub-local-arch"
mkdir -p "$stub_local"
cat > "$stub_local/id" <<'EOF'
#!/bin/sh
echo 1000
EOF
cat > "$stub_local/makepkg" <<'EOF'
#!/bin/sh
[ "$1" = "--printsrcinfo" ] && echo "pkgbase = totaldrop" && exit 0
exit 1
EOF
cat > "$stub_local/namcap" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$stub_local/id" "$stub_local/makepkg" "$stub_local/namcap"
if PATH="$stub_local:$PATH" sh "$prep" --pkgbuild "$tmp/stable.PKGBUILD" --tag "linux-v1.0.0" \
  --source-sha256 "$src_sha" --out "$tmp/out-default-local" > "$tmp/out" 2>&1; then
  pass_msg "default validation runs local makepkg --printsrcinfo and namcap when available"
else
  fail_msg "default validation local mode" "command failed"
  sed 's/^/     /' "$tmp/out"
fi

# 3. Negative cases: SKIP, bad SHA-256, tag mismatch, bad prefix, $startdir.
expect_fail "rejects SKIP checksum" "forbids 'SKIP'" \
  --tag "linux-v$ver" --source-sha256 SKIP --out "$tmp/bad1" --no-check
expect_fail "rejects uppercase hex checksum" "64 lowercase hex" \
  --tag "linux-v$ver" --source-sha256 "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" \
  --out "$tmp/bad2" --no-check
expect_fail "rejects tag prefix mismatch" "must start with 'linux-v'" \
  --tag "v$ver" --source-sha256 "$src_sha" --out "$tmp/bad3" --no-check
expect_fail "rejects PKGBUILD version mismatch" "version mismatch" \
  --tag "linux-v9.9.9" --source-sha256 "$src_sha" --out "$tmp/bad4" --no-check

sed 's|packaging\(-common\)\?/linux/install.sh|$startdir/install.sh|' "$real_pb" > "$tmp/startdir.PKGBUILD"
expect_fail "rejects forbidden \$startdir reference" "forbidden \$startdir" \
  --pkgbuild "$tmp/startdir.PKGBUILD" --tag "linux-v$ver" \
  --source-sha256 "$src_sha" --out "$tmp/bad5" --no-check

sed 's|packaging\(-common\)\?/linux/install.sh|${startdir:-/tmp}/install.sh|' "$real_pb" > "$tmp/startdir-default.PKGBUILD"
expect_fail "rejects forbidden \${startdir:-...} expansion" "forbidden \$startdir" \
  --pkgbuild "$tmp/startdir-default.PKGBUILD" --tag "linux-v$ver" \
  --source-sha256 "$src_sha" --out "$tmp/bad6" --no-check

# 4. Multiline arch=(...) array is replaced cleanly without leaving stray lines.
awk '/^arch=\(/ { print "arch=("; print "  \047x86_64\047"; print "  \047aarch64\047"; print ")"; next } { print }' \
  "$tmp/stable.PKGBUILD" > "$tmp/multiline-arch.PKGBUILD"
out_ml="$tmp/out-ml"
if sh "$prep" --pkgbuild "$tmp/multiline-arch.PKGBUILD" --tag "linux-v1.0.0" \
  --source-sha256 "$src_sha" --out "$out_ml" --no-check > "$tmp/out" 2>&1 &&
   grep -qxF "arch=('x86_64' 'aarch64')" "$out_ml/pkgbuilds/totaldrop/PKGBUILD" &&
   ! grep -qE "^  '(x86_64|aarch64)'$" "$out_ml/pkgbuilds/totaldrop/PKGBUILD" &&
   ! grep -qxF ")" "$out_ml/pkgbuilds/totaldrop/PKGBUILD"; then
  pass_msg "multiline arch=(...) array replaced cleanly"
else
  fail_msg "multiline arch=(...) rewrite" "left stray lines or failed"
  sed 's/^/     /' "$out_ml/pkgbuilds/totaldrop/PKGBUILD" 2>/dev/null || true
fi

exit $failed
