//! Every caller that can meet a late page, one at a time, and everything that can go wrong while it waits: each case
//! makes sure that it really waited (the module counts), or that it really didn't.

use std::os::unix::fs::OpenOptionsExt;
use std::sync::{Arc, Mutex};
use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};
use std::time::{Duration, Instant};

use crate::access::{Hand, next_write};
use crate::asker::Asker;
use crate::cases::{gone, machine, received, whole};
use crate::content::{Page, WORDS};
use crate::dice::Dice;
use crate::fill::{self, Buffer};
use crate::model::{Chain, Layer, Region};
use crate::module::{self, Arriving, CALLED_OFF, Control, DAMAGED, Incoming, LAYER_INCOMPLETE, Mapping, Name, PAGE, must};
use crate::report::{case_begins, wrong};
use crate::touch;

const PAGES: usize = 1024;

/// A layer that is being handed in, a page at a time, when a case says so. It has every second page.
struct Arrival<'a> {
    control: &'a Control,
    layer: Arc<Layer>,
    handle: Mutex<Option<Incoming>>,
    buffer: Mutex<Buffer>,
}

fn locked<T>(what: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    what.lock().unwrap_or_else(|_| wrong("a thread panicked"))
}

impl<'a> Arrival<'a> {
    fn new(control: &'a Control, name: &str) -> Self {
        let pages = (0..PAGES).map(|page| (page % 2 == 0).then(|| Page::of(next_write()))).collect();
        let layer = received(control, name, pages);
        let handle = fill::open(&layer);
        fill::declare(&handle, &layer);
        Self { control, layer, handle: Mutex::new(Some(handle)), buffer: Mutex::new(Buffer::new(1)) }
    }

    fn try_page(&self, page: usize) -> std::io::Result<usize> {
        let handle = locked(&self.handle);
        let handle = handle.as_ref().unwrap_or_else(|| wrong("no handle is open"));
        let took = fill::lay(handle, &self.layer, &mut locked(&self.buffer), page, 1)?;
        self.layer.fill.as_ref().expect("a layer that is handed in").laid[page].store(took == 1, Ordering::Release);
        Ok(took)
    }

    fn page(&self, page: usize) {
        match self.try_page(page) {
            Ok(1) => {}
            other => wrong(&format!("page {page} of layer {} was answered with {other:?}", self.layer.name)),
        }
    }

    fn close(&self) {
        *locked(&self.handle) = None;
    }

    /// A handle of somebody new, who says the same again.
    fn open(&self) {
        let handle = fill::open(&self.layer);
        fill::declare(&handle, &self.layer);
        *locked(&self.handle) = Some(handle);
    }

    fn finish(&self) -> std::io::Result<()> {
        locked(&self.handle).as_ref().unwrap_or_else(|| wrong("no handle is open")).finish()?;
        self.layer.fill.as_ref().expect("a layer that is handed in").finished.store(true, Ordering::Release);
        Ok(())
    }

    fn rest(&self) {
        let fill = self.layer.fill.as_ref().expect("a layer that is handed in");
        for page in (0..PAGES).step_by(2).filter(|page| !fill.is_laid(*page)) {
            self.page(page);
        }
        self.finish().unwrap_or_else(|error| wrong(&format!("the finish of layer {}: {error}", self.layer.name)));
    }

    fn said(&self) -> Arriving {
        must("ARRIVING", self.control.arriving(self.layer.name))
    }

    /// Until so many wait.
    fn until_waiting(&self, many: u64, what: &str) {
        let began = Instant::now();
        while self.said().waiting < many {
            if began.elapsed() > Duration::from_secs(5) {
                wrong(&format!("{what}: {} wait, not {many}", self.said().waiting));
            }
            std::thread::sleep(Duration::from_micros(200));
        }
    }

    fn give_up(&self, reason: u32) -> std::io::Result<()> {
        locked(&self.handle).as_ref().unwrap_or_else(|| wrong("no handle is open")).fail(reason)
    }
}

fn say(what: &str, how: &str) {
    case_begins();
    println!("checker: {what}: {how}");
}

fn within(what: &str, took: Duration, least_ms: u64, most_ms: u64) {
    let took = took.as_millis() as u64;
    if took < least_ms || took > most_ms {
        wrong(&format!("{what}: took {took} ms, not {least_ms} to {most_ms}"));
    }
}

/// Loads one page: its words, or None when the fault was answered with an error.
fn load(from: *mut u8) -> Option<Vec<u64>> {
    let mut words = vec![0u64; PAGE / 8];
    // SAFETY: the callers give a page of a mapping that outlives the call.
    unsafe { touch::load(&mut words, from) }.then_some(words)
}

/// An address given to another thread; the mapping it is in outlives that thread.
#[derive(Clone, Copy)]
struct At(*mut u8);
// SAFETY: only an address; what is there is shared memory.
unsafe impl Send for At {}
// SAFETY: as above.
unsafe impl Sync for At {}

fn at(region: &Region, page: usize) -> At {
    At(region.maps[0].page(page))
}

