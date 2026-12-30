//! Pure-Rust uncompressed RGBA32 PNG encoder (CRC-32 + Adler-32 + stored zlib block)
//! and straight-alpha un-premultiplication utilities for extracted 32x32 Win32 process icons.

pub fn compute_png_crc32(data: &[u8]) -> u32 {
    let mut crc: u32 = 0xFFFF_FFFF;
    for &b in data {
        crc ^= b as u32;
        for _ in 0..8 {
            if (crc & 1) != 0 {
                crc = (crc >> 1) ^ 0xEDB8_8320;
            } else {
                crc >>= 1;
            }
        }
    }
    !crc
}

fn append_png_chunk(out: &mut Vec<u8>, chunk_type: &[u8; 4], payload: &[u8]) {
    out.extend_from_slice(&(payload.len() as u32).to_be_bytes());
    let type_offset = out.len();
    out.extend_from_slice(chunk_type);
    out.extend_from_slice(payload);
    let crc = compute_png_crc32(&out[type_offset..]);
    out.extend_from_slice(&crc.to_be_bytes());
}

/// Encodes an RGBA32 pixel buffer (`width * height * 4` bytes) into a valid PNG image
/// using a stored zlib block (`height * (1 + width * 4) <= 65535`).
pub fn encode_rgba32_png(rgba: &[u8], width: u32, height: u32) -> Vec<u8> {
    if width == 0 || height == 0 {
        return Vec::new();
    }
    let expected = (width as usize)
        .saturating_mul(height as usize)
        .saturating_mul(4);
    if rgba.len() != expected {
        return Vec::new();
    }
    let row_bytes = (width as usize) * 4;
    let raw_len = (height as usize) * (1 + row_bytes);
    if raw_len > 65_535 {
        return Vec::new();
    }

    let mut raw = Vec::with_capacity(raw_len);
    for y in 0..(height as usize) {
        raw.push(0); // PNG filter type 0 (None)
        let start = y * row_bytes;
        raw.extend_from_slice(&rgba[start..start + row_bytes]);
    }

    let mut s1: u32 = 1;
    let mut s2: u32 = 0;
    for &b in &raw {
        s1 = (s1 + b as u32) % 65_521;
        s2 = (s2 + s1) % 65_521;
    }
    let adler = (s2 << 16) | s1;

    let mut zstream = Vec::with_capacity(raw.len() + 11);
    zstream.push(0x78); // zlib header (deflate, 32K window)
    zstream.push(0x01); // FCHECK
    zstream.push(0x01); // final stored block (BFINAL=1, BTYPE=00)
    let len16 = raw.len() as u16;
    let nlen16 = !len16;
    zstream.extend_from_slice(&len16.to_le_bytes());
    zstream.extend_from_slice(&nlen16.to_le_bytes());
    zstream.extend_from_slice(&raw);
    zstream.extend_from_slice(&adler.to_be_bytes());

    let mut png = Vec::with_capacity(zstream.len() + 64);
    png.extend_from_slice(&[0x89, b'P', b'N', b'G', b'\r', b'\n', 0x1A, b'\n']);

    let mut ihdr = [0u8; 13];
    ihdr[0..4].copy_from_slice(&width.to_be_bytes());
    ihdr[4..8].copy_from_slice(&height.to_be_bytes());
    ihdr[8] = 8; // bit depth
    ihdr[9] = 6; // color type RGBA
    append_png_chunk(&mut png, b"IHDR", &ihdr);
    append_png_chunk(&mut png, b"IDAT", &zstream);
    append_png_chunk(&mut png, b"IEND", &[]);
    png
}

/// Converts premultiplied Win32 BGRA pixels (or legacy 24-bit BGRA + mask) into straight RGBA32.
pub fn bgra_dib_to_straight_rgba(bgra: &[u8], mask_opaque: Option<&[u8]>) -> Vec<u8> {
    let pixel_count = bgra.len() / 4;
    let has_alpha = bgra.chunks_exact(4).any(|px| px[3] != 0);
    let mut rgba = vec![0u8; pixel_count * 4];

    for (i, px) in bgra.chunks_exact(4).enumerate() {
        let b = px[0];
        let g = px[1];
        let r = px[2];
        let a = if has_alpha {
            px[3]
        } else {
            mask_opaque.and_then(|m| m.get(i).copied()).unwrap_or(255)
        };
        if a == 0 {
            continue;
        }
        let out = &mut rgba[i * 4..i * 4 + 4];
        if has_alpha && a < 255 {
            let a_i = a as u32;
            let ur = ((r as u32) * 255 + (a_i / 2)) / a_i;
            let ug = ((g as u32) * 255 + (a_i / 2)) / a_i;
            let ub = ((b as u32) * 255 + (a_i / 2)) / a_i;
            out[0] = ur.min(255) as u8;
            out[1] = ug.min(255) as u8;
            out[2] = ub.min(255) as u8;
        } else {
            out[0] = r;
            out[1] = g;
            out[2] = b;
        }
        out[3] = a;
    }
    rgba
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encodes_valid_32x32_rgba_png() {
        let mut pixels = vec![0u8; 32 * 32 * 4];
        pixels[0] = 30;
        pixels[1] = 144;
        pixels[2] = 255;
        pixels[3] = 255;
        let png = encode_rgba32_png(&pixels, 32, 32);
        assert!(png.starts_with(&[0x89, b'P', b'N', b'G', b'\r', b'\n', 0x1A, b'\n']));
        assert!(png.len() > 32 * 32 * 4);
        assert_eq!(&png[png.len() - 8..png.len() - 4], b"IEND");
    }

    #[test]
    fn unpremultiplies_win32_bgra_accurately() {
        // 50% alpha pure red in premultiplied Win32 BGRA: B=0, G=0, R=128, A=128
        let bgra = [0u8, 0, 128, 128];
        let rgba = bgra_dib_to_straight_rgba(&bgra, None);
        assert_eq!(rgba, vec![255, 0, 0, 128]);
    }
}
