#!/bin/sh
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later

# Unit tests for Linux store & repository staging scripts under
# packaging-common/stores/ (#789).
#
#   dash packaging-common/stores/test-stores.sh
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
tmp=$(mktemp -d)
gnupg_tmp=$(mktemp -d /tmp/td-gpg-XXXXXX)
chmod 700 "$gnupg_tmp"
trap 'rm -rf "$tmp" "$gnupg_tmp"' EXIT
failed=0

ver=$(sed -n 's/^version = "\(.*\)"/\1/p' "$root/ui-qt6-wayland/Cargo.toml" | head -n 1)
cli_ver=$(awk '/^\[workspace\.package\][[:space:]]*$/{in_wp=1;next} /^\[/{in_wp=0} in_wp && /^version[[:space:]]*=[[:space:]]*"/{sub(/^version[[:space:]]*=[[:space:]]*"/,"");sub(/".*/,"");print;exit}' "$root/Cargo.toml")
src_sha256=1111111111111111111111111111111111111111111111111111111111111111
src_sha512=22222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222

pass_msg() { echo "ok   $1"; }
fail_msg() { echo "FAIL $1: $2"; failed=1; }

expect_fail() {
  name=$1 script=$2 msg=$3
  shift 3
  if sh "$script" "$@" > "$tmp/out" 2>&1; then
    fail_msg "$name" "unexpectedly passed"
    sed 's/^/     /' "$tmp/out"
  elif grep -qF -- "$msg" "$tmp/out"; then
    pass_msg "$name"
  else
    fail_msg "$name" "expected error containing \"$msg\""
    sed 's/^/     /' "$tmp/out"
  fi
}

# --- 1. Flathub staging ---
fh_out="$tmp/flathub"
if sh "$here/prepare-flathub.sh" --tag "linux-v$ver" --source-sha256 "$src_sha256" --out "$fh_out" > "$tmp/out" 2>&1; then
  if grep -qF "url: https://github.com/totaldrop-app/totaldrop-linux/archive/refs/tags/linux-v$ver.tar.gz" "$fh_out/app.totaldrop.TotalDrop.yml" &&
     grep -qF "sha256: $src_sha256" "$fh_out/app.totaldrop.TotalDrop.yml" &&
     ! grep -qE '^[[:space:]]*- type: dir([[:space:]]|$)' "$fh_out/app.totaldrop.TotalDrop.yml" &&
     ! grep -qE '^[[:space:]]*(skip:|- \.git)([[:space:]]|$)' "$fh_out/app.totaldrop.TotalDrop.yml" &&
     grep -qF '"only-arches"' "$fh_out/flathub.json" &&
     [ -s "$fh_out/cargo-sources.json" ] &&
     [ -s "$fh_out/lint-exceptions.json" ] &&
     [ -s "$fh_out/SUBMISSION_CHECKLIST.md" ]; then
    pass_msg "prepare-flathub.sh generates valid YAML manifest without leftover skip entries"
  else
    fail_msg "prepare-flathub.sh" "unexpected output files or leftover skip entries"
  fi
else
  fail_msg "prepare-flathub.sh" "command failed"
  sed 's/^/     /' "$tmp/out"
fi

if command -v ruby >/dev/null 2>&1; then
  if ruby -ryaml -e 'd = YAML.safe_load(File.read(ARGV[0])); raise "bad modules" unless d["modules"].is_a?(Array)' "$fh_out/app.totaldrop.TotalDrop.yml"; then
    pass_msg "prepare-flathub.sh YAML parses cleanly with ruby Psych"
  else
    fail_msg "prepare-flathub.sh YAML parse" "ruby YAML.safe_load failed"
  fi
fi

expect_fail "prepare-flathub rejects bad tag prefix" "$here/prepare-flathub.sh" "must start with 'linux-v'" \
  --tag "v$ver" --source-sha256 "$src_sha256" --out "$tmp/fh-bad1" --skip-cargo-sources
expect_fail "prepare-flathub rejects version mismatch" "$here/prepare-flathub.sh" "version mismatch" \
  --tag "linux-v9.9.9" --source-sha256 "$src_sha256" --out "$tmp/fh-bad-ver" --skip-cargo-sources
expect_fail "prepare-flathub rejects bad sha256" "$here/prepare-flathub.sh" "64 lowercase hex" \
  --tag "linux-v$ver" --source-sha256 "SKIP" --out "$tmp/fh-bad2" --skip-cargo-sources

# --- 2. Homebrew / Linuxbrew tap staging ---
cat > "$tmp/cli.sums" <<EOF
aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  totaldrop-cli-$cli_ver-x86_64.tar.gz
bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb  totaldrop-cli-$cli_ver-arm64.tar.gz
cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc  totaldrop-cli-$cli_ver-universal-apple-darwin.tar.gz
EOF
hb_out="$tmp/homebrew"
if sh "$here/prepare-homebrew.sh" --tag "cli-v$cli_ver" --sha256sums "$tmp/cli.sums" --out "$hb_out" > "$tmp/out" 2>&1; then
  f="$hb_out/Formula/totaldrop-cli.rb"
  if grep -qF 'class TotaldropCli < Formula' "$f" &&
     grep -qF "version \"$cli_ver\"" "$f" &&
     grep -qF "https://github.com/totaldrop-app/totaldrop-cli-bsd/releases/download/cli-v$cli_ver/" "$f" &&
     grep -qF "totaldrop-cli-$cli_ver-x86_64.tar.gz" "$f" &&
     grep -qF "totaldrop-cli-$cli_ver-arm64.tar.gz" "$f" &&
     grep -qF 'sha256 "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"' "$f" &&
     grep -qF 'sha256 "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"' "$f" &&
     grep -qF 'sha256 "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"' "$f"; then
    pass_msg "prepare-homebrew.sh writes Linux + macOS formula pointing to totaldrop-cli-bsd with pinned SHA-256"
  else
    fail_msg "prepare-homebrew.sh" "unexpected formula contents"
    sed 's/^/     /' "$f"
  fi
else
  fail_msg "prepare-homebrew.sh" "command failed"
  sed 's/^/     /' "$tmp/out"
fi

expect_fail "prepare-homebrew rejects linux-v tag" "$here/prepare-homebrew.sh" "must start with 'cli-v'" \
  --tag "linux-v$ver" --sha256sums "$tmp/cli.sums" --out "$tmp/hb-bad1"
expect_fail "prepare-homebrew rejects Cargo.toml version mismatch" "$here/prepare-homebrew.sh" "version mismatch" \
  --tag "cli-v9.9.9" --sha256sums "$tmp/cli.sums" --out "$tmp/hb-bad-ver"
expect_fail "prepare-homebrew rejects invalid --repo" "$here/prepare-homebrew.sh" "invalid --repo" \
  --tag "cli-v$cli_ver" --repo "../evil" --sha256sums "$tmp/cli.sums" --out "$tmp/hb-bad-repo"
printf "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  totaldrop-cli-${cli_ver}-x86_64.tar.gz\n" > "$tmp/cli-missing-arm.sums"
expect_fail "prepare-homebrew requires arm64 linux archive" "$here/prepare-homebrew.sh" "totaldrop-cli-${cli_ver}-arm64.tar.gz" \
  --tag "cli-v$cli_ver" --sha256sums "$tmp/cli-missing-arm.sums" --out "$tmp/hb-bad2"

