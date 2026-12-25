//! The plain copy: what every page of every region has to read as, kept without a look at how the module does it.

use std::ops::Range;
use std::sync::atomic::{AtomicBool, Ordering, fence};
use std::sync::{Arc, Mutex, MutexGuard, RwLock};

use crate::content::{self, NOTHING, PART_WORDS, Page, WORDS};
use crate::module::{Mapping, Name, PAGE, Run};
use crate::report::{COUNTS, count, wrong};

/// A layer on its way in: which pages will come and which are there for sure.
pub struct Fill {
    pub runs: Vec<Run>,
    pub declared: usize,
    pub laid: Vec<AtomicBool>,
    pub finished: AtomicBool,
    pub failed: AtomicBool,
}

impl Fill {
    pub fn of(pages: &[Option<Page>]) -> Self {
        let mut runs: Vec<Run> = Vec::new();
        for (page, _) in pages.iter().enumerate().filter(|(_, page)| page.is_some()) {
            let from = (page * PAGE) as u64;
            match runs.last_mut() {
                Some(run) if run.from + run.size == from => run.size += PAGE as u64,
                _ => runs.push(Run { from, size: PAGE as u64 }),
            }
        }
        Self {
            declared: pages.iter().flatten().count(),
            runs,
            laid: pages.iter().map(|_| AtomicBool::new(false)).collect(),
            finished: AtomicBool::new(false),
            failed: AtomicBool::new(false),
        }
    }

    pub fn is_laid(&self, page: usize) -> bool {
        self.laid[page].load(Ordering::Acquire)
    }
}

pub struct Layer {
    pub name: Name,
    pub pages: Vec<Option<Page>>,
    pub is_file: bool,
    pub fill: Option<Fill>,
    /// Pages that were being written when the layer was frozen: it has them or not.
    pub unsure: Vec<bool>,
}

impl Layer {
    fn page(&self, page: usize) -> Option<Page> {
        self.pages.get(page).copied().flatten()
    }

    pub fn without_pages(name: Name, pages: usize) -> Self {
        Self { name, pages: vec![None; pages], is_file: false, fill: None, unsure: Vec::new() }
    }

    fn is_unsure(&self, page: usize) -> bool {
        self.unsure.get(page).copied().unwrap_or(false)
    }

    /// Whether a look for the page may meet LATE in this layer.
    fn may_be_late(&self, page: usize) -> bool {
        self.fill.as_ref().is_some_and(|fill| self.page(page).is_some() && !fill.is_laid(page))
    }

    fn may_fail(&self, page: usize) -> bool {
        self.fill.as_ref().is_some_and(|fill| fill.failed.load(Ordering::Acquire)) && self.may_be_late(page)
    }

    pub fn is_whole(&self) -> bool {
        self.fill.as_ref().is_none_or(|fill| fill.finished.load(Ordering::Acquire))
    }
}

pub struct Chain {
    pub under: Vec<Arc<Layer>>,
    pub own: Name,
}

impl Chain {
    pub fn below(&self, page: usize) -> Page {
        self.under.iter().rev().find_map(|layer| layer.page(page)).unwrap_or(Page::NOTHING)
    }

    /// Asks the layer in which a look for the page ends, or each in which it may. What an older one lacks is no excuse
    /// where a newer one has the page.
    fn ends_where(&self, page: usize, is: impl Fn(&Layer) -> bool) -> bool {
        for layer in self.under.iter().rev().filter(|layer| layer.page(page).is_some()) {
            if is(layer) {
                return true;
            }
            if !layer.is_unsure(page) {
                return false;
            }
        }
        false
    }
}

struct State {
    /// Everything the page has held or is being made to hold, in order.
    was: Vec<Page>,
    /// The last of them that is there for sure.
    done: usize,
    own: Option<Page>,
    coming: Option<Page>,
    /// The machine's own page is being given back, and it may be gone already.
    going: bool,
    /// How often one was given back over a late page.
    late_again: usize,
}

impl State {
    fn has_own(&self) -> bool {
        self.own.is_some() && !self.going
    }
}

struct Cell {
    state: Mutex<State>,
    writer: Mutex<()>,
}

pub struct Region {
    pub name: Name,
    pub memory: Name,
    pub maps: Vec<Mapping>,
    pub chain: RwLock<Chain>,
    cells: Vec<Cell>,
}

/// A page looked at: from which state on its content counts.
#[derive(Clone, Copy)]
pub struct Look {
    page: usize,
    since: usize,
    late: bool,
    late_again: usize,
}

