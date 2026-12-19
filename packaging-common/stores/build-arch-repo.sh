#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later

# Build a deterministic, GPG-signable multi-arch Arch Linux pacman repository
# from CI-built .pkg.tar.zst packages (ADR 0003 & ADR 0015 Option 3:
# pkg.totaldrop.app/arch/$arch/, #789, #810).
#
#   packaging-common/stores/build-arch-repo.sh \
#     --pkgs <dir-with-pkg-tar-zst-files> \
#     --out <repo-dir> \
#     [--repo-name totaldrop] \
#     [--base-url https://pkg.totaldrop.app/arch] \
#     [--gpg-key <40-hex-fpr>[!] | --unsigned] \
#     [--no-repo-add]
#
# Signing behavior (fail-closed):
#   - With --gpg-key <fpr>: detached-signs every staged .pkg.tar.zst (.sig,
#     unarmored binary) BEFORE running `repo-add --sign --key <fpr>`,
#     materializes symlinked <repo>.db / <repo>.files (and .sig) files as
#     regular files for static HTTP/R2/S3 hosting, exports `totaldrop-arch.asc`
#     with `--export-options export-minimal`, and emits
#     `SigLevel = Required DatabaseRequired`. Cannot be combined with
#     `--no-repo-add`.
#   - With --unsigned: stages an unsigned dry-run/test repository (removes any
#     stale `totaldrop-arch.asc` and annotates `totaldrop-pacman.conf`).
set -eu
export LC_ALL=C

usage() {
  cat >&2 <<EOF
Usage: $0 --pkgs <dir> --out <dir> [--repo-name <name>] \\
         [--base-url <https-url>] [--gpg-key <40-hex-fpr>[!] | --unsigned] \\
         [--no-repo-add]
EOF
  exit 2
}

die() {
  echo "build-arch-repo.sh: $1" >&2
  exit 1
}

pkgs_dir=
out_dir=
repo_name=totaldrop
base_url=https://pkg.totaldrop.app/arch
gpg_key=
unsigned=0
no_repo_add=0

while [ $# -gt 0 ]; do
  case $1 in
  --pkgs)
    [ $# -ge 2 ] || usage
    pkgs_dir=$2; shift 2 ;;
  --out)
    [ $# -ge 2 ] || usage
    out_dir=$2; shift 2 ;;
  --repo-name)
    [ $# -ge 2 ] || usage
    repo_name=$2; shift 2 ;;
  --base-url)
    [ $# -ge 2 ] || usage
    base_url=$2; shift 2 ;;
  --gpg-key)
    [ $# -ge 2 ] || usage
    gpg_key=$2; shift 2 ;;
  --unsigned)
    unsigned=1; shift ;;
  --no-repo-add)
    no_repo_add=1; shift ;;
  -h|--help)
    usage ;;
  *)
    die "unknown option: $1" ;;
  esac
done

[ -n "$pkgs_dir" ] || die "--pkgs is required"
[ -n "$out_dir" ] || die "--out is required"
[ -d "$pkgs_dir" ] || die "--pkgs directory not found: $pkgs_dir"

if [ -n "$gpg_key" ] && [ "$unsigned" -eq 1 ]; then
  die "--gpg-key and --unsigned are mutually exclusive"
fi
if [ -z "$gpg_key" ] && [ "$unsigned" -eq 0 ]; then
  die "specify either --gpg-key <40-hex-fpr> or --unsigned"
fi
if [ -n "$gpg_key" ] && [ "$no_repo_add" -eq 1 ]; then
  die "--gpg-key cannot be combined with --no-repo-add"
fi

# Strict POSIX case token validation: requires leading ASCII alphanumeric
# (rejecting leading '-', '_', '.', newlines, control chars, '/') and rejects
# reserved pacman.conf section names (`options`, `local`).
case $repo_name in
""|[!A-Za-z0-9]*|*[!A-Za-z0-9._-]*)
  die "invalid --repo-name: must match ^[A-Za-z0-9][A-Za-z0-9._-]*$" ;;
options|local)
  die "invalid --repo-name: '$repo_name' is a reserved pacman section name" ;;
esac

# Guard leading-dash directory arguments before passing to rm/cp/repo-add.
case $pkgs_dir in -*) pkgs_dir="./$pkgs_dir" ;; esac
case $out_dir in -*) out_dir="./$out_dir" ;; esac
pkgs_dir=${pkgs_dir%/}
out_dir=${out_dir%/}
[ -n "$pkgs_dir" ] || pkgs_dir=/
[ -n "$out_dir" ] || out_dir=/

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

if [ "$no_repo_add" -eq 0 ]; then
  command -v repo-add >/dev/null 2>&1 || \
    die "repo-add is required (run on Arch Linux or inside totaldrop-build-arch, or pass --no-repo-add for staging-only mode)"
  command -v bsdtar >/dev/null 2>&1 || \
    die "bsdtar (libarchive) is required when repo-add is enabled to verify .PKGINFO architectures"
