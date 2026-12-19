#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later

# Build a deterministic, GPG-signable multi-arch RPM repository from CI-built
# .rpm packages for Fedora or openSUSE (ADR 0003 & ADR 0015 Option 3:
# pkg.totaldrop.app/rpm/<distro>/$basearch/, #789).
#
#   packaging-common/stores/build-rpm-repo.sh \
#     --rpms <dir-with-rpm-files> \
#     --distro fedora|opensuse \
#     --out <repo-dir> \
#     [--base-url https://pkg.totaldrop.app/rpm] \
#     [--gpg-key <40-hex-fpr>[!] | --unsigned] \
#     [--no-createrepo]
#
# Signing behavior (fail-closed):
#   - With --gpg-key <fpr>: signs every staged .rpm with `rpmsign` (or verifies
#     an existing valid signature) BEFORE running `createrepo_c`, then signs
#     `repodata/repomd.xml` (`repomd.xml.asc`) and exports `RPM-GPG-KEY-totaldrop`
#     with `--export-options export-minimal`, emitting `gpgcheck=1` and
#     `repo_gpgcheck=1`. Cannot be combined with `--no-createrepo`.
#   - With --unsigned: stages an unsigned test/dry-run repository (no GPG key
#     exported; emitted `.repo` still records production `gpgcheck=1` and
#     `repo_gpgcheck=1` templates with a clear comment when unsigned).
set -eu

usage() {
  cat >&2 <<EOF
Usage: $0 --rpms <dir> --distro fedora|opensuse --out <dir> \\
         [--base-url <https-url>] [--gpg-key <40-hex-fpr>[!] | --unsigned] \\
         [--no-createrepo]
EOF
  exit 2
}

die() {
  echo "build-rpm-repo.sh: $1" >&2
  exit 1
}

rpms_dir=
distro=
out_dir=
base_url=https://pkg.totaldrop.app/rpm
gpg_key=
unsigned=0
no_createrepo=0

while [ $# -gt 0 ]; do
  case $1 in
  --rpms)
    [ $# -ge 2 ] || usage
    rpms_dir=$2; shift 2 ;;
  --distro)
    [ $# -ge 2 ] || usage
    distro=$2; shift 2 ;;
  --out)
    [ $# -ge 2 ] || usage
    out_dir=$2; shift 2 ;;
  --base-url)
    [ $# -ge 2 ] || usage
    base_url=$2; shift 2 ;;
  --gpg-key)
    [ $# -ge 2 ] || usage
    gpg_key=$2; shift 2 ;;
  --unsigned)
    unsigned=1; shift ;;
  --no-createrepo)
    no_createrepo=1; shift ;;
  -h|--help)
    usage ;;
  *)
    die "unknown option: $1" ;;
  esac
done

[ -n "$rpms_dir" ] || die "--rpms is required"
[ -n "$distro" ] || die "--distro is required"
[ -n "$out_dir" ] || die "--out is required"
[ -d "$rpms_dir" ] || die "--rpms directory not found: $rpms_dir"

case $distro in
fedora|opensuse) ;;
*) die "unsupported --distro '$distro' (expected fedora or opensuse)" ;;
esac

if [ -n "$gpg_key" ] && [ "$unsigned" -eq 1 ]; then
  die "--gpg-key and --unsigned are mutually exclusive"
fi
if [ -z "$gpg_key" ] && [ "$unsigned" -eq 0 ]; then
  die "specify either --gpg-key <40-hex-fpr> or --unsigned"
fi
if [ -n "$gpg_key" ] && [ "$no_createrepo" -eq 1 ]; then
  die "--gpg-key cannot be combined with --no-createrepo"
fi

# Strict single-line HTTPS URL validation (no CR/LF, whitespace, or control chars).
case $base_url in
https://?*) ;;
*) die "--base-url must use https://" ;;
esac
case $base_url in
https:///*|*[!A-Za-z0-9._~:/-]*)
  die "invalid --base-url: unsafe or control character not allowed" ;;
esac
base_url=${base_url%/}

if [ -n "$gpg_key" ]; then
  case $gpg_key in
  *[!0-9A-Fa-f!]*) die "invalid --gpg-key: expected 40-hex OpenPGP fingerprint (optional trailing '!')" ;;
  esac
  if ! printf '%s\n' "$gpg_key" | grep -Eq '^[0-9A-Fa-f]{40}!?$'; then
    die "invalid --gpg-key: expected 40-hex OpenPGP fingerprint (optional trailing '!')"
  fi
fi

SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-$(date +%s)}
case $SOURCE_DATE_EPOCH in
""|*[!0-9]*) die "invalid SOURCE_DATE_EPOCH: $SOURCE_DATE_EPOCH" ;;
esac
export SOURCE_DATE_EPOCH

