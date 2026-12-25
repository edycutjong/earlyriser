//! One schedule: layers that arrive, machines that run over them meanwhile, and everything virtax may do to them.

use std::fs::File;
use std::os::unix::fs::{FileExt, OpenOptionsExt};
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use std::time::Duration;

use crate::access::{Hand, next_write};
use crate::content::{self, NOTHING, Page, WORDS};
use crate::dice::Dice;
use crate::fill::{self, Plan};
use crate::model::{Chain, Fill, Layer, Region, scattered};
use crate::module::{Control, Held, LAYER_FAILED, LAYER_IN_USE, LAYER_INCOMPLETE, Mapping, REGION_IN_USE, Name, PAGE, Refused, must};
use crate::report::{COUNTS, SEED, add, case_begins, count, wrong};

/// What a run of many schedules is asked for.
#[derive(Clone)]
pub struct Asked {
    /// Machines run over layers that are still arriving.
    pub late: bool,
    pub put_away: bool,
    /// Only what the module had before: no list, no early machine.
    pub directory: String,
}

struct World<'a> {
    control: &'a Control,
    asked: &'a Asked,
    pages: usize,
    regions: RwLock<Vec<Arc<Region>>>,
    /// Every layer the module knows by a name of ours.
    layers: Mutex<Vec<Name>>,
    names: AtomicUsize,
}

/// Puts some runs of pages, or of zeros, into a region's own layer with the module's WRITE call, over whatever is below,
/// late or not; and has the module say which pages were written.
pub fn put(control: &Control, dice: &mut Dice, region: Name, pages: usize) -> Vec<(usize, Page)> {
    let mut put = std::collections::BTreeMap::new();
    for _ in 0..dice.between(1, 6) {
        let first = dice.below(pages);
        let run = dice.between(1, 24).min(pages - first);
        let holds = if dice.percent(40) { Page::of(NOTHING) } else { Page::of(next_write()) };
        let words = (holds != Page::NOTHING).then(|| {
            let mut words = vec![0; run * WORDS];
            for (at, words) in words.chunks_exact_mut(WORDS).enumerate() {
                content::copy(holds, first + at, words);
            }
            words
        });
        let took = must("WRITE", control.write(region, first, run, words.as_deref()));
        put.extend((first..first + took).map(|page| (page, holds)));
        add(&COUNTS.written, took as u64);
    }
    let told: Vec<usize> = must("WRITTEN", control.written(region))
        .iter()
        .flat_map(|run| run.from as usize / PAGE..(run.from + run.size) as usize / PAGE)
        .collect();
    if !told.iter().eq(put.keys()) {
        wrong(&format!("WRITTEN says {told:?} after WRITE of {:?}", put.keys()));
    }
    put.into_iter().collect()
}

impl World<'_> {
    fn name(&self, what: &str) -> Name {
        Name::new(&format!("er-{what}-{}", self.names.fetch_add(1, Ordering::Relaxed)))
    }

    fn list(&self, layer: Name) {
        self.layers.lock().unwrap_or_else(|_| wrong("a thread panicked")).push(layer);
    }

    fn some_region(&self, dice: &mut Dice) -> Arc<Region> {
        let regions = self.regions.read().unwrap_or_else(|_| wrong("a thread panicked"));
        regions[dice.below(regions.len())].clone()
    }

    /// A machine's memory over these layers, mapped twice: by its vmm and by the storage server.
    /// None when one of the layers was given up.
    fn region(&self, dice: &mut Dice, under: Vec<Arc<Layer>>) -> Option<Arc<Region>> {
        let early = under.iter().any(|layer| !layer.is_whole());
        let (own, memory) = (self.name("own"), self.name("memory"));
        let over: Vec<Name> = under.iter().map(|layer| layer.name).collect();
        let name = match self.control.create(early, self.pages, &over, own) {
            Ok(Err(Refused(LAYER_FAILED))) if under.iter().any(|layer| is_failed(layer)) => return None,
            made => must("making a region", made),
        };
        must("mapping a region", self.control.map(name, memory, 0));
        // The WRITE call only takes pages for a region whose memory nobody has yet.
        let put = if dice.percent(40) { put(self.control, dice, name, self.pages) } else { Vec::new() };
        let maps = (0..dice.between(1, 2)).map(|_| Mapping::of(memory, self.pages)).collect();
        let region = Region::new(name, memory, maps, Chain { under, own }, self.pages);
        for (page, holds) in put {
            region.put(page, holds);
        }
        Some(Arc::new(region))
    }

    fn remove(&self, region: Arc<Region>) {
        let mut region = region;
        let alone = loop {
            match Arc::try_unwrap(region) {
                Ok(alone) => break alone,
                Err(shared) => region = shared,
            }
            std::thread::sleep(Duration::from_micros(200));
        };
        let name = alone.name;
        drop(alone);
        // A child that another thread has just made still has our descriptor of the memory, until it closes it.
        for _ in 0..2000 {
            match self.control.remove(name) {
                Ok(Err(Refused(REGION_IN_USE))) => std::thread::sleep(Duration::from_millis(1)),
                other => return must("removing a region", other),
            }
        }
        wrong(&format!("the region {name} is in use, and nobody has its memory"));
    }

    /// Reads every page once more, the way a load does and the way the module's own call does.
    fn sweep(&self, hand: &mut Hand<'_>, dice: &mut Dice) {
        let regions = self.regions.read().unwrap_or_else(|_| wrong("a thread panicked")).clone();
        for region in regions {
            for page in 0..region.pages() {
                if dice.percent(80) { hand.load(&region, dice, page) } else { hand.kernel_read(&region, dice, page) }
            }
            for page in (0..region.pages()).step_by(64) {
                hand.read_call(&region, dice, page);
            }
        }
    }
}