fi
if [ -n "$gpg_key" ]; then
  command -v gpg >/dev/null 2>&1 || die "gpg is required when --gpg-key is set"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Validate all candidate .pkg.tar.zst entries deterministically using C-locale
# shell globbing (never newline-delimited find/read, which embedded newlines
# could split). Reject dotfiles, unsafe chars, symlinks, and non-regular files.
found=0
for pkg_path in "$pkgs_dir"/*.pkg.tar.zst "$pkgs_dir"/.*.pkg.tar.zst; do
  [ -e "$pkg_path" ] || [ -L "$pkg_path" ] || continue
  found=1
  base=${pkg_path##*/}
  case $base in
  ""|.*|-*|*[!A-Za-z0-9._+~-]*) die "unsafe .pkg.tar.zst filename: $base" ;;
  esac
  if [ -L "$pkg_path" ] || [ ! -f "$pkg_path" ]; then
    die "refusing symlinked or non-regular package file: $base"
  fi
  case $base in
  ?*-?*-?*.pkg.tar.zst) ;;
  *) die "malformed Arch package filename (expected <name>-<ver>-[<rel>-]<arch>.pkg.tar.zst): $base" ;;
  esac
  stem=${base%.pkg.tar.zst}
  arch=${stem##*-}
  case $arch in
  x86_64|aarch64|armv7h|riscv64) ;;
  *) die "unsupported Arch architecture '$arch' in $base" ;;
  esac
  if [ "$no_repo_add" -eq 0 ]; then
    bsdtar -xOf "$pkg_path" .PKGINFO > "$tmp/pkginfo" 2>/dev/null || \
      die "failed to extract .PKGINFO from $base"
    arch_lines=$(grep -Ec '^arch[[:space:]]*=' "$tmp/pkginfo" || true)
    pkg_arch=$(sed -n 's/^arch = //p' "$tmp/pkginfo")
    [ "$arch_lines" = "1" ] && [ "$pkg_arch" = "$arch" ] || \
      die ".PKGINFO architecture '$pkg_arch' does not match filename architecture '$arch' for $base"
  fi
done
[ "$found" -eq 1 ] || die "no .pkg.tar.zst files found in $pkgs_dir"

# Reject overlapping input and output cleanup subtrees before any rm -rf.
mkdir -p -- "$out_dir"
abs_pkgs=$(realpath -- "$pkgs_dir")
abs_out=$(realpath -- "$out_dir")
if [ "$abs_pkgs" = "$abs_out" ]; then
  die "--pkgs directory ($pkgs_dir) must not be the same as --out ($out_dir)"
fi
case "$abs_out/" in
"$abs_pkgs/"*) die "--out directory ($out_dir) must not reside inside --pkgs ($pkgs_dir)" ;;
esac
for old_arch in x86_64 aarch64 armv7h riscv64; do
  case "$abs_pkgs/" in
  "$abs_out/$old_arch/"*) die "--pkgs directory ($pkgs_dir) must not reside inside output subtree $out_dir/$old_arch" ;;
  esac
done

# Reject symlinked architecture paths before deleting any output directory.
for old_arch in x86_64 aarch64 armv7h riscv64; do
  if [ -L "$out_dir/$old_arch" ]; then
    die "refusing symlinked output path: $out_dir/$old_arch"
  fi
done

# Clear known architecture subdirectories so stale packages never leak into the sync DB.
for old_arch in x86_64 aarch64 armv7h riscv64; do
  rm -rf -- "$out_dir/$old_arch"
done

atomic_install() {
  src=$1 dst=$2
  stage=$(mktemp "$(dirname -- "$dst")/.tmp.XXXXXX")
  cp -- "$src" "$stage"
  chmod 644 "$stage"
  mv -fT -- "$stage" "$dst"
}

arches=
staged_count=0
for pkg_path in "$pkgs_dir"/*.pkg.tar.zst; do
  [ -f "$pkg_path" ] && [ ! -L "$pkg_path" ] || continue
  base=${pkg_path##*/}
  stem=${base%.pkg.tar.zst}
  arch=${stem##*-}
  mkdir -p -- "$out_dir/$arch"
  staged="$out_dir/$arch/$base"
  cp -P -- "$pkg_path" "$staged"
  [ -f "$staged" ] && [ ! -L "$staged" ] || die "refusing symlinked or non-regular staged .pkg.tar.zst: $base"
  touch -d "@$SOURCE_DATE_EPOCH" -- "$staged"
  staged_count=$((staged_count + 1))
  case " $arches " in
  *" $arch "*) ;;
  *) arches="${arches:+$arches }$arch" ;;
  esac
done
[ "$staged_count" -ge 1 ] || die "no .pkg.tar.zst files were staged from $pkgs_dir"