# --- 3. Self-hosted signed multi-arch APT repository ---
if command -v dpkg-deb >/dev/null 2>&1; then
  mkdir -p "$tmp/debs"
  for arch in amd64 arm64; do
    d="$tmp/deb-src-$arch"
    mkdir -p "$d/DEBIAN" "$d/usr/bin"
    printf '#!/bin/sh\necho totaldrop\n' > "$d/usr/bin/totaldrop"
    chmod 755 "$d/usr/bin/totaldrop"
    cat > "$d/DEBIAN/control" <<EOF
Package: totaldrop
Version: 0.3.0~beta.6-1
Section: net
Priority: optional
Architecture: $arch
Maintainer: TotalDrop <hello@totaldrop.app>
Description: Send files straight to another device
EOF
    dpkg-deb --build "$d" "$tmp/debs/totaldrop_${ver}-1_${arch}.deb" >/dev/null
  done

  apt_out="$tmp/apt-unsigned"
  if SOURCE_DATE_EPOCH=1700000000 sh "$here/build-apt-repo.sh" \
    --debs "$tmp/debs" --out "$apt_out" --unsigned > "$tmp/out" 2>&1; then
    if [ -s "$apt_out/dists/stable/Release" ] &&
       grep -qF "Architectures: amd64 arm64" "$apt_out/dists/stable/Release" &&
       grep -qF "main/binary-amd64/Packages.gz" "$apt_out/dists/stable/Release" &&
       grep -qF "main/binary-arm64/Packages.gz" "$apt_out/dists/stable/Release" &&
       grep -qF "Signed-By: /usr/share/keyrings/totaldrop-archive-keyring.gpg" "$apt_out/totaldrop.sources"; then
      pass_msg "build-apt-repo.sh builds deterministic multi-arch APT repository"
    else
      fail_msg "build-apt-repo.sh (unsigned)" "missing expected Release/sources fields"
    fi
  else
    fail_msg "build-apt-repo.sh (unsigned)" "command failed"
    sed 's/^/     /' "$tmp/out"
  fi

  # Real GPG signing + signature verification with an isolated ephemeral keyring.
  # Use a short directory under /tmp so long $TMPDIR values never hit Linux's
  # 108-byte AF_UNIX sun_path limit for gpg-agent's S.gpg-agent socket.
  if command -v gpg >/dev/null 2>&1; then
    gnupg_home="$gnupg_tmp/apt"
    mkdir -p "$gnupg_home"
    chmod 700 "$gnupg_home"
    if ! GNUPGHOME="$gnupg_home" gpg --batch --passphrase '' --quick-generate-key \
      "TotalDrop Test <test@totaldrop.app>" ed25519 sign 1d > "$tmp/gpg-out" 2>&1; then
      fail_msg "gpg ephemeral key generation" "gpg --quick-generate-key failed"
      sed 's/^/     /' "$tmp/gpg-out"
    else
      fpr=$(GNUPGHOME="$gnupg_home" gpg --with-colons --list-secret-keys | awk -F: '$1=="fpr"{print $10; exit}')
      apt_signed="$tmp/apt-signed"
      if GNUPGHOME="$gnupg_home" SOURCE_DATE_EPOCH=1700000000 sh "$here/build-apt-repo.sh" \
        --debs "$tmp/debs" --out "$apt_signed" --gpg-key "$fpr" > "$tmp/out" 2>&1 &&
        GNUPGHOME="$gnupg_home" gpg --batch --verify "$apt_signed/dists/stable/Release.gpg" "$apt_signed/dists/stable/Release" >/dev/null 2>&1 &&
        GNUPGHOME="$gnupg_home" gpg --batch --verify "$apt_signed/dists/stable/InRelease" >/dev/null 2>&1 &&
        [ -s "$apt_signed/totaldrop-archive-keyring.gpg" ]; then
        pass_msg "build-apt-repo.sh signs Release.gpg, InRelease, and exports minimal keyring"
      else
        fail_msg "build-apt-repo.sh (signed)" "GPG signing or verification failed"
        sed 's/^/     /' "$tmp/out"
      fi
    fi
  fi

  # Symlinked .deb input must be rejected fail-closed.
  mkdir -p "$tmp/debs-sym"
  ln -s "$tmp/debs/totaldrop_${ver}-1_amd64.deb" "$tmp/debs-sym/totaldrop_${ver}-1_amd64.deb"
  expect_fail "build-apt-repo rejects symlinked .deb input" "$here/build-apt-repo.sh" "symlinked or non-regular" \
    --debs "$tmp/debs-sym" --out "$tmp/apt-bad-sym" --unsigned

  # Security regression tests (P0-3, P1-2): multiline header injection, .. traversal, bad --gpg-key, CR in URL.
  expect_fail "build-apt-repo rejects .. path traversal in --suite" "$here/build-apt-repo.sh" "invalid --suite" \
    --debs "$tmp/debs" --out "$tmp/apt-bad-trav1" --suite ".." --unsigned
  expect_fail "build-apt-repo rejects .. path traversal in --component" "$here/build-apt-repo.sh" "invalid --component" \
    --debs "$tmp/debs" --out "$tmp/apt-bad-trav2" --component ".." --unsigned
  expect_fail "build-apt-repo rejects flag-like --component -delete" "$here/build-apt-repo.sh" "invalid --component" \
    --debs "$tmp/debs" --out "$tmp/apt-bad-flag1" --component "-delete" --unsigned
  expect_fail "build-apt-repo rejects flag-like --suite -bad" "$here/build-apt-repo.sh" "invalid --suite" \
    --debs "$tmp/debs" --out "$tmp/apt-bad-flag2" --suite "-bad" --unsigned
  expect_fail "build-apt-repo rejects leading underscore --origin _bad" "$here/build-apt-repo.sh" "invalid --origin" \
    --debs "$tmp/debs" --out "$tmp/apt-bad-flag3" --origin "_bad" --unsigned
  mkdir -p "$tmp/debs-dash"
  cp "$tmp/debs/totaldrop_${ver}-1_amd64.deb" "$tmp/debs-dash/-evil.deb"
  expect_fail "build-apt-repo rejects leading-dash .deb filename" "$here/build-apt-repo.sh" "unsafe .deb filename" \
    --debs "$tmp/debs-dash" --out "$tmp/apt-bad-dashdeb" --unsigned
  nl_origin=$(printf 'TotalDrop\nInjected: yes')
  expect_fail "build-apt-repo rejects multiline header injection in --origin" "$here/build-apt-repo.sh" "invalid --origin" \
    --debs "$tmp/debs" --out "$tmp/apt-bad-nl" --origin "$nl_origin" --unsigned
  expect_fail "build-apt-repo rejects option-like --gpg-key" "$here/build-apt-repo.sh" "40-hex OpenPGP fingerprint" \
    --debs "$tmp/debs" --out "$tmp/apt-bad-gpg" --gpg-key "--export-secret-keys"
  cr_url=$(printf 'https://pkg.totaldrop.app/apt\rInjected')
  expect_fail "build-apt-repo rejects CR control char in --base-url" "$here/build-apt-repo.sh" "unsafe or control character" \
    --debs "$tmp/debs" --out "$tmp/apt-bad-cr" --base-url "$cr_url" --unsigned
  expect_fail "build-apt-repo rejects http:// base-url" "$here/build-apt-repo.sh" "must use https://" \
    --debs "$tmp/debs" --out "$tmp/apt-bad1" --base-url "http://pkg.totaldrop.app/apt" --unsigned
  expect_fail "build-apt-repo requires gpg-key or unsigned" "$here/build-apt-repo.sh" "specify either" \
    --debs "$tmp/debs" --out "$tmp/apt-bad2"
  expect_fail "build-apt-repo rejects overlapping --debs inside output pool" "$here/build-apt-repo.sh" "must not reside inside output pool" \
    --debs "$apt_out/pool/stable/main/t/totaldrop" --out "$apt_out" --unsigned
  mkdir -p "$tmp/debs-corrupt"
  printf 'not-a-deb' > "$tmp/debs-corrupt/totaldrop_0.3.0_amd64.deb"
  expect_fail "build-apt-repo rejects corrupt .deb without wiping existing output" "$here/build-apt-repo.sh" "unsupported Debian architecture" \
    --debs "$tmp/debs-corrupt" --out "$apt_out" --unsigned
  [ -s "$apt_out/dists/stable/Release" ] || fail_msg "build-apt-repo corrupt .deb" "wiped previous Release file"
  mkdir -p "$tmp/apt-stage/stable/main/t/totaldrop" "$tmp/apt-sym-out"
  cp "$tmp/debs/totaldrop_${ver}-1_amd64.deb" "$tmp/apt-stage/stable/main/t/totaldrop/"
  ln -s "$tmp/apt-stage" "$tmp/apt-sym-out/pool"
  expect_fail "build-apt-repo rejects symlinked output pool parent without deleting inputs" "$here/build-apt-repo.sh" "refusing symlinked output path" \
    --debs "$tmp/apt-stage/stable/main/t/totaldrop" --out "$tmp/apt-sym-out" --unsigned
  [ -f "$tmp/apt-stage/stable/main/t/totaldrop/totaldrop_${ver}-1_amd64.deb" ] || \
    fail_msg "build-apt-repo symlinked pool" "deleted input .deb file"
  mkdir -p "$tmp/apt-incoming-out/pool/incoming"
  cp "$tmp/debs/totaldrop_${ver}-1_amd64.deb" "$tmp/apt-incoming-out/pool/incoming/"
  if SOURCE_DATE_EPOCH=1700000000 sh "$here/build-apt-repo.sh" \
    --debs "$tmp/apt-incoming-out/pool/incoming" --out "$tmp/apt-incoming-out" --unsigned > "$tmp/out" 2>&1 &&
     [ -f "$tmp/apt-incoming-out/pool/stable/main/t/totaldrop/totaldrop_${ver}-1_amd64.deb" ] &&
     [ -f "$tmp/apt-incoming-out/pool/incoming/totaldrop_${ver}-1_amd64.deb" ]; then
    pass_msg "build-apt-repo.sh accepts --debs out/pool/incoming outside cleanup targets"
  else
    fail_msg "build-apt-repo.sh out/pool/incoming" "unexpectedly rejected input outside cleanup targets"
    sed 's/^/     /' "$tmp/out"
  fi
  apt_multi="$tmp/apt-multi"
  if SOURCE_DATE_EPOCH=1700000000 sh "$here/build-apt-repo.sh" \
    --debs "$tmp/debs" --out "$apt_multi" --suite stable --unsigned > "$tmp/out" 2>&1 &&
     SOURCE_DATE_EPOCH=1700000000 sh "$here/build-apt-repo.sh" \
    --debs "$tmp/debs" --out "$apt_multi" --suite beta --unsigned > "$tmp/out" 2>&1 &&
     [ -s "$apt_multi/dists/stable/Release" ] &&
     [ -f "$apt_multi/pool/stable/main/t/totaldrop/totaldrop_${ver}-1_amd64.deb" ] &&
     [ -s "$apt_multi/dists/beta/Release" ] &&
     [ -f "$apt_multi/pool/beta/main/t/totaldrop/totaldrop_${ver}-1_amd64.deb" ]; then
    pass_msg "build-apt-repo.sh preserves stable suite and pool when building beta"
  else
    fail_msg "build-apt-repo.sh multi-suite" "building beta did not preserve stable suite/pool"
    sed 's/^/     /' "$tmp/out"
  fi