# Guard leading-dash directory arguments before passing to find/rm/cp/createrepo_c.
case $rpms_dir in -*) rpms_dir="./$rpms_dir" ;; esac
case $out_dir in -*) out_dir="./$out_dir" ;; esac

if [ "$no_createrepo" -eq 0 ]; then
  command -v createrepo_c >/dev/null 2>&1 || \
    die "createrepo_c is required (install createrepo-c or pass --no-createrepo for staging-only mode)"
  command -v rpm >/dev/null 2>&1 || \
    die "rpm is required when createrepo_c is enabled to verify RPM header architectures"
fi
if [ -n "$gpg_key" ]; then
  command -v gpg >/dev/null 2>&1 || die "gpg is required when --gpg-key is set"
  command -v rpmsign >/dev/null 2>&1 || \
    die "rpmsign is required when --gpg-key is set so .rpm payloads satisfy gpgcheck=1"
fi

LC_ALL=C
export LC_ALL

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

found=0
for rpm_path in "$rpms_dir"/*.rpm "$rpms_dir"/.*.rpm; do
  [ -e "$rpm_path" ] || [ -L "$rpm_path" ] || continue
  found=1
  base=${rpm_path##*/}
  case $base in
  ""|.*|-*|*[!A-Za-z0-9._+~-]*) die "unsafe .rpm filename: $base" ;;
  esac
  if [ -L "$rpm_path" ] || [ ! -f "$rpm_path" ]; then
    die "refusing symlinked or non-regular .rpm file: $base"
  fi
  # Require <name>.<arch>.rpm (at least one dot before .<arch>.rpm).
  case $base in
  ?*.*.rpm) ;;
  *) die "malformed .rpm filename (expected <name>-<ver>-<rel>.<arch>.rpm): $base" ;;
  esac
  stem=${base%.rpm}
  arch=${stem##*.}
  case $arch in
  x86_64|aarch64|armv7hl|ppc64le|riscv64|s390x) ;;
  *) die "unsupported RPM architecture '$arch' in $base" ;;
  esac
  if [ "$no_createrepo" -eq 0 ]; then
    hdr_arch=$(rpm -qp --qf '%{ARCH}' -- "$rpm_path" 2>/dev/null || true)
    [ "$hdr_arch" = "$arch" ] || \
      die "RPM header architecture '$hdr_arch' does not match filename architecture '$arch' for $base"
  fi
done
[ "$found" -eq 1 ] || die "no .rpm files found in $rpms_dir"

atomic_install() {
  src=$1 dst=$2
  stage=$(mktemp "$(dirname -- "$dst")/.tmp.XXXXXX")
  cp -- "$src" "$stage"
  chmod 644 "$stage"
  mv -fT -- "$stage" "$dst"
}

# Reject overlapping input and output cleanup subtrees before any rm -rf.
mkdir -p -- "$out_dir"
abs_rpms=$(realpath -- "$rpms_dir")
abs_out=$(realpath -- "$out_dir")
if [ "$abs_rpms" = "$abs_out" ]; then
  die "--rpms directory ($rpms_dir) must not be the same as --out ($out_dir)"
fi
case "$abs_out/" in
"$abs_rpms/"*) die "--out directory ($out_dir) must not reside inside --rpms ($rpms_dir)" ;;
esac
case "$abs_rpms/" in
"$abs_out/$distro/"*) die "--rpms directory ($rpms_dir) must not reside inside output subtree $out_dir/$distro" ;;
esac

other_distro=opensuse
[ "$distro" = opensuse ] && other_distro=fedora
other_signed=0
if [ -f "$out_dir/totaldrop-$other_distro.repo" ] && \
   ! grep -qF "# NOTE: staged with --unsigned" "$out_dir/totaldrop-$other_distro.repo"; then
  other_signed=1
fi
if [ -d "$out_dir/$other_distro" ] && \
   find "$out_dir/$other_distro" -name 'repomd.xml.asc' -print -quit 2>/dev/null | grep -q .; then
  other_signed=1
fi

if [ -n "$gpg_key" ]; then
  gpg --batch --yes --export-options export-minimal --armor --export -- "$gpg_key" \
    > "$tmp/RPM-GPG-KEY-totaldrop"
  [ -s "$tmp/RPM-GPG-KEY-totaldrop" ] || die "exported empty RPM GPG key for $gpg_key"
  if [ "$other_signed" -eq 1 ] && [ -f "$out_dir/RPM-GPG-KEY-totaldrop" ] && \
     ! cmp -s "$tmp/RPM-GPG-KEY-totaldrop" "$out_dir/RPM-GPG-KEY-totaldrop"; then
    die "refusing to overwrite shared RPM-GPG-KEY-totaldrop used by signed $other_distro repository in $out_dir"
  fi
  mkdir -p -- "$tmp/rpmdb"
  rpm --dbpath "$tmp/rpmdb" --import "$tmp/RPM-GPG-KEY-totaldrop" >/dev/null
