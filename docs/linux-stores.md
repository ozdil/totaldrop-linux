# Linux Stores and Package Repositories

This document describes how TotalDrop prepares, validates, and publishes
submissions for every major Linux software store and package repository
(Issue #11, `totaldrop-app/totaldrop#726`, `totaldrop-app/totaldrop#789`,
[ADR 0012](https://github.com/totaldrop-app/totaldrop-core/blob/main/docs/decisions/0012-name-and-mark.md),
[ADR 0014](https://github.com/totaldrop-app/totaldrop-core/blob/main/docs/decisions/0014-steam-deck.md), and
[ADR 0015](https://github.com/totaldrop-app/totaldrop-core/blob/main/docs/decisions/0015-package-managers.md)).

## Distribution Policy (ADR 0015)

- **CI-built binary / source-verified channels (Option 3):** TotalDrop's
  GitHub Actions release workflows (`pkg-*.yml` and upstream `linux-release.yml` / `cli-release`) are the
  single source of release binaries, `SHA256SUMS`, and Sigstore OIDC build
  provenance (`.sigstore.json`). AUR `totaldrop-bin`, our self-hosted signed
  APT, RPM, and Arch `pacman` repositories, Snap Store uploads, the
  Homebrew/Linuxbrew tap, and AppImageHub/AM distribute those exact CI-built files.
- **User-built source channels:** AUR `totaldrop`, the official root Nix Flake
  (`totaldrop-app/totaldrop` `flake.nix`), Nixpkgs (`package.nix`), and `crates.io` distribute pinned
  source metadata that users compile locally.
- **Named distribution build-farm channels (threat model T15):** Flathub
  (`app.totaldrop.TotalDrop`), Omarchy Package Repository
  (`omacom/omarchy-pkgs`), Fedora COPR, openSUSE Build Service (OBS), and
  Alpine `aports` build from our exact tagged GitHub release archive on their
  own infrastructure and sign with their own repository keys. PR CI runs the
  staging-script validation suites; tag staging runs `makepkg --printsrcinfo`
  and `namcap` for AUR/Omarchy recipes.

## Store and Repository Matrix

| Store / Repository | Target Distributions / Software Centers | Architectures | Staging Script | Build Source |
| --- | --- | --- | --- | --- |
| **AUR (`totaldrop`, `totaldrop-bin`)** | Arch Linux, EndeavourOS, Manjaro, CachyOS, Garuda, Chaotic-AUR, **Omarchy (`Install > AUR`)** | `x86_64`, `aarch64`, `armv7h`, `riscv64` | `packaging-common/arch/prepare-aur.sh` | Source (`totaldrop`) / CI binary (`totaldrop-bin`) |
| **Omarchy Package Repo (`omacom/omarchy-pkgs`)** | **Omarchy (`Install > Package` / `omarchy pkg add totaldrop`)** | `x86_64`, `aarch64` | `packaging-common/stores/prepare-omarchy.sh` | Omarchy build farm (`pkgs.omarchy.org`) |
| **Flathub (`app.totaldrop.TotalDrop`)** | GNOME Software, KDE Discover, Steam Deck / SteamOS Discover, Linux Mint Software Manager, Pop!\_OS COSMIC Store, Universal Blue Bazaar, Elementary | `x86_64`, `aarch64` | `packaging-common/stores/prepare-flathub.sh` | Flathub buildbot (ADR 0014) |
| **Snap Store (`snapcraft.io/totaldrop`)** | Ubuntu App Center, Kubuntu, Ubuntu flavors | `amd64` (expanding as `kde-qt6-core24-sdk` adds arches) | `packaging-common/stores/prepare-community-stores.sh` | CI-built `.snap` |
| **Self-Hosted Signed APT Repo (`pkg.totaldrop.app/apt`)** | Debian, Ubuntu, Mint, Pop!\_OS, Zorin, Elementary, Kali, Raspberry Pi OS, MX Linux (`apt install totaldrop`) | `amd64`, `arm64`, `armhf`, `ppc64el`, `riscv64`, `s390x` | `packaging-common/stores/build-apt-repo.sh` | CI-built `.deb` + GPG `InRelease` |
| **Self-Hosted Signed RPM Repo (`pkg.totaldrop.app/rpm`)** | Fedora, RHEL/Rocky/Alma, Nobara, openSUSE Tumbleweed/Leap (`dnf`/`zypper install totaldrop`) | Fedora: `x86_64`, `aarch64`, `ppc64le`, `s390x`; openSUSE: + `armv7hl`, `riscv64` | `packaging-common/stores/build-rpm-repo.sh` | CI-built `.rpm` + GPG `repomd.xml.asc` |
| **Self-Hosted Signed Arch `pacman` Repo (`pkg.totaldrop.app/arch`)** | Arch Linux, EndeavourOS, CachyOS, Manjaro, Garuda, Omarchy (`pacman -S totaldrop`) | `x86_64`, `aarch64`, `armv7h`, `riscv64` | `packaging-common/stores/build-arch-repo.sh` | CI-built `.pkg.tar.zst` + GPG `totaldrop.db.sig` |
| **Fedora COPR & openSUSE OBS** | `dnf copr enable` / `software.opensuse.org` one-click install | Distro-native build matrix | `packaging-common/stores/prepare-copr-obs.sh` | COPR / OBS build farm |
| **Homebrew / Linuxbrew Tap (`totaldrop-app/homebrew-tap`)** | Linuxbrew (Fedora Silverblue, Bazzite, Bluefin, WSL, Ubuntu) & macOS (`brew install totaldrop-app/tap/totaldrop-cli`) | `x86_64`, `arm64` Linux musl + optional universal macOS | `packaging-common/stores/prepare-homebrew.sh` | CI-built `cli-v*` archives |
| **Nixpkgs (`pkgs/by-name/to/totaldrop/package.nix`)** | NixOS, Home Manager, `search.nixos.org` | All Linux platforms supported by Nixpkgs Qt 6 | `packaging-common/stores/prepare-community-stores.sh` | Nixpkgs / Hydra source build |
| **Alpine `aports` (`testing/totaldrop/APKBUILD`)** | Alpine Linux, postmarketOS (`apk add totaldrop`) | `x86_64`, `aarch64`, `armv7`, `ppc64le`, `riscv64`, `loongarch64` | `packaging-common/stores/prepare-community-stores.sh` | Alpine builders |
| **AppImageHub & Gear Lever / AM (AppMan)** | AppImageHub catalog, Gear Lever, AppImageLauncher, `am -i totaldrop` | `x86_64`, `aarch64`, `armhf` | `packaging-common/stores/prepare-community-stores.sh` | CI-built `.AppImage` |
| **crates.io & `cargo-binstall`** | Rust toolchain users (`cargo binstall totaldrop-cli`) | All 8 Linux CLI arches + macOS + Windows | Tracked under ADR 0015 (3 pre-publish blockers) | CI-built (`binstall`) / source (`crates.io`) |

## Automated Staging Workflow (`.github/workflows/channels.yml`)

> **Dependency:** Tag/release staging depends on the combined `linux-v*` release
> workflow (`.github/workflows/linux-release.yml`) publishing the GitHub Release,
> combined `SHA256SUMS`, and Sigstore OIDC build provenance attestations
> (`pkg-*.yml` workflows currently run on per-unit `linux-<format>-<arch>-v*`
> tags and upload workflow artifacts).

Whenever a `linux-v*` GitHub Release is published (or triggered manually via
`workflow_dispatch`), `.github/workflows/channels.yml`:

1. Validates the release tag against strict `linux-v*` SemVer syntax (`cli-v*`
   and Homebrew tap releases belong to `totaldrop-app/totaldrop-cli-bsd`).
2. Downloads the immutable GitHub tag archive and `SHA256SUMS`, computes exact
   `SHA-256` and `SHA-512` checksums, and verifies the published `.pkg.tar.zst`
   release assets against `SHA256SUMS` and `gh attestation verify` pinned to
   `--source-digest` and `--signer-workflow` (`.github/workflows/linux-release.yml`)
   before staging.
3. Stages verified submission bundles for AUR (`totaldrop` + multi-arch
   `totaldrop-bin`), Omarchy (`omacom/omarchy-pkgs`), Flathub, Fedora COPR,
   openSUSE OBS, Nixpkgs, Alpine `aports`, AppImageHub, and Snap Store.
4. Runs `namcap` and `makepkg --printsrcinfo` inside `totaldrop-build-arch`
   for AUR and Omarchy recipes, and generates offline `cargo-sources.json` for
   Flathub.
5. Uploads the staged bundles as GitHub Actions artifacts with zero secrets
   required.

## Store Onboarding and Verification Checklists

### 1. AUR (`totaldrop` and `totaldrop-bin`)
- Register an AUR account owned by the project lead (`@ozdil`) and add the
  co-maintainer (`@sadikkuzu`) as an AUR co-maintainer.
- Generate a dedicated Ed25519 SSH key used exclusively for AUR pushes and
  store it only in the protected `linux-release` GitHub environment (never in
  any repository).
- Push staged `totaldrop/` and `totaldrop-bin/` (`PKGBUILD` + `.SRCINFO`) to
  `ssh://aur@aur.archlinux.org/totaldrop.git` and `totaldrop-bin.git`.
- Once published on AUR, **Chaotic-AUR** and **CachyOS** can build directly
  from the official `totaldrop` recipe.

### 2. Omarchy Package Repository (`omacom/omarchy-pkgs`)
- Surfacing TotalDrop directly inside Omarchy's **Install > Package** menu
  (`omarchy pkg add totaldrop`) uses `https://github.com/omacom/omarchy-pkgs`
  (`https://pkgs.omarchy.org/<channel>/<arch>` for `x86_64` and `aarch64`).
- Run `packaging-common/stores/prepare-omarchy.sh` (or download the `omarchy/` bundle
  from `channels.yml`) to generate `pkgbuilds/totaldrop/PKGBUILD` and
  `pkgbuilds/totaldrop/.omarchy/package.json`.
- `totaldrop` intentionally omits `"release_ring": "fast"` and declares
  `"rebuild_on": ["qt6-base"]` so Omarchy's `sync-rebuilds.yml` automatically
  rebuilds the Qt 6 binary whenever `qt6-base` advances, keeping ABI alignment
  across `edge -> rc -> stable`.
- Open a PR against `omacom/omarchy-pkgs` `master` containing
  `pkgbuilds/totaldrop/` and the `release/owners.json` entry generated by
  `bin/release-owners totaldrop`.

### 3. Flathub (`app.totaldrop.TotalDrop`)
- Run `packaging-common/stores/prepare-flathub.sh` to generate the release-pinned
  `app.totaldrop.TotalDrop.yml`, `flathub.json`, `lint-exceptions.json`, and
  `cargo-sources.json`.
- Open a PR against `https://github.com/flathub/flathub` (`new-pr` branch).
- After approval, verify domain ownership on Flathub by publishing the
  Flathub-issued verification token at
  `site/public/.well-known/org.flathub.VerifiedApps.txt`
  (`https://totaldrop.app/.well-known/org.flathub.VerifiedApps.txt`). This
  enables the **Verified** badge in Flathub, GNOME Software, KDE Discover,
  Steam Deck Discover, Pop!\_OS COSMIC Store, and Linux Mint Software Manager.

### 4. Snap Store (`snapcraft.io/totaldrop`)
- Reserve the `totaldrop` snap name exclusively under the official TotalDrop
  publisher account (ADR 0012).
- Export a least-privilege upload token with
  `snapcraft export-login --snaps=totaldrop --acls=package_upload,package_release snapcraft.login`
  into the protected `linux-release` GitHub environment secret
  `SNAPCRAFT_STORE_CREDENTIALS`.
- Upload our CI-built `.snap` artifact directly (`snapcraft upload --release=beta "totaldrop_<ver>_amd64.snap"`).

### 5. Self-Hosted Signed APT, RPM, and Arch `pacman` Repositories (`pkg.totaldrop.app`)
- Provision a dedicated offline-backed OpenPGP repository signing key (stored
  only in the protected `linux-release` environment) and Cloudflare R2 bucket
  backing `https://pkg.totaldrop.app/` (ADR 0003).
- Run `packaging-common/stores/build-apt-repo.sh --debs ... --out dist/apt --gpg-key <fpr>`,
  `packaging-common/stores/build-rpm-repo.sh --rpms ... --distro fedora --out dist/rpm --gpg-key <fpr>`
  (substitute `--distro opensuse` for openSUSE), and
  `packaging-common/stores/build-arch-repo.sh --pkgs ... --out dist/arch --gpg-key <fpr>`.
- Upload each complete generated repository tree (`dist/apt/`, `dist/rpm/`, and
  `dist/arch/` — including packages, signed indexes, and repodata) to its
  corresponding `https://pkg.totaldrop.app/{apt,rpm,arch}/` prefix.
- Publish `totaldrop-archive-keyring.gpg` + `totaldrop.sources` (DEB822,
  `Signed-By`) for APT, `RPM-GPG-KEY-totaldrop` + `totaldrop-{fedora,opensuse}.repo`
  (`gpgcheck=1`, `repo_gpgcheck=1`) for DNF and Zypper, and
  `totaldrop-arch.asc` + `totaldrop-pacman.conf`
  (`SigLevel = Required DatabaseRequired`) for Arch `pacman` (with symlinked
  `.db`/`.files`/`.sig` files materialized as regular files for static R2 hosting).

### 6. Fedora COPR, openSUSE OBS, Homebrew Tap, Nixpkgs, Alpine `aports`, and AppImageHub
- **COPR / OBS:** Upload the staged `copr/` or `obs/` directory from
  `packaging-common/stores/prepare-copr-obs.sh` (both verify the release tarball
  SHA-256 before building; `obs/totaldrop.spec` is staged automatically once
  `packaging-common/rpm/totaldrop-opensuse.spec` lands (`totaldrop-app/totaldrop#758`), and offline mock/OBS
  chroots require vendored Cargo crates).
- **Homebrew / Linuxbrew Tap:** Create `totaldrop-app/homebrew-tap` and push
  `Formula/totaldrop-cli.rb` staged by `packaging-common/stores/prepare-homebrew.sh`
  (defaults to `totaldrop-app/totaldrop-cli-bsd` for `cli-v*` releases; uses a
  scoped GitHub App token in `cli-release` per ADR 0015).
- **Nixpkgs:** Replace `lib.fakeHash` for `hash` (`source_sri`) using
  `nix-prefetch-github`, then run a Nix build with `cargoHash = lib.fakeHash`
  to obtain the vendored Cargo dependency SRI hash separately, and open a PR
  adding `pkgs/by-name/to/totaldrop/package.nix` to `NixOS/nixpkgs`.
- **Alpine `aports`:** Open a GitLab MR adding `testing/totaldrop/APKBUILD`
  staged by `packaging-common/stores/prepare-community-stores.sh` to
  `alpine/aports` (once Alpine ships Rust >= `rust-toolchain.toml`).
- **AppImageHub (and deferred AM/AppMan):** Once `.AppImage` assets land in
  `linux-v*` releases (`totaldrop-app/totaldrop#761`), submit `data/TotalDrop` to
  `AppImage/appimage.github.io`. AM/AppMan (`ivan-hc/AM`) integration is
  deferred until `.AppImage` assets and architecture-specific AM shell install
  scripts are authored. (Multi-arch `.deb`, openSUSE `.rpm`, `.AppImage`,
  `.snap`, and Alpine `.apk` release assets roll out across
  `totaldrop-app/totaldrop#726` and `totaldrop-linux` subplatform workflows;
  `totaldrop-linux` currently builds 16 isolated `subplatforms/<format>/<arch>`
  units across `x86_64`, `arm64`, and `riscv64`.)

## Running Store Staging Unit Tests Locally

```sh
dash packaging-common/arch/test-check-namcap.sh
dash packaging-common/arch/test-prepare-aur.sh
dash packaging-common/stores/test-prepare-omarchy.sh
dash packaging-common/stores/test-stores.sh
```