/// `access` needs a page that is late: it has to wait until that is laid, and not much longer.
fn waits(arrival: &Arrival<'_>, page: usize, what: &str, access: impl FnOnce(&mut Hand<'_>) + Send) {
    let before = arrival.said().waits;
    std::thread::scope(|scope| {
        let control = arrival.control;
        let thread = scope.spawn(move || access(&mut Hand::new(control, None, 0)));
        arrival.until_waiting(1, what);
        std::thread::sleep(Duration::from_millis(30));
        if thread.is_finished() {
            wrong(&format!("{what}: it went on without its page"));
        }
        let laid = Instant::now();
        arrival.page(page);
        thread.join().unwrap_or_else(|_| wrong(&format!("{what}: its thread panicked")));
        within(what, laid.elapsed(), 0, 500);
    });
    let said = arrival.said();
    if said.waits <= before || said.waiting != 0 {
        wrong(&format!("{what}: {} waits before and {} after, {} waiting", before, said.waits, said.waiting));
    }
    say(what, "waited for its page and had the right bytes");
}

/// The WRITE call puts pages into a machine's own layer without a look at the layers below. Given back, such a page is
/// late after all: the one way a page that was here becomes late.
fn given_back(control: &Control, arrival: &Arrival<'_>, under: &[Arc<Layer>], page: usize) {
    let (own, memory) = (Name::new("late-put-own"), Name::new("late-put-memory"));
    let over: Vec<Name> = under.iter().map(|layer| layer.name).collect();
    let name = must("making a region", control.create(true, PAGES, &over, own));
    must("mapping a region", control.map(name, memory, 0));
    let holds = Page::of(next_write());
    let mut words = vec![0; WORDS];
    crate::content::copy(holds, page, &mut words);
    must("WRITE", control.write(name, page, 1, Some(&words)));
    let told = must("WRITTEN", control.written(name));
    if told.len() != 1 || (told[0].from as usize, told[0].size as usize) != (page * PAGE, PAGE) {
        wrong(&format!("WRITTEN says {told:?} after a WRITE of page {page}"));
    }
    let region = Arc::new(Region::new(
        name,
        memory,
        vec![Mapping::of(memory, PAGES)],
        Chain { under: under.to_vec(), own },
        PAGES,
    ));
    region.put(page, holds);
    let mut hand = Hand::new(control, None, 0);
    let mut dice = Dice::new(11);
    hand.load(&region, &mut dice, page);
    hand.release(&region, &mut dice, page);
    waits(arrival, page, "a page of the machine's own, given back", |hand| hand.load(&region, &mut Dice::new(11), page));
    drop(hand);
    crate::cases::gone(control, vec![region], &[]);
}

fn no_page_of_its_own(control: &Control, region: &Region, what: &str) {
    let own = region.chain().own;
    let runs = must("HOLDS", control.holds(own));
    if !runs.is_empty() {
        wrong(&format!("{what}: the machine has pages of its own now: {runs:?}"));
    }
    if module::parameter("late_copies").as_deref() != Some("0") {
        wrong(&format!("{what}: late_copies is {:?}", module::parameter("late_copies")));
    }
}

