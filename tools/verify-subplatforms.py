#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later

"""CI verifier for isolated `subplatforms/<format>/<arch>/` units in `totaldrop-linux` (ADR 0020)."""

from __future__ import annotations

import hashlib
import io
import shutil
import subprocess
import sys
import tarfile
import tempfile
import tomllib
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
EXPECTED_REPO = "totaldrop-linux"
EXPECTED_PLATFORM = "linux"
EXPECTED_UNITS = 16


def verify_security_hardening() -> None:
    """Regression checks for workflow permissions, PKGBUILDs, RPM spec, and CI gate."""
    ci_text = (REPO_ROOT / ".github/workflows/ci.yml").read_text(encoding="utf-8")
    assert "  gate:\n    name: CI\n    if: always()\n" in ci_text, (
        "ci.yml gate must use if: always() so cancelled runs cannot skip the required check"
    )

    pkg_workflows = sorted((REPO_ROOT / ".github/workflows").glob("pkg-*.yml"))
    assert len(pkg_workflows) == EXPECTED_UNITS, f"expected {EXPECTED_UNITS} pkg workflows"
    for wf in pkg_workflows:
        wtext = wf.read_text(encoding="utf-8")
        assert "id-token: write" not in wtext, f"{wf.name} must not grant id-token: write on PR job"
        assert "attestations: write" not in wtext, f"{wf.name} must not grant attestations: write on PR job"
        assert "actions/attest-build-provenance" not in wtext, (
            f"{wf.name} must not attest placeholder metadata-only tarballs"
        )

    spec_text = (REPO_ROOT / "packaging-common/rpm/totaldrop.spec").read_text(encoding="utf-8")
    assert "https://github.com/totaldrop-app/totaldrop-linux/archive/refs/tags/linux-v%{upstream_version}.tar.gz" in spec_text
    assert "github.com/totaldrop-app/totaldrop/archive/" not in spec_text

    pkgbuilds = [
        REPO_ROOT / "subplatforms/arch/x86_64/PKGBUILD",
        REPO_ROOT / "subplatforms/arch/arm64/PKGBUILD",
        REPO_ROOT / "subplatforms/arch/riscv64/PKGBUILD",
        REPO_ROOT / "packaging-common/arch/PKGBUILD",
        REPO_ROOT / "target-x86_64/arch/PKGBUILD",
        REPO_ROOT / "target-arm64/arch/PKGBUILD",
    ]
    for pb in pkgbuilds:
        text = pb.read_text(encoding="utf-8")
        assert "sha256sums=('SKIP')" not in text, f"{pb} must not use sha256sums=('SKIP')"
        assert "github.com/totaldrop-app/totaldrop/archive/" not in text, f"{pb} has stale monorepo URL"
        assert "prepare()" in text and "fetch --locked" in text, f"{pb} must define prepare() before --frozen build"
        assert text.index("prepare()") < text.index("build()"), f"{pb} prepare() must precede build()"
        subprocess.run(["bash", "-n", pb.as_posix()], check=True)
        # Verify fail-closed behavior when TOTALDROP_SOURCE_SHA256 is unset or SKIP,
        # and acceptance of a valid 64-hex digest.
        for bad_val in ("", "SKIP", "not-a-sha"):
            out = subprocess.check_output(
                ["bash", "-c", f'source "{pb.as_posix()}"; printf %s "${{sha256sums[0]}}"'],
                env={"PATH": "/usr/bin:/bin", "TOTALDROP_SOURCE_SHA256": bad_val},
                text=True,
            )
            assert out == "0" * 64, f"{pb} must fail closed for TOTALDROP_SOURCE_SHA256={bad_val!r}, got {out!r}"
        good_sha = "a" * 64
        out = subprocess.check_output(
            ["bash", "-c", f'source "{pb.as_posix()}"; printf %s "${{sha256sums[0]}}"'],
            env={"PATH": "/usr/bin:/bin", "TOTALDROP_SOURCE_SHA256": good_sha},
            text=True,
        )
        assert out == good_sha, f"{pb} failed to accept valid 64-hex digest"

    arm64_pb = (REPO_ROOT / "subplatforms/arch/arm64/PKGBUILD").read_text(encoding="utf-8")
    assert "linux-arch-arm64-v$_ver" in arm64_pb, "arm64 PKGBUILD must match linux-arch-arm64-v tag"
    assert "linux-arch-aarch64-v" not in arm64_pb, "arm64 PKGBUILD must not use stale linux-arch-aarch64-v tag"