/// A write that has begun.
pub struct Writing<'a> {
    region: &'a Region,
    page: usize,
    after: Page,
    _alone: MutexGuard<'a, ()>,
}

fn locked<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|_| wrong("a thread of the checker panicked"))
}

impl Region {
    pub fn new(name: Name, memory: Name, maps: Vec<Mapping>, chain: Chain, pages: usize) -> Self {
        let cells = (0..pages)
            .map(|page| Cell {
                state: Mutex::new(State {
                    was: vec![chain.below(page)],
                    done: 0,
                    own: None,
                    coming: None,
                    going: false,
                    late_again: 0,
                }),
                writer: Mutex::new(()),
            })
            .collect();
        Self { name, memory, maps, chain: RwLock::new(chain), cells }
    }

    /// The page was put into the region's own layer before anybody had its memory.
    pub fn put(&self, page: usize, holds: Page) {
        let mut state = locked(&self.cells[page].state);
        state.was = vec![holds];
        state.own = Some(holds);
    }

    pub fn pages(&self) -> usize {
        self.cells.len()
    }

    pub fn chain(&self) -> std::sync::RwLockReadGuard<'_, Chain> {
        self.chain.read().unwrap_or_else(|_| wrong("a thread of the checker panicked"))
    }

    /// Whether the machine may meet a page here that will never come.
    pub fn may_fail(&self, page: usize) -> bool {
        let chain = self.chain();
        !locked(&self.cells[page].state).has_own() && chain.ends_where(page, |layer| layer.may_fail(page))
    }

    pub fn look(&self, page: usize) -> Look {
        let chain = self.chain();
        let state = locked(&self.cells[page].state);
        let late = !state.has_own() && chain.ends_where(page, |layer| layer.may_be_late(page));
        let look = Look { page, since: state.done, late, late_again: state.late_again };
        drop(state);
        drop(chain);
        fence(Ordering::SeqCst);
        look
    }

    /// Compares what was read since the look with what the page may have held meanwhile.
    pub fn compare(&self, look: Look, found: &[u64; WORDS], how: &str) {
        fence(Ordering::SeqCst);
        let state = locked(&self.cells[look.page].state);
        let allowed = &state.was[look.since..];
        count(&COUNTS.pages_compared);
        if allowed.len() > 1 {
            count(&COUNTS.changing);
        }
        if allowed.iter().any(Page::is_open) {
            count(&COUNTS.open);
        }
        if let Some(at) = content::differs(found, look.page, allowed) {
            let text = content::explain(found, look.page, allowed);
            let own = if state.own.is_some() { ", which has a page of its own there" } else { "" };
            drop(state);
            let chain = self.chain();
            let layers: Vec<String> = chain
                .under
                .iter()
                .map(|layer| {
                    let has = match layer.page(look.page) {
                        None => "no page",
                        Some(_) if !layer.may_be_late(look.page) => "has it",
                        Some(_) => "late or just laid",
                    };
                    format!("{} ({has}{})", layer.name, if layer.is_whole() { "" } else { ", not whole" })
                })
                .collect();
            wrong(&format!(
                "WRONG BYTES at word {at} of page {}, by {how}, region {}{own}{text}\n    its layers, oldest first: {}",
                look.page,
                self.name,
                layers.join(", ")
            ));
        }
    }

    /// An access that was answered with an error; right only where a page can't come.
    pub fn refused(&self, look: Look, how: &str, error: &str) {
        if !self.may_fail(look.page) {
            wrong(&format!("{how} of page {} of region {} ended with {error}", look.page, self.name));
        }
        count(&COUNTS.failed_faults);
    }

    /// A look that doesn't wait was refused; right only where a page was still missing when it began, or was given back
    /// over a missing one since.
    pub fn was_late(&self, looks: &[Look]) -> bool {
        looks.iter().any(|look| look.late || locked(&self.cells[look.page].state).late_again != look.late_again)
    }

    /// Begins a write to some parts of a page, unless somebody else is at it.
    pub fn begin(&self, page: usize, parts: Range<usize>, write: u64) -> Option<Writing<'_>> {
        let alone = self.cells[page].writer.try_lock().ok()?;
        let chain = self.chain();
        let mut state = locked(&self.cells[page].state);
        let after = state.was[state.was.len() - 1].after(parts, write);
        state.was.push(after);
        state.coming = Some(after);
        drop(state);
        drop(chain);
        Some(Writing { region: self, page, after, _alone: alone })
    }

    /// Gives the page back with `release`: from then on the machine sees what the layers below have.
    pub fn release(&self, page: usize, release: impl FnOnce()) -> bool {
        let Ok(_alone) = self.cells[page].writer.try_lock() else {
            return false;
        };
        let chain = self.chain();
        let below = chain.below(page);
        let mut state = locked(&self.cells[page].state);
        state.was.push(below);
        if state.own.is_some() && chain.ends_where(page, |layer| layer.may_be_late(page)) {
            state.late_again += 1;
            count(&COUNTS.late_again);
        }
        state.going = true;
        drop(state);
        release();
        let mut state = locked(&self.cells[page].state);
        state.going = false;
        state.own = None;
        state.done = state.was.len() - 1;
        true
    }

    /// Freezes the region's own layer with `freeze`, which has the module do it, and gives the layer it became.
    pub fn freeze(&self, own: Name, freeze: impl FnOnce()) -> Arc<Layer> {
        let mut chain = self.chain.write().unwrap_or_else(|_| wrong("a thread of the checker panicked"));
        freeze();
        let mut unsure = vec![false; self.pages()];
        let pages = (0..self.pages())
            .map(|page| {
                let mut state = locked(&self.cells[page].state);
                let had = state.own.take();
                match state.coming {
                    None => had,
                    // Written while it is frozen: the frozen page has it or not, word by word.
                    Some(coming) => {
                        unsure[page] = had.is_none();
                        Some(had.unwrap_or_else(|| chain.below(page)).or(coming))
                    }
                }
            })
            .collect();
        let layer = Arc::new(Layer { name: chain.own, pages, is_file: false, fill: None, unsure });
        chain.under.push(layer.clone());
        chain.own = own;
        layer
    }

    /// Puts one layer in the place of the layers from `at` on, `count` of them, when `merge` had the module do so.
    pub fn merge(&self, at: usize, count: usize, name: Name, merge: impl FnOnce(&[Name]) -> bool) -> Option<Arc<Layer>> {
        let mut chain = self.chain.write().unwrap_or_else(|_| wrong("a thread of the checker panicked"));
        let merged = &chain.under[at..at + count];
        let names: Vec<Name> = merged.iter().map(|layer| layer.name).collect();
        if !merge(&names) {
            return None;
        }
        let newest = |page: usize| merged.iter().rev().find(move |layer| layer.page(page).is_some());
        let pages = (0..self.pages()).map(|page| newest(page).and_then(|layer| layer.page(page))).collect();
        let unsure = (0..self.pages()).map(|page| newest(page).is_some_and(|layer| layer.is_unsure(page))).collect();
        let layer = Arc::new(Layer { name, pages, is_file: false, fill: None, unsure });
        chain.under.splice(at..at + count, [layer.clone()]);
        Some(layer)
    }
}