pub fn late_paths(control: &Control, directory: &str) {
    case_begins();
    let asker = Asker::open();
    let disk = std::fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(true)
        .custom_flags(libc::O_DIRECT)
        .open(format!("{directory}/direct/disk"))
        .unwrap_or_else(|error| wrong(&format!("the file for the disk: {error}")));
    let below = whole(control, "late-below", PAGES);
    let arrival = Arrival::new(control, "late-arriving");
    let under = [below, arrival.layer.clone()];
    let region = machine(control, "late-one", &under, PAGES, 1);
    refused_while_arriving(control, &arrival, &region, directory);
    let mut pages = (0..PAGES).step_by(2).skip(8);
    let mut next = || pages.next().unwrap_or_else(|| wrong("no page is late any more"));
    let dice = || Dice::new(7);

    let page = next();
    waits(&arrival, page, "a load", |hand| hand.load(&region, &mut dice(), page));
    let page = next();
    given_back(control, &arrival, &under, page);
    let page = next();
    waits(&arrival, page, "a store", |hand| {
        assert!(hand.store(&region, &mut dice(), page));
        hand.load(&region, &mut dice(), page);
    });
    let page = next();
    waits(&arrival, page, "a copy out of it in a system call", |hand| hand.kernel_read(&region, &mut dice(), page));
    let page = next();
    waits(&arrival, page, "a copy into it in a system call", |hand| {
        assert!(hand.kernel_write(&region, &mut dice(), page));
        hand.load(&region, &mut dice(), page);
    });
    let page = next();
    waits(&arrival, page, "a read by the disk", |_| {
        Hand::new(control, Some(&disk), 1).direct(&region, &mut dice(), page);
    });
    for (how, what) in [(libc::MADV_POPULATE_READ, "asking to read"), (libc::MADV_POPULATE_WRITE, "asking to write")] {
        let page = next();
        let from = at(&region, page);
        waits(&arrival, page, what, move |_| {
            let from = from;
            // SAFETY: a page of the mapping.
            if unsafe { libc::madvise(from.0.cast(), PAGE, how) } != 0 {
                wrong(&format!("{what}: {}", std::io::Error::last_os_error()));
            }
        });
        Hand::new(control, None, 0).load(&region, &mut dice(), page);
    }

    // Who can't wait, or mustn't.
    let page = next();
    let before = arrival.said();
    let mut hand = Hand::new(control, None, 0);
    hand.outside(&region, &mut dice(), page);
    let mut bytes = vec![0u8; PAGE];
    match control.read(region.name, page, &mut bytes) {
        Ok(Err(refused)) if refused.0 == LAYER_INCOMPLETE => {}
        other => wrong(&format!("READ of a late page gave {other:?}")),
    }
    let after = arrival.said();
    if after.waits != before.waits || after.turned_away != before.turned_away {
        wrong("a look from outside or the READ call waited, or was counted as a caller turned away");
    }
    say("a look from outside, and the READ call", "an error at once, nothing counted");
    let told = asker.holding_the_lock(at(&region, page).0);
    within("a caller that holds on to its lock", told.took, 0, 50);
    if told.served || arrival.said().turned_away != before.turned_away + 1 || arrival.said().waits != before.waits {
        wrong("a caller that holds on to its lock: it was served, or waited, or wasn't counted");
    }
    say("a caller that holds on to its lock", "an error at once, counted");

    // KVM's worker, on a machine that has written nothing.
    let plain = machine(control, "late-two", &under, PAGES, 1);
    let told = asker.as_a_worker(&[at(&plain, page).0])[0];
    within("a worker, a late page", told.took, 950, 1500);
    std::thread::scope(|scope| {
        let (asker, from) = (&asker, at(&plain, page));
        let worker = scope.spawn(move || {
            let from = from;
            asker.as_a_worker(&[from.0])[0]
        });
        arrival.until_waiting(1, "a worker");
        std::thread::sleep(Duration::from_millis(100));
        arrival.page(page);
        let told = worker.join().unwrap_or_else(|_| wrong("a worker's thread panicked"));
        within("a worker whose page came", told.took, 100, 600);
        if told.served {
            wrong("a worker was served a page that came while it waited");
        }
    });
    let here = asker.as_a_worker(&[at(&plain, page).0])[0];
    let older = asker.as_a_worker(&[at(&plain, 1).0])[0];
    within("a worker, a page that is here", here.took, 0, 50);
    within("a worker, a page of an older layer", older.took, 0, 50);
    if told.served || here.served || older.served {
        wrong("a worker was served a page that isn't the machine's own");
    }
    no_page_of_its_own(control, &plain, "a worker");
    assert!(hand.store(&plain, &mut dice(), page));
    if !asker.as_a_worker(&[at(&plain, page).0])[0].served {
        wrong("a worker wasn't served a page that is the machine's own");
    }
    say("KVM's worker", "a second at most, then an error; no page became the machine's own; its own page it gets");

    // Pages that are not in the list: never waited for.
    let before = arrival.said().waits;
    for page in (1..PAGES).step_by(2) {
        hand.load(&region, &mut dice(), page);
    }
    if arrival.said().waits != before {
        wrong("somebody waited for a page that was never declared");
    }
    say("pages that were not declared", "the older layer's at once");

    // Two machines and one page: two waits, and one page laid serves both.
    let page = next();
    std::thread::scope(|scope| {
        let threads: Vec<_> = [&region, &plain]
            .into_iter()
            .map(|region| scope.spawn(move || Hand::new(control, None, 0).load(region, &mut Dice::new(1), page)))
            .collect();
        arrival.until_waiting(2, "two machines");
        let wanted = locked(&arrival.handle).as_ref().expect("an open handle").wanted(64, 1000);
        if wanted.as_deref().ok() != Some(&[page as u64][..]) {
            wrong(&format!("WANTED for one page that two wait for gave {wanted:?}"));
        }
        arrival.page(page);
        for thread in threads {
            thread.join().unwrap_or_else(|_| wrong("a reader panicked"));
        }
    });
    say("two machines and one page", "asked for once, laid once, right for both");

    // A store that waits while its machine is frozen: the frozen layer must not have the page, and the store lands after.
    let page = next();
    let frozen = std::thread::scope(|scope| {
        let store = scope.spawn(|| Hand::new(control, None, 0).store(&plain, &mut Dice::new(1), page));
        arrival.until_waiting(1, "a store before a freeze");
        let own = Name::new("late-plain-next");
        let frozen = plain.freeze(own, || must("a freeze", control.freeze(plain.name, own)));
        let layers = [under[0].clone(), under[1].clone(), Arc::new(Layer::without_pages(frozen.name, PAGES))];
        let has = |when: &str| {
            let runs = must("HOLDS", control.holds(frozen.name));
            if runs.iter().any(|run| (run.from..run.from + run.size).contains(&((page * PAGE) as u64))) {
                wrong(&format!("{when}, the frozen layer has a page that was only going to be written"));
            }
        };
        has("before the page came");
        arrival.page(page);
        assert!(store.join().unwrap_or_else(|_| wrong("a writer panicked")));
        has("after the store");
        // The fork reads the bytes that came, and not the store's: the plain copy says so for this machine alone.
        let fork = machine(control, "late-fork", &layers, PAGES, 1);
        hand.load(&fork, &mut Dice::new(2), page);
        hand.load(&plain, &mut Dice::new(2), page);
        gone(control, vec![fork], &[]);
        frozen.name
    });
    say("a store of a machine that is frozen meanwhile", "lands in the new layer; a fork has the bytes from before");

    // A machine that is frozen and forked while it waits: neither waits for the page.
    let page = next();
    waits(&arrival, page, "a load of a machine that is frozen meanwhile", |_| {
        std::thread::scope(|scope| {
            let load = scope.spawn(|| Hand::new(control, None, 0).load(&region, &mut Dice::new(1), page));
            arrival.until_waiting(1, "a load before a freeze");
            let began = Instant::now();
            let own = Name::new("late-one-next");
            region.freeze(own, || must("a freeze", control.freeze(region.name, own)));
            within("a freeze while somebody waits", began.elapsed(), 0, 300);
            load.join().unwrap_or_else(|_| wrong("a reader panicked"));
        });
    });

    // A layer given up: errors, counted against the machines that need it, and only against them.
    let (page, other) = (next(), next());
    arrival.layer.fill.as_ref().expect("a layer that is handed in").failed.store(true, Ordering::Release);
    match arrival.give_up(CALLED_OFF) {
        Err(error) if error.raw_os_error() == Some(libc::EBUSY) => {}
        other => wrong(&format!("calling off a layer that machines are over gave {other:?}")),
    }
    std::thread::scope(|scope| {
        let from = at(&region, page);
        let waiter = scope.spawn(move || {
            let from = from;
            (load(from.0), Instant::now())
        });
        arrival.until_waiting(1, "a load before the end");
        let began = Instant::now();
        arrival.give_up(DAMAGED).unwrap_or_else(|error| wrong(&format!("FAIL: {error}")));
        let (found, ended) = waiter.join().unwrap_or_else(|_| wrong("a reader panicked"));
        within("the end of a wait for a page that won't come", ended - began, 0, 200);
        if found.is_some() {
            wrong("a load of a page that will never come was served");
        }
    });
    match control.create(true, PAGES, &[arrival.layer.name], Name::new("late-never")) {
        Ok(Err(module::Refused(module::LAYER_FAILED))) => {}
        other => wrong(&format!("a machine over a layer given up gave {other:?}")),
    }
    hand.outside(&plain, &mut dice(), other);
    let met = must("ARRIVING", control.met(arrival.layer.name));
    if met.len() != 1 || met[0].0 != region.name || met[0].1 == 0 {
        wrong(&format!("the machines that met a page that will never come: {met:?}"));
    }
    if asker.as_a_worker(&[at(&plain, other).0])[0].served || must("ARRIVING", control.met(arrival.layer.name)).len() != 2 {
        wrong("a worker of a machine that needs a page that will never come: served, or not counted");
    }
    hand.load(&region, &mut dice(), 16);
    say("a layer given up", "waits end with an error, counted for the machine; a look from outside isn't; what is here stays");

    // What was used while it arrived.
    let used = must("USED", control.used(arrival.layer.name));
    if used.is_empty() || used.iter().any(|run| run.size as usize != PAGE || !(run.from as usize / PAGE).is_multiple_of(2)) {
        wrong(&format!("USED says {used:?}"));
    }
    drop(hand);
    region_own_layers(control, vec![region, plain], &under, &[Name::new("late-one-own"), frozen]);
    beside_put_away(control, directory);
}