/// What the operator of the machines does: freezes, forks, merges, removals.
fn operate(world: &World<'_>, dice: &mut Dice, times: usize, watch: &crate::report::Watch) {
    for _ in 0..times {
        std::thread::sleep(Duration::from_micros(dice.below(6000) as u64));
        let region = world.some_region(dice);
        match dice.below(100) {
            0..35 => {
                if region.chain().under.len() >= 20 {
                    continue;
                }
                watch.begin(10, 0);
                let own = world.name("own");
                let frozen = region.freeze(own, || must("a freeze", world.control.freeze(region.name, own)));
                world.list(frozen.name);
                count(&COUNTS.freezes);
            }
            35..65 => {
                if world.regions.read().unwrap_or_else(|_| wrong("a thread panicked")).len() >= 5 {
                    continue;
                }
                watch.begin(11, 0);
                // A machine from a point: over the shared layers of another, as they are now.
                let under = region.chain().under.clone();
                if under.iter().any(|layer| is_failed(layer)) {
                    continue;
                }
                let Some(made) = world.region(dice, under) else {
                    continue; // given up since
                };
                world.regions.write().unwrap_or_else(|_| wrong("a thread panicked")).push(made);
                count(&COUNTS.forks);
            }
            65..85 => {
                watch.begin(12, 0);
                merge(world, dice, &region);
            }
            _ => {
                let mut regions = world.regions.write().unwrap_or_else(|_| wrong("a thread panicked"));
                if regions.len() < 2 {
                    continue;
                }
                let at = dice.below(regions.len());
                let gone = regions.swap_remove(at);
                drop(regions);
                drop(region);
                watch.begin(13, 0);
                world.remove(gone);
                count(&COUNTS.removed);
            }
        }
        watch.end();
    }
}

fn is_failed(layer: &Layer) -> bool {
    layer.fill.as_ref().is_some_and(|fill| fill.failed.load(Ordering::Acquire))
}

fn merge(world: &World<'_>, dice: &mut Dice, region: &Region) {
    let depth = region.chain().under.len();
    if depth < 2 {
        return;
    }
    let count_of = dice.between(2, depth.min(6));
    let at = dice.below(depth - count_of + 1);
    let (file, whole) = {
        let chain = region.chain();
        let some = &chain.under[at..at + count_of];
        (some.iter().any(|layer| layer.is_file), some.iter().all(|layer| layer.is_whole()))
    };
    let into = world.name("merged");
    let merged = region.merge(at, count_of, into, |names| match world.control.merge(region.name, names, into) {
        Ok(Ok(())) if !file => true,
        // A layer may have become whole since we looked, or may be one that never can be merged.
        Err(error) if error.raw_os_error() == Some(libc::EINVAL) && (file || !whole) => false,
        other => wrong(&format!("a merge of {count_of} layers gave {other:?}")),
    });
    if merged.is_some() {
        world.list(into);
        count(&COUNTS.merges);
    }
}

