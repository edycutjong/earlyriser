//! Schedules that are not left to chance: each one makes a certain thing happen and looks at it.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::time::{Duration, Instant};

use crate::access::{Hand, next_write};
use crate::content::Page;
use crate::dice::Dice;
use crate::fill::{self, Plan};
use crate::model::{Chain, Fill, Layer, Region};
use crate::module::{Control, Incoming, Mapping, Name, PAGE, must};
use crate::report::{COUNTS, wrong};

/// Hands in the way stock virtax does it: everything, in order, and nothing said before.
const WHOLE: Plan = Plan {
    declare: false,
    on_demand: false,
    piece: 256,
    pace_us: 0,
    cuts: 0,
    kills: 0,
    again: 0,
    helpers: 0,
    room: None,
    fail_after: None,
};

/// A layer the module knows, and will have the pages of.
pub fn received(control: &Control, name: &str, pages: Vec<Option<Page>>) -> Arc<Layer> {
    let layer = Layer { name: Name::new(name), fill: Some(Fill::of(&pages)), pages, is_file: false, unsure: Vec::new() };
    must("receiving a layer", control.receive(layer.name, layer.pages.len()));
    Arc::new(layer)
}

pub fn whole(control: &Control, name: &str, pages: usize) -> Arc<Layer> {
    let layer = received(control, name, vec![Some(Page::of(next_write())); pages]);
    fill::run(control, &layer, WHOLE, None, Dice::new(1), &AtomicBool::new(true));
    layer
}

/// A machine over the layers, mapped `maps` times.
pub fn machine(control: &Control, name: &str, under: &[Arc<Layer>], pages: usize, maps: usize) -> Arc<Region> {
    let early = under.iter().any(|layer| !layer.is_whole());
    let own = Name::new(&format!("{name}-own"));
    let memory = Name::new(&format!("{name}-memory"));
    let over: Vec<Name> = under.iter().map(|layer| layer.name).collect();
    let region = must("making a region", control.create(early, pages, &over, own));
    must("mapping a region", control.map(region, memory, 0));
    let maps = (0..maps).map(|_| Mapping::of(memory, pages)).collect();
    Arc::new(Region::new(region, memory, maps, Chain { under: under.to_vec(), own }, pages))
}

/// Lays these pages of a declared layer, which nobody else lays.
fn lay_all(handle: &Incoming, layer: &Layer, first: usize, count: usize) {
    let mut buffer = fill::Buffer::new(1);
    for page in first..first + count {
        let took = fill::lay(handle, layer, &mut buffer, page, 1)
            .unwrap_or_else(|error| wrong(&format!("laying page {page} of layer {}: {error}", layer.name)));
        layer.fill.as_ref().expect("a layer that is handed in").laid[page].store(took == 1, Ordering::Release);
    }
}

pub fn gone(control: &Control, regions: Vec<Arc<Region>>, layers: &[Arc<Layer>]) {
    for region in regions {
        let name = region.name;
        let region = Arc::try_unwrap(region).unwrap_or_else(|_| wrong("somebody still has a region"));
        drop(region);
        must("removing a region", control.remove(name));
    }
    for layer in layers {
        must("forgetting a layer", control.forget(layer.name));
    }
}

/// Machines that share a layer bring the same pages back at the same moment, over and over: there is less memory than
/// the layer has pages. The layer below has other bytes, so a page taken for missing shows at once. Every layer here
/// is whole, so this is stock virtax's own path; with `early` the upper one lacks its last page to the end, and what
/// is put away and brought back is a layer that is still coming in.
pub fn shared(control: &Control, directory: &str, seconds: u64, seed: u64, loads_only: bool, early: bool) {
    crate::report::SEED.store(seed, Ordering::Relaxed);
    const PAGES: usize = 8192;
    const THREADS: usize = 4;
    const SPREAD_NS: usize = 150_000;
    let below = whole(control, "shared-below", PAGES);
    let above = if early {
        let layer = received(control, "shared-above", vec![Some(Page::of(next_write())); PAGES]);
        let handle = fill::open(&layer);
        fill::declare(&handle, &layer);
        lay_all(&handle, &layer, 0, PAGES - 1);
        // Its pages are put away only while no handle is open.
        drop(handle);
        layer
    } else {
        whole(control, "shared-above", PAGES)
    };
    let last = above.clone();
    let layers = [below, above];
    let keep = (PAGES * PAGE / 8) as u64;
    must("ordering put-away", control.put_away(Some((&format!("{directory}/put-away/pages"), keep))));
    let machines: Vec<Arc<Region>> =
        (0..4).map(|number| machine(control, &format!("shared-{number}"), &layers, PAGES, 1)).collect();
    let began = Instant::now();
    let rounds = AtomicU64::new(0);
    let over = AtomicBool::new(false);
    let meet = std::sync::Barrier::new(THREADS);
    std::thread::scope(|scope| {
        for number in 0..THREADS {
            let (machines, rounds, over, meet) = (&machines, &rounds, &over, &meet);
            scope.spawn(move || {
                let mut dice = Dice::new(seed).apart(number as u64);
                let mut hand = Hand::new(control, None, number);
                let region = &machines[number % machines.len()];
                for round in 0.. {
                    if meet.wait().is_leader() {
                        rounds.store(round, Ordering::Relaxed);
                        over.store(began.elapsed() > Duration::from_secs(seconds), Ordering::Release);
                    }
                    meet.wait();
                    if over.load(Ordering::Acquire) {
                        break;
                    }
                    // One page of the next 64: all of them were put away since the last time round. The first to
                    // come has the disk read; the others come somewhere between its start and its end.
                    let page = (round as usize * 64 % PAGES + Dice::new(round).below(64)).min(PAGES - 2);
                    let until = Instant::now() + Duration::from_nanos(dice.below(SPREAD_NS) as u64);
                    while Instant::now() < until {
                        std::hint::spin_loop();
                    }
                    // The last 64 of an early one are not read by the call: it refuses them, with a page missing.
                    if number % 2 == 1 && !loads_only && !(early && page / 64 == (PAGES - 1) / 64) {
                        // The READ call walks the same 64 pages while the other brings them back.
                        hand.read_calls(region, page / 64 * 64, 64);
                    } else {
                        hand.load(region, &mut dice, page);
                    }
                }
            });
        }
    });
    println!(
        "checker: shared: {} times {THREADS} threads of 4 machines met at one page of a shared layer, {} pages compared, 0 wrong bytes",
        rounds.load(Ordering::Relaxed),
        COUNTS.pages_compared.load(Ordering::Relaxed)
    );
    println!("checker: shared: {:?}", control.held());
    if early {
        let came = must("asking how the upper layer came", control.arriving(last.name));
        if came.away == 0 || came.arrived != PAGES as u64 - 1 {
            wrong(&format!("the layer still coming in has {} pages, {} of them put away: nothing was tried", came.arrived, came.away));
        }
        println!("checker: shared: of the layer still coming in, {} of {} pages arrived, {} put away", came.arrived, came.declared, came.away);
        let handle = fill::open(&last);
        fill::declare(&handle, &last);
        lay_all(&handle, &last, PAGES - 1, 1);
        handle.finish().unwrap_or_else(|error| wrong(&format!("the finish of the upper layer: {error}")));
        last.fill.as_ref().expect("a layer that is handed in").finished.store(true, Ordering::Release);
        Hand::new(control, None, 0).load(&machines[0], &mut Dice::new(seed), PAGES - 1);
    }
    drop(last);
    gone(control, machines, &layers);
    crate::schedule::put_away_off(control);
}