fi

# --- 4. Self-hosted multi-arch RPM repository ---
mkdir -p "$tmp/rpms"
: > "$tmp/rpms/totaldrop-${ver}-1.x86_64.rpm"
: > "$tmp/rpms/totaldrop-${ver}-1.aarch64.rpm"
rpm_out="$tmp/rpm-fedora"
if SOURCE_DATE_EPOCH=1700000000 sh "$here/build-rpm-repo.sh" \
  --rpms "$tmp/rpms" --distro fedora --out "$rpm_out" --unsigned --no-createrepo > "$tmp/out" 2>&1; then
  if [ -f "$rpm_out/fedora/x86_64/totaldrop-${ver}-1.x86_64.rpm" ] &&
     [ -f "$rpm_out/fedora/aarch64/totaldrop-${ver}-1.aarch64.rpm" ] &&
     grep -qF "# NOTE: staged with --unsigned" "$rpm_out/totaldrop-fedora.repo" &&
     grep -qxF "gpgcheck=1" "$rpm_out/totaldrop-fedora.repo" &&
     grep -qxF "repo_gpgcheck=1" "$rpm_out/totaldrop-fedora.repo"; then
    pass_msg "build-rpm-repo.sh stages multi-arch Fedora repo and hardened .repo config"
  else
    fail_msg "build-rpm-repo.sh (fedora)" "missing expected files or gpgcheck flags"
  fi
else
  fail_msg "build-rpm-repo.sh (fedora)" "command failed"
  sed 's/^/     /' "$tmp/out"
fi

rpm_suse="$tmp/rpm-opensuse"
if SOURCE_DATE_EPOCH=1700000000 sh "$here/build-rpm-repo.sh" \
  --rpms "$tmp/rpms" --distro opensuse --out "$rpm_suse" --unsigned --no-createrepo > "$tmp/out" 2>&1 &&
   grep -qxF "autorefresh=1" "$rpm_suse/totaldrop-opensuse.repo"; then
  pass_msg "build-rpm-repo.sh stages multi-arch openSUSE repo config"
else
  fail_msg "build-rpm-repo.sh (opensuse)" "failed"
fi

expect_fail "build-rpm-repo rejects --gpg-key with --no-createrepo" "$here/build-rpm-repo.sh" "cannot be combined" \
  --rpms "$tmp/rpms" --distro fedora --out "$tmp/rpm-bad-combo" \
  --gpg-key "0123456789ABCDEF0123456789ABCDEF01234567" --no-createrepo
expect_fail "build-rpm-repo rejects invalid --gpg-key" "$here/build-rpm-repo.sh" "40-hex OpenPGP fingerprint" \
  --rpms "$tmp/rpms" --distro fedora --out "$tmp/rpm-bad-gpg" --gpg-key "-bad"
