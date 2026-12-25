//! Handing a layer in, in every order and with every accident: the checker's own storage server.

use std::ffi::c_void;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use crate::content::{self, PART_WORDS, PARTS, WORDS};
use crate::dice::Dice;
use crate::model::Layer;
use crate::module::{self, Control, Incoming, PAGE, Refused, Run, must};
use crate::report::{COUNTS, Watch, add, count, wrong};

/// The most pages one write hands in, as many as virtax's pieces have.
const PIECE: usize = 256;

/// Page-aligned memory with a page after it that can't be read, so that a copy from it can fail where we want.
pub struct Buffer {
    at: *mut u8,
    pages: usize,
}

// SAFETY: plain memory of ours.
unsafe impl Send for Buffer {}

impl Buffer {
    pub fn new(pages: usize) -> Self {
        // SAFETY: a new mapping of our own; its last page is closed.
        unsafe {
            let at = libc::mmap(
                std::ptr::null_mut(),
                (pages + 1) * PAGE,
                libc::PROT_READ | libc::PROT_WRITE,
                libc::MAP_PRIVATE | libc::MAP_ANONYMOUS,
                -1,
                0,
            );
            assert_ne!(at, libc::MAP_FAILED, "no memory for a buffer");
            assert_eq!(libc::mprotect(at.byte_add(pages * PAGE), PAGE, libc::PROT_NONE), 0);
            Self { at: at.cast(), pages }
        }
    }

    pub fn words(&mut self) -> &mut [u64] {
        // SAFETY: the mapping is ours and has that many words.
        unsafe { std::slice::from_raw_parts_mut(self.at.cast(), self.pages * WORDS) }
    }

    pub fn page(&self, page: usize) -> *const c_void {
        assert!(page <= self.pages);
        // SAFETY: inside the mapping, its closed page included.
        unsafe { self.at.add(page * PAGE).cast() }
    }
}

impl Drop for Buffer {
    fn drop(&mut self) {
        // SAFETY: the mapping is ours.
        unsafe { libc::munmap(self.at.cast(), (self.pages + 1) * PAGE) };
    }
}

/// How a layer comes.
#[derive(Clone, Copy, Debug)]
pub struct Plan {
    /// Say first which pages will come, so that a machine can run meanwhile.
    pub declare: bool,
    /// Bring what is waited for first, and little else.
    pub on_demand: bool,
    /// Pages a write.
    pub piece: usize,
    /// Microseconds between two pieces.
    pub pace_us: u64,
    /// In a hundred pieces: how often the handle is closed and another one goes on.
    pub cuts: usize,
    /// In a hundred pieces: how often a process of its own writes them and is killed.
    pub kills: usize,
    /// In a hundred pieces: how often a page that is there is written again, with other bytes.
    pub again: usize,
    /// Threads that write beside the first.
    pub helpers: usize,
    /// With too little memory for everything: at how many pages in memory the handle closes, and at how many it opens
    /// again. The pages of a layer nobody is handing in may be put away meanwhile.
    pub room: Option<(u64, u64)>,
    /// Give up after this many pieces and say that the rest will never come.
    pub fail_after: Option<usize>,
}

/// Hands in `count` pages at `first`; how many the module took.
/// Hands pages in from `first` on; how many of them were taken.
pub fn lay(handle: &Incoming, layer: &Layer, buffer: &mut Buffer, first: usize, pages: usize) -> std::io::Result<usize> {
    for at in 0..pages {
        let page = layer.pages[first + at].unwrap_or_else(|| wrong("the checker fills a page that was not declared"));
        content::copy(page, first + at, &mut buffer.words()[at * WORDS..(at + 1) * WORDS]);
    }
    handle.write(first, buffer.page(0), pages * PAGE).map(|bytes| bytes / PAGE)
}

fn pieces(layer: &Layer, piece: usize) -> Vec<(usize, usize)> {
    let fill = layer.fill.as_ref().expect("a layer that is handed in");
    let mut pieces = Vec::new();
    for run in &fill.runs {
        let (first, count) = (run.from as usize / PAGE, run.size as usize / PAGE);
        pieces.extend((first..first + count).step_by(piece).map(|at| (at, piece.min(first + count - at))));
    }
    pieces
}

/// Opens the layer's handle, waiting for a handle before it to be gone.
pub fn open(layer: &Layer) -> Incoming {
    let began = Instant::now();
    loop {
        match Incoming::open(layer.name) {
            Err(error) if error.raw_os_error() == Some(libc::EBUSY) && began.elapsed() < Duration::from_secs(5) => {
                std::thread::sleep(Duration::from_micros(200));
            }
            other => return must("opening a layer to hand it in", other),
        }
    }
}

