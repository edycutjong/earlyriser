//! What a page holds. A page has four parts of 1 KiB, and each part was written by one write, which has a number.
//! Every 8 bytes of a part follow from the write's number, the page and the place, so a wrong byte says what it is:
//! nothing, an older write, another page, or half of two.

use crate::module::PAGE;

pub const WORDS: usize = PAGE / 8;
pub const PARTS: usize = 4;
pub const PART_WORDS: usize = WORDS / PARTS;
/// The number of the write that every page starts with: all zeros.
pub const NOTHING: u64 = 0;
/// What no page ever holds.
pub const FORGOTTEN: u64 = 0xdead_beef_dead_beef;
/// A part nobody can say anything about any more.
const ANYTHING: u64 = u64::MAX;
const PLACE: u64 = 0x5bd1_e995_7f4a_7c15;

const PAGE_BITS: u32 = 20;

fn mixed(mut value: u64) -> u64 {
    value = (value ^ (value >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    value = (value ^ (value >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    value ^ (value >> 31)
}

/// The first word of a part names its write and its page; the others follow from it.
fn first(write: u64, page: usize) -> u64 {
    ((write << PAGE_BITS) | page as u64) ^ PLACE
}

pub fn word(write: u64, page: usize, at: usize) -> u64 {
    match (write, at) {
        (NOTHING, _) => 0,
        (_, 0) => first(write, page),
        _ => mixed(first(write, page).wrapping_add((at as u64).wrapping_mul(0x9e37_79b9_7f4a_7c15))),
    }
}

pub fn fill(part: &mut [u64], write: u64, page: usize) {
    for (at, into) in part.iter_mut().enumerate() {
        *into = word(write, page, at);
    }
}

/// What one part may hold: the write it is from, or two while it isn't known which of them was first.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Part {
    a: u64,
    b: u64,
}

impl Part {
    pub const fn of(write: u64) -> Self {
        Self { a: write, b: write }
    }

    /// Either this or the other, word by word.
    pub fn or(self, other: Self) -> Self {
        let mut all = [self.a, self.b, other.a, other.b];
        all.sort_unstable();
        let mut kept = [ANYTHING; 4];
        let mut count = 0;
        for write in all {
            if count == 0 || kept[count - 1] != write {
                kept[count] = write;
                count += 1;
            }
        }
        match count {
            1 => Self::of(kept[0]),
            2 => Self { a: kept[0], b: kept[1] },
            _ => Self { a: ANYTHING, b: ANYTHING },
        }
    }

    fn is_open(self) -> bool {
        self.b == ANYTHING
    }

    fn allows(self, page: usize, at: usize, found: u64) -> bool {
        self.is_open() || found == word(self.a, page, at) || found == word(self.b, page, at)
    }
}

/// What a page may hold.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Page(pub [Part; PARTS]);

impl Page {
    pub const NOTHING: Self = Self([Part::of(NOTHING); PARTS]);

    pub const fn of(write: u64) -> Self {
        Self([Part::of(write); PARTS])
    }

    /// Whether some part may hold anything, because too many writes met there.
    pub fn is_open(&self) -> bool {
        self.0.iter().any(|part| part.is_open())
    }

    pub fn or(self, other: Self) -> Self {
        let mut both = self;
        for (part, other) in both.0.iter_mut().zip(other.0) {
            *part = part.or(other);
        }
        both
    }

    /// This page after a write to some of its parts.
    pub fn after(mut self, parts: std::ops::Range<usize>, write: u64) -> Self {
        self.0[parts].fill(Part::of(write));
        self
    }
}

/// Whether each byte of the word is from one of the pages. A processor's own loads and stores move a word at once. A
/// copy in a system call need not: when it finds the page unmapped, arm64 tries one byte, and goes on from the second
/// in another copy. `torn/torn.c` shows it on memory that no module has anything to do with.
fn halves(allowed: &[Page], part: usize, page: usize, at: usize, found: u64) -> bool {
    let from = |byte: u32| {
        allowed.iter().flat_map(|page| [page.0[part].a, page.0[part].b]).any(|write| {
            let right = word(write, page, at);
            (right ^ found) >> (8 * byte) & 0xff == 0
        })
    };
    (0..8).all(from)
}

/// The first word that has a byte none of the pages allows, if there is one. While a page is being written, each word is
/// from one of the writes that began before the look ended, and not before the last one that was done when it began, or
/// its bytes are.
pub fn differs(found: &[u64; WORDS], page: usize, allowed: &[Page]) -> Option<usize> {
    for part in 0..PARTS {
        let words = &found[part * PART_WORDS..(part + 1) * PART_WORDS];
        for (at, found) in words.iter().enumerate() {
            if !allowed.iter().any(|allowed| allowed.0[part].allows(page, at, *found))
                && !halves(allowed, part, page, at, *found)
            {
                return Some(part * PART_WORDS + at);
            }
        }
    }
    None
}

fn named(found: &[u64; WORDS], part: usize) -> String {
    let words = &found[part * PART_WORDS..(part + 1) * PART_WORDS];
    if words.iter().all(|word| *word == 0) {
        return "all zeros".into();
    }
    let read = words[0] ^ PLACE;
    let (write, page) = (read >> PAGE_BITS, (read & ((1 << PAGE_BITS) - 1)) as usize);
    let same = words.iter().enumerate().take_while(|(at, found)| **found == word(write, page, *at)).count();
    match same {
        0 => format!("nothing we wrote ({:#x} ...)", words[0]),
        PART_WORDS => format!("page {page} as write {write} left it"),
        _ => format!("page {page} as write {write} left it, but only its first {} bytes", same * 8),
    }
}

/// In words: what was found, and what was allowed.
pub fn explain(found: &[u64; WORDS], page: usize, allowed: &[Page]) -> String {
    let mut text = String::new();
    for part in 0..PARTS {
        let mut writes: Vec<String> = Vec::new();
        for allowed in allowed {
            for write in [allowed.0[part].a, allowed.0[part].b] {
                let write = if write == NOTHING { "zeros".into() } else { format!("write {write}") };
                if !writes.contains(&write) {
                    writes.push(write);
                }
            }
        }
        text += &format!("\n    part {part}: found {}; right would be page {page}, {}", named(found, part), writes.join(" or "));
    }
    text
}

/// The bytes of a page that is known, as they are handed in.
pub fn copy(holds: Page, page: usize, into: &mut [u64]) {
    for (part, words) in holds.0.iter().zip(into.chunks_exact_mut(PART_WORDS)) {
        assert_eq!(part.a, part.b, "a page is handed in that isn't known");
        fill(words, part.a, page);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn made(page: usize, writes: [u64; PARTS]) -> [u64; WORDS] {
        let mut found = [0; WORDS];
        for (part, write) in writes.into_iter().enumerate() {
            fill(&mut found[part * PART_WORDS..(part + 1) * PART_WORDS], write, page);
        }
        found
    }

    #[test]
    fn a_page_is_what_was_written_and_nothing_else() {
        let right = Page::of(7);
        assert_eq!(differs(&made(3, [7; 4]), 3, &[right]), None);
        assert_eq!(differs(&made(3, [6; 4]), 3, &[right]), Some(0), "an older write");
        assert_eq!(differs(&made(4, [7; 4]), 3, &[right]), Some(0), "another page");
        assert_eq!(differs(&made(3, [0; 4]), 3, &[right]), Some(0), "nothing");
        assert_eq!(differs(&made(3, [7, 7, 6, 7]), 3, &[right]), Some(2 * PART_WORDS), "a part of an older write");
        let mut torn = made(3, [7; 4]);
        torn[300..].fill(0);
        assert_eq!(differs(&torn, 3, &[right]), Some(300), "zeros in the middle of a part");
    }

    #[test]
    fn while_a_write_goes_on_each_word_is_from_before_or_after() {
        let (before, after) = (Page::of(7), Page::of(7).after(1..2, 8));
        let mut found = made(3, [7; 4]);
        let halfway = made(3, [7, 8, 7, 7]);
        found[PART_WORDS..PART_WORDS + 50].copy_from_slice(&halfway[PART_WORDS..PART_WORDS + 50]);
        assert_eq!(differs(&found, 3, &[before, after]), None);
        assert_eq!(differs(&found, 3, &[after]), Some(PART_WORDS + 50));
        assert_eq!(differs(&found, 3, &[before]), Some(PART_WORDS));
        assert_eq!(differs(&made(3, [8; 4]), 3, &[before, after]), Some(0), "the write was to one part");
    }

    #[test]
    fn a_word_may_come_in_halves_but_every_byte_is_from_before_or_after() {
        let (before, after) = (Page::of(NOTHING), Page::of(7));
        let mut found = made(3, [0; 4]);
        found[40] = word(7, 3, 40) & !0xff;
        assert_ne!(word(7, 3, 40) & 0xff, 0);
        assert_eq!(differs(&found, 3, &[before, after]), None, "the first byte from before, the rest from after");
        assert_eq!(differs(&found, 3, &[before]), Some(40));
        assert_eq!(differs(&found, 3, &[after]), Some(0));
        found[40] ^= 0x0100;
        assert_eq!(differs(&found, 3, &[before, after]), Some(40), "a byte from neither");
    }

    #[test]
    fn two_are_allowed_and_a_third_opens_the_part() {
        let two = Page::of(1).or(Page::of(2));
        assert_eq!(differs(&made(9, [1; 4]), 9, &[two]), None);
        assert_eq!(differs(&made(9, [2; 4]), 9, &[two]), None);
        assert_eq!(differs(&made(9, [3; 4]), 9, &[two]), Some(0));
        assert_eq!(two.or(Page::of(2)), two);
        assert_eq!(differs(&made(9, [4; 4]), 9, &[two.or(Page::of(3))]), None);
    }

    #[test]
    fn a_wrong_page_is_named() {
        let text = explain(&made(5, [6, 0, 7, 7]), 5, &[Page::of(7)]);
        assert!(text.contains("part 0: found page 5 as write 6 left it; right would be page 5, write 7"), "{text}");
        assert!(text.contains("part 1: found all zeros"), "{text}");
    }
}
