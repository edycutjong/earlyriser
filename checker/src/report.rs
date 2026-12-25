//! What a run counts, what it says when something is wrong, and the watchdog.

use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::time::{Duration, Instant};

macro_rules! counts {
    ($($(#[$doc:meta])* $name:ident: $text:literal,)*) => {
        #[derive(Default)]
        pub struct Counts { $($(#[$doc])* pub $name: AtomicU64,)* }
        pub static COUNTS: Counts = Counts { $($name: AtomicU64::new(0),)* };
        impl Counts {
            pub fn all(&self) -> Vec<(&'static str, u64)> {
                vec![$(($text, self.$name.load(Ordering::Relaxed)),)*]
            }
        }
    };
}

counts! {
    schedules: "schedules",
    late_schedules: "schedules with memory still arriving",
    pages_compared: "pages compared",
    loads: "reads through a mapping",
    stores: "writes through a mapping",
    kernel_reads: "reads by the kernel in a system call",
    kernel_writes: "writes by the kernel in a system call",
    direct: "reads by the disk, straight from the mapping",
    outside: "looks from outside answered",
    outside_refused: "looks from outside refused",
    read_calls: "READ calls answered",
    read_calls_refused: "READ calls refused, a page was late",
    asked: "ranges asked for with madvise",
    released: "pages given back",
    written: "pages put into a machine's memory by the WRITE call",
    late_again: "pages of a machine's own given back over a late one",
    freezes: "freezes",
    forks: "forks",
    merges: "merges",
    removed: "regions removed on the way",
    signals: "signals sent to readers and writers",
    readers_killed: "readers killed",
    waits: "waits of the module for a late page",
    waited_ms: "milliseconds waited, all waits together",
    longest_ms: "longest wait in milliseconds",
    cuts: "fills cut and taken up again",
    fillers_killed: "fillers killed",
    laid_twice: "writes over pages that were there, with other bytes",
    laid_torn: "writes over pages that were there, with a copy that fails",
    refused_lists: "wrong lists refused",
    early_finishes: "finishes refused, a page was missing",
    late_put_away: "pages of a layer still arriving put away",
    put_away: "pages found put away when a schedule ended",
    no_room: "writes refused for want of room",
    failed_layers: "layers failed on purpose",
    failed_faults: "accesses that met a page that will never come",
    changing: "pages compared while they were written",
    open: "pages compared of which a part could not be, after three writes at once",
}

pub fn count(which: &AtomicU64) {
    which.fetch_add(1, Ordering::Relaxed);
}

pub fn add(which: &AtomicU64, more: u64) {
    which.fetch_add(more, Ordering::Relaxed);
}

/// What to run again when this run ends badly.
pub static SEED: AtomicU64 = AtomicU64::new(0);
static SAID: AtomicBool = AtomicBool::new(false);

/// Says what is wrong and ends the run at once: nothing is tidied up, so the module can be looked at.
pub fn wrong(what: &str) -> ! {
    if !SAID.swap(true, Ordering::SeqCst) {
        eprintln!("checker: WRONG in the schedule of seed {}: {what}", SEED.load(Ordering::Relaxed));
        // SAFETY: ends the process with no destructor, on purpose.
        unsafe { libc::_exit(1) };
    }
    loop {
        std::thread::sleep(Duration::from_secs(1));
    }
}

const WATCHED: usize = 256;

struct Watched {
    taken: AtomicBool,
    thread: AtomicU64,
    since: AtomicU64,
    what: AtomicUsize,
    page: AtomicU64,
}

static WATCH: [Watched; WATCHED] = [const {
    Watched {
        taken: AtomicBool::new(false),
        thread: AtomicU64::new(0),
        since: AtomicU64::new(0),
        what: AtomicUsize::new(0),
        page: AtomicU64::new(0),
    }
}; WATCHED];

pub const DOING: [&str; 16] = [
    "nothing",
    "a read through a mapping",
    "a write through a mapping",
    "a read by the kernel",
    "a write by the kernel",
    "a read by the disk",
    "a look from outside",
    "a READ call",
    "madvise",
    "giving pages back",
    "a freeze",
    "a fork",
    "a merge",
    "a removal",
    "a fill",
    "putting away",
];

fn now_ms() -> u64 {
    static BEGAN: std::sync::OnceLock<Instant> = std::sync::OnceLock::new();
    BEGAN.get_or_init(Instant::now).elapsed().as_millis() as u64 + 1
}

/// When the schedule or the case that runs now began. Whoever hangs outside a [`Watch`] is found by it.
static CASE: AtomicU64 = AtomicU64::new(0);
const LONGEST_CASE_MS: u64 = 300_000;

pub fn case_begins() {
    CASE.store(now_ms(), Ordering::Release);
}

/// A thread's place under the watchdog.
pub struct Watch(&'static Watched);

impl Watch {
    pub fn new() -> Self {
        for watched in &WATCH {
            if !watched.taken.swap(true, Ordering::SeqCst) {
                // SAFETY: gettid can't fail.
                watched.thread.store(unsafe { libc::gettid() } as u64, Ordering::Relaxed);
                return Self(watched);
            }
        }
        wrong("more threads than the watchdog has places for")
    }

    pub fn begin(&self, what: usize, page: usize) {
        self.0.what.store(what, Ordering::Relaxed);
        self.0.page.store(page as u64, Ordering::Relaxed);
        self.0.since.store(now_ms(), Ordering::Release);
    }

    pub fn end(&self) {
        self.0.since.store(0, Ordering::Release);
    }
}

impl Drop for Watch {
    fn drop(&mut self) {
        self.end();
        self.0.taken.store(false, Ordering::SeqCst);
    }
}

/// Ends the run when anything takes longer than `limit`, with the kernel's stack of whoever is stuck.
pub fn watch(limit: Duration) {
    std::thread::spawn(move || {
        loop {
            std::thread::sleep(Duration::from_millis(500));
            let case = CASE.load(Ordering::Acquire);
            if case != 0 && now_ms().saturating_sub(case) > LONGEST_CASE_MS.max(limit.as_millis() as u64) {
                wrong("STUCK: a schedule or a case has gone on for five minutes");
            }
            for watched in &WATCH {
                let since = watched.since.load(Ordering::Acquire);
                if since == 0 || now_ms().saturating_sub(since) < limit.as_millis() as u64 {
                    continue;
                }
                let thread = watched.thread.load(Ordering::Relaxed);
                let stack = std::fs::read_to_string(format!("/proc/self/task/{thread}/stack")).unwrap_or_default();
                wrong(&format!(
                    "STUCK: {} of page {} has gone on for {} s; the kernel's stack of the thread:\n{stack}",
                    DOING[watched.what.load(Ordering::Relaxed)],
                    watched.page.load(Ordering::Relaxed),
                    limit.as_secs(),
                ));
            }
        }
    });
}