/// Lists that can't be right, each refused and none of them remembered.
pub fn wrong_lists(handle: &Incoming, layer: &Layer, declared: bool) {
    let page = PAGE as u64;
    let last = layer.pages.len() as u64 * page;
    let one = |from, size| vec![Run { from, size }];
    let mut lists = vec![
        one(1, page),
        one(0, page - 1),
        one(0, 0),
        one(last, page),
        one(last - page, 2 * page),
        one(u64::MAX - page + 1, page),
        vec![Run { from: page, size: page }, Run { from: 0, size: page }],
        vec![Run { from: 0, size: 2 * page }, Run { from: page, size: page }],
    ];
    if declared && let Some(fill) = &layer.fill {
        // Right in itself, but not what was said before.
        lists.push(if fill.runs.is_empty() { one(0, page) } else { Vec::new() });
    }
    for list in lists {
        match handle.declare(&list) {
            Err(error) if error.raw_os_error() == Some(libc::EINVAL) => count(&COUNTS.refused_lists),
            other => wrong(&format!("the list {list:?} of layer {} was answered with {other:?}", layer.name)),
        }
    }
}

pub fn declare(handle: &Incoming, layer: &Layer) {
    let fill = layer.fill.as_ref().expect("a layer that is handed in");
    match handle.declare(&fill.runs) {
        Ok(counted) if counted == fill.declared as u64 => {}
        other => wrong(&format!(
            "declaring {} pages of layer {} in {} runs, {} of its {} here already, gave {other:?}",
            fill.declared,
            layer.name,
            fill.runs.len(),
            handle.lacks().map_or(0, |runs| fill.declared - runs.iter().map(|run| run.size as usize / PAGE).sum::<usize>()),
            layer.pages.len()
        )),
    }
}

/// What the module says is missing has to be what we know is missing.
fn compare_lacks(handle: &Incoming, layer: &Layer) -> Vec<bool> {
    let fill = layer.fill.as_ref().expect("a layer that is handed in");
    let mut lacks = vec![false; layer.pages.len()];
    let runs = handle.lacks().unwrap_or_else(|error| wrong(&format!("LACKS of layer {}: {error}", layer.name)));
    for run in runs {
        for page in run.from as usize / PAGE..(run.from + run.size) as usize / PAGE {
            lacks[page] = true;
        }
    }
    for (page, lacks) in lacks.iter().enumerate() {
        let declared = layer.pages[page].is_some();
        if *lacks && (!declared || fill.is_laid(page)) {
            wrong(&format!("LACKS names page {page} of layer {}, which is there or was never declared", layer.name));
        }
        if declared && !*lacks {
            // There, though perhaps nobody told us: whoever wrote it was killed.
            fill.laid[page].store(true, Ordering::Release);
        }
    }
    lacks
}

/// A process of its own hands in a piece after another and is killed at some moment.
fn killed_filler(layer: &Layer, some: &[(usize, usize)], after: Duration) {
    let total: usize = some.iter().map(|piece| piece.1).sum();
    let mut buffer = Buffer::new(total);
    let mut writes = Vec::new();
    let mut at = 0;
    for (first, pages) in some {
        for page in *first..first + pages {
            let holds = layer.pages[page].unwrap_or_else(|| wrong("the checker fills a page that was not declared"));
            content::copy(holds, page, &mut buffer.words()[(at + page - first) * WORDS..(at + page - first + 1) * WORDS]);
        }
        writes.push((buffer.page(at), pages * PAGE, (first * PAGE) as i64));
        at += pages;
    }
    // SAFETY: between fork and _exit the child makes only system calls, on memory made before.
    unsafe {
        let child = libc::fork();
        assert!(child >= 0, "no process for a filler");
        if child == 0 {
            libc::syscall(libc::SYS_close_range, 3, u32::MAX, 0);
            for _ in 0..1000 {
                if let Ok(Ok(handle)) = Incoming::open_quietly(layer.name) {
                    for (bytes, size, position) in &writes {
                        libc::pwrite(handle, *bytes, *size, *position);
                    }
                    break;
                }
                libc::usleep(200);
            }
            libc::_exit(0);
        }
        libc::usleep(after.as_micros() as u32);
        libc::kill(child, libc::SIGKILL);
        let mut status = 0;
        assert_eq!(libc::waitpid(child, &mut status, 0), child);
        if libc::WIFSIGNALED(status) {
            count(&COUNTS.fillers_killed);
        }
    }
}