/// Pages of the arriving layer that were put away are brought back while their neighbours are late: what is mapped
/// around a page, what makes room, and the look itself meet both kinds at once.
fn beside_put_away(control: &Control, directory: &str) {
    let below = whole(control, "beside-below", PAGES);
    let arrival = Arrival::new(control, "beside-arriving");
    let under = [below, arrival.layer.clone()];
    let region = machine(control, "beside-one", &under, PAGES, 1);
    // Of every sixteen pages the first eight come now, and the others only when somebody waits for them.
    let (early, late): (Vec<usize>, Vec<usize>) = (0..PAGES).step_by(2).partition(|page| page % 16 < 8);
    for page in &early {
        arrival.page(*page);
    }
    let holds: Vec<usize> = must("HOLDS", control.holds(arrival.layer.name))
        .iter()
        .flat_map(|run| run.from as usize / PAGE..(run.from + run.size) as usize / PAGE)
        .collect();
    if holds != early {
        wrong(&format!("HOLDS of a layer that is arriving says {holds:?}"));
    }
    arrival.close();
    let away = format!("{directory}/put-away/pages");
    must("ordering put-away", control.put_away(Some((&away, (64 * PAGE) as u64))));
    let began = Instant::now();
    while arrival.said().away < early.len() as u64 / 2 {
        if began.elapsed() > Duration::from_secs(10) {
            wrong(&format!("only {} pages of the arriving layer were put away", arrival.said().away));
        }
        std::thread::sleep(Duration::from_millis(5));
    }
    let before = arrival.said();
    let mut hand = Hand::new(control, None, 0);
    for page in (0..PAGES).filter(|page| page % 2 == 1 || page % 16 < 8) {
        hand.load(&region, &mut Dice::new(page as u64), page);
    }
    if arrival.said().waits != before.waits {
        wrong("somebody waited for a page that was only put away");
    }
    arrival.open();
    for (turn, page) in late.iter().step_by(40).enumerate() {
        waits(&arrival, *page, "a late page beside pages put away", |hand| {
            if turn % 2 == 0 {
                assert!(hand.store(&region, &mut Dice::new(3), *page));
            }
            hand.load(&region, &mut Dice::new(3), *page);
        });
    }
    // Room for the rest; it can't be ended while pages are in the file.
    must("room again", control.put_away(Some((&away, 1 << 40))));
    arrival.rest();
    for page in 0..PAGES {
        hand.load(&region, &mut Dice::new(page as u64), page);
    }
    say("pages put away beside late ones", &format!("{} put away, brought back without a wait, the late ones waited for", before.away));
    drop(hand);
    gone(control, vec![region], &under);
    crate::schedule::put_away_off(control);
}

