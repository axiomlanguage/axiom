//! Minimal memory-only ABI. Caller owns input/output buffers and frees both.
use std::cell::Cell;
thread_local! {static RESULT_LEN:Cell<usize>=const{Cell::new(0)};}
#[no_mangle]
pub extern "C" fn axiom_alloc(length: usize) -> *mut u8 {
    Box::into_raw(vec![0u8; length].into_boxed_slice()) as *mut u8
}
#[no_mangle]
pub unsafe extern "C" fn axiom_free(pointer: *mut u8, length: usize) {
    // SAFETY: the JS bridge passes the exact pointer/length returned by this module, once.
    drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(pointer, length)) });
}
#[no_mangle]
pub unsafe extern "C" fn axiom_call(pointer: *const u8, length: usize) -> *mut u8 {
    // SAFETY: the input is allocated by axiom_alloc and initialized by the bridge.
    let input = unsafe { std::slice::from_raw_parts(pointer, length) };
    let result = serde_json::from_slice(input)
        .map_err(|e| e.to_string())
        .and_then(crate::bridge::dispatch);
    let output = match result {
        Ok(v) => serde_json::json!({"ok":v}),
        Err(e) => serde_json::json!({"error":e}),
    };
    let bytes = serde_json::to_vec(&output)
        .expect("JSON value serialization")
        .into_boxed_slice();
    RESULT_LEN.with(|l| l.set(bytes.len()));
    Box::into_raw(bytes) as *mut u8
}
#[no_mangle]
pub extern "C" fn axiom_result_len() -> usize {
    RESULT_LEN.with(Cell::get)
}

// Injective editor-only UTF-16 transport. Native UTF-8 input never passes here.
const SURROGATE_START: u32 = 0xF0000;
const ESCAPE: char = '\u{f0800}';
pub(crate) fn logical_char(text: &str) -> (char, usize, usize) {
    let mut chars = text.chars();
    let c = chars.next().expect("nonempty logical character");
    if c == ESCAPE {
        if let Some(original) = chars.next() {
            return (
                original,
                c.len_utf8() + original.len_utf8(),
                original.len_utf16(),
            );
        }
    }
    let width = if (SURROGATE_START..SURROGATE_START + 2048).contains(&(c as u32)) {
        1
    } else {
        c.len_utf16()
    };
    (c, c.len_utf8(), width)
}
pub(crate) fn utf16_units(text: &str) -> Vec<u16> {
    let mut units = Vec::new();
    let mut i = 0;
    while i < text.len() {
        let (c, bytes, width) = logical_char(&text[i..]);
        if width == 1 && (SURROGATE_START..SURROGATE_START + 2048).contains(&(c as u32)) {
            units.push((0xD800 + c as u32 - SURROGATE_START) as u16);
        } else {
            let mut buf = [0; 2];
            units.extend_from_slice(c.encode_utf16(&mut buf));
        }
        i += bytes;
    }
    units
}
pub(crate) fn from_utf16(units: impl IntoIterator<Item = u16>) -> String {
    let mut out = String::new();
    for c in char::decode_utf16(units) {
        match c {
            Ok(c) => {
                if (SURROGATE_START..=ESCAPE as u32).contains(&(c as u32)) {
                    out.push(ESCAPE);
                }
                out.push(c);
            }
            Err(e) => out.push(
                char::from_u32(SURROGATE_START + u32::from(e.unpaired_surrogate()) - 0xD800)
                    .unwrap(),
            ),
        }
    }
    out
}

pub(crate) fn canonical_json_string(raw: &str) -> Option<String> {
    let inner = raw.strip_prefix('"')?.strip_suffix('"')?;
    let mut units = Vec::new();
    let mut i = 0;
    while i < inner.len() {
        let (c, bytes, _) = logical_char(&inner[i..]);
        if c == '\\' {
            i += bytes;
            let escape = inner[i..].chars().next()?;
            i += escape.len_utf8();
            if escape == 'u' {
                let digits = inner.get(i..i + 4)?;
                if !digits.bytes().all(|b| b.is_ascii_hexdigit()) {
                    return None;
                }
                units.push(u16::from_str_radix(digits, 16).ok()?);
                i += 4;
            } else {
                units.push(match escape {
                    '"' => 34,
                    '\\' => 92,
                    '/' => 47,
                    'b' => 8,
                    'f' => 12,
                    'n' => 10,
                    'r' => 13,
                    't' => 9,
                    _ => return None,
                });
            }
        } else {
            if c == '"' || c <= '\u{1f}' {
                return None;
            }
            units.extend(utf16_units(&inner[i..i + bytes]));
            i += bytes;
        }
    }
    serde_json::to_string(&from_utf16(units)).ok()
}

pub(crate) fn native_string(text: &str) -> Option<String> {
    String::from_utf16(&utf16_units(text)).ok()
}
pub(crate) fn encode_native_string(text: &str) -> String {
    from_utf16(text.encode_utf16())
}