/// Hands the layer in as planned, from the first piece to the finish.
pub fn run(control: &Control, layer: &Arc<Layer>, plan: Plan, first: Option<Incoming>, mut dice: Dice, stop: &AtomicBool) {
    let watch = Watch::new();
    let fill = layer.fill.as_ref().expect("a layer that is handed in");
    let mut left = pieces(layer, plan.piece.min(PIECE));
    let mut piece_of = vec![(0, 0); layer.pages.len()];
    for piece in &left {
        piece_of[piece.0..piece.0 + piece.1].fill(*piece);
    }
    match dice.below(3) {
        0 => {}
        1 => left.reverse(),
        _ => dice.mix(&mut left),
    }
    left.reverse();
    let mut buffer = Buffer::new(PIECE);
    let mut handle = Some(first.unwrap_or_else(|| open(layer)));
    let mut brought = 0;
    let mut most_away = 0;
    let mut there: Vec<(usize, usize)> = Vec::new();
    loop {
        watch.begin(14, left.last().map_or(0, |piece| piece.0));
        let Some(open_now) = &handle else {
            if plan.declare {
                let said = must("ARRIVING", control.arriving(layer.name));
                // Each page once: only what is more than at any cut before.
                add(&COUNTS.late_put_away, said.away.saturating_sub(most_away));
                most_away = most_away.max(said.away);
            }
            let again = open(layer);
            if plan.declare {
                declare(&again, layer);
                compare_lacks(&again, layer);
            }
            count(&COUNTS.cuts);
            handle = Some(again);
            continue;
        };
        if plan.fail_after.is_some_and(|after| brought >= after) && !left.is_empty() {
            fill.failed.store(true, Ordering::Release);
            if let Err(error) = open_now.fail(module::DAMAGED) {
                wrong(&format!("FAIL of layer {}: {error}", layer.name));
            }
            count(&COUNTS.failed_layers);
            match lay(open_now, layer, &mut buffer, left[0].0, left[0].1) {
                Err(error) if error.raw_os_error() == Some(libc::EIO) => {}
                other => wrong(&format!("a write into the failed layer {} gave {other:?}", layer.name)),
            }
            return;
        }
        let hurry = stop.load(Ordering::Relaxed);
        let mut next = Vec::new();
        if plan.declare && (plan.on_demand || dice.percent(30)) {
            let patience = if plan.on_demand && !hurry { 3 } else { 0 };
            let wanted = open_now
                .wanted(64, patience)
                .unwrap_or_else(|error| wrong(&format!("WANTED of layer {}: {error}", layer.name)));
            for page in wanted {
                let page = page as usize;
                if page >= layer.pages.len() || layer.pages[page].is_none() {
                    wrong(&format!("WANTED names page {page} of layer {}, which was never declared", layer.name));
                }
                if !next.contains(&piece_of[page]) {
                    next.push(piece_of[page]);
                }
            }
        }
        if next.is_empty() && (!plan.on_demand || hurry || dice.percent(5)) {
            while let Some(piece) = left.pop() {
                if (piece.0..piece.0 + piece.1).any(|page| !fill.is_laid(page)) {
                    next.push(piece);
                    break;
                }
            }
        }
        if left.is_empty() && next.is_empty() && fill_is_laid(layer) {
            break;
        }
        if plan.kills > 0 && dice.percent(plan.kills) && !next.is_empty() {
            handle = None;
            let mut some = next.clone();
            some.extend(left.iter().rev().take(6));
            killed_filler(layer, &some, Duration::from_micros(dice.below(3000) as u64));
            left.extend(next);
            continue;
        }
        let mut refused = false;
        for piece in next {
            let helpers = plan.helpers.min(left.len());
            let mut some = vec![piece];
            some.extend(left.split_off(left.len() - if plan.on_demand && !hurry { 0 } else { helpers }));
            let answers: Vec<_> = if some.len() == 1 {
                vec![(piece, lay(open_now, layer, &mut buffer, piece.0, piece.1))]
            } else {
                std::thread::scope(|scope| {
                    let writers: Vec<_> = some
                        .iter()
                        .map(|piece| (*piece, scope.spawn(|| lay(open_now, layer, &mut Buffer::new(PIECE), piece.0, piece.1))))
                        .collect();
                    writers
                        .into_iter()
                        .map(|(piece, writer)| (piece, writer.join().unwrap_or_else(|_| wrong("a writer panicked"))))
                        .collect()
                })
            };
            for (piece, answer) in answers {
                let took = match answer {
                    Ok(took) => took,
                    Err(error) if error.raw_os_error() == Some(libc::EFBIG) && plan.room.is_some() => 0,
                    Err(error) => wrong(&format!("handing in {} pages at {} of layer {}: {error}", piece.1, piece.0, layer.name)),
                };
                for page in piece.0..piece.0 + took {
                    fill.laid[page].store(true, Ordering::Release);
                }
                if took == piece.1 {
                    there.push(piece);
                    brought += 1;
                } else {
                    count(&COUNTS.no_room);
                    left.push(piece);
                    refused = true;
                }
            }
        }
        if plan.declare && !there.is_empty() && dice.percent(plan.again) {
            overwrite(open_now, layer, &mut buffer, there[dice.below(there.len())], &mut dice);
        }
        if plan.declare && dice.percent(1) {
            wrong_lists(open_now, layer, true);
            wrong_writes(open_now, layer, &mut buffer);
        }
        if plan.declare && !left.is_empty() && dice.percent(3) && !fill_is_laid(layer) {
            match open_now.finish() {
                Err(error) if error.raw_os_error() == Some(libc::ENODATA) => count(&COUNTS.early_finishes),
                other => wrong(&format!("a finish of layer {} with pages missing gave {other:?}", layer.name)),
            }
        }
        let in_memory = || control.held().map_or(0, |held| held.in_memory / PAGE as u64);
        let full = plan.room.is_some_and(|(most, _)| in_memory() + PIECE as u64 > most);
        if refused || full || dice.percent(plan.cuts) {
            handle = None;
            match dice.below(3) {
                // Somebody comes and goes and brings nothing.
                0 if plan.declare => drop(open(layer)),
                1 => std::thread::sleep(Duration::from_micros(dice.below(2000) as u64)),
                _ => {}
            }
            let began = Instant::now();
            while let Some((_, leave)) = plan.room
                && (refused || full)
                && began.elapsed() < Duration::from_millis(1500)
                && in_memory() > leave
            {
                std::thread::sleep(Duration::from_millis(1));
            }
        }
        if plan.pace_us > 0 && !hurry {
            std::thread::sleep(Duration::from_micros(dice.below(plan.pace_us as usize * 2) as u64));
        }
    }
    let handle = handle.unwrap_or_else(|| wrong("a layer without a handle at its finish"));
    if let Err(error) = handle.finish() {
        wrong(&format!("the finish of layer {}, which has all its pages, gave {error}", layer.name));
    }
    fill.finished.store(true, Ordering::Release);
    if plan.declare {
        match lay(&handle, layer, &mut buffer, 0, 0) {
            Ok(0) | Err(_) => {}
            other => wrong(&format!("a write after the finish of layer {} gave {other:?}", layer.name)),
        }
    }
}