/// What can't be done with a layer before all of it is here.
fn refused_while_arriving(control: &Control, arrival: &Arrival<'_>, region: &Region, directory: &str) {
    let name = arrival.layer.name;
    let all = control.all_arriving().unwrap_or_else(|error| wrong(&format!("ARRIVING: {error}")));
    if all.len() != 1 || all[0].layer != name || all[0].state != module::KNOWN || all[0].declared != PAGES as u64 / 2 {
        wrong("ARRIVING without a name doesn't list the one layer that is arriving");
    }
    let nobody = Name::new("late-nobody");
    match control.arriving(nobody) {
        Ok(Err(module::Refused(module::NO_SUCH_LAYER))) => {}
        _ => wrong("ARRIVING knows a layer that isn't there"),
    }
    must("receiving a layer", control.receive(nobody, 8));
    if must("ARRIVING", control.arriving(nobody)).state != module::FILLING {
        wrong("a layer whose pages nobody named is in another state than that");
    }
    must("forgetting a layer", control.forget(nobody));
    let busy = |what: &str, error: Option<std::io::Error>| {
        if error.as_ref().and_then(std::io::Error::raw_os_error) != Some(libc::EBUSY) {
            wrong(&format!("{what} gave {error:?}"));
        }
    };
    busy("a second handle to hand a layer in", Incoming::open(name).err());
    busy("reading out a layer that isn't whole", module::read_out(name, PAGES).err());
    match control.export(name, &format!("{directory}/export")) {
        Ok(Err(_)) => {}
        other => wrong(&format!("exporting a layer that isn't whole gave {other:?}")),
    }
    let chain: Vec<Name> = region.chain().under.iter().map(|layer| layer.name).collect();
    match control.merge(region.name, &chain, nobody) {
        Err(error) if error.raw_os_error() == Some(libc::EINVAL) => {}
        other => wrong(&format!("merging a layer that isn't whole gave {other:?}")),
    }
    say("a layer that isn't whole", "listed; not read out, exported, merged or handed in twice");
}

/// Everything of a case goes, also the layers that were a machine's own before a freeze.
fn region_own_layers(control: &Control, regions: Vec<Arc<Region>>, under: &[Arc<Layer>], frozen: &[Name]) {
    gone(control, regions, &[]);
    for layer in frozen {
        must("forgetting a layer", control.forget(*layer));
    }
    gone(control, Vec::new(), under);
}

/// Everything over one layer that arrives, for the cases below.
struct One<'a> {
    arrival: Arrival<'a>,
    under: Vec<Arc<Layer>>,
    region: Arc<Region>,
}

fn one<'a>(control: &'a Control, name: &str) -> One<'a> {
    let below = whole(control, &format!("{name}-below"), PAGES);
    let arrival = Arrival::new(control, &format!("{name}-arriving"));
    let under = vec![below, arrival.layer.clone()];
    let region = machine(control, name, &under, PAGES, 1);
    One { arrival, under, region }
}

impl One<'_> {
    fn end(self) {
        let control = self.arrival.control;
        self.arrival.close();
        gone(control, vec![self.region], &self.under);
    }

    /// A load of a page that nobody will bring: how long it takes until the error.
    fn until_error(&self, page: usize, meanwhile: impl FnOnce()) -> Duration {
        std::thread::scope(|scope| {
            let from = at(&self.region, page);
            let began = Instant::now();
            let waiter = scope.spawn(move || {
                let from = from;
                (load(from.0).is_some(), began.elapsed())
            });
            self.arrival.until_waiting(1, "a load that nobody helps");
            meanwhile();
            let (served, took) = waiter.join().unwrap_or_else(|_| wrong("a reader panicked"));
            if served {
                wrong("a load of a page that nobody brought was served");
            }
            took
        })
    }
}

fn killed_readers(control: &Control) {
    let it = one(control, "kill-reader");
    for (how, what) in ["a load", "asking for it", "a copy in a system call"].into_iter().enumerate() {
        let (memory, page) = (it.region.memory, 100 + 2 * how);
        // SAFETY: the child makes only system calls and one load.
        unsafe {
            let child = libc::fork();
            assert!(child >= 0, "no process for a reader");
            if child == 0 {
                let pipe = libc::memfd_create(c"kill".as_ptr(), 0);
                if let Ok((_, from)) = module::take_and_map(memory, PAGES * PAGE) {
                    let from = from.add(page * PAGE);
                    match how {
                        0 => _ = touch::load(&mut [0u64], from),
                        1 => _ = libc::madvise(from.cast(), PAGE, libc::MADV_POPULATE_READ),
                        _ => _ = libc::write(pipe, from.cast(), PAGE),
                    }
                }
                libc::_exit(0);
            }
            it.arrival.until_waiting(1, what);
            let began = Instant::now();
            libc::kill(child, libc::SIGKILL);
            let mut status = 0;
            assert_eq!(libc::waitpid(child, &mut status, 0), child);
            within(&format!("the end of a reader killed in {what}"), began.elapsed(), 0, 1000);
            if !libc::WIFSIGNALED(status) {
                wrong(&format!("the reader in {what} ended before it was killed"));
            }
        }
        it.arrival.until_waiting(0, what);
        if it.arrival.said().waiting != 0 {
            wrong("somebody still waits after the reader is gone");
        }
    }
    say("readers killed while they wait", "gone within a second");
    it.end();
}