fn file_layer(world: &World<'_>, layer: &Layer) -> String {
    let path = format!("{}/{}", world.asked.directory, layer.name);
    let made = File::create(&path).and_then(|file| {
        file.set_len((layer.pages.len() * PAGE) as u64)?;
        for (page, holds) in layer.pages.iter().enumerate() {
            if let Some(holds) = holds {
                let mut words = [0u64; WORDS];
                crate::content::copy(*holds, page, &mut words);
                let bytes: Vec<u8> = words.iter().flat_map(|word| word.to_le_bytes()).collect();
                file.write_all_at(&bytes, (page * PAGE) as u64)?;
            }
        }
        Ok(())
    });
    made.unwrap_or_else(|error| wrong(&format!("{path}: {error}")));
    must("importing a file", world.control.import(layer.name, &path));
    path
}

fn sizes(dice: &mut Dice) -> usize {
    match dice.below(1000) {
        0..500 => dice.between(64, 256),
        500..900 => dice.between(256, 2048),
        900..996 => dice.between(2048, 16384),
        _ => 65536,
    }
}

fn plan(dice: &mut Dice, late: bool, declared: usize, room: Option<(u64, u64)>) -> Plan {
    let piece = [1, 2, 7, 16, 64, 256][dice.below(6)].max(declared / 400).min(256);
    let pieces = (declared / piece).max(1);
    let often = |chance: usize| (chance * 40 / pieces.max(40)).max(1);
    Plan {
        declare: late,
        on_demand: late && dice.percent(45),
        piece,
        pace_us: if !late || dice.percent(30) { 0 } else { (dice.below(120_000) / pieces) as u64 },
        cuts: if dice.percent(50) || room.is_some() { often(12) } else { 0 },
        kills: if dice.percent(20) { often(8) } else { 0 },
        again: if dice.percent(50) { often(25) } else { 0 },
        helpers: if dice.percent(30) { dice.between(1, 3) } else { 0 },
        room,
        fail_after: None,
    }
}