fn fill_is_laid(layer: &Layer) -> bool {
    let fill = layer.fill.as_ref().expect("a layer that is handed in");
    layer.pages.iter().enumerate().all(|(page, holds)| holds.is_none() || fill.is_laid(page))
}

/// Writes other bytes over pages that are there, and tries a copy that fails halfway: neither may show.
fn overwrite(handle: &Incoming, layer: &Layer, buffer: &mut Buffer, piece: (usize, usize), dice: &mut Dice) {
    buffer.words().fill(0x6261_6420_6279_7465);
    if dice.percent(50) {
        match handle.write(piece.0, buffer.page(0), piece.1 * PAGE) {
            Ok(_) => count(&COUNTS.laid_twice),
            Err(error) if error.raw_os_error() == Some(libc::EFBIG) => {}
            Err(error) => wrong(&format!("writing layer {} again at page {}: {error}", layer.name, piece.0)),
        }
    } else {
        // SAFETY: half a page before the page that can't be read.
        let from = unsafe { buffer.page(PIECE).byte_sub(PAGE / 2) };
        let _ = handle.write(piece.0, from, piece.1 * PAGE);
        count(&COUNTS.laid_torn);
    }
}

/// Writes a layer whose pages were declared must refuse.
pub fn wrong_writes(handle: &Incoming, layer: &Layer, buffer: &mut Buffer) {
    buffer.words().fill(0x6261_6420_6279_7465);
    let refused = |what: &str, answer: std::io::Result<usize>| match answer {
        Err(error) if error.raw_os_error() == Some(libc::EINVAL) => {}
        other => wrong(&format!("{what} into layer {} gave {other:?}", layer.name)),
    };
    refused("half a page", handle.write(0, buffer.page(0), PAGE / 2));
    if let Some(page) = layer.pages.iter().position(Option::is_none) {
        refused("a page that was not declared", handle.write(page, buffer.page(0), PAGE));
    }
}

impl Incoming {
    /// As `open`, with nothing but system calls, for a child after fork; the descriptor is left open.
    pub fn open_quietly(layer: module::Name) -> std::io::Result<std::result::Result<i32, Refused>> {
        Incoming::open(layer).map(|answer| {
            answer.map(|handle| {
                let raw = handle.raw();
                std::mem::forget(handle);
                raw
            })
        })
    }
}

/// How many parts and words a page has, checked once: the buffers above depend on it.
const _: () = assert!(PARTS * PART_WORDS * 8 == PAGE);