mkdir -p "$tmp/rpms-dash"
: > "$tmp/rpms-dash/-evil.x86_64.rpm"
expect_fail "build-rpm-repo rejects leading-dash .rpm filename" "$here/build-rpm-repo.sh" "unsafe .rpm filename" \
  --rpms "$tmp/rpms-dash" --distro fedora --out "$tmp/rpm-bad-dash" --unsigned --no-createrepo
mkdir -p "$tmp/rpms-dotless"
: > "$tmp/rpms-dotless/x86_64.rpm"
expect_fail "build-rpm-repo rejects dotless x86_64.rpm filename" "$here/build-rpm-repo.sh" "malformed .rpm filename" \
  --rpms "$tmp/rpms-dotless" --distro fedora --out "$tmp/rpm-bad-dotless" --unsigned --no-createrepo
expect_fail "build-rpm-repo rejects unknown distro" "$here/build-rpm-repo.sh" "unsupported --distro" \
  --rpms "$tmp/rpms" --distro gentoo --out "$tmp/rpm-bad1" --unsigned --no-createrepo
expect_fail "build-rpm-repo rejects http:// base-url" "$here/build-rpm-repo.sh" "must use https://" \
  --rpms "$tmp/rpms" --distro fedora --out "$tmp/rpm-bad2" --base-url "http://example.com" --unsigned --no-createrepo
mkdir -p "$tmp/rpms-noarch"
: > "$tmp/rpms-noarch/totaldrop-${ver}-1.noarch.rpm"
expect_fail "build-rpm-repo rejects unreachable noarch RPM" "$here/build-rpm-repo.sh" "unsupported RPM architecture" \
  --rpms "$tmp/rpms-noarch" --distro fedora --out "$tmp/rpm-bad-noarch" --unsigned --no-createrepo

# Signed RPM 6 / --delsign / --checksig / --set-timestamp-to-revision integration test with stubs
if command -v gpg >/dev/null 2>&1; then
  rpm_stub="$tmp/rpm-stub-bin"
  mkdir -p "$rpm_stub"
  rpm_log="$tmp/rpm-stub.log"
  : > "$rpm_log"
  cat > "$rpm_stub/rpm" <<EOF
#!/bin/sh
set -eu
echo "rpm \$*" >> "$rpm_log"
case " \$* " in
  *" -qp "*)
    pkg=""
    for a in "\$@"; do pkg="\$a"; done
    base=\${pkg##*/}
    stem=\${base%.rpm}
    echo "\${stem##*.}"
    ;;
  *" --import "*)
    exit 0
    ;;
  *" --checksig "*)
    pkg=""
    for a in "\$@"; do pkg="\$a"; done
    echo "\$pkg: digests signatures OK"
    ;;
  *)
    exit 1
    ;;
esac
EOF
  cat > "$rpm_stub/rpmsign" <<EOF
#!/bin/sh
set -eu
echo "rpmsign \$*" >> "$rpm_log"
case " \$* " in
  *" __gpg_sign_cmd "*)
    echo "stub rpmsign: forbidden RPM 6 breaking __gpg_sign_cmd override" >&2
    exit 1
    ;;
esac
exit 0
EOF
  cat > "$rpm_stub/createrepo_c" <<EOF
#!/bin/sh
set -eu
echo "createrepo_c \$*" >> "$rpm_log"
case " \$* " in
  *" --set-timestamp-to-revision "*) ;;
  *)
    echo "stub createrepo_c: missing --set-timestamp-to-revision" >&2
    exit 1
    ;;
esac
arch_dir=""
for a in "\$@"; do arch_dir="\$a"; done
mkdir -p "\$arch_dir/repodata"
printf '<repomd/>\n' > "\$arch_dir/repodata/repomd.xml"
EOF
  chmod +x "$rpm_stub/rpm" "$rpm_stub/rpmsign" "$rpm_stub/createrepo_c"

  rpm_gnupg="$gnupg_tmp/rpm"
  mkdir -p "$rpm_gnupg"
  chmod 700 "$rpm_gnupg"
  if GNUPGHOME="$rpm_gnupg" gpg --batch --passphrase '' \
       --quick-generate-key "RPM Test <rpm@example.invalid>" ed25519 sign 1d >/dev/null 2>&1; then
    rpm_fpr=$(GNUPGHOME="$rpm_gnupg" gpg --with-colons --list-secret-keys | awk -F: '$1=="fpr"{print $10; exit}')
    rpm_signed="$tmp/rpm-signed"
    if PATH="$rpm_stub:$PATH" GNUPGHOME="$rpm_gnupg" SOURCE_DATE_EPOCH=1700000000 \
       sh "$here/build-rpm-repo.sh" --rpms "$tmp/rpms" --distro fedora \
         --out "$rpm_signed" --gpg-key "$rpm_fpr" > "$tmp/out" 2>&1 &&
       grep -qF "rpmsign --delsign" "$rpm_log" &&
       grep -qF "_openpgp_sign_id" "$rpm_log" &&
       grep -qF "_gpg_sign_cmd_extra_args" "$rpm_log" &&
       grep -qF -- "--checksig" "$rpm_log" &&
       grep -qF -- "--set-timestamp-to-revision" "$rpm_log" &&
       [ -s "$rpm_signed/RPM-GPG-KEY-totaldrop" ] &&
       GNUPGHOME="$rpm_gnupg" gpg --batch --verify "$rpm_signed/fedora/x86_64/repodata/repomd.xml.asc" "$rpm_signed/fedora/x86_64/repodata/repomd.xml" >/dev/null 2>&1; then
      pass_msg "build-rpm-repo.sh runs --delsign, RPM 6 _openpgp_sign_id/_gpg_sign_cmd_extra_args, --checksig, and --set-timestamp-to-revision"
    else
      fail_msg "build-rpm-repo.sh signed integration" "failed"
      sed 's/^/     /' "$tmp/out"
    fi
    if SOURCE_DATE_EPOCH=1700000000 sh "$here/build-rpm-repo.sh" \
       --rpms "$tmp/rpms" --distro opensuse --out "$rpm_signed" --unsigned --no-createrepo > "$tmp/out" 2>&1 &&
       [ -s "$rpm_signed/RPM-GPG-KEY-totaldrop" ]; then
      pass_msg "build-rpm-repo.sh unsigned opensuse preserves shared RPM-GPG-KEY-totaldrop for signed fedora"
    else
      fail_msg "build-rpm-repo.sh shared key preservation" "removed RPM-GPG-KEY-totaldrop needed by signed fedora"
      sed 's/^/     /' "$tmp/out"
    fi
    # Sign opensuse with key A, then verify rebuilding fedora with key B fails
    # BEFORE deleting or re-signing the existing fedora repository.
    if PATH="$rpm_stub:$PATH" GNUPGHOME="$rpm_gnupg" SOURCE_DATE_EPOCH=1700000000 \
       sh "$here/build-rpm-repo.sh" --rpms "$tmp/rpms" --distro opensuse \
         --out "$rpm_signed" --gpg-key "$rpm_fpr" > "$tmp/out" 2>&1; then
      rpm_gnupg2="$gnupg_tmp/rpm2"
      mkdir -p "$rpm_gnupg2"
      chmod 700 "$rpm_gnupg2"
      if GNUPGHOME="$rpm_gnupg2" gpg --batch --passphrase '' \
           --quick-generate-key "RPM Test 2 <rpm2@example.invalid>" ed25519 sign 1d >/dev/null 2>&1; then
        rpm_fpr2=$(GNUPGHOME="$rpm_gnupg2" gpg --with-colons --list-secret-keys | awk -F: '$1=="fpr"{print $10; exit}')
        if PATH="$rpm_stub:$PATH" GNUPGHOME="$rpm_gnupg2" SOURCE_DATE_EPOCH=1700000000 \
           sh "$here/build-rpm-repo.sh" --rpms "$tmp/rpms" --distro fedora \
             --out "$rpm_signed" --gpg-key "$rpm_fpr2" > "$tmp/out" 2>&1; then
          fail_msg "build-rpm-repo.sh shared key mismatch" "unexpectedly succeeded with mismatched key B"
        elif grep -qF "refusing to overwrite shared RPM-GPG-KEY-totaldrop" "$tmp/out" &&
             GNUPGHOME="$rpm_gnupg" gpg --batch --verify "$rpm_signed/fedora/x86_64/repodata/repomd.xml.asc" "$rpm_signed/fedora/x86_64/repodata/repomd.xml" >/dev/null 2>&1; then
          pass_msg "build-rpm-repo.sh rejects mismatched shared GPG key before replacing fedora output"
        else
          fail_msg "build-rpm-repo.sh shared key mismatch" "did not fail cleanly or wiped/re-signed fedora"
          sed 's/^/     /' "$tmp/out"
        fi
      else
        fail_msg "build-rpm-repo.sh second gpg keygen" "gpg --quick-generate-key failed"
      fi
    else
      fail_msg "build-rpm-repo.sh signed opensuse setup" "failed"
      sed 's/^/     /' "$tmp/out"
    fi
  fi
