#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later

# Build a deterministic, GPG-signable multi-arch APT repository from CI-built
# .deb packages (ADR 0003 & ADR 0015 Option 3: pkg.totaldrop.app/apt, #789).
#
#   packaging-common/stores/build-apt-repo.sh \
#     --debs <dir-with-deb-files> \
#     --out <repo-dir> \
#     [--suite stable] \
#     [--component main] \
#     [--origin TotalDrop] \
#     [--base-url https://pkg.totaldrop.app/apt] \
#     [--gpg-key <40-hex-fpr>[!] | --unsigned]
#
# Output layout:
#   <out>/pool/<suite>/<component>/t/totaldrop/*.deb
#   <out>/dists/<suite>/<component>/binary-<arch>/Packages
#   <out>/dists/<suite>/<component>/binary-<arch>/Packages.gz
#   <out>/dists/<suite>/Release
#   <out>/dists/<suite>/Release.gpg          (when --gpg-key is set)
#   <out>/dists/<suite>/InRelease            (when --gpg-key is set)
#   <out>/totaldrop-archive-keyring.gpg      (minimal OpenPGP keyring, when --gpg-key is set)
#   <out>/totaldrop.sources                  (DEB822 /etc/apt/sources.list.d/ snippet)
set -eu

usage() {
  cat >&2 <<EOF
Usage: $0 --debs <dir> --out <dir> [--suite <name>] [--component <name>] \\
         [--origin <name>] [--base-url <https-url>] \\
         [--gpg-key <40-hex-fpr>[!] | --unsigned]
EOF
  exit 2
}

die() {
  echo "build-apt-repo.sh: $1" >&2
  exit 1
}

debs_dir=
out_dir=
suite=stable
component=main
origin=TotalDrop
base_url=https://pkg.totaldrop.app/apt
gpg_key=
unsigned=0

while [ $# -gt 0 ]; do
  case $1 in
  --debs)
    [ $# -ge 2 ] || usage
    debs_dir=$2; shift 2 ;;
  --out)
    [ $# -ge 2 ] || usage
    out_dir=$2; shift 2 ;;
  --suite)
    [ $# -ge 2 ] || usage
    suite=$2; shift 2 ;;
  --component)
    [ $# -ge 2 ] || usage
    component=$2; shift 2 ;;
  --origin)
    [ $# -ge 2 ] || usage
    origin=$2; shift 2 ;;
  --base-url)
    [ $# -ge 2 ] || usage
    base_url=$2; shift 2 ;;
  --gpg-key)
    [ $# -ge 2 ] || usage
    gpg_key=$2; shift 2 ;;
  --unsigned)
    unsigned=1; shift ;;
  -h|--help)
    usage ;;
  *)
    die "unknown option: $1" ;;
  esac
done

[ -n "$debs_dir" ] || die "--debs is required"
[ -n "$out_dir" ] || die "--out is required"
[ -d "$debs_dir" ] || die "--debs directory not found: $debs_dir"

if [ -n "$gpg_key" ] && [ "$unsigned" -eq 1 ]; then
  die "--gpg-key and --unsigned are mutually exclusive"
fi
if [ -z "$gpg_key" ] && [ "$unsigned" -eq 0 ]; then
  die "specify either --gpg-key <40-hex-fpr> or --unsigned"
fi

# Strict POSIX case token validation: requires leading ASCII alphanumeric
# (rejecting leading '-', '_', '.', newlines, control chars, and '/').
validate_token() {
  val=$1 label=$2
  case $val in
  ""|[!A-Za-z0-9]*|*[!A-Za-z0-9._-]*)
    die "invalid $label: must match ^[A-Za-z0-9][A-Za-z0-9._-]*$" ;;
  esac
}
validate_token "$suite" "--suite"
validate_token "$component" "--component"
validate_token "$origin" "--origin"

# Guard leading-dash directory arguments before passing to find/rm/cp.
case $debs_dir in -*) debs_dir="./$debs_dir" ;; esac
case $out_dir in -*) out_dir="./$out_dir" ;; esac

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

command -v dpkg-deb >/dev/null 2>&1 || die "dpkg-deb is required"
command -v md5sum >/dev/null 2>&1 || die "md5sum is required"
command -v sha256sum >/dev/null 2>&1 || die "sha256sum is required"
command -v sha512sum >/dev/null 2>&1 || die "sha512sum is required"
command -v gzip >/dev/null 2>&1 || die "gzip is required"

SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-$(date +%s)}
case $SOURCE_DATE_EPOCH in
""|*[!0-9]*) die "invalid SOURCE_DATE_EPOCH: $SOURCE_DATE_EPOCH" ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Collect and validate .deb files deterministically using C-locale globbing
# (never newline-delimited find/read, which embedded newlines could split).
LC_ALL=C
export LC_ALL

found=0
arches=
for deb in "$debs_dir"/*.deb "$debs_dir"/.*.deb; do
  [ -e "$deb" ] || [ -L "$deb" ] || continue
  found=1
  base=${deb##*/}
  case $base in
  ""|.*|-*|*[!A-Za-z0-9._+~-]*) die "unsafe .deb filename: $base" ;;
  esac
  if [ -L "$deb" ] || [ ! -f "$deb" ]; then
    die "refusing symlinked or non-regular .deb file: $base"
  fi
  arch=$(dpkg-deb -f -- "$deb" Architecture 2>/dev/null || true)
  case $arch in
  amd64|arm64|armhf|ppc64el|riscv64|s390x|i386|all) ;;
  *) die "unsupported Debian architecture '$arch' in $base" ;;
  esac
  case " $arches " in
  *" $arch "*) ;;
  *) arches="${arches:+$arches }$arch" ;;
  esac
done
[ "$found" -eq 1 ] || die "no .deb files found in $debs_dir"

pool_rel="pool/$suite/$component/t/totaldrop"
# Reject overlapping input and output cleanup subtrees before any rm -rf.
mkdir -p -- "$out_dir"
abs_debs=$(realpath -- "$debs_dir")
abs_out=$(realpath -- "$out_dir")
if [ "$abs_debs" = "$abs_out" ]; then
  die "--debs directory ($debs_dir) must not be the same as --out ($out_dir)"
fi
case "$abs_out/" in
"$abs_debs/"*) die "--out directory ($out_dir) must not reside inside --debs ($debs_dir)" ;;
esac
case "$abs_debs/" in
"$abs_out/$pool_rel/"*) die "--debs directory ($debs_dir) must not reside inside output pool $out_dir/$pool_rel" ;;
"$abs_out/dists/$suite/"*) die "--debs directory ($debs_dir) must not reside inside output suite $out_dir/dists/$suite" ;;
esac
for rel in \
  "pool" "pool/$suite" "pool/$suite/$component" "pool/$suite/$component/t" "$pool_rel" \
  "dists" "dists/$suite"; do
  cand="$out_dir/$rel"
  if [ -L "$cand" ]; then
    die "refusing symlinked output path: $cand"
  fi
  if [ -e "$cand" ]; then
    case "$rel" in
    "$pool_rel"|"dists/$suite")
      abs_cand=$(realpath -- "$cand")
      case "$abs_debs/" in
      "$abs_cand/"*) die "--debs directory ($debs_dir) must not reside inside output path $cand" ;;
      esac
      ;;
    esac
  fi
done

# Clear previous suite/pool outputs so stale packages never leak into Packages/Release.
rm -rf -- "$out_dir/$pool_rel" "$out_dir/dists/$suite"
mkdir -p -- "$out_dir/$pool_rel"

staged_count=0
for deb in "$debs_dir"/*.deb; do
  [ -f "$deb" ] || continue
  base=${deb##*/}
  cp -P -- "$deb" "$out_dir/$pool_rel/$base"
  staged_count=$((staged_count + 1))
done
[ "$staged_count" -ge 1 ] || die "no .deb files were staged from $debs_dir"

# Sort architectures canonically.
arches=$(printf '%s\n' $arches | sort | tr '\n' ' ' | sed 's/ $//')