/// A signal that has no handler to run until the system call is over must not make the copy spin.
fn signals(control: &Control) {
    let it = one(control, "kill-signal");
    let thread = AtomicI32::new(0);
    let page = 200;
    for (how, what, most) in [(0, "a copy in a system call", 60), (1, "a load", 400)] {
        let page = page + 2 * how;
        std::thread::scope(|scope| {
            let (from, thread) = (at(&it.region, page), &thread);
            thread.store(0, Ordering::SeqCst);
            let reader = scope.spawn(move || {
                let from = from;
                // SAFETY: the calls take no memory but the page and a name.
                unsafe {
                    thread.store(libc::gettid(), Ordering::SeqCst);
                    if how == 0 {
                        let pipe = libc::memfd_create(c"signal".as_ptr(), 0);
                        let wrote = libc::write(pipe, from.0.cast(), PAGE);
                        libc::close(pipe);
                        wrote == PAGE as isize || std::io::Error::last_os_error().raw_os_error() == Some(libc::EINTR)
                    } else {
                        load(from.0).is_some()
                    }
                }
            });
            it.arrival.until_waiting(1, what);
            let before = it.arrival.said().waits;
            let began = Instant::now();
            while began.elapsed() < Duration::from_secs(3) {
                // SAFETY: the thread lives until it is joined below.
                unsafe { libc::syscall(libc::SYS_tgkill, libc::getpid(), thread.load(Ordering::SeqCst), libc::SIGUSR1) };
                std::thread::sleep(Duration::from_millis(10));
            }
            let waits = it.arrival.said().waits - before;
            // A load goes round once a signal, since its handler runs; a copy only ten times a second.
            if waits == 0 || waits > most {
                wrong(&format!("{what} with a signal every 10 ms: {waits} waits in 3 s, not 1 to {most}"));
            }
            it.arrival.page(page);
            if !reader.join().unwrap_or_else(|_| wrong("a reader panicked")) {
                wrong(&format!("{what} with signals ended with an error"));
            }
            say(&format!("{what} with a signal every 10 ms"), &format!("{waits} waits in 3 s"));
        });
    }
    it.end();
}

/// Whoever hands the layer in dies; what came stays, and somebody else brings the rest.
fn killed_filler(control: &Control) {
    let it = one(control, "kill-filler");
    let mut hand = Hand::new(control, None, 0);
    for page in (0..64).step_by(2) {
        it.arrival.page(page);
    }
    // The handle is another process's alone, which then is killed.
    // SAFETY: the child does nothing but sleep.
    let filler = unsafe { libc::fork() };
    if filler == 0 {
        // SAFETY: as above.
        unsafe {
            libc::sleep(600);
            libc::_exit(0)
        }
    }
    it.arrival.close();
    match Incoming::open(it.arrival.layer.name) {
        Err(error) if error.raw_os_error() == Some(libc::EBUSY) => {}
        _ => wrong("a second handle to hand a layer in was given out"),
    }
    std::thread::scope(|scope| {
        let region = &it.region;
        let reader = scope.spawn(move || Hand::new(control, None, 0).load(region, &mut Dice::new(1), 300));
        it.arrival.until_waiting(1, "a load without a filler");
        // SAFETY: the child made above.
        unsafe {
            libc::kill(filler, libc::SIGKILL);
            libc::waitpid(filler, std::ptr::null_mut(), 0);
        }
        for page in 0..64 {
            hand.load(&it.region, &mut Dice::new(1), page);
        }
        it.arrival.open();
        let handle = locked(&it.arrival.handle);
        let lacks = handle.as_ref().expect("an open handle").lacks();
        let missing = lacks.map(|runs| runs.iter().map(|run| run.size as usize / PAGE).sum::<usize>());
        if missing.as_ref().ok() != Some(&(PAGES / 2 - 32)) {
            wrong(&format!("the next filler is told that {missing:?} pages are missing"));
        }
        let wanted = handle.as_ref().expect("an open handle").wanted(8, 1000);
        if wanted.as_deref().ok() != Some(&[300][..]) {
            wrong(&format!("the next filler is told that {wanted:?} is waited for"));
        }
        drop(handle);
        match it.arrival.finish() {
            Err(error) if error.raw_os_error() == Some(libc::ENODATA) => {}
            other => wrong(&format!("a finish with pages missing gave {other:?}")),
        }
        it.arrival.page(300);
        reader.join().unwrap_or_else(|_| wrong("a reader panicked"));
    });
    it.arrival.rest();
    for page in 0..PAGES {
        hand.load(&it.region, &mut Dice::new(1), page);
    }
    say("a filler that is gone", "its pages stay; the next is told what is missing and who waits, and finishes");
    drop(hand);
    it.end();
}

