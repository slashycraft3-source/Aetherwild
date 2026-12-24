//! On-screen text (5x7 bitmap font) and button rectangles, built as coloured triangles.
use bytemuck::{Pod, Zeroable};

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
pub struct HudVertex {
    pub pos: [f32; 2],
    pub color: [u8; 4],
}

#[derive(Default)]
pub struct Hud {
    pub vertices: Vec<HudVertex>,
}

/// 7 rows, 5 bits each, most significant bit = left.
fn glyph(c: char) -> [u8; 7] {
    match c.to_ascii_uppercase() {
        '0' => [14, 17, 19, 21, 25, 17, 14], '1' => [4, 12, 4, 4, 4, 4, 14], '2' => [14, 17, 1, 2, 4, 8, 31],
        '3' => [30, 1, 1, 14, 1, 1, 30], '4' => [2, 6, 10, 18, 31, 2, 2], '5' => [31, 16, 30, 1, 1, 17, 14],
        '6' => [6, 8, 16, 30, 17, 17, 14], '7' => [31, 1, 2, 4, 8, 8, 8], '8' => [14, 17, 17, 14, 17, 17, 14],
        '9' => [14, 17, 17, 15, 1, 2, 12], 'A' => [14, 17, 17, 31, 17, 17, 17], 'B' => [30, 17, 17, 30, 17, 17, 30],
        'C' => [14, 17, 16, 16, 16, 17, 14], 'D' => [28, 18, 17, 17, 17, 18, 28], 'E' => [31, 16, 16, 30, 16, 16, 31],
        'F' => [31, 16, 16, 30, 16, 16, 16], 'G' => [14, 17, 16, 23, 17, 17, 15], 'H' => [17, 17, 17, 31, 17, 17, 17],
        'I' => [14, 4, 4, 4, 4, 4, 14], 'J' => [7, 2, 2, 2, 2, 18, 12], 'K' => [17, 18, 20, 24, 20, 18, 17],
        'L' => [16, 16, 16, 16, 16, 16, 31], 'M' => [17, 27, 21, 21, 17, 17, 17], 'N' => [17, 17, 25, 21, 19, 17, 17],
        'O' => [14, 17, 17, 17, 17, 17, 14], 'P' => [30, 17, 17, 30, 16, 16, 16], 'Q' => [14, 17, 17, 17, 21, 18, 13],
        'R' => [30, 17, 17, 30, 20, 18, 17], 'S' => [15, 16, 16, 14, 1, 1, 30], 'T' => [31, 4, 4, 4, 4, 4, 4],
        'U' => [17, 17, 17, 17, 17, 17, 14], 'V' => [17, 17, 17, 17, 17, 10, 4], 'W' => [17, 17, 17, 21, 21, 21, 10],
        'X' => [17, 17, 10, 4, 10, 17, 17], 'Y' => [17, 17, 17, 10, 4, 4, 4], 'Z' => [31, 1, 2, 4, 8, 16, 31],
        '.' => [0, 0, 0, 0, 0, 12, 12], ':' => [0, 12, 12, 0, 12, 12, 0], '%' => [24, 25, 2, 4, 8, 19, 3],
        '/' => [0, 1, 2, 4, 8, 16, 0], '-' => [0, 0, 0, 31, 0, 0, 0], '|' => [4, 4, 4, 4, 4, 4, 4],
        _ => [0; 7],
    }
}

impl Hud {
    pub fn clear(&mut self) {
        self.vertices.clear();
    }

    pub fn rect(&mut self, x: f32, y: f32, w: f32, h: f32, color: [u8; 4]) {
        for pos in [[x, y], [x, y + h], [x + w, y], [x + w, y], [x, y + h], [x + w, y + h]] {
            self.vertices.push(HudVertex { pos, color });
        }
    }

    pub fn text_width(s: &str, px: f32) -> f32 {
        s.chars().count() as f32 * 6.0 * px
    }

    pub fn text(&mut self, x: f32, y: f32, px: f32, s: &str) {
        for (pass, color, off) in [(0, [0, 0, 0, 200], px * 0.7), (1, [255, 255, 255, 255], 0.0)] {
            let _ = pass;
            for (i, c) in s.chars().enumerate() {
                for (row, bits) in glyph(c).iter().enumerate() {
                    for col in 0..5 {
                        if bits & (16 >> col) != 0 {
                            self.rect(x + (i * 6 + col) as f32 * px + off, y + row as f32 * px + off, px, px, color);
                        }
                    }
                }
            }
        }
    }

    pub fn button(&mut self, r: [f32; 4], label: &str, active: bool) {
        self.rect(r[0], r[1], r[2], r[3], if active { [255, 255, 255, 90] } else { [0, 0, 0, 90] });
        // Fits the label inside both the height and the width of the button.
        let px = (r[3] / 22.0).min(r[2] / (label.len() as f32 * 6.0 + 4.0)).floor().max(2.0);
        let w = Self::text_width(label, px);
        self.text(r[0] + (r[2] - w) * 0.5, r[1] + (r[3] - 7.0 * px) * 0.5, px, label);
    }
}