# Generate per-architecture Packages and deterministic Packages.gz.
for arch in $arches; do
  bdir="$out_dir/dists/$suite/$component/binary-$arch"
  mkdir -p -- "$bdir"
  pkg_file="$bdir/Packages"
  : > "$pkg_file"
  for deb in "$out_dir/$pool_rel"/*.deb; do
    [ -f "$deb" ] || continue
    d_arch=$(dpkg-deb -f -- "$deb" Architecture)
    if [ "$d_arch" != "$arch" ] && [ "$d_arch" != "all" ]; then
      continue
    fi
    base=${deb##*/}
    size=$(wc -c < "$deb" | tr -d ' ')
    md5=$(md5sum -- "$deb" | awk '{print $1}')
    sha256=$(sha256sum -- "$deb" | awk '{print $1}')
    sha512=$(sha512sum -- "$deb" | awk '{print $1}')
    # Strip trailing blank lines and guarantee a single newline before Filename:.
    dpkg-deb -f -- "$deb" | awk '
      { lines[NR] = $0 }
      END {
        last = NR
        while (last > 0 && lines[last] ~ /^[[:space:]]*$/) last--
        for (i = 1; i <= last; i++) print lines[i]
      }
    ' >> "$pkg_file"
    printf 'Filename: %s/%s\nSize: %s\nMD5sum: %s\nSHA256: %s\nSHA512: %s\n\n' \
      "$pool_rel" "$base" "$size" "$md5" "$sha256" "$sha512" >> "$pkg_file"
  done
  gzip -9 -n -c -- "$pkg_file" > "$bdir/Packages.gz"
done

# Generate Release file with RFC 2822 UTC date derived from SOURCE_DATE_EPOCH.
rel_date=$(date -u -d "@$SOURCE_DATE_EPOCH" '+%a, %d %b %Y %H:%M:%S UTC')
rel_file="$out_dir/dists/$suite/Release"

{
  printf 'Origin: %s\n' "$origin"
  printf 'Label: %s\n' "$origin"
  printf 'Suite: %s\n' "$suite"
  printf 'Codename: %s\n' "$suite"
  printf 'Date: %s\n' "$rel_date"
  printf 'Architectures: %s\n' "$arches"
  printf 'Components: %s\n' "$component"
  printf 'Description: Official TotalDrop APT repository\n'

  (
    cd -- "$out_dir/dists/$suite"
    files=$(find "./$component" -type f \( -name 'Packages' -o -name 'Packages.gz' \) | sed 's|^\./||' | sort)
    printf 'MD5Sum:\n'
    for f in $files; do
      sz=$(wc -c < "$f" | tr -d ' ')
      h=$(md5sum -- "$f" | awk '{print $1}')
      printf ' %s %16s %s\n' "$h" "$sz" "$f"
    done
    printf 'SHA256:\n'
    for f in $files; do
      sz=$(wc -c < "$f" | tr -d ' ')
      h=$(sha256sum -- "$f" | awk '{print $1}')
      printf ' %s %16s %s\n' "$h" "$sz" "$f"
    done
    printf 'SHA512:\n'
    for f in $files; do
      sz=$(wc -c < "$f" | tr -d ' ')
      h=$(sha512sum -- "$f" | awk '{print $1}')
      printf ' %s %16s %s\n' "$h" "$sz" "$f"
    done
  )
} > "$rel_file"

atomic_install() {
  src=$1 dst=$2
  stage=$(mktemp "$(dirname -- "$dst")/.tmp.XXXXXX")
  cp -- "$src" "$stage"
  chmod 644 "$stage"
  mv -fT -- "$stage" "$dst"
}

if [ -n "$gpg_key" ]; then
  command -v gpg >/dev/null 2>&1 || die "gpg is required when --gpg-key is set"
  gpg --batch --yes --digest-algo SHA256 --local-user "$gpg_key" \
    --armor --detach-sign --output "$out_dir/dists/$suite/Release.gpg" -- "$rel_file"
  gpg --batch --yes --digest-algo SHA256 --local-user "$gpg_key" \
    --clearsign --output "$out_dir/dists/$suite/InRelease" -- "$rel_file"
  gpg --batch --yes --export-options export-minimal --export -- "$gpg_key" \
    > "$tmp/totaldrop-archive-keyring.gpg"
  [ -s "$tmp/totaldrop-archive-keyring.gpg" ] || die "exported empty keyring for $gpg_key"
  atomic_install "$tmp/totaldrop-archive-keyring.gpg" "$out_dir/totaldrop-archive-keyring.gpg"
else
  rm -f -- "$out_dir/totaldrop-archive-keyring.gpg"
fi

# Emit modern DEB822 .sources snippet atomically (same-directory rename never follows symlinks).
cat > "$tmp/totaldrop.sources" <<EOF
Types: deb
URIs: $base_url
Suites: $suite
Components: $component
Signed-By: /usr/share/keyrings/totaldrop-archive-keyring.gpg
EOF
atomic_install "$tmp/totaldrop.sources" "$out_dir/totaldrop.sources"

echo "built APT repository in $out_dir (suite=$suite, arches=$arches)"