/// Sixty-four of KVM's workers at once.
fn workers(control: &Control, directory: &str, tight: bool) {
    let what = if tight { "64 workers, with no room left" } else { "64 workers" };
    let asker = Asker::open();
    let newer = Arrival::new(control, "work-newer");
    let mut it = one(control, "work");
    // Its machine goes, and one over both layers comes: the first page of each run is late in the newer.
    gone(control, vec![it.region], &[]);
    it.under.push(newer.layer.clone());
    let region = machine(control, "work-both", &it.under, PAGES, 1);
    let late: Vec<*mut u8> = (0..64).map(|at_| at(&region, at_ * 2).0).collect();
    let late = late.into_iter().map(At).collect::<Vec<_>>();
    if tight {
        no_room(control, directory);
    }
    let ask = |pages: &[At]| {
        let began = Instant::now();
        let told = asker.as_a_worker(&pages.iter().map(|page| page.0).collect::<Vec<_>>());
        if told.iter().any(|one| one.served) {
            wrong(&format!("{what}: one was served"));
        }
        no_page_of_its_own(control, &region, what);
        began.elapsed()
    };
    within(what, ask(&late), 950, 2000);
    if mapped(&late) != 0 {
        wrong(&format!("{what}: {} pages are mapped", mapped(&late)));
    }
    if tight {
        room_again(control, directory);
    }
    // The newer layer becomes whole while they wait; the older doesn't.
    std::thread::scope(|scope| {
        let workers = scope.spawn(|| ask(&late));
        newer.until_waiting(64, what);
        newer.rest();
        within(what, workers.join().unwrap_or_else(|_| wrong("the asker's thread panicked")), 0, 2000);
    });
    // The memory lock is let go: a mapping can be made and undone.
    // SAFETY: a mapping of its own.
    unsafe {
        let new = libc::mmap(std::ptr::null_mut(), PAGE, libc::PROT_READ, libc::MAP_PRIVATE | libc::MAP_ANONYMOUS, -1, 0);
        assert!(new != libc::MAP_FAILED && libc::munmap(new, PAGE) == 0);
    }
    // Every layer whole: from here on a worker is served as in stock.
    it.arrival.rest();
    let served = asker.as_a_worker(&late.iter().map(|page| page.0).collect::<Vec<_>>());
    if served.iter().any(|one| !one.served) {
        wrong(&format!("{what}: one wasn't served though every layer is whole"));
    }
    let mut hand = Hand::new(control, None, 0);
    for page in 0..PAGES {
        hand.load(&region, &mut Dice::new(1), page);
    }
    say(what, "errors within 2 s, none mapped, no page of the machine's own; served once every layer is whole");
    drop(hand);
    newer.close();
    it.arrival.close();
    gone(control, vec![region], &it.under);
    if tight {
        crate::schedule::put_away_off(control);
    }
}

/// How many of the pages this process has mapped.
fn mapped(pages: &[At]) -> usize {
    use std::os::unix::fs::FileExt;
    let map = std::fs::File::open("/proc/self/pagemap").unwrap_or_else(|error| wrong(&format!("pagemap: {error}")));
    pages
        .iter()
        .filter(|page| {
            let mut entry = [0u8; 8];
            map.read_exact_at(&mut entry, page.0 as u64 / PAGE as u64 * 8)
                .unwrap_or_else(|error| wrong(&format!("pagemap: {error}")));
            u64::from_le_bytes(entry) >> 63 != 0
        })
        .count()
}

/// From now on nothing more finds room: the least memory, and a file with place for sixteen pages.
fn no_room(control: &Control, directory: &str) {
    let small = format!("{directory}/put-away/small");
    std::fs::File::create(&small)
        .and_then(|file| file.set_len(16 * PAGE as u64))
        .unwrap_or_else(|error| wrong(&format!("{small}: {error}")));
    must("ordering put-away", control.put_away(Some((&small, (16 * PAGE) as u64))));
}

/// As much memory as there is, while the pages in the file stay there.
fn room_again(control: &Control, directory: &str) {
    must("room again", control.put_away(Some((&format!("{directory}/put-away/small"), 1 << 40))));
}

/// The time without anybody who hands the layer in: the module's own setting is used, a minute.
/// A copy in a system call that gets a signal every 10 ms and nobody's page: how long until it ends with an error.
fn copy_with_signals(it: &One<'_>) -> Duration {
    let thread = AtomicI32::new(0);
    let over = AtomicBool::new(false);
    std::thread::scope(|scope| {
        let (from, thread, over) = (at(&it.region, 400), &thread, &over);
        let began = Instant::now();
        let copier = scope.spawn(move || {
            let from = from;
            // SAFETY: the calls take no memory but the page and a name.
            let wrote = unsafe {
                thread.store(libc::gettid(), Ordering::SeqCst);
                let pipe = libc::memfd_create(c"signals".as_ptr(), 0);
                let wrote = libc::write(pipe, from.0.cast(), PAGE);
                libc::close(pipe);
                wrote
            };
            over.store(true, Ordering::SeqCst);
            (wrote, began.elapsed())
        });
        it.arrival.until_waiting(1, "a copy that nobody helps");
        while !over.load(Ordering::SeqCst) {
            // SAFETY: the thread lives until it is joined below.
            unsafe { libc::syscall(libc::SYS_tgkill, libc::getpid(), thread.load(Ordering::SeqCst), libc::SIGUSR1) };
            std::thread::sleep(Duration::from_millis(10));
        }
        let (wrote, took) = copier.join().unwrap_or_else(|_| wrong("a reader panicked"));
        if wrote > 0 {
            wrong("a copy of a page that nobody brought was served");
        }
        took
    })
}