fi
expect_fail "build-rpm-repo rejects overlapping --rpms inside output subtree" "$here/build-rpm-repo.sh" "must not reside inside output subtree" \
  --rpms "$rpm_out/fedora/x86_64" --distro fedora --out "$rpm_out" --unsigned --no-createrepo

# --- 4b. Self-hosted multi-arch Arch Linux pacman repository ---
mkdir -p "$tmp/archpkgs"
printf 'arch = x86_64\n' > "$tmp/archpkgs/totaldrop-0.3.0_beta.7-1-x86_64.pkg.tar.zst"
printf 'arch = aarch64\n' > "$tmp/archpkgs/totaldrop-0.3.0_beta.7-1-aarch64.pkg.tar.zst"
arch_out="$tmp/arch-repo"
mkdir -p "$arch_out/armv7h"
printf 'stale-key\n' > "$arch_out/totaldrop-arch.asc"
: > "$arch_out/armv7h/totaldrop-0.1.0-1-armv7h.pkg.tar.zst"
printf 'keep-me\n' > "$tmp/pacman-sentinel"
ln -s "$tmp/pacman-sentinel" "$arch_out/totaldrop-pacman.conf"
if SOURCE_DATE_EPOCH=1700000000 sh "$here/build-arch-repo.sh" \
  --pkgs "$tmp/archpkgs" --out "$arch_out" --unsigned --no-repo-add > "$tmp/out" 2>&1; then
  if [ -f "$arch_out/x86_64/totaldrop-0.3.0_beta.7-1-x86_64.pkg.tar.zst" ] &&
     [ -f "$arch_out/aarch64/totaldrop-0.3.0_beta.7-1-aarch64.pkg.tar.zst" ] &&
     [ ! -e "$arch_out/armv7h" ] &&
     [ ! -e "$arch_out/totaldrop-arch.asc" ] &&
     [ ! -L "$arch_out/totaldrop-pacman.conf" ] &&
     [ "$(cat "$tmp/pacman-sentinel")" = "keep-me" ] &&
     grep -qF "# NOTE: staged with --unsigned" "$arch_out/totaldrop-pacman.conf" &&
     grep -qxF "[totaldrop]" "$arch_out/totaldrop-pacman.conf" &&
     grep -qxF "SigLevel = Required DatabaseRequired" "$arch_out/totaldrop-pacman.conf" &&
     grep -qxF 'Server = https://pkg.totaldrop.app/arch/$arch' "$arch_out/totaldrop-pacman.conf"; then
    pass_msg "build-arch-repo.sh stages multi-arch Arch pacman repo, wipes stale arch/key, avoids symlink clobber"
  else
    fail_msg "build-arch-repo.sh" "missing expected files, stale data remained, or symlink clobbered"
  fi
else
  fail_msg "build-arch-repo.sh" "command failed"
  sed 's/^/     /' "$tmp/out"
fi

# Full signed repo-add / bsdtar / materialize_symlink integration test using
# real gpg (with `armor` forced in gpg.conf to verify `--no-armor`) and stub
# Arch helpers so CI runners without pacman still cover the full signed path.
if command -v gpg >/dev/null 2>&1; then
  arch_stub="$tmp/arch-stub-bin"
  mkdir -p "$arch_stub"
  cat > "$arch_stub/bsdtar" <<'EOF'
#!/bin/sh
set -eu
[ "$1" = "-xOf" ] || exit 2
[ "$3" = ".PKGINFO" ] || exit 2
grep -q '^MISSING_PKGINFO$' "$2" && exit 1
cat -- "$2"
EOF
  cat > "$arch_stub/repo-add" <<'EOF'
#!/bin/sh
set -eu
sign=0
key=
while [ $# -gt 0 ]; do
  case $1 in
  --sign) sign=1; shift ;;
  --key) key=$2; shift 2 ;;
  *) break ;;
  esac
done
db_tar=$1
shift
dir=$(dirname -- "$db_tar")
base=$(basename -- "$db_tar" .db.tar.gz)
for pkg in "$@"; do
  if [ "$sign" -eq 1 ]; then
    [ -f "${pkg}.sig" ] || { echo "stub repo-add: missing pre-signed ${pkg}.sig" >&2; exit 1; }
    if grep -qF "BEGIN PGP" "${pkg}.sig" 2>/dev/null; then
      echo "stub repo-add: ${pkg}.sig must be binary (unarmored)" >&2
      exit 1
    fi
  fi
done
printf 'db-payload\n' > "$db_tar"
printf 'files-payload\n' > "$dir/${base}.files.tar.gz"
: > "$dir/${base}.db.tar.gz.old"
: > "$dir/${base}.db.tar.gz.old.sig"
ln -sf "${base}.db.tar.gz" "$dir/${base}.db"
ln -sf "${base}.files.tar.gz" "$dir/${base}.files"
if [ "$sign" -eq 1 ]; then
  gpg --batch --yes --no-armor --digest-algo SHA256 --local-user "$key" \
    --detach-sign --output "${db_tar}.sig" -- "$db_tar"
  gpg --batch --yes --no-armor --digest-algo SHA256 --local-user "$key" \
    --detach-sign --output "$dir/${base}.files.tar.gz.sig" -- "$dir/${base}.files.tar.gz"
  ln -sf "${base}.db.tar.gz.sig" "$dir/${base}.db.sig"
  ln -sf "${base}.files.tar.gz.sig" "$dir/${base}.files.sig"
