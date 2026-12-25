//! Drives virtax's memory module with random schedules and compares every byte with a plain copy.
//!
//! checker shared [--loads-only] [--early] [--minutes M] [--seed S]
//! checker random [--stock] [--no-put-away] [--schedules N] [--minutes M] [--seed S] [--times N] [--stuck SECONDS]

mod access;
mod asker;
mod cases;
mod content;
mod dice;
mod directed;
mod fill;
mod model;
mod module;
mod report;
mod schedule;
mod touch;

use std::os::fd::AsRawFd;
use std::sync::atomic::Ordering;
use std::time::{Duration, Instant};

use module::Control;
use report::{COUNTS, wrong};

struct Options {
    stock: bool,
    put_away: bool,
    schedules: u64,
    minutes: u64,
    seed: u64,
    times: u64,
    stuck: u64,
    loads_only: bool,
    early: bool,
    directory: String,
}

fn usage() -> ! {
    eprintln!(
        "usage: checker random [--stock] [--no-put-away] [--schedules N] [--minutes M] [--seed S] [--times N]
                      schedules by chance, each from a seed; a seed gives the same schedule again
                      (--stock: no page is ever late, for the module as virtax ships it)
       checker shared [--loads-only] [--early] [--minutes M] [--seed S]
                      machines that bring the same page of a shared layer back at the same moment
       checker late-paths
                      every kind of caller that can meet a page that hasn't come yet
       checker kill   readers, fillers and time limits that end while somebody waits (6 minutes)
  all: [--stuck SECONDS] [--directory DIRECTORY]"
    );
    std::process::exit(2);
}

fn options(words: &mut dyn Iterator<Item = String>) -> Options {
    let mut options = Options {
        stock: false,
        put_away: true,
        schedules: 100,
        minutes: 0,
        seed: 1,
        times: 1,
        stuck: 30,
        loads_only: false,
        early: false,
        directory: "/var/tmp/earlyriser-checker".into(),
    };
    while let Some(word) = words.next() {
        let mut number = || words.next().and_then(|word| word.parse().ok()).unwrap_or_else(|| usage());
        match word.as_str() {
            "--stock" => options.stock = true,
            "--loads-only" => options.loads_only = true,
            "--early" => options.early = true,
            "--no-put-away" => options.put_away = false,
            "--schedules" => options.schedules = number(),
            "--minutes" => options.minutes = number(),
            "--seed" => options.seed = number(),
            "--times" => options.times = number(),
            "--stuck" => options.stuck = number(),
            "--directory" => options.directory = words.next().unwrap_or_else(|| usage()),
            _ => usage(),
        }
    }
    options
}

fn summary(began: Instant) {
    println!("checker: after {} s:", began.elapsed().as_secs());
    for (what, counted) in COUNTS.all() {
        println!("  {counted:>12}  {what}");
    }
}

fn random(options: &Options, control: &Control) {
    let interface = module::interface().unwrap_or_else(|error| wrong(&format!("no module is loaded: {error}")));
    let late = !options.stock;
    if late && interface < 3 {
        wrong(&format!("the module speaks interface {interface}, which knows no layers that are still arriving; use --stock"));
    }
    let asked = schedule::Asked { late, put_away: options.put_away, directory: options.directory.clone() };
    println!(
        "checker: module interface {interface}, layers {}, put-away {}, seeds from {}",
        if late { "arriving while machines run" } else { "whole before any machine runs" },
        if options.put_away { "in half of the schedules" } else { "off" },
        options.seed
    );
    let began = Instant::now();
    let mut said = Instant::now();
    let mut seed = options.seed;
    loop {
        for _ in 0..options.times {
            schedule::run(control, &asked, seed);
        }
        seed += 1;
        if said.elapsed() > Duration::from_secs(60) {
            said = Instant::now();
            println!(
                "checker: {} s, {} schedules, last seed {}, {} pages compared, {} waits",
                began.elapsed().as_secs(),
                COUNTS.schedules.load(Ordering::Relaxed),
                seed - 1,
                COUNTS.pages_compared.load(Ordering::Relaxed),
                COUNTS.waits.load(Ordering::Relaxed)
            );
        }
        if seed - options.seed >= options.schedules && began.elapsed() >= Duration::from_secs(options.minutes * 60) {
            break;
        }
    }
    summary(began);
    if late {
        // A run in which the hard cases were rare is no proof, and fails. The least a schedule, on the whole; one seed
        // made again and again has what it has.
        let ran = seed - options.seed;
        let away = if options.put_away { 1.0 } else { 0.0 };
        for (what, counted, least) in [
            ("waits", &COUNTS.waits, 10.0),
            ("late pages put away", &COUNTS.late_put_away, 0.1 * away),
            ("cuts", &COUNTS.cuts, 0.1),
            ("pages given back over a late one", &COUNTS.late_again, 0.01),
        ] {
            let counted = counted.load(Ordering::Relaxed);
            let least = (ran as f64 * least) as u64;
            if ran >= 100 && counted < least {
                println!("checker: a run that says nothing: {counted} {what}, and {least} are the least");
                std::process::exit(1);
            }
        }
    }
    println!("checker: seeds {} to {}: 0 wrong bytes, 0 threads stuck", options.seed, seed - 1);
}

/// One checker at a time: there is one module, and the next to start would empty the file that the module has put the
/// first one's pages away in. Those then read as zeros, and it looks as if the module had lost them.
fn alone() -> std::fs::File {
    const LOCK: &str = "/run/earlyriser-checker.lock";
    let file = std::fs::File::create(LOCK).unwrap_or_else(|error| wrong(&format!("{LOCK}: {error}")));
    // SAFETY: the descriptor is the file's, which is open. The lock goes with it, however this process ends.
    if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } != 0 {
        eprintln!("checker: another checker is running");
        std::process::exit(3);
    }
    file
}

fn main() {
    let mut words = std::env::args().skip(1);
    let what = words.next().unwrap_or_else(|| usage());
    let options = options(&mut words);
    touch::prepare();
    // Some of the cases of `kill` wait for minutes, on purpose.
    report::watch(Duration::from_secs(if what == "kill" { options.stuck.max(300) } else { options.stuck }));
    let _alone = alone();
    // The file for direct reads and writes has a directory of its own: debug-kernel.sh mounts another file system there.
    for of in ["put-away", "direct"] {
        std::fs::create_dir_all(format!("{}/{of}", options.directory))
            .unwrap_or_else(|error| wrong(&format!("{}: {error}", options.directory)));
    }
    // The file that pages are put away into; it has holes until they are.
    std::fs::File::create(format!("{}/put-away/pages", options.directory))
        .and_then(|file| file.set_len(1 << 30))
        .unwrap_or_else(|error| wrong(&format!("the file to put pages away in: {error}")));
    let control = Control::open().unwrap_or_else(|error| wrong(&format!("{}: {error}", module::CONTROL)));
    match what.as_str() {
        "random" => random(&options, &control),
        "shared" => cases::shared(&control, &options.directory, options.minutes.max(1) * 60, options.seed, options.loads_only, options.early),
        "late-paths" => directed::late_paths(&control, &options.directory),
        "kill" => directed::kill(&control, &options.directory),
        _ => usage(),
    }
}