arches=$(printf '%s\n' $arches | sort | tr '\n' ' ' | sed 's/ $//')

materialize_symlink() {
  link=$1
  if [ -L "$link" ]; then
    target=$(readlink -- "$link")
    case $target in
    ""|*/*|.*|-*) die "unsafe symlink target for $link: $target" ;;
    esac
    dir=$(dirname -- "$link")
    # Refuse chained symlinks or non-regular targets (never follow via cp -L).
    [ -f "$dir/$target" ] && [ ! -L "$dir/$target" ] || \
      die "symlink target is not a regular file for $link: $target"
    atomic_install "$dir/$target" "$link"
    touch -d "@$SOURCE_DATE_EPOCH" -- "$link"
  fi
}

for arch in $arches; do
  arch_dir="$out_dir/$arch"
  if [ -n "$gpg_key" ]; then
    # Detached-sign (unarmored binary) every staged package BEFORE repo-add
    # (embeds %PGPSIG% on legacy pacman 6.0 and provides the sidecar .sig
    # required by pacman 6.1+ / 7+).
    for pkg in "$arch_dir"/*.pkg.tar.zst; do
      [ -f "$pkg" ] && [ ! -L "$pkg" ] || continue
      gpg --batch --yes --no-armor --digest-algo SHA256 --local-user "$gpg_key" \
        --detach-sign --output "${pkg}.sig" -- "$pkg"
      touch -d "@$SOURCE_DATE_EPOCH" -- "${pkg}.sig"
    done
  fi
  if [ "$no_repo_add" -eq 0 ]; then
    db_file="$arch_dir/${repo_name}.db.tar.gz"
    if [ -n "$gpg_key" ]; then
      repo-add --sign --key "$gpg_key" "$db_file" "$arch_dir"/*.pkg.tar.zst >/dev/null
    else
      repo-add "$db_file" "$arch_dir"/*.pkg.tar.zst >/dev/null
    fi
    # Remove .old backup files created by repo-add if any.
    rm -f -- "$arch_dir"/*.old "$arch_dir"/*.old.sig
    # Materialize symlinks (totaldrop.db, totaldrop.files, and .sig) as regular
    # files so static HTTP / Cloudflare R2 / S3 mirrors serve them directly.
    for f in \
      "$arch_dir/${repo_name}.db" \
      "$arch_dir/${repo_name}.db.sig" \
      "$arch_dir/${repo_name}.files" \
      "$arch_dir/${repo_name}.files.sig"; do
      materialize_symlink "$f"
    done
    for f in \
      "$arch_dir/${repo_name}.db" \
      "$arch_dir/${repo_name}.db.tar.gz" \
      "$arch_dir/${repo_name}.files" \
      "$arch_dir/${repo_name}.files.tar.gz"; do
      [ -f "$f" ] && [ ! -L "$f" ] || die "expected regular repository file: $f"
      touch -d "@$SOURCE_DATE_EPOCH" -- "$f"
    done
    if [ -n "$gpg_key" ]; then
      for f in \
        "$arch_dir/${repo_name}.db.sig" \
        "$arch_dir/${repo_name}.db.tar.gz.sig" \
        "$arch_dir/${repo_name}.files.sig" \
        "$arch_dir/${repo_name}.files.tar.gz.sig"; do
        [ -f "$f" ] && [ ! -L "$f" ] || die "expected regular repository signature file: $f"
        touch -d "@$SOURCE_DATE_EPOCH" -- "$f"
      done
    fi
  fi
done

if [ -n "$gpg_key" ]; then
  gpg --batch --yes --export-options export-minimal --armor --export -- "$gpg_key" \
    > "$tmp/totaldrop-arch.asc"
  [ -s "$tmp/totaldrop-arch.asc" ] || die "exported empty Arch GPG key for $gpg_key"
  atomic_install "$tmp/totaldrop-arch.asc" "$out_dir/totaldrop-arch.asc"
  touch -d "@$SOURCE_DATE_EPOCH" -- "$out_dir/totaldrop-arch.asc"
  conf_notice=""
else
  rm -f -- "$out_dir/totaldrop-arch.asc"
  conf_notice="# NOTE: staged with --unsigned (dry-run/test); sign with --gpg-key before publishing.
"
fi

printf '%s' "$conf_notice" > "$tmp/totaldrop-pacman.conf"
cat >> "$tmp/totaldrop-pacman.conf" <<EOF
[$repo_name]
SigLevel = Required DatabaseRequired
Server = $base_url/\$arch
EOF
atomic_install "$tmp/totaldrop-pacman.conf" "$out_dir/totaldrop-pacman.conf"
touch -d "@$SOURCE_DATE_EPOCH" -- "$out_dir/totaldrop-pacman.conf"

echo "built Arch pacman repository in $out_dir (repo=$repo_name, arches=$arches)"