/// Runs the schedule of one seed. What the module held before has to be what it holds after.
pub fn run(control: &Control, asked: &Asked, seed: u64) {
    case_begins();
    SEED.store(seed, Ordering::Relaxed);
    let mut dice = Dice::new(seed);
    let before = held(control);
    let pages = sizes(&mut dice);
    let world = World {
        control,
        asked,
        pages,
        regions: RwLock::new(Vec::new()),
        layers: Mutex::new(Vec::new()),
        names: AtomicUsize::new(0),
    };
    let late = asked.late && !dice.percent(8);
    let fails = late && dice.percent(6);

    let depth = if pages > 16384 { 2 } else { dice.between(1, 6) };
    let mut layers = Vec::new();
    let mut files = Vec::new();
    for _ in 0..depth {
        let is_file = pages <= 2048 && dice.percent(12);
        let share = [15, 50, 90, 100][dice.below(4)];
        // A layer may be shorter than the machine: what lies past its end isn't in it.
        let long = if dice.percent(15) { dice.between(1, pages) } else { pages };
        let holds = scattered(&mut dice, long, share, next_write());
        let fill = (!is_file).then(|| Fill::of(&holds));
        layers.push(Arc::new(Layer { name: world.name(if is_file { "file" } else { "layer" }), pages: holds, is_file, fill, unsure: Vec::new() }));
    }
    let declared: usize = layers.iter().filter_map(|layer| layer.fill.as_ref()).map(|fill| fill.declared).sum();

    // Put away: enough room that no fill starves while its handle is open, too little for everything.
    let away = asked.put_away && dice.percent(50) && pages <= 16384;
    let away_file = format!("{}/put-away/pages", asked.directory);
    let mut room = None;
    if away {
        // Too little only where the layers are declared: when one that isn't has no room, nobody tells put-away that
        // its handle was closed, in virtax as it was released, and it is refused for ever.
        let keep = if dice.percent(50) && late {
            let keep = declared * dice.between(60, 95) / 100 + 600;
            // The module puts away until 2048 pages are free, and no more.
            let leave = (keep * dice.between(20, 60) / 100).max(keep.saturating_sub(2048) + 64);
            room = Some((keep as u64, leave as u64));
            keep
        } else {
            declared + dice.between(16, 600)
        };
        must("ordering put-away", control.put_away(Some((&away_file, (keep * PAGE) as u64))));
    }
    let disk = std::fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .custom_flags(libc::O_DIRECT)
        .open(format!("{}/direct/disk", asked.directory))
        .unwrap_or_else(|error| wrong(&format!("the file for the disk: {error}")));

    let mut fills = Vec::new();
    for layer in &layers {
        world.list(layer.name);
        if layer.is_file {
            files.push(file_layer(&world, layer));
            continue;
        }
        must("receiving a layer", control.receive(layer.name, layer.pages.len()));
        let declared = layer.fill.as_ref().map_or(0, |fill| fill.declared);
        let mut how = plan(&mut dice, late, declared, room);
        if fails && fills.is_empty() {
            how.fail_after = Some(dice.below(declared / how.piece + 1));
        }
        let mut handle = None;
        if late {
            let open = fill::open(layer);
            if dice.percent(20) {
                fill::wrong_lists(&open, layer, false);
            }
            refused_before(control, &world, layer);
            fill::declare(&open, layer);
            if dice.percent(10) {
                fill::declare(&open, layer);
                fill::wrong_lists(&open, layer, true);
            }
            handle = Some(open);
        }
        fills.push((layer.clone(), how, handle));
    }
    let stop = AtomicBool::new(false);
    if !late {
        for (number, (layer, how, _)) in fills.drain(..).enumerate() {
            fill::run(control, &layer, how, None, dice.apart(1000 + number as u64), &stop);
        }
    }

    for _ in 0..dice.between(1, 3) {
        let made = world.region(&mut dice, layers.clone()).unwrap_or_else(|| wrong("a layer is given up before it began"));
        world.regions.write().unwrap_or_else(|_| wrong("a thread panicked")).push(made);
    }
    let hands = dice.between(2, 6);
    let accesses = dice.between(40, 500);
    let operations = if dice.percent(80) { dice.between(1, 14) } else { 0 };
    let nudges = dice.percent(30);
    // Many threads on few pages, or each where it likes.
    let crowd = dice.percent(40).then(|| dice.between(1, 24));
    let threads: Vec<AtomicI32> = (0..hands).map(|_| AtomicI32::new(0)).collect();
    std::thread::scope(|scope| {
        let (world, stop, threads, disk) = (&world, &stop, &threads, &disk);
        for (number, (layer, how, handle)) in fills.into_iter().enumerate() {
            let dice = dice.apart(1000 + number as u64);
            scope.spawn(move || fill::run(control, &layer, how, handle, dice, stop));
        }
        let mut workers = Vec::new();
        for (number, thread) in threads.iter().enumerate() {
            let mut dice = dice.apart(number as u64);
            workers.push(scope.spawn(move || {
                // SAFETY: gettid can't fail.
                thread.store(unsafe { libc::gettid() }, Ordering::Release);
                let mut hand = Hand::new(control, Some(disk), number);
                for _ in 0..accesses {
                    let region = world.some_region(&mut dice);
                    let page = match crowd {
                        Some(few) => dice.below(few) * 37 % pages,
                        None => dice.below(pages),
                    };
                    hand.any(&region, &mut dice, page);
                }
                thread.store(0, Ordering::Release);
            }));
        }
        let mut operator = dice.apart(500);
        workers.push(scope.spawn(move || operate(world, &mut operator, operations, &crate::report::Watch::new())));
        let nudging = AtomicBool::new(nudges);
        std::thread::scope(|inner| {
            let nudging = &nudging;
            let mut dice = dice.apart(600);
            inner.spawn(move || {
                while nudging.load(Ordering::Acquire) {
                    let thread = threads[dice.below(threads.len())].load(Ordering::Acquire);
                    if thread != 0 {
                        // SAFETY: a signal whose handler does nothing; a thread that is gone refuses it.
                        unsafe { libc::syscall(libc::SYS_tgkill, libc::getpid(), thread, libc::SIGUSR1) };
                        count(&COUNTS.signals);
                    }
                    std::thread::sleep(Duration::from_micros(dice.below(1500) as u64));
                }
            });
            for worker in workers {
                worker.join().unwrap_or_else(|_| wrong("a thread of the checker panicked"));
            }
            nudging.store(false, Ordering::Release);
        });
        stop.store(true, Ordering::Release);
    });

    let mut hand = Hand::new(control, None, 0);
    // Also where a layer was given up: what is there has to be right to the end.
    world.sweep(&mut hand, &mut dice);
    for layer in &layers {
        if late && !layer.is_file {
            // A merge may have put another in its place.
            let over = locked_regions(&world).iter().filter(|region| {
                region.chain().under.iter().any(|under| under.name == layer.name)
            }).count();
            settle(control, layer, over as u64);
        }
    }
    add(&COUNTS.put_away, held(control).put_away / PAGE as u64);
    drop(hand);
    let regions = std::mem::take(&mut *world.regions.write().unwrap_or_else(|_| wrong("a thread panicked")));
    for region in regions {
        world.remove(region);
    }
    for layer in world.layers.lock().unwrap_or_else(|_| wrong("a thread panicked")).iter() {
        must("forgetting a layer", control.forget(*layer));
    }
    if away {
        put_away_off(control);
    }
    for file in files {
        let _ = std::fs::remove_file(file);
    }
    let after = held(control);
    if (after.layers, after.regions, after.in_memory, after.put_away)
        != (before.layers, before.regions, before.in_memory, before.put_away)
    {
        wrong(&format!("the module held {before:?} before and holds {after:?} after"));
    }
    count(&COUNTS.schedules);
    if late {
        count(&COUNTS.late_schedules);
    }
}