fi

# Clear previous distro outputs so stale RPMs never leak into repodata.
if [ -L "$out_dir/$distro" ]; then
  die "refusing symlinked output path: $out_dir/$distro"
fi
rm -rf -- "$out_dir/$distro"
mkdir -p -- "$out_dir/$distro"

arches=
staged_count=0
for rpm_path in "$rpms_dir"/*.rpm; do
  [ -f "$rpm_path" ] && [ ! -L "$rpm_path" ] || continue
  base=${rpm_path##*/}
  stem=${base%.rpm}
  arch=${stem##*.}
  mkdir -p -- "$out_dir/$distro/$arch"
  staged="$out_dir/$distro/$arch/$base"
  cp -P -- "$rpm_path" "$staged"
  [ -f "$staged" ] && [ ! -L "$staged" ] || die "refusing symlinked or non-regular staged .rpm file: $base"
  touch -d "@$SOURCE_DATE_EPOCH" -- "$staged"
  staged_count=$((staged_count + 1))
  case " $arches " in
  *" $arch "*) ;;
  *) arches="${arches:+$arches }$arch" ;;
  esac
done
[ "$staged_count" -ge 1 ] || die "no .rpm files were staged from $rpms_dir"

arches=$(printf '%s\n' $arches | sort | tr '\n' ' ' | sed 's/ $//')

for arch in $arches; do
  arch_dir="$out_dir/$distro/$arch"
  if [ -n "$gpg_key" ]; then
    # Clear any existing/mismatched signature, re-sign with SHA-256 setting
    # both legacy `_gpg_name` and RPM 6 `_openpgp_sign_id` plus
    # `_gpg_sign_cmd_extra_args`, and verify signature bytes BEFORE
    # createrepo_c computes repodata checksums.
    for pkg in "$arch_dir"/*.rpm; do
      [ -f "$pkg" ] && [ ! -L "$pkg" ] || continue
      rpmsign --delsign -- "$pkg" >/dev/null
      rpmsign \
        --define "_gpg_name $gpg_key" \
        --define "_openpgp_sign_id $gpg_key" \
        --define "_gpg_digest_algo sha256" \
        --define "_gpg_sign_cmd_extra_args --batch --no-verbose --no-armor --no-secmem-warning" \
        --addsign -- "$pkg" >/dev/null
      check_out=$(rpm --dbpath "$tmp/rpmdb" --checksig -- "$pkg")
      case $check_out in
      *"digests signatures OK"*) ;;
      *) die "RPM signature verification failed for ${pkg##*/}: $check_out" ;;
      esac
      touch -d "@$SOURCE_DATE_EPOCH" -- "$pkg"
    done
  fi
  if [ "$no_createrepo" -eq 0 ]; then
    createrepo_c --general-compress-type=gz --no-database \
      --revision "$SOURCE_DATE_EPOCH" --set-timestamp-to-revision -- "$arch_dir" >/dev/null
    if [ -n "$gpg_key" ]; then
      gpg --batch --yes --digest-algo SHA256 --local-user "$gpg_key" \
        --armor --detach-sign --output "$arch_dir/repodata/repomd.xml.asc" \
        -- "$arch_dir/repodata/repomd.xml"
    fi
  fi
done

if [ -n "$gpg_key" ]; then
  atomic_install "$tmp/RPM-GPG-KEY-totaldrop" "$out_dir/RPM-GPG-KEY-totaldrop"
  repo_notice=""
else
  if [ "$other_signed" -eq 0 ]; then
    rm -f -- "$out_dir/RPM-GPG-KEY-totaldrop"
  fi
  repo_notice="# NOTE: staged with --unsigned (dry-run/test); sign with --gpg-key before publishing.
"
fi

case $distro in
fedora)
  printf '%s' "$repo_notice" > "$tmp/totaldrop-fedora.repo"
  cat >> "$tmp/totaldrop-fedora.repo" <<EOF
[totaldrop]
name=TotalDrop for Fedora
baseurl=$base_url/fedora/\$basearch/
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=$base_url/RPM-GPG-KEY-totaldrop
EOF
  atomic_install "$tmp/totaldrop-fedora.repo" "$out_dir/totaldrop-fedora.repo"
  ;;
opensuse)
  printf '%s' "$repo_notice" > "$tmp/totaldrop-opensuse.repo"
  cat >> "$tmp/totaldrop-opensuse.repo" <<EOF
[totaldrop]
name=TotalDrop for openSUSE
baseurl=$base_url/opensuse/\$basearch/
enabled=1
autorefresh=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=$base_url/RPM-GPG-KEY-totaldrop
EOF
  atomic_install "$tmp/totaldrop-opensuse.repo" "$out_dir/totaldrop-opensuse.repo"
  ;;
esac

echo "built RPM repository in $out_dir (distro=$distro, arches=$arches)"
