//! Every way to look at a machine's memory, and every way to write it, each compared with the plain copy.

use std::fs::File;
use std::io::Error;
use std::ops::Range;
use std::os::fd::{AsRawFd, FromRawFd};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use crate::content::{FORGOTTEN, PART_WORDS, PARTS, WORDS};
use crate::dice::Dice;
use crate::fill::Buffer;
use crate::model::{Look, Region};
use crate::module::{Control, LAYER_INCOMPLETE, PAGE, take_and_map};
use crate::report::{COUNTS, Watch, count, wrong};
use crate::touch;

/// Numbers for writes, never the same twice in a run.
static WRITES: AtomicU64 = AtomicU64::new(1);

pub fn next_write() -> u64 {
    WRITES.fetch_add(1, Ordering::Relaxed)
}

/// One thread that reads and writes, with what it needs for that.
pub struct Hand<'a> {
    pub control: &'a Control,
    pub watch: Watch,
    /// A file in memory: the kernel copies between it and the machine's memory.
    pipe: File,
    /// A file on a disk, opened so that the disk reads the machine's memory itself.
    disk: Option<&'a File>,
    place: i64,
    buffer: Buffer,
}

fn error() -> Error {
    Error::last_os_error()
}

impl<'a> Hand<'a> {
    pub fn new(control: &'a Control, disk: Option<&'a File>, number: usize) -> Self {
        // SAFETY: the name is a string; the descriptor is ours.
        let pipe = unsafe {
            let file = libc::memfd_create(c"checker".as_ptr(), libc::MFD_CLOEXEC);
            assert!(file >= 0, "no file in memory");
            File::from_raw_fd(file)
        };
        pipe.set_len(PAGE as u64).unwrap_or_else(|error| wrong(&format!("a file in memory: {error}")));
        Self { control, watch: Watch::new(), pipe, disk, place: (number * PAGE) as i64, buffer: Buffer::new(64) }
    }

    fn at(region: &Region, dice: &mut Dice, page: usize) -> *mut u8 {
        region.maps[dice.below(region.maps.len())].page(page)
    }

    /// Compares what the buffer's first page has.
    fn compare(&mut self, region: &Region, look: Look, how: &str) {
        let found: &[u64; WORDS] = self.buffer.words()[..WORDS].try_into().expect("a page of words");
        region.compare(look, found, how);
    }

    /// A load through the mapping, as a processor of the machine does it.
    pub fn load(&mut self, region: &Region, dice: &mut Dice, page: usize) {
        self.watch.begin(1, page);
        let from = Self::at(region, dice, page);
        let look = region.look(page);
        // SAFETY: a whole page inside the mapping, into a buffer of our own.
        if unsafe { touch::load(&mut self.buffer.words()[..WORDS], from) } {
            self.compare(region, look, "a load");
        } else {
            region.refused(look, "a load", "SIGBUS");
        }
        self.watch.end();
        count(&COUNTS.loads);
    }

    fn parts(dice: &mut Dice) -> Range<usize> {
        if dice.percent(40) {
            return 0..PARTS;
        }
        let first = dice.below(PARTS);
        first..dice.between(first + 1, PARTS)
    }

    /// A store through the mapping, to the whole page or to a part of it: what isn't written has to stay.
    pub fn store(&mut self, region: &Region, dice: &mut Dice, page: usize) -> bool {
        let (parts, write) = (Self::parts(dice), next_write());
        let Some(writing) = region.begin(page, parts.clone(), write) else {
            return false;
        };
        self.watch.begin(2, page);
        let words = writing.words(parts.clone(), write);
        // SAFETY: inside the page.
        let into = unsafe { Self::at(region, dice, page).add(parts.start * PART_WORDS * 8) };
        let look = region.look(page);
        // SAFETY: as many words as are left in the page.
        if unsafe { touch::store(into, &words) } {
            writing.done();
        } else {
            writing.given_up();
            region.refused(look, "a store", "SIGBUS");
        }
        self.watch.end();
        count(&COUNTS.stores);
        true
    }

    /// A copy out of the machine's memory inside a system call, as KVM and a socket do it.
    pub fn kernel_read(&mut self, region: &Region, dice: &mut Dice, page: usize) {
        self.watch.begin(3, page);
        let from = Self::at(region, dice, page);
        let look = region.look(page);
        let mut done = 0;
        while done < PAGE {
            // SAFETY: inside the page and the file's page.
            let wrote = unsafe {
                libc::pwrite(self.pipe.as_raw_fd(), from.add(done).cast(), PAGE - done, done as i64)
            };
            match wrote {
                0.. => done += wrote as usize,
                _ if error().raw_os_error() == Some(libc::EINTR) => {}
                _ => {
                    region.refused(look, "a system call that reads", &error().to_string());
                    self.watch.end();
                    return;
                }
            }
        }
        // SAFETY: the buffer has a page's room.
        let read = unsafe { libc::pread(self.pipe.as_raw_fd(), self.buffer.words().as_mut_ptr().cast(), PAGE, 0) };
        assert_eq!(read, PAGE as isize, "the file in memory");
        self.compare(region, look, "a system call that reads");
        self.watch.end();
        count(&COUNTS.kernel_reads);
    }

