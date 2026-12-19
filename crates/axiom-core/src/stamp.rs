//! The stamp: the first line of a file, which says who approved the text
//! under it, when, at which commit, and names the hash of that text
//! (docs/sketch/19-approval.axiom).
//!
//! ```text
//! @approved by "sam" at 2026-12-06T08:14Z commit "8107d60" hash "sha256:9f2c41d0" sig "c2lnbmVk"
//! ```
//!
//! This module reads the line and says whether the text under it is still
//! the text the stamp names. It does not check the signature: there is no
//! signer yet, so a stamp whose hash fits reads `unverified`, never
//! `approved`. It reports nothing as a finding; a file without a stamp reads
//! `none`.

axiom_records!(stamp);

/// Reads the stamp of `text`.
pub fn stamp(text: &str) -> Stamp {
    let text = text.strip_prefix('\u{feff}').unwrap_or(text);
    let (first, body) = match text.find('\n') {
        Some(at) => (&text[..at], &text[at + 1..]),
        None => (text, ""),
    };
    let first = first.strip_suffix('\r').unwrap_or(first);
    let mut stamp = Stamp {
        state: "none",
        by: None,
        at: None,
        commit: None,
        hash: None,
        sig: None,
        body: hex(&sha256(body.as_bytes())),
        end: 0,
    };
    if !first.starts_with('@') {
        return stamp;
    }
    let line = Digest {
        data: first.as_bytes(),
        words: [const { Cell::new(0) }; 136],
    };
    let fields = stamp_fields(first.len() as i64, &mut (), &line);
    let marker = fields.at(0, 0);
    if marker == 0 {
        return stamp;
    }
    stamp.end = first.encode_utf16().count();
    for (i, slot) in [
        &mut stamp.by,
        &mut stamp.at,
        &mut stamp.commit,
        &mut stamp.hash,
        &mut stamp.sig,
    ]
    .into_iter()
    .enumerate()
    {
        let row = i as i64 + 1;
        let start = fields.at(0, row) as usize;
        if start == 0 {
            continue;
        }
        let raw = &first[start..fields.at(1, row) as usize];
        *slot = Some(if fields.at(2, row) == 0 {
            raw.to_owned()
        } else {
            let mut chars = raw.chars();
            std::iter::from_fn(|| match chars.next()? {
                '\\' => chars.next(),
                c => Some(c),
            })
            .collect()
        });
    }
    stamp.state = stamp_state(
        marker,
        stamp.hash.clone().unwrap_or_default(),
        stamp.body.clone(),
    )
    .as_str();
    stamp
}

pub(crate) fn hex(bytes: &[u8]) -> String {
    const DIGITS: &[u8] = b"0123456789abcdef";
    let mut out = String::with_capacity(2 * bytes.len());
    for &b in bytes {
        out.push(DIGITS[(b >> 4) as usize] as char);
        out.push(DIGITS[(b & 15) as usize] as char);
    }
    out
}

use crate::digest_core::{
    stamp_digest, stamp_fields, stamp_initial, stamp_state, Open, Storage, Terminal,
};
use std::cell::Cell;

struct Digest<'a> {
    data: &'a [u8],
    words: [Cell<u32>; 136],
}

impl Storage for () {}
impl Terminal for () {}

impl Open for Digest<'_> {
    fn digest_input<E: Terminal + Storage>(&self, i: i64, _: &mut E) -> i64 {
        self.data[i as usize].into()
    }

    fn digest_get<E: Storage>(&self, slot: i64, _: &mut E) -> i64 {
        self.words[(slot - 1_500_000) as usize].get().into()
    }

    fn digest_put<E: Storage>(&self, slot: i64, word: i64, _: &mut E) -> i64 {
        self.words[(slot - 1_500_000) as usize].set(word.try_into().expect("32-bit digest word"));
        0
    }

    fn sha_rotate<E: Storage>(&self, x: i64, n: i64, _: &mut E) -> i64 {
        (x as u32).rotate_right(n as u32).into()
    }

    fn sha_logic<E: Storage>(&self, x: i64, y: i64, z: i64, slot: i64, _: &mut E) -> i64 {
        match slot {
            1 => x ^ y ^ z,
            16 => (x & y) ^ (!x & z),
            256 => (x & y) ^ (x & z) ^ (y & z),
            _ => unreachable!("unknown digest operation"),
        }
    }
}

/// SHA-256 of the original bytes, using the compiler's Axiom implementation.
pub fn sha256(data: &[u8]) -> [u8; 32] {
    static INITIAL: std::sync::LazyLock<[u32; 136]> = std::sync::LazyLock::new(|| {
        let input = Digest {
            data: &[],
            words: [const { Cell::new(0) }; 136],
        };
        stamp_initial(0, &mut (), &input);
        input.words.map(Cell::into_inner)
    });
    let input = Digest {
        data,
        words: INITIAL.map(Cell::new),
    };
    stamp_digest(data.len() as i64, &mut (), &input);
    std::array::from_fn(|i| input.words[i / 4].get().to_be_bytes()[i % 4])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sha256_gives_the_known_values() {
        assert_eq!(
            hex(&sha256(b"")),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        );
        assert_eq!(
            hex(&sha256(b"abc")),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
        // Two blocks, and a length that needs a block of its own for the padding.
        assert_eq!(
            hex(&sha256(
                b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
            )),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        );
        assert_eq!(
            hex(&sha256(&[b'a'; 64])),
            "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb"
        );
    }

    #[test]
    fn a_file_without_a_stamp_reads_none_and_a_draft_reads_draft() {
        assert_eq!(stamp("Port = {a, b}\n").state, "none");
        assert_eq!(stamp("Port = {a, b}\n").end, 0);
        assert_eq!(stamp("@draft\nanything ((").state, "draft");
        assert_eq!(stamp("@approved-by nobody\n").state, "none");
    }

    #[test]
    fn a_stamp_names_the_text_under_it() {
        let body = "Port = {a, b}\n";
        let hash = hex(&sha256(body.as_bytes()));
        let line = format!(
            "@approved by \"sam\" at 2026-12-06T08:14Z commit \"8107d60\" hash \"sha256:{}\" sig \"c2lnbmVk\"",
            &hash[..8]
        );
        let read = stamp(&format!("{line}\n{body}"));
        // The hash fits; the signature is not checked, so it is not `approved`.
        assert_eq!(read.state, "unverified");
        assert_eq!(read.by.as_deref(), Some("sam"));
        assert_eq!(read.at.as_deref(), Some("2026-12-06T08:14Z"));
        assert_eq!(read.commit.as_deref(), Some("8107d60"));
        assert_eq!(read.sig.as_deref(), Some("c2lnbmVk"));
        assert_eq!(read.end, line.len());
        assert_eq!(read.body, hash);
        // An edit leaves the stamp where it is; it then reads changed.
        let edited = stamp(&format!("{line}\n{body}x: Port = a\n"));
        assert_eq!(edited.state, "changed");
        // A line break of the other kind after the stamp does not change the text under it.
        assert_eq!(stamp(&format!("{line}\r\n{body}")).state, "unverified");
    }

    #[test]
    fn a_stamp_without_a_hash_cannot_be_read() {
        assert_eq!(stamp("@approved by \"sam\"\nx\n").state, "unreadable");
        assert_eq!(
            stamp("@approved hash \"sha256:12\"\nx\n").state,
            "unreadable"
        );
    }
}