fi
EOF
  chmod +x "$arch_stub/bsdtar" "$arch_stub/repo-add"

  arch_gnupg="$gnupg_tmp/arch"
  arch_verify="$gnupg_tmp/v"
  mkdir -p "$arch_gnupg" "$arch_verify"
  chmod 700 "$arch_gnupg" "$arch_verify"
  printf 'batch\npinentry-mode loopback\narmor\n' > "$arch_gnupg/gpg.conf"
  if GNUPGHOME="$arch_gnupg" gpg --batch --passphrase '' \
       --quick-generate-key "Arch Test <arch@example.invalid>" rsa2048 sign 1d >/dev/null 2>&1; then
    arch_fpr=$(GNUPGHOME="$arch_gnupg" gpg --with-colons --list-secret-keys | awk -F: '$1=="fpr"{print $10; exit}')
    arch_signed="$tmp/arch-signed"
    if PATH="$arch_stub:$PATH" GNUPGHOME="$arch_gnupg" SOURCE_DATE_EPOCH=1700000000 \
       sh "$here/build-arch-repo.sh" --pkgs "$tmp/archpkgs" --out "$arch_signed" \
         --gpg-key "${arch_fpr}!" > "$tmp/out" 2>&1; then
      if [ -f "$arch_signed/x86_64/totaldrop.db" ] && [ ! -L "$arch_signed/x86_64/totaldrop.db" ] &&
         [ -f "$arch_signed/x86_64/totaldrop.db.sig" ] && [ ! -L "$arch_signed/x86_64/totaldrop.db.sig" ] &&
         [ -f "$arch_signed/x86_64/totaldrop.files" ] && [ ! -L "$arch_signed/x86_64/totaldrop.files" ] &&
         [ -f "$arch_signed/x86_64/totaldrop.files.sig" ] && [ ! -L "$arch_signed/x86_64/totaldrop.files.sig" ] &&
         [ ! -e "$arch_signed/x86_64/totaldrop.db.tar.gz.old" ] &&
         [ ! -e "$arch_signed/x86_64/totaldrop.db.tar.gz.old.sig" ] &&
         [ "$(stat -c %Y "$arch_signed/x86_64/totaldrop.db")" = "1700000000" ] &&
         [ -s "$arch_signed/totaldrop-arch.asc" ] &&
         ! grep -qF "# NOTE: staged with --unsigned" "$arch_signed/totaldrop-pacman.conf" &&
         GNUPGHOME="$arch_verify" gpg --batch --import "$arch_signed/totaldrop-arch.asc" >/dev/null 2>&1 &&
         GNUPGHOME="$arch_verify" gpg --batch --verify "$arch_signed/x86_64/totaldrop.db.sig" "$arch_signed/x86_64/totaldrop.db" >/dev/null 2>&1 &&
         GNUPGHOME="$arch_verify" gpg --batch --verify "$arch_signed/x86_64/totaldrop-0.3.0_beta.7-1-x86_64.pkg.tar.zst.sig" "$arch_signed/x86_64/totaldrop-0.3.0_beta.7-1-x86_64.pkg.tar.zst" >/dev/null 2>&1; then
        pass_msg "build-arch-repo.sh signs binary .sig before repo-add (even with gpg.conf armor), materializes symlinks, verifies against exported key"
      else
        fail_msg "build-arch-repo.sh signed integration" "missing materialized files, mtime mismatch, or gpg --verify failed"
      fi
    else
      fail_msg "build-arch-repo.sh signed integration" "command failed"
      sed 's/^/     /' "$tmp/out"
    fi
  else
    fail_msg "build-arch-repo.sh gpg keygen" "failed to generate ephemeral test key"
  fi

  mkdir -p "$tmp/archpkgs-mismatch" "$tmp/archpkgs-duparch" "$tmp/archpkgs-nopkginfo"
  printf 'arch = aarch64\n' > "$tmp/archpkgs-mismatch/totaldrop-1.0-1-x86_64.pkg.tar.zst"
  printf 'arch = x86_64\narch = aarch64\n' > "$tmp/archpkgs-duparch/totaldrop-1.0-1-x86_64.pkg.tar.zst"
  printf 'MISSING_PKGINFO\n' > "$tmp/archpkgs-nopkginfo/totaldrop-1.0-1-x86_64.pkg.tar.zst"
  if PATH="$arch_stub:$PATH" SOURCE_DATE_EPOCH=1700000000 sh "$here/build-arch-repo.sh" \
       --pkgs "$tmp/archpkgs-mismatch" --out "$tmp/arch-bad-mis" --unsigned > "$tmp/out" 2>&1; then
    fail_msg "build-arch-repo rejects .PKGINFO arch mismatch" "unexpectedly succeeded"
  elif grep -qF ".PKGINFO architecture" "$tmp/out"; then
    pass_msg "build-arch-repo rejects .PKGINFO arch mismatch"
  else
    fail_msg "build-arch-repo rejects .PKGINFO arch mismatch" "wrong error: $(cat "$tmp/out")"
  fi
  if PATH="$arch_stub:$PATH" SOURCE_DATE_EPOCH=1700000000 sh "$here/build-arch-repo.sh" \
       --pkgs "$tmp/archpkgs-duparch" --out "$tmp/arch-bad-dup" --unsigned > "$tmp/out" 2>&1; then
    fail_msg "build-arch-repo rejects duplicate arch= in .PKGINFO" "unexpectedly succeeded"
  elif grep -qF ".PKGINFO architecture" "$tmp/out"; then
    pass_msg "build-arch-repo rejects duplicate arch= in .PKGINFO"
  else
    fail_msg "build-arch-repo rejects duplicate arch= in .PKGINFO" "wrong error: $(cat "$tmp/out")"
  fi
  if PATH="$arch_stub:$PATH" SOURCE_DATE_EPOCH=1700000000 sh "$here/build-arch-repo.sh" \
       --pkgs "$tmp/archpkgs-nopkginfo" --out "$tmp/arch-bad-nopi" --unsigned > "$tmp/out" 2>&1; then
    fail_msg "build-arch-repo rejects missing .PKGINFO" "unexpectedly succeeded"
  elif grep -qF "failed to extract .PKGINFO" "$tmp/out"; then
    pass_msg "build-arch-repo rejects missing .PKGINFO"
  else
    fail_msg "build-arch-repo rejects missing .PKGINFO" "wrong error: $(cat "$tmp/out")"
  fi

  arch_chain="$tmp/arch-chain-bin"
  mkdir -p "$arch_chain"
  cp "$arch_stub/bsdtar" "$arch_chain/bsdtar"
  cat > "$arch_chain/repo-add" <<'EOF'