    /// A copy into the machine's memory inside a system call.
    pub fn kernel_write(&mut self, region: &Region, dice: &mut Dice, page: usize) -> bool {
        let (parts, write) = (Self::parts(dice), next_write());
        let Some(writing) = region.begin(page, parts.clone(), write) else {
            return false;
        };
        self.watch.begin(4, page);
        let words = writing.words(parts.clone(), write);
        let offset = parts.start * PART_WORDS * 8;
        let into = Self::at(region, dice, page);
        let look = region.look(page);
        let size = words.len() * 8;
        // SAFETY: the words are ours; what is read back lands inside the page.
        unsafe {
            assert_eq!(libc::pwrite(self.pipe.as_raw_fd(), words.as_ptr().cast(), size, 0), size as isize);
            let mut done = 0;
            while done < size {
                let read =
                    libc::pread(self.pipe.as_raw_fd(), into.add(offset + done).cast(), size - done, done as i64);
                if read > 0 {
                    done += read as usize;
                } else if error().raw_os_error() != Some(libc::EINTR) {
                    if done != 0 {
                        wrong(&format!("a system call that writes page {page} stopped halfway: {}", error()));
                    }
                    writing.given_up();
                    region.refused(look, "a system call that writes", &error().to_string());
                    self.watch.end();
                    return true;
                }
            }
        }
        writing.done();
        self.watch.end();
        count(&COUNTS.kernel_writes);
        true
    }

    /// The disk writes the page out itself, from the page the kernel pinned for it.
    pub fn direct(&mut self, region: &Region, dice: &mut Dice, page: usize) {
        let Some(disk) = self.disk else { return };
        self.watch.begin(5, page);
        let from = Self::at(region, dice, page);
        let look = region.look(page);
        loop {
            // SAFETY: a whole page inside the mapping.
            match unsafe { libc::pwrite(disk.as_raw_fd(), from.cast(), PAGE, self.place) } {
                wrote if wrote == PAGE as isize => break,
                -1 if error().raw_os_error() == Some(libc::EINTR) => {}
                -1 => {
                    region.refused(look, "a write to the disk", &error().to_string());
                    self.watch.end();
                    return;
                }
                wrote => wrong(&format!("a write of a page to the disk took {wrote} bytes")),
            }
        }
        // SAFETY: the buffer has a page's room and is aligned to a page.
        let read =
            unsafe { libc::pread(disk.as_raw_fd(), self.buffer.words().as_mut_ptr().cast(), PAGE, self.place) };
        assert_eq!(read, PAGE as isize, "the file on the disk");
        self.compare(region, look, "a write to the disk");
        self.watch.end();
        count(&COUNTS.direct);
    }

    /// A look from outside, as a debugger does it: it never waits.
    pub fn outside(&mut self, region: &Region, dice: &mut Dice, page: usize) {
        self.watch.begin(6, page);
        let look = region.look(page);
        let into = libc::iovec { iov_base: self.buffer.words().as_mut_ptr().cast(), iov_len: PAGE };
        let from = libc::iovec { iov_base: Self::at(region, dice, page).cast(), iov_len: PAGE };
        // SAFETY: both have a page.
        let read = unsafe { libc::process_vm_readv(libc::getpid(), &into, 1, &from, 1, 0) };
        if read == PAGE as isize {
            self.compare(region, look, "a look from outside");
            count(&COUNTS.outside);
        } else if Region::was_late(&[look]) {
            count(&COUNTS.outside_refused);
        } else {
            wrong(&format!("a look from outside at page {page}, which was there, ended with {}", error()));
        }
        self.watch.end();
    }

    /// The module's own READ call over some pages.
    pub fn read_call(&mut self, region: &Region, dice: &mut Dice, page: usize) {
        self.read_calls(region, page, dice.between(1, 64).min(region.pages() - page));
    }