def main() -> int:
    sub_root = REPO_ROOT / "subplatforms"
    if not sub_root.is_dir():
        print(f"error: missing {sub_root}", file=sys.stderr)
        return 1

    recipes = sorted(sub_root.glob("*/*/RECIPE.toml"))
    if len(recipes) != EXPECTED_UNITS:
        print(
            f"error: expected {EXPECTED_UNITS} subplatform units in {EXPECTED_REPO}, found {len(recipes)}",
            file=sys.stderr,
        )
        return 1

    has_dash = shutil.which("dash") is not None
    portable_tested = 0

    for recipe_path in recipes:
        unit_dir = recipe_path.parent
        fmt = unit_dir.parent.name
        arch = unit_dir.name
        data = tomllib.loads(recipe_path.read_text(encoding="utf-8"))

        expected_unit_id = f"{EXPECTED_PLATFORM}-{fmt}-{arch}"
        assert data["unit_id"] == expected_unit_id, f"unit_id mismatch in {recipe_path}"
        assert data["repository"] == EXPECTED_REPO, f"repository mismatch in {recipe_path}"
        assert data["platform"] == EXPECTED_PLATFORM
        assert data["format"] == fmt
        assert data["arch"] == arch
        assert data["reproducible"] is True
        assert data["provenance"] == "sigstore-oidc"
        assert data["checksums_file"] == "SHA256SUMS"
        assert data["l10n_locales"] == 35

        workflow = REPO_ROOT / data["workflow"]
        if not workflow.is_file():
            print(f"error: missing workflow {workflow}", file=sys.stderr)
            return 1

        build_rel = (unit_dir / "build.sh").relative_to(REPO_ROOT).as_posix()
        verify_rel = (unit_dir / "verify.sh").relative_to(REPO_ROOT).as_posix()
        for rel_script in (build_rel, verify_rel):
            subprocess.run(["sh", "-n", rel_script], cwd=REPO_ROOT, check=True)
            if has_dash:
                subprocess.run(["dash", "-n", rel_script], cwd=REPO_ROOT, check=True)

        subprocess.run(["sh", build_rel, "--check-recipe"], cwd=REPO_ROOT, check=True, stdout=subprocess.DEVNULL)
        subprocess.run(["sh", verify_rel, "--check-recipe"], cwd=REPO_ROOT, check=True, stdout=subprocess.DEVNULL)

        # End-to-end staged archive build + SHA256SUMS verification on portable tar.gz units
        if fmt in ("tar-gz", "static-tar-gz", "wasm32-simd128", "wasm32-baseline") and shutil.which("tar") and shutil.which("sha256sum"):
            with tempfile.TemporaryDirectory() as tmp:
                tmp_path = Path(tmp)
                stage_in = tmp_path / "stage"
                out_dir = tmp_path / "out"
                stage_in.mkdir()
                (stage_in / "totaldrop").write_bytes(b"#!/bin/sh\necho totaldrop\n")
                (stage_in / "totaldrop-desktop").write_bytes(b"#!/bin/sh\necho totaldrop-desktop\n")
                (stage_in / "totaldrop.wasm").write_bytes(b"\x00asm\x01\x00\x00\x00")
                subprocess.run(
                    ["sh", build_rel, "--package-staged", stage_in.as_posix(), out_dir.as_posix()],
                    cwd=REPO_ROOT,
                    check=True,
                    stdout=subprocess.DEVNULL,
                )
                subprocess.run(
                    ["sh", verify_rel, out_dir.as_posix()],
                    cwd=REPO_ROOT,
                    check=True,
                    stdout=subprocess.DEVNULL,
                )
                if fmt == "tar-gz":
                    art_path = out_dir / data["artifact_name"]
                    with tarfile.open(art_path, "r:gz") as tf:
                        names = tf.getnames()
                        assert any(n.endswith("/bin/totaldrop") for n in names), f"missing bin/totaldrop in {art_path}"
                        assert any(n.endswith("/bin/totaldrop-desktop") for n in names), (
                            f"missing bin/totaldrop-desktop in {art_path}"
                        )
                        inst_member = next(m for m in tf.getmembers() if m.name.endswith("/install-user.sh"))
                        inst_body = tf.extractfile(inst_member).read().decode("utf-8")
                        assert "totaldrop-desktop" in inst_body and "totaldrop-linux" not in inst_body

                    # Regression: verify.sh must reject an unsafe absolute path on line 2+.
                    evil_dir = tmp_path / "evil"
                    evil_dir.mkdir()
                    evil_tar = evil_dir / data["artifact_name"]
                    with tarfile.open(evil_tar, "w:gz") as tf:
                        for member_name in ("LICENSES/GPL-3.0-or-later.txt", "/etc/evil"):
                            info = tarfile.TarInfo(name=member_name)
                            payload = b"x\n"
                            info.size = len(payload)
                            tf.addfile(info, io.BytesIO(payload))
                    digest = hashlib.sha256(evil_tar.read_bytes()).hexdigest()
                    (evil_dir / "SHA256SUMS").write_text(f"{digest}  {data['artifact_name']}\n", encoding="utf-8")
                    res = subprocess.run(
                        ["sh", verify_rel, evil_dir.as_posix()],
                        cwd=REPO_ROOT,
                        capture_output=True,
                        text=True,
                    )
                    assert res.returncode != 0, f"{verify_rel} failed to reject multiline absolute tar path"
                portable_tested += 1

    verify_security_hardening()
    print(
        f"subplatforms OK ({EXPECTED_REPO}): {len(recipes)}/{EXPECTED_UNITS} isolated units verified "
        f"(portable archive smoke tests={portable_tested})."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