impl Writing<'_> {
    /// The words of the parts written.
    pub fn words(&self, parts: Range<usize>, write: u64) -> Vec<u64> {
        let mut words = vec![0; WORDS];
        for part in parts.clone() {
            content::fill(&mut words[part * PART_WORDS..(part + 1) * PART_WORDS], write, self.page);
        }
        words[parts.start * PART_WORDS..parts.end * PART_WORDS].to_vec()
    }

    pub fn done(self) {
        let _chain = self.region.chain();
        let mut state = locked(&self.region.cells[self.page].state);
        state.own = Some(self.after);
        state.coming = None;
        state.done = state.was.len() - 1;
    }

    /// The write couldn't begin: its page will never come.
    pub fn given_up(self) {
        let _chain = self.region.chain();
        let mut state = locked(&self.region.cells[self.page].state);
        let before = state.was[state.was.len() - 2];
        state.was.push(before);
        state.coming = None;
        state.done = state.was.len() - 1;
    }
}

/// A layer's pages by chance: dense runs, holes, and now and then a page that is there and all zeros.
pub fn scattered(dice: &mut crate::dice::Dice, pages: usize, share: usize, write: u64) -> Vec<Option<Page>> {
    let mut made = vec![None; pages];
    let longest = [1, 4, 64, 300, pages][dice.below(5)].min(pages);
    let mut at = 0;
    while at < pages {
        let run = dice.between(1, longest);
        let has = dice.percent(share);
        for page in made.iter_mut().skip(at).take(run) {
            if has {
                *page = Some(Page::of(if dice.percent(4) { NOTHING } else { write }));
            }
        }
        at += run;
    }
    made
}
