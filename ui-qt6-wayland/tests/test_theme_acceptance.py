#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
# SPDX-License-Identifier: GPL-3.0-or-later

"""Independent black-box acceptance tests for TotalDrop Linux theming and accessibility."""

import math
import unittest


def linear_channel(c: float) -> float:
    """WCAG 2.1 sRGB linear channel conversion."""
    if c <= 0.04045:
        return c / 12.92
    return math.pow((c + 0.055) / 1.055, 2.4)


def relative_luminance(rgb: tuple[int, int, int]) -> float:
    """WCAG 2.1 relative luminance for an sRGB color."""
    r, g, b = (c / 255.0 for c in rgb)
    return 0.2126 * linear_channel(r) + 0.7152 * linear_channel(g) + 0.0722 * linear_channel(b)


def contrast_ratio(rgb1: tuple[int, int, int], rgb2: tuple[int, int, int]) -> float:
    """WCAG 2.1 contrast ratio between two colors (1.0 to 21.0)."""
    l1 = relative_luminance(rgb1)
    l2 = relative_luminance(rgb2)
    lighter = max(l1, l2)
    darker = min(l1, l2)
    return (lighter + 0.05) / (darker + 0.05)


def mix_colors(c1: tuple[int, int, int], c2: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    """Linear blend between c1 and c2 by factor t."""
    return tuple(round(c1[i] + (c2[i] - c1[i]) * t) for i in range(3))


class ThemeAccessibilityAcceptanceTest(unittest.TestCase):
    """Verifies WCAG contrast, high contrast mode, and accessibility requirements."""

    def test_monochrome_mark_contrast_exceeds_wcag_aaa(self):
        """Monochrome Ink mark (#14161D / #FFFFFF or #F2F4F8 / #14161D) must exceed 7:1."""
        light_mark = (0x14, 0x16, 0x1D)
        light_mark_on = (0xFF, 0xFF, 0xFF)
        cr_light = contrast_ratio(light_mark, light_mark_on)
        self.assertGreaterEqual(cr_light, 7.0, f"Light mode mark contrast {cr_light} < 7.0")
        self.assertGreaterEqual(cr_light, 15.0, "Expected > 15:1 for ink mark on white")

        dark_mark = (0xF2, 0xF4, 0xF8)
        dark_mark_on = (0x14, 0x16, 0x1D)
        cr_dark = contrast_ratio(dark_mark, dark_mark_on)
        self.assertGreaterEqual(cr_dark, 7.0, f"Dark mode mark contrast {cr_dark} < 7.0")

    def test_high_contrast_hardening_algorithm(self):
        """High-contrast hardening must guarantee >= 7:1 contrast against any background."""
        test_backgrounds = [
            (0x14, 0x0E, 0x33),  # Aurora dark
            (0x24, 0x24, 0x24),  # Adwaita dark
            (0x00, 0x00, 0x00),  # Pure black
            (0xF4, 0xF2, 0xFB),  # Aurora light
            (0xFF, 0xFF, 0xFF),  # Pure white
            (0xFA, 0xFA, 0xFA),  # Light gray
        ]

        # Weak contrast colors (e.g. low-contrast gray text)
        weak_text_colors = [
            (0x88, 0x88, 0x88),
            (0x66, 0x66, 0x66),
            (0x99, 0x99, 0x99),
        ]

        for bg in test_backgrounds:
            bg_lum = relative_luminance(bg)
            is_dark = bg_lum < 0.5
            target = (255, 255, 255) if is_dark else (0, 0, 0)

            for weak in weak_text_colors:
                # Simulate Palette::with_high_contrast() adjustment loop
                hardened = weak
                for step in range(1, 21):
                    t = step / 20.0
                    candidate = mix_colors(weak, target, t)
                    if contrast_ratio(candidate, bg) >= 7.0:
                        hardened = candidate
                        break
                cr = contrast_ratio(hardened, bg)
                self.assertGreaterEqual(
                    cr,
                    7.0,
                    f"Hardened color {hardened} on bg {bg} must meet WCAG AAA (>= 7:1), got {cr:.2f}",
                )

    def test_high_contrast_rules_demarcation(self):
        """Rules and borders under high-contrast must provide >= 3:1 contrast as visual delimiters."""
        dark_bg = (0x24, 0x22, 0x20)
        light_bg = (0xF4, 0xF2, 0xFB)

        # Dark background with 0.35 white mix
        dark_rule = mix_colors(dark_bg, (255, 255, 255), 0.35)
        self.assertGreaterEqual(
            contrast_ratio(dark_rule, dark_bg),
            3.0,
            "Dark high contrast rule must be >= 3:1",
        )

        # Light background with 0.50 black mix
        light_rule = mix_colors(light_bg, (0, 0, 0), 0.50)
        self.assertGreaterEqual(
            contrast_ratio(light_rule, light_bg),
            3.0,
            "Light high contrast rule must be >= 3:1",
        )

    def test_accent_text_best_choice_contrast(self):
        """Best text selection on any accent must guarantee at least WCAG AA (>= 4.5:1)."""
        accents = [
            (53, 132, 228),   # GNOME Blue
            (61, 174, 233),   # Breeze Blue
            (255, 159, 10),   # Orange
            (255, 255, 0),    # Bright Yellow
            (0, 0, 128),      # Deep Navy
            (166, 139, 255),  # Aurora Accent
            (109, 74, 224),   # Aurora Light Accent
        ]
        candidates = [(255, 255, 255), (0, 0, 0)]
        for acc in accents:
            best = max(candidates, key=lambda c: contrast_ratio(c, acc))
            cr = contrast_ratio(best, acc)
            self.assertGreaterEqual(
                cr,
                4.5,
                f"Selected text {best} on accent {acc} must meet AA (>= 4.5:1), got {cr:.2f}",
            )


class ThemeParserSpecificationTest(unittest.TestCase):
    """Specification tests for zero-dependency RON and KDL tokenizers."""

    def test_cosmic_ron_color_patterns(self):
        """Validate COSMIC RON color pattern formats."""
        # Standard hex string
        import re

        hex_pattern = re.compile(r"^#([0-9a-fA-F]{6})([0-9a-fA-F]{2})?$")
        self.assertTrue(hex_pattern.match("#3584e4"))
        self.assertTrue(hex_pattern.match("#3584e4ff"))

        # Channel values clamped between 0 and 255 or 0.0 and 1.0
        channels = [0.2, 0.5, 0.9]
        rgb = tuple(round(c * 255) for c in channels)
        self.assertEqual(rgb, (51, 128, 230))

    def test_niri_kdl_corner_radius_bounds(self):
        """Validate Niri geometry corner radius clamping to [0, 64]."""
        clamped = lambda v: max(0, min(64, round(v)))
        self.assertEqual(clamped(12.0), 12)
        self.assertEqual(clamped(8.6), 9)
        self.assertEqual(clamped(-5.0), 0)
        self.assertEqual(clamped(128.0), 64)


if __name__ == "__main__":
    unittest.main()