#!/bin/sh
set -eu
dir=$(dirname -- "$1")
printf 'x\n' > "$1"
printf 'x\n' > "$dir/totaldrop.files.tar.gz"
ln -sf /etc/hosts "$dir/hop"
ln -sf hop "$dir/totaldrop.db"
ln -sf totaldrop.files.tar.gz "$dir/totaldrop.files"
EOF
  chmod +x "$arch_chain/repo-add"
  if PATH="$arch_chain:$PATH" SOURCE_DATE_EPOCH=1700000000 sh "$here/build-arch-repo.sh" \
       --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-chain" --unsigned > "$tmp/out" 2>&1; then
    fail_msg "build-arch-repo rejects chained symlink in materialize_symlink" "unexpectedly succeeded"
  elif grep -qF "symlink target is not a regular file" "$tmp/out"; then
    pass_msg "build-arch-repo rejects chained symlink in materialize_symlink"
  else
    fail_msg "build-arch-repo rejects chained symlink in materialize_symlink" "wrong error: $(cat "$tmp/out")"
  fi
fi

expect_fail "build-arch-repo rejects --gpg-key with --no-repo-add" "$here/build-arch-repo.sh" "cannot be combined" \
  --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-combo" \
  --gpg-key "0123456789ABCDEF0123456789ABCDEF01234567" --no-repo-add
expect_fail "build-arch-repo rejects --gpg-key with --unsigned" "$here/build-arch-repo.sh" "mutually exclusive" \
  --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-excl" \
  --gpg-key "0123456789ABCDEF0123456789ABCDEF01234567" --unsigned
expect_fail "build-arch-repo requires --gpg-key or --unsigned" "$here/build-arch-repo.sh" "specify either" \
  --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-neither" --no-repo-add
expect_fail "build-arch-repo rejects invalid --gpg-key" "$here/build-arch-repo.sh" "40-hex OpenPGP fingerprint" \
  --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-gpg" --gpg-key "-bad"
expect_fail "build-arch-repo rejects flag-like --repo-name" "$here/build-arch-repo.sh" "invalid --repo-name" \
  --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-name" --repo-name "-delete" --unsigned --no-repo-add
expect_fail "build-arch-repo rejects .. in --repo-name" "$here/build-arch-repo.sh" "invalid --repo-name" \
  --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-trav" --repo-name ".." --unsigned --no-repo-add
expect_fail "build-arch-repo rejects reserved --repo-name options" "$here/build-arch-repo.sh" "reserved pacman section" \
  --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-opt" --repo-name "options" --unsigned --no-repo-add
expect_fail "build-arch-repo rejects reserved --repo-name local" "$here/build-arch-repo.sh" "reserved pacman section" \
  --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-loc" --repo-name "local" --unsigned --no-repo-add
nl=$(printf '\nx')
nl=${nl%x}
expect_fail "build-arch-repo rejects newline in --repo-name" "$here/build-arch-repo.sh" "invalid --repo-name" \
  --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-nlname" --repo-name "totaldrop${nl}injected" --unsigned --no-repo-add
expect_fail "build-arch-repo rejects http:// base-url" "$here/build-arch-repo.sh" "must use https://" \
  --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-http" --base-url "http://example.com/arch" --unsigned --no-repo-add
expect_fail "build-arch-repo rejects newline in --base-url" "$here/build-arch-repo.sh" "unsafe or control character" \
  --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-nlurl" --base-url "https://example.com/arch${nl}SigLevel = Never" --unsigned --no-repo-add
if SOURCE_DATE_EPOCH="not-a-number" sh "$here/build-arch-repo.sh" \
     --pkgs "$tmp/archpkgs" --out "$tmp/arch-bad-epoch" --unsigned --no-repo-add > "$tmp/out" 2>&1; then
  fail_msg "build-arch-repo rejects invalid SOURCE_DATE_EPOCH" "unexpectedly succeeded"
elif grep -qF "invalid SOURCE_DATE_EPOCH" "$tmp/out"; then
  pass_msg "build-arch-repo rejects invalid SOURCE_DATE_EPOCH"
else
  fail_msg "build-arch-repo rejects invalid SOURCE_DATE_EPOCH" "wrong error: $(cat "$tmp/out")"
fi
mkdir -p "$tmp/archpkgs-dash"
: > "$tmp/archpkgs-dash/-evil-1.0-1-x86_64.pkg.tar.zst"
expect_fail "build-arch-repo rejects leading-dash package filename" "$here/build-arch-repo.sh" "unsafe .pkg.tar.zst filename" \
  --pkgs "$tmp/archpkgs-dash" --out "$tmp/arch-bad-dash" --unsigned --no-repo-add
mkdir -p "$tmp/archpkgs-short"
: > "$tmp/archpkgs-short/totaldrop-1.0.pkg.tar.zst"
expect_fail "build-arch-repo rejects malformed Arch package filename" "$here/build-arch-repo.sh" "malformed Arch package filename" \
  --pkgs "$tmp/archpkgs-short" --out "$tmp/arch-bad-short" --unsigned --no-repo-add
mkdir -p "$tmp/archpkgs-badarch"
: > "$tmp/archpkgs-badarch/totaldrop-1.0-1-mips64.pkg.tar.zst"
expect_fail "build-arch-repo rejects unsupported architecture" "$here/build-arch-repo.sh" "unsupported Arch architecture" \
  --pkgs "$tmp/archpkgs-badarch" --out "$tmp/arch-bad-arch" --unsigned --no-repo-add
mkdir -p "$tmp/archpkgs-any"
: > "$tmp/archpkgs-any/totaldrop-1.0-1-any.pkg.tar.zst"
expect_fail "build-arch-repo rejects unreachable any architecture" "$here/build-arch-repo.sh" "unsupported Arch architecture" \
  --pkgs "$tmp/archpkgs-any" --out "$tmp/arch-bad-any" --unsigned --no-repo-add
mkdir -p "$tmp/archpkgs-sym"
ln -s "$tmp/archpkgs/totaldrop-0.3.0_beta.7-1-x86_64.pkg.tar.zst" "$tmp/archpkgs-sym/totaldrop-1.0-1-x86_64.pkg.tar.zst"
expect_fail "build-arch-repo rejects symlinked .pkg.tar.zst" "$here/build-arch-repo.sh" "refusing symlinked or non-regular" \
  --pkgs "$tmp/archpkgs-sym" --out "$tmp/arch-bad-sym" --unsigned --no-repo-add
mkdir -p "$tmp/archpkgs-nl"
: > "$tmp/archpkgs-nl/totaldrop-1.0-1-x86_64.pkg.tar.zst${nl}totaldrop-9.9-1-x86_64.pkg.tar.zst"
expect_fail "build-arch-repo rejects newline-in-filename PoC" "$here/build-arch-repo.sh" "unsafe .pkg.tar.zst filename" \
  --pkgs "$tmp/archpkgs-nl" --out "$tmp/arch-bad-nl" --unsigned --no-repo-add
expect_fail "build-arch-repo rejects overlapping --pkgs inside output subtree" "$here/build-arch-repo.sh" "must not reside inside output subtree" \
  --pkgs "$arch_out/x86_64" --out "$arch_out" --unsigned --no-repo-add
mkdir -p "$tmp/archpkgs-stable"
printf 'arch = x86_64\n' > "$tmp/archpkgs-stable/totaldrop-1.0.0-x86_64.pkg.tar.zst"
if SOURCE_DATE_EPOCH=1700000000 sh "$here/build-arch-repo.sh" \
  --pkgs "$tmp/archpkgs-stable" --out "$tmp/arch-stable" --unsigned --no-repo-add > "$tmp/out" 2>&1 &&
   [ -f "$tmp/arch-stable/x86_64/totaldrop-1.0.0-x86_64.pkg.tar.zst" ]; then
  pass_msg "build-arch-repo.sh accepts RECIPE.toml 3-segment stable package filename"