    pub fn read_calls(&mut self, region: &Region, page: usize, pages: usize) {
        self.watch.begin(7, page);
        let looks: Vec<Look> = (page..page + pages).map(|page| region.look(page)).collect();
        // So that a page the call forgets is not taken for right by what an earlier one left there.
        self.buffer.words()[..pages * WORDS].fill(FORGOTTEN);
        let bytes = self.buffer.words().as_mut_ptr().cast::<u8>();
        // SAFETY: the buffer has 64 pages.
        let bytes = unsafe { std::slice::from_raw_parts_mut(bytes, pages * PAGE) };
        match self.control.read(region.name, page, bytes) {
            Ok(Ok(zeros)) => {
                let words = self.buffer.words();
                for run in zeros {
                    let first = run.from as usize / PAGE - page;
                    words[first * WORDS..(first + run.size as usize / PAGE) * WORDS].fill(0);
                }
                for (at, look) in looks.into_iter().enumerate() {
                    let found: &[u64; WORDS] = words[at * WORDS..(at + 1) * WORDS].try_into().expect("a page of words");
                    region.compare(look, found, "the READ call");
                }
                count(&COUNTS.read_calls);
            }
            Ok(Err(refused)) if refused.0 == LAYER_INCOMPLETE && Region::was_late(&looks) => {
                count(&COUNTS.read_calls_refused);
            }
            other => wrong(&format!("READ of {pages} pages at {page}, all there, gave {other:?}")),
        }
        self.watch.end();
    }

    /// Asks for pages before they are touched, as our storage server does.
    pub fn ask(&mut self, region: &Region, dice: &mut Dice, page: usize) {
        let pages = dice.between(1, 16).min(region.pages() - page);
        let how = if dice.percent(70) { libc::MADV_POPULATE_READ } else { libc::MADV_POPULATE_WRITE };
        self.watch.begin(8, page);
        let looks: Vec<Look> = (page..page + pages).map(|page| region.look(page)).collect();
        let from = Self::at(region, dice, page);
        // SAFETY: a range of the mapping.
        while unsafe { libc::madvise(from.cast(), pages * PAGE, how) } != 0 {
            match error().raw_os_error() {
                Some(libc::EINTR | libc::EAGAIN) => {}
                _ if (page..page + pages).any(|page| region.may_fail(page)) => {
                    count(&COUNTS.failed_faults);
                    self.watch.end();
                    return;
                }
                _ => wrong(&format!("asking for {pages} pages at {page} ended with {}", error())),
            }
        }
        // They are there now, so a look that doesn't wait is answered.
        drop(looks);
        self.watch.end();
        count(&COUNTS.asked);
    }

    pub fn release(&mut self, region: &Region, dice: &mut Dice, page: usize) {
        self.watch.begin(9, page);
        let map = &region.maps[dice.below(region.maps.len())];
        if region.release(page, || {
            map.release(page, 1).unwrap_or_else(|error| wrong(&format!("giving page {page} back: {error}")));
        }) {
            count(&COUNTS.released);
        }
        self.watch.end();
    }

    /// A process of its own maps the memory, reads a page and is killed meanwhile: it has to be gone at once.
    pub fn killed_reader(&mut self, region: &Region, dice: &mut Dice, page: usize) {
        self.watch.begin(1, page);
        let (memory, size, wait) = (region.memory, region.pages() * PAGE, dice.below(3000) as u32);
        let into_kernel = dice.percent(30);
        // SAFETY: the child makes only system calls and one load.
        unsafe {
            let child = libc::fork();
            assert!(child >= 0, "no process for a reader");
            if child == 0 {
                libc::syscall(libc::SYS_close_range, 3, u32::MAX, 0);
                if let Ok((_, at)) = take_and_map(memory, size) {
                    let at = at.add(page * PAGE);
                    if into_kernel {
                        libc::madvise(at.cast(), PAGE, libc::MADV_POPULATE_READ);
                    } else {
                        let _ = touch::load(&mut [0u64], at);
                    }
                }
                libc::_exit(0);
            }
            libc::usleep(wait);
            let began = Instant::now();
            libc::kill(child, libc::SIGKILL);
            let mut status = 0;
            while libc::waitpid(child, &mut status, libc::WNOHANG) == 0 {
                if began.elapsed() > Duration::from_secs(5) {
                    let stack = std::fs::read_to_string(format!("/proc/{child}/stack")).unwrap_or_default();
                    wrong(&format!("a killed reader of page {page} isn't gone after 5 s:\n{stack}"));
                }
                libc::usleep(100);
            }
            if libc::WIFSIGNALED(status) {
                count(&COUNTS.readers_killed);
            }
        }
        self.watch.end();
    }

    /// One access by chance.
    pub fn any(&mut self, region: &Region, dice: &mut Dice, page: usize) {
        match dice.below(1000) {
            0..380 => self.load(region, dice, page),
            380..620 => {
                if !self.store(region, dice, page) {
                    self.load(region, dice, page);
                }
            }
            620..700 => self.kernel_read(region, dice, page),
            700..760 => {
                if !self.kernel_write(region, dice, page) {
                    self.kernel_read(region, dice, page);
                }
            }
            760..790 => self.direct(region, dice, page),
            790..840 => self.outside(region, dice, page),
            840..890 => self.read_call(region, dice, page),
            890..930 => self.ask(region, dice, page),
            930..993 => self.release(region, dice, page),
            _ => self.killed_reader(region, dice, page),
        }
    }
}