fn locked_regions<'a>(world: &'a World<'_>) -> std::sync::RwLockReadGuard<'a, Vec<Arc<Region>>> {
    world.regions.read().unwrap_or_else(|_| wrong("a thread panicked"))
}

/// Neither call makes a machine over a layer whose pages nobody has named.
fn refused_before(control: &Control, world: &World<'_>, layer: &Layer) {
    for early in [false, true] {
        match control.create(early, world.pages, &[layer.name], Name::new("er-never")) {
            Ok(Err(Refused(LAYER_INCOMPLETE))) => {}
            other => wrong(&format!("a region over the empty layer {} (early: {early}) gave {other:?}", layer.name)),
        }
    }
}

/// What the module counted for a layer that arrived has to be what happened.
fn settle(control: &Control, layer: &Layer, over: u64) {
    let said = must("ARRIVING", control.arriving(layer.name));
    let fill = layer.fill.as_ref().expect("a layer that was handed in");
    let state = if fill.failed.load(Ordering::Acquire) { crate::module::FAILED } else { crate::module::WHOLE };
    if said.state != state || said.declared != fill.declared as u64 || said.waiting != 0 {
        wrong(&format!(
            "layer {}: state {} (should be {state}), {} pages declared ({}), {} waiting",
            layer.name, said.state, said.declared, fill.declared, said.waiting
        ));
    }
    if said.under != over {
        wrong(&format!("the module counts {} machines over layer {}, there are {over}", said.under, layer.name));
    }
    if state == crate::module::WHOLE && said.arrived != said.declared {
        wrong(&format!("layer {} is whole with {} of {} pages", layer.name, said.arrived, said.declared));
    }
    add(&COUNTS.waits, said.waits);
    add(&COUNTS.waited_ms, said.waited_ns / 1_000_000);
    COUNTS.longest_ms.fetch_max(said.longest_ns / 1_000_000, Ordering::Relaxed);
    if over == 0 {
        return;
    }
    match control.forget(layer.name) {
        Ok(Err(Refused(LAYER_IN_USE))) => {}
        other => wrong(&format!("forgetting layer {}, which machines use, gave {other:?}", layer.name)),
    }
}

fn held(control: &Control) -> Held {
    control.held().unwrap_or_else(|error| wrong(&format!("HELD: {error}")))
}

/// The module gives its file back only once nothing is put away and nothing is on its way there.
pub fn put_away_off(control: &Control) {
    for _ in 0..5000 {
        match control.put_away(None) {
            Ok(Ok(())) => return,
            Err(error) if error.raw_os_error() == Some(libc::EBUSY) => std::thread::sleep(Duration::from_millis(1)),
            other => wrong(&format!("ending put-away gave {other:?}")),
        }
    }
    wrong("put-away can't be ended: the module holds something put away for no layer");
}