else
  fail_msg "build-arch-repo.sh 3-segment filename" "rejected valid stable filename"
  sed 's/^/     /' "$tmp/out"
fi
mkdir -p "$tmp/arch-preflight-out/x86_64" "$tmp/arch-preflight-target"
: > "$tmp/arch-preflight-out/x86_64/keep.pkg.tar.zst"
ln -s "$tmp/arch-preflight-target" "$tmp/arch-preflight-out/aarch64"
expect_fail "build-arch-repo rejects symlinked aarch64 before deleting x86_64" "$here/build-arch-repo.sh" "refusing symlinked output path" \
  --pkgs "$tmp/archpkgs-stable" --out "$tmp/arch-preflight-out" --unsigned --no-repo-add
[ -f "$tmp/arch-preflight-out/x86_64/keep.pkg.tar.zst" ] || \
  fail_msg "build-arch-repo symlink preflight" "deleted x86_64 before checking aarch64"

# --- 5. Fedora COPR & openSUSE OBS ---
co_out="$tmp/copr-obs"
if sh "$here/prepare-copr-obs.sh" --tag "linux-v$ver" --source-sha256 "$src_sha256" --out "$co_out" > "$tmp/out" 2>&1; then
  if grep -qF "TARBALL_SHA256 := $src_sha256" "$co_out/copr/.copr/Makefile" &&
     grep -qF "sha256sum -c -" "$co_out/copr/.copr/Makefile" &&
     grep -qF "<param name=\"checksum\">$src_sha256</param>" "$co_out/obs/_service" &&
     [ -s "$co_out/copr/totaldrop.spec" ] &&
     { if [ -f "$root/packaging-common/rpm/totaldrop-opensuse.spec" ]; then
         [ -s "$co_out/obs/totaldrop.spec" ]
       else
         [ ! -e "$co_out/obs/totaldrop.spec" ] && [ -s "$co_out/obs/README.md" ]
       fi; }; then
    pass_msg "prepare-copr-obs.sh stages SHA-256 verified COPR Makefile and OBS spec/guard"
  else
    fail_msg "prepare-copr-obs.sh" "unexpected output"
  fi
else
  fail_msg "prepare-copr-obs.sh" "command failed"
  sed 's/^/     /' "$tmp/out"
fi

expect_fail "prepare-copr-obs rejects version mismatch" "$here/prepare-copr-obs.sh" "version mismatch" \
  --tag "linux-v9.9.9" --source-sha256 "$src_sha256" --out "$tmp/co-bad1"

# --- 6. Community stores (Nixpkgs, Alpine aports, AppImageHub/AM, Snap Store) ---
cs_out="$tmp/community"
sri="sha256-BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB="
if sh "$here/prepare-community-stores.sh" --tag "linux-v$ver" \
  --source-sha256 "$src_sha256" --source-sha512 "$src_sha512" \
  --source-sri "$sri" --cargo-hash "$sri" --out "$cs_out" > "$tmp/out" 2> "$tmp/err"; then
  if [ ! -s "$tmp/err" ] &&
     grep -qxF "  stdenv," "$cs_out/nixpkgs/pkgs/by-name/to/totaldrop/package.nix" &&
     grep -qF 'qtBuildEnv = qt6.env' "$cs_out/nixpkgs/pkgs/by-name/to/totaldrop/package.nix" &&
     grep -qF "tag = \"linux-v$ver\";" "$cs_out/nixpkgs/pkgs/by-name/to/totaldrop/package.nix" &&
     grep -qF "hash = \"$sri\";" "$cs_out/nixpkgs/pkgs/by-name/to/totaldrop/package.nix" &&
     grep -qF "$src_sha512  totaldrop-$ver.tar.gz" "$cs_out/aports/testing/totaldrop/APKBUILD" &&
     grep -qF "CARGO_PROFILE_RELEASE_LTO=false" "$cs_out/aports/testing/totaldrop/APKBUILD" &&
     grep -qF "https://github.com/totaldrop-app/totaldrop-linux/releases/download/linux-v$ver/TotalDrop-$ver-x86_64.AppImage" "$cs_out/appimagehub/data/TotalDrop" &&
     grep -qF "Release tag: \`linux-v$ver\`" "$cs_out/am-appman/DEFERRED.md" &&
     [ ! -e "$cs_out/am-appman/totaldrop.json" ] &&
     grep -qF '(`packaging/snap/snapcraft.yaml`)' "$cs_out/snap-store/RELEASE_NOTES.md" &&
     grep -qF "SNAPCRAFT_STORE_CREDENTIALS" "$cs_out/snap-store/RELEASE_NOTES.md"; then
    pass_msg "prepare-community-stores.sh stages Nixpkgs (with stdenv/qt6.env), aports, AppImageHub data/, AM DEFERRED note, and Snap Store with empty stderr"
  else
    fail_msg "prepare-community-stores.sh" "missing expected staged lines or non-empty stderr"
    sed 's/^/     /' "$tmp/err"
  fi
else
  fail_msg "prepare-community-stores.sh" "command failed"
  sed 's/^/     /' "$tmp/out"
  sed 's/^/     /' "$tmp/err"
fi

# Verify lib.fakeHash TODO sentinel when SRI hashes are omitted.
cs_default="$tmp/community-default"
if sh "$here/prepare-community-stores.sh" --tag "linux-v$ver" \
  --source-sha256 "$src_sha256" --source-sha512 "$src_sha512" --out "$cs_default" > "$tmp/out" 2> "$tmp/err" &&
   [ ! -s "$tmp/err" ] &&
   grep -qF "hash = lib.fakeHash; # TODO:" "$cs_default/nixpkgs/pkgs/by-name/to/totaldrop/package.nix" &&
   grep -qF "cargoHash = lib.fakeHash; # TODO:" "$cs_default/nixpkgs/pkgs/by-name/to/totaldrop/package.nix"; then
  pass_msg "prepare-community-stores.sh uses lib.fakeHash + TODO sentinel when hashes omitted"
else
  fail_msg "prepare-community-stores.sh default hashes" "expected lib.fakeHash TODO sentinel and empty stderr"
fi

expect_fail "prepare-community-stores rejects version mismatch" "$here/prepare-community-stores.sh" "version mismatch" \
  --tag "linux-v9.9.9" --source-sha256 "$src_sha256" --source-sha512 "$src_sha512" --out "$tmp/cs-bad-ver"
expect_fail "prepare-community-stores rejects bad sha512" "$here/prepare-community-stores.sh" "128 lowercase hex" \
  --tag "linux-v$ver" --source-sha256 "$src_sha256" --source-sha512 "deadbeef" --out "$tmp/cs-bad1"
expect_fail "prepare-community-stores rejects bad SRI hash" "$here/prepare-community-stores.sh" "Nix SRI format" \
  --tag "linux-v$ver" --source-sha256 "$src_sha256" --source-sha512 "$src_sha512" --source-sri "bad" --out "$tmp/cs-bad2"

exit "$failed"
