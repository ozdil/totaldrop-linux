// SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//
//! Niri scrollable tiling Wayland compositor theme support.
//!
//! Reads geometry corner radius from `~/.config/niri/config.kdl`.

use std::path::{Path, PathBuf};

use crate::theme::host;

/// Standard corner radius used by Niri when none is configured.
pub const DEFAULT_NIRI_RADIUS: i32 = 12;

/// Whether Niri is the active compositor in this session.
pub fn running() -> bool {
    std::env::var_os("NIRI_SOCKET").is_some()
        || host::env()
            .xdg_current_desktop
            .split(':')
            .any(|d| d.eq_ignore_ascii_case("niri"))
}

/// The path to Niri's configuration file (`~/.config/niri/config.kdl`).
pub fn config_path() -> Option<PathBuf> {
    host::config_dir().map(|d| d.join("niri/config.kdl"))
}

/// Strip KDL comments (`//...`, `/*...*/`, `/-`) from the configuration text.
fn strip_kdl_comments(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '/' {
            match chars.peek() {
                Some('/') => {
                    // Line comment
                    chars.next();
                    for next_c in chars.by_ref() {
                        if next_c == '\n' {
                            out.push('\n');
                            break;
                        }
                    }
                }
                Some('*') => {
                    // Block comment
                    chars.next();
                    let mut prev = ' ';
                    for next_c in chars.by_ref() {
                        if prev == '*' && next_c == '/' {
                            break;
                        }
                        prev = next_c;
                    }
                }
                Some('-') => {
                    // KDL node / token comment `/-`
                    chars.next();
                    // Skip next whitespace and token
                    while let Some(&ws) = chars.peek() {
                        if ws.is_whitespace() {
                            chars.next();
                        } else {
                            break;
                        }
                    }
                    while let Some(&token_c) = chars.peek() {
                        if !token_c.is_whitespace()
                            && token_c != ';'
                            && token_c != '{'
                            && token_c != '}'
                        {
                            chars.next();
                        } else {
                            break;
                        }
                    }
                }
                _ => out.push(c),
            }
        } else {
            out.push(c);
        }
    }
    out
}

/// Parse `geometry-corner-radius <number>` from a KDL string.
pub fn parse_geometry_corner_radius(kdl: &str) -> Option<i32> {
    let clean = strip_kdl_comments(kdl);
    let mut last_found = None;

    // Split on whitespace or delimiters like `{`, `}`, `;`
    let tokens: Vec<&str> = clean
        .split(|c: char| c.is_whitespace() || c == ';' || c == '{' || c == '}')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .collect();

    let mut i = 0;
    while i < tokens.len() {
        if tokens[i] == "geometry-corner-radius" {
            // Next token should be the number or type tag e.g. (f32)12
            if let Some(&val_token) = tokens.get(i + 1) {
                let stripped = val_token
                    .trim_matches(|c: char| c == '"' || c == '\'')
                    .split(')')
                    .next_back()
                    .unwrap_or(val_token);
                if let Ok(v) = stripped.parse::<f64>()
                    && v.is_finite()
                {
                    last_found = Some((v.round() as i32).clamp(0, 64));
                }
            }
        }
        i += 1;
    }

    last_found
}

/// Read Niri's `geometry-corner-radius` from `~/.config/niri/config.kdl`.
pub fn read_rounding() -> Option<i32> {
    let path = config_path()?;
    read_rounding_from(&path).or(Some(DEFAULT_NIRI_RADIUS))
}

/// Read rounding from a specific file path.
pub fn read_rounding_from(path: &Path) -> Option<i32> {
    let text = super::read_bounded(path, super::THEME_FILE_MAX)?;
    parse_geometry_corner_radius(&text)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_kdl_corner_radius() {
        let sample = r#"
            // Global settings
            prefer-no-csd

            layout {
                geometry-corner-radius 16
                clip-to-geometry true
            }

            window-rule {
                geometry-corner-radius 8.5
            }
        "#;
        assert_eq!(parse_geometry_corner_radius(sample), Some(9));

        let top_level = "geometry-corner-radius 14";
        assert_eq!(parse_geometry_corner_radius(top_level), Some(14));

        let commented = "// geometry-corner-radius 20\ngeometry-corner-radius 10";
        assert_eq!(parse_geometry_corner_radius(commented), Some(10));

        let node_commented = "/- geometry-corner-radius 24\ngeometry-corner-radius 12";
        assert_eq!(parse_geometry_corner_radius(node_commented), Some(12));

        let quoted = r#"geometry-corner-radius "16""#;
        assert_eq!(parse_geometry_corner_radius(quoted), Some(16));

        let typed = "geometry-corner-radius (f32)14.0";
        assert_eq!(parse_geometry_corner_radius(typed), Some(14));

        let clamped_high = "geometry-corner-radius 128";
        assert_eq!(parse_geometry_corner_radius(clamped_high), Some(64));

        let clamped_low = "geometry-corner-radius -10";
        assert_eq!(parse_geometry_corner_radius(clamped_low), Some(0));
    }
}