fn limits(control: &Control) {
    std::thread::scope(|scope| {
        scope.spawn(|| {
            let it = one(control, "limit-gone");
            it.arrival.close();
            let took = it.until_error(400, || {});
            within("a wait without a filler", took, 59_900, 62_500);
            let said = it.arrival.said();
            if said.state != module::FAILED || said.reason != 3 {
                wrong(&format!("a layer nobody hands in is in state {}, reason {}", said.state, said.reason));
            }
            say("a wait without a filler", &format!("an error after {:.1} s", took.as_secs_f64()));
            it.end();
        });
        scope.spawn(|| {
            let it = one(control, "limit-signals");
            it.arrival.close();
            let took = copy_with_signals(&it);
            within("a copy with signals and without a filler", took, 59_900, 63_500);
            say("a copy with signals and without a filler", &format!("an error after {:.1} s", took.as_secs_f64()));
            it.end();
        });
        scope.spawn(|| {
            // Nobody waits while nobody hands the layer in: that time doesn't count.
            let it = one(control, "limit-idle");
            it.arrival.close();
            std::thread::sleep(Duration::from_secs(70));
            std::thread::scope(|scope| {
                let region = &it.region;
                let reader = scope.spawn(move || Hand::new(control, None, 0).load(region, &mut Dice::new(1), 400));
                it.arrival.until_waiting(1, "a load after a long time without a filler");
                std::thread::sleep(Duration::from_secs(5));
                it.arrival.open();
                std::thread::sleep(Duration::from_secs(5));
                it.arrival.page(400);
                reader.join().unwrap_or_else(|_| wrong("a reader panicked"));
            });
            it.arrival.rest();
            say("a machine that needed nothing for 70 s without a filler", "waits for the next one, and has the right bytes");
            it.end();
        });
        scope.spawn(|| {
            let it = one(control, "limit-again");
            it.arrival.close();
            let over = AtomicBool::new(false);
            let took = std::thread::scope(|scope| {
                scope.spawn(|| {
                    while !over.load(Ordering::Relaxed) {
                        std::thread::sleep(Duration::from_secs(2));
                        drop(fill::open(&it.arrival.layer));
                    }
                });
                let took = it.until_error(400, || {});
                over.store(true, Ordering::Relaxed);
                took
            });
            within("a wait with fillers that bring nothing", took, 59_900, 63_500);
            say("a wait with fillers that bring nothing", &format!("an error after {:.1} s", took.as_secs_f64()));
            it.end();
        });
    });
}

/// A lack of room must not end a machine as long as somebody tries.
fn refused_for_room(control: &Control, directory: &str) {
    let (left, living) = (one(control, "room-left"), one(control, "room-living"));
    no_room(control, directory);
    std::thread::scope(|scope| {
        scope.spawn(|| {
            let mut closed = Instant::now();
            let began = Instant::now();
            let took = left.until_error(400, || {
                match left.arrival.try_page(400) {
                    Err(error) if error.raw_os_error() == Some(libc::EFBIG) => {}
                    other => wrong(&format!("a page for which there is no room was answered with {other:?}")),
                }
                closed = Instant::now();
                left.arrival.close();
            });
            let after = took - (closed - began);
            within("a wait after a refusal, with nobody back", after, 89_900, 92_000);
            say("a wait after a refusal, with nobody back", &format!("an error {:.1} s after it", after.as_secs_f64()));
        });
        scope.spawn(|| {
            let reader = scope.spawn(|| Hand::new(control, None, 0).load(&living.region, &mut Dice::new(1), 400));
            let began = Instant::now();
            let mut times = 0;
            while began.elapsed() < Duration::from_secs(180) {
                match living.arrival.try_page(400) {
                    Err(error) if error.raw_os_error() == Some(libc::EFBIG) => times += 1,
                    other => wrong(&format!("a page for which there is no room was answered with {other:?}")),
                }
                living.arrival.close();
                std::thread::sleep(Duration::from_secs(4));
                living.arrival.open();
            }
            if reader.is_finished() {
                wrong("a load ended though its page never came");
            }
            room_again(control, directory);
            living.arrival.page(400);
            reader.join().unwrap_or_else(|_| wrong("a reader panicked"));
            say("a filler refused for room for three minutes", &format!("{times} refusals, no error, then the right bytes"));
        });
    });
    left.end();
    living.end();
    crate::schedule::put_away_off(control);
}

/// Whoever waits and loses the mapping meanwhile is no reason for the module to stay: the caller unloads it next.
fn unmapped(control: &Control) {
    let it = one(control, "kill-unmapped");
    let map = Mapping::of(it.region.memory, PAGES);
    let from = At(map.page(500));
    std::thread::scope(|scope| {
        let pipe = scope.spawn(move || {
            let from = from;
            // SAFETY: the page goes while the call waits for it, which then ends with an error.
            unsafe {
                let pipe = libc::memfd_create(c"unmapped".as_ptr(), 0);
                let wrote = libc::write(pipe, from.0.cast(), PAGE);
                libc::close(pipe);
                wrote
            }
        });
        it.arrival.until_waiting(1, "a copy");
        let began = Instant::now();
        drop(map);
        within("undoing a mapping that somebody waits in", began.elapsed(), 0, 300);
        it.arrival.page(500);
        if pipe.join().unwrap_or_else(|_| wrong("a reader panicked")) == PAGE as isize {
            wrong("a copy from a mapping that is gone was served");
        }
    });
    say("a mapping undone while somebody waits in it", "at once; the waiter gets an error");
    it.end();
}

pub fn kill(control: &Control, directory: &str) {
    case_begins();
    killed_readers(control);
    signals(control);
    killed_filler(control);
    unmapped(control);
    workers(control, directory, false);
    workers(control, directory, true);
    limits(control);
    refused_for_room(control, directory);
    let held = control.held().unwrap_or_else(|error| wrong(&format!("HELD: {error}")));
    if (held.layers, held.regions, held.in_memory, held.put_away) != (0, 0, 0, 0) {
        wrong(&format!("the module still holds {held:?}"));
    }
    say("the end", "the module holds nothing");
}
