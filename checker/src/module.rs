//! The module's calls, as its header and its tests describe them: numbers, sizes and places of fields. Written here
//! from that description, so that a mistake shared with virtax's own Rust side would show.

use std::ffi::c_void;
use std::fs::{File, OpenOptions};
use std::io::{Error, ErrorKind, Result};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};

pub const PAGE: usize = 4096;
pub const CONTROL: &str = "/dev/virtax-control";
pub const MEMORY: &std::ffi::CStr = c"/dev/virtax-memory";
pub const STORAGE: &std::ffi::CStr = c"/dev/virtax-storage";

pub const NO_SUCH_LAYER: u32 = 1;
pub const LAYER_IN_USE: u32 = 6;
pub const REGION_IN_USE: u32 = 7;
pub const LAYER_INCOMPLETE: u32 = 8;
pub const NO_ROOM: u32 = 10;
pub const LAYER_FAILED: u32 = 11;

pub const DAMAGED: u32 = 1;
pub const CALLED_OFF: u32 = 2;

const LAYERS: usize = 64;

#[repr(C)]
#[derive(Clone, Copy, PartialEq, Eq, Hash)]
pub struct Name(pub [u8; 64]);

impl Name {
    pub fn new(text: &str) -> Self {
        let mut name = [0; 64];
        name[..text.len()].copy_from_slice(text.as_bytes());
        Self(name)
    }
}

impl std::fmt::Debug for Name {
    fn fmt(&self, to: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(to, "{self}")
    }
}

impl std::fmt::Display for Name {
    fn fmt(&self, to: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let end = self.0.iter().position(|byte| *byte == 0).unwrap_or(64);
        to.write_str(&String::from_utf8_lossy(&self.0[..end]))
    }
}

#[repr(C)]
#[derive(Clone, Copy)]
struct ChainEntry {
    name: Name,
    is: u32,
    reserved: u32,
}

#[repr(C)]
#[derive(Clone, Copy)]
struct RegionSaid {
    name: Name,
    size: u64,
    depth: u32,
    reserved: u32,
    chain: [ChainEntry; LAYERS],
}

#[repr(C)]
#[derive(Clone, Copy, Default, Debug, PartialEq, Eq)]
pub struct Run {
    pub from: u64,
    pub size: u64,
}

#[repr(C)]
struct Import {
    layer: Name,
    from: [u8; 4096],
    failure: u32,
    reserved: u32,
}

#[repr(C)]
struct Create {
    size: u64,
    depth: u32,
    failure: u32,
    over: [Name; LAYERS],
    own: Name,
    missing: Name,
    region: RegionSaid,
}

#[repr(C)]
struct Export {
    layer: Name,
    to: [u8; 4096],
    failure: u32,
    reserved: u32,
}

#[repr(C)]
struct Map {
    region: Name,
    into: Name,
    at: u64,
    failure: u32,
    reserved: u32,
}

#[repr(C)]
struct Freeze {
    failure: u32,
    reserved: u32,
    own: Name,
    region: RegionSaid,
}

#[repr(C)]
struct Merge {
    failure: u32,
    count: u32,
    layers: [Name; LAYERS],
    into: Name,
    missing: Name,
    region: RegionSaid,
}

#[repr(C)]
struct Write {
    region: Name,
    from: u64,
    size: u64,
    buffer: u64,
    written: u64,
    failure: u32,
    reserved: u32,
}

#[repr(C)]
struct Written {
    region: Name,
    runs: u64,
    capacity: u64,
    count: u64,
    from: u64,
    next: u64,
    failure: u32,
    reserved: u32,
}

#[repr(C)]
struct Read {
    region: Name,
    from: u64,
    size: u64,
    buffer: u64,
    zeros: u64,
    capacity: u64,
    count: u64,
    failure: u32,
    reserved: u32,
}

#[repr(C)]
struct Receive {
    layer: Name,
    size: u64,
    failure: u32,
    reserved: u32,
}

#[repr(C)]
struct Named {
    name: Name,
    failure: u32,
    reserved: u32,
}

#[repr(C)]
struct PutAway {
    into: [u8; 4096],
    keep: u64,
    keeping: u64,
    room: u64,
    failure: u32,
    reserved: u32,
}

#[repr(C)]
#[derive(Default, Clone, Copy, Debug, PartialEq, Eq)]
pub struct Held {
    pub in_memory: u64,
    pub put_away: u64,
    pub room: u64,
    pub layers: u64,
    pub regions: u64,
}

#[repr(C)]
struct Open {
    layer: Name,
    size: u64,
    failure: u32,
    reserved: u32,
}

#[repr(C)]
struct Runs {
    runs: u64,
    capacity: u64,
    count: u64,
}

#[repr(C)]
struct Release {
    first: u64,
    count: u64,
    released: u64,
}

#[repr(C)]
struct Wanted {
    pages: u64,
    capacity: u64,
    count: u64,
    timeout_ms: u64,
}

#[repr(C)]
struct Fail {
    reason: u32,
    reserved: u32,
}

/// What the module says about a layer that is arriving, or was.
#[repr(C)]
#[derive(Clone, Copy)]
pub struct Arriving {
    pub layer: Name,
    /// Without a name: which of the layers that are arriving or failed.
    pub at: u64,
    pub total: u64,
    pub declared: u64,
    pub arrived: u64,
    pub held: u64,
    pub away: u64,
    pub waiting: u64,
    pub waits: u64,
    pub waited_ns: u64,
    pub longest_ns: u64,
    pub since_page_ms: u64,
    pub since_refused_ms: u64,
    pub without_filler_ms: u64,
    pub turned_away: u64,
    pub under: u64,
    pub met: u64,
    pub met_capacity: u64,
    pub met_count: u64,
    pub declared_runs: u64,
    pub declared_capacity: u64,
    pub declared_count: u64,
    pub state: u32,
    pub reason: u32,
    pub failure: u32,
    pub reserved: u32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Met {
    pub region: Name,
    pub faults: u64,
}

pub const FILLING: u32 = 0;
pub const KNOWN: u32 = 1;
pub const WHOLE: u32 = 2;
pub const FAILED: u32 = 3;

#[repr(C)]
struct Used {
    layer: Name,
    runs: u64,
    capacity: u64,
    count: u64,
    failure: u32,
    reserved: u32,
}

const fn both<T>(number: u32) -> u64 {
    both_of::<T>(b'x', number)
}

const fn both_of<T>(kind: u8, number: u32) -> u64 {
    ((3 << 30) | ((size_of::<T>() as u32) << 16) | ((kind as u32) << 8) | number) as u64
}

pub fn call<T>(file: RawFd, kind: u8, number: u32, argument: &mut T) -> Result<()> {
    // SAFETY: the number carries T's size, and the argument lives through the call.
    match unsafe { libc::ioctl(file, both_of::<T>(kind, number) as _, argument as *mut T) } {
        -1 => Err(Error::last_os_error()),
        _ => Ok(()),
    }
}

fn zeroed<T>() -> Box<T> {
    // SAFETY: only used for the structs above, which are integers and arrays of them.
    unsafe { Box::<T>::new_zeroed().assume_init() }
}

fn path(text: &str) -> [u8; 4096] {
    let mut path = [0; 4096];
    path[..text.len()].copy_from_slice(text.as_bytes());
    path
}

/// A call's own refusal, apart from an error of the system call.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Refused(pub u32);

pub type Answer<T> = Result<std::result::Result<T, Refused>>;

fn answer<T>(failure: u32, value: T) -> Answer<T> {
    Ok(if failure == 0 { Ok(value) } else { Err(Refused(failure)) })
}

/// A call that has to succeed in a schedule that is right.
pub fn must<T>(what: &str, answer: Answer<T>) -> T {
    match answer {
        Ok(Ok(value)) => value,
        Ok(Err(refused)) => crate::report::wrong(&format!("{what}: the module refused it, failure {}", refused.0)),
        Err(error) => crate::report::wrong(&format!("{what}: {error}")),
    }
}

/// The number of the interface the loaded module speaks.
pub fn interface() -> Result<u32> {
    std::fs::read_to_string("/sys/module/virtax_host/parameters/abi")?
        .trim()
        .parse()
        .map_err(|_| Error::from(ErrorKind::InvalidData))
}

pub fn parameter(name: &str) -> Option<String> {
    let text = std::fs::read_to_string(format!("/sys/module/virtax_host/parameters/{name}")).ok()?;
    Some(text.trim().to_string())
}

pub struct Control {
    file: File,
}

impl Control {
    pub fn open() -> Result<Self> {
        Ok(Self { file: OpenOptions::new().read(true).write(true).open(CONTROL)? })
    }

    fn call<T>(&self, number: u32, argument: &mut T) -> Result<()> {
        call(self.file.as_raw_fd(), b'x', number, argument)
    }

    pub fn import(&self, layer: Name, from: &str) -> Answer<()> {
        let mut argument = zeroed::<Import>();
        argument.layer = layer;
        argument.from = path(from);
        self.call(1, &mut *argument)?;
        answer(argument.failure, ())
    }

    pub fn create(&self, early: bool, pages: usize, over: &[Name], own: Name) -> Answer<Name> {
        let mut argument = zeroed::<Create>();
        argument.size = (pages * PAGE) as u64;
        argument.depth = over.len() as u32;
        argument.over[..over.len()].copy_from_slice(over);
        argument.own = own;
        self.call(if early { 17 } else { 2 }, &mut *argument)?;
        answer(argument.failure, argument.region.name)
    }

    pub fn export(&self, layer: Name, to: &str) -> Answer<()> {
        let mut argument = zeroed::<Export>();
        argument.layer = layer;
        argument.to = path(to);
        self.call(3, &mut *argument)?;
        answer(argument.failure, ())
    }

    pub fn map(&self, region: Name, into: Name, at: u64) -> Answer<()> {
        let mut argument = zeroed::<Map>();
        argument.region = region;
        argument.into = into;
        argument.at = at;
        self.call(4, &mut *argument)?;
        answer(argument.failure, ())
    }

    pub fn freeze(&self, region: Name, own: Name) -> Answer<()> {
        let mut argument = zeroed::<Freeze>();
        argument.region.name = region;
        argument.own = own;
        self.call(5, &mut *argument)?;
        answer(argument.failure, ())
    }

    pub fn merge(&self, region: Name, layers: &[Name], into: Name) -> Answer<()> {
        let mut argument = zeroed::<Merge>();
        argument.region.name = region;
        argument.count = layers.len() as u32;
        argument.layers[..layers.len()].copy_from_slice(layers);
        argument.into = into;
        self.call(13, &mut *argument)?;
        answer(argument.failure, ())
    }

    /// Reads pages the way virtax's worker does for a copy: the bytes, and apart from them the runs that are zeros.
    pub fn read(&self, region: Name, first: usize, buffer: &mut [u8]) -> Answer<Vec<Run>> {
        let mut zeros = vec![Run::default(); buffer.len() / PAGE + 1];
        let mut argument = zeroed::<Read>();
        argument.region = region;
        argument.from = (first * PAGE) as u64;
        argument.size = buffer.len() as u64;
        argument.buffer = buffer.as_mut_ptr() as u64;
        argument.zeros = zeros.as_mut_ptr() as u64;
        argument.capacity = zeros.len() as u64;
        self.call(14, &mut *argument)?;
        zeros.truncate(argument.count as usize);
        answer(argument.failure, zeros)
    }

    /// Puts pages into a region's own layer before anybody has its memory, as virtax's worker does when it makes a
    /// machine's memory itself: these words, or zeros. The module doesn't look at the layers below. Says how many pages
    /// it took, fewer only for lack of room.
    pub fn write(&self, region: Name, first: usize, pages: usize, words: Option<&[u64]>) -> Answer<usize> {
        let mut argument = zeroed::<Write>();
        argument.region = region;
        argument.from = (first * PAGE) as u64;
        argument.size = (pages * PAGE) as u64;
        if let Some(words) = words {
            assert_eq!(size_of_val(words), pages * PAGE);
            argument.buffer = words.as_ptr() as u64;
        }
        self.call(15, &mut *argument)?;
        let took = argument.written as usize / PAGE;
        if argument.failure == NO_ROOM && took < pages {
            return Ok(Ok(took));
        }
        answer(argument.failure, took)
    }

    /// The pages written since this was last asked.
    pub fn written(&self, region: Name) -> Answer<Vec<Run>> {
        let mut runs = vec![Run::default(); 1 << 16];
        let mut argument = zeroed::<Written>();
        argument.region = region;
        argument.runs = runs.as_mut_ptr() as u64;
        argument.capacity = runs.len() as u64;
        self.call(6, &mut *argument)?;
        if argument.failure == 0 && argument.next != u64::MAX {
            crate::report::wrong("WRITTEN wants to be asked again though there was room for all of it");
        }
        runs.truncate(argument.count as usize);
        answer(argument.failure, runs)
    }

    pub fn receive(&self, layer: Name, pages: usize) -> Answer<()> {
        let mut argument = zeroed::<Receive>();
        argument.layer = layer;
        argument.size = (pages * PAGE) as u64;
        self.call(7, &mut *argument)?;
        answer(argument.failure, ())
    }

    pub fn remove(&self, region: Name) -> Answer<()> {
        let mut argument = zeroed::<Named>();
        argument.name = region;
        self.call(9, &mut *argument)?;
        answer(argument.failure, ())
    }

    pub fn forget(&self, layer: Name) -> Answer<()> {
        let mut argument = zeroed::<Named>();
        argument.name = layer;
        self.call(10, &mut *argument)?;
        answer(argument.failure, ())
    }

    /// Keeps at most `keep` bytes in memory and puts the rest into the file; None turns it off.
    pub fn put_away(&self, order: Option<(&str, u64)>) -> Answer<()> {
        let mut argument = zeroed::<PutAway>();
        argument.keep = u64::MAX;
        if let Some((into, keep)) = order {
            argument.into = path(into);
            argument.keep = keep;
        }
        self.call(11, &mut *argument)?;
        answer(argument.failure, ())
    }

    pub fn held(&self) -> Result<Held> {
        let mut held = Held::default();
        self.call(12, &mut held)?;
        Ok(held)
    }

    pub fn arriving(&self, layer: Name) -> Answer<Arriving> {
        let mut argument = zeroed::<Arriving>();
        argument.layer = layer;
        self.call(18, &mut *argument)?;
        answer(argument.failure, *argument)
    }

    /// The layers that are arriving or failed, by asking for one after the other.
    pub fn all_arriving(&self) -> Result<Vec<Arriving>> {
        let mut all = Vec::new();
        loop {
            let mut argument = zeroed::<Arriving>();
            argument.at = all.len() as u64;
            self.call(18, &mut *argument)?;
            if argument.failure != 0 {
                return Ok(all);
            }
            all.push(*argument);
        }
    }

    /// The regions that met a missing page of a failed layer, and how often.
    pub fn met(&self, layer: Name) -> Answer<Vec<(Name, u64)>> {
        let mut met = vec![Met { region: Name([0; 64]), faults: 0 }; 256];
        let mut argument = zeroed::<Arriving>();
        argument.layer = layer;
        argument.met = met.as_mut_ptr() as u64;
        argument.met_capacity = met.len() as u64;
        self.call(18, &mut *argument)?;
        met.truncate(argument.met_count as usize);
        answer(argument.failure, met.into_iter().map(|one| (one.region, one.faults)).collect())
    }

    /// The pages a layer has, wherever they are.
    pub fn holds(&self, layer: Name) -> Answer<Vec<Run>> {
        self.listed(8, layer)
    }

    pub fn used(&self, layer: Name) -> Answer<Vec<Run>> {
        self.listed(19, layer)
    }

    fn listed(&self, call: u32, layer: Name) -> Answer<Vec<Run>> {
        let mut runs = vec![Run::default(); 1 << 16];
        let mut argument = zeroed::<Used>();
        argument.layer = layer;
        argument.runs = runs.as_mut_ptr() as u64;
        argument.capacity = runs.len() as u64;
        self.call(call, &mut *argument)?;
        runs.truncate(argument.count as usize);
        answer(argument.failure, runs)
    }
}

pub fn open_device(device: &std::ffi::CStr) -> Result<OwnedFd> {
    // SAFETY: the path ends in a zero; the descriptor is ours alone.
    unsafe {
        match libc::open(device.as_ptr(), libc::O_RDWR | libc::O_CLOEXEC) {
            -1 => Err(Error::last_os_error()),
            file => Ok(OwnedFd::from_raw_fd(file)),
        }
    }
}

/// The handle through which a layer's pages are handed in, as virtax's storage server has it.
pub struct Incoming {
    file: OwnedFd,
}

impl Incoming {
    pub fn open(layer: Name) -> Answer<Self> {
        let file = open_device(STORAGE)?;
        let mut argument = zeroed::<Open>();
        argument.layer = layer;
        call(file.as_raw_fd(), b'x', 2, &mut *argument)?;
        answer(argument.failure, Self { file })
    }

    pub fn raw(&self) -> RawFd {
        self.file.as_raw_fd()
    }

    /// One write at a page; how many bytes the module took.
    pub fn write(&self, first: usize, bytes: *const c_void, size: usize) -> Result<usize> {
        // SAFETY: a wrong address is the module's to refuse; the kernel checks it.
        match unsafe { libc::pwrite(self.raw(), bytes, size, (first * PAGE) as i64) } {
            -1 => Err(Error::last_os_error()),
            wrote => Ok(wrote as usize),
        }
    }

    pub fn finish(&self) -> Result<()> {
        // SAFETY: the call takes no argument.
        match unsafe { libc::ioctl(self.raw(), 0x7804) } {
            -1 => Err(Error::last_os_error()),
            _ => Ok(()),
        }
    }

    /// Says which pages will come; how many the module counts.
    pub fn declare(&self, runs: &[Run]) -> Result<u64> {
        let mut argument = Runs { runs: runs.as_ptr() as u64, capacity: runs.len() as u64, count: 0 };
        call(self.raw(), b'x', 5, &mut argument)?;
        Ok(argument.count)
    }

    pub fn wanted(&self, most: usize, timeout_ms: u64) -> Result<Vec<u64>> {
        let mut pages = vec![0u64; most];
        let mut argument =
            Wanted { pages: pages.as_mut_ptr() as u64, capacity: most as u64, count: 0, timeout_ms };
        call(self.raw(), b'x', 6, &mut argument)?;
        pages.truncate(argument.count as usize);
        Ok(pages)
    }

    pub fn lacks(&self) -> Result<Vec<Run>> {
        let mut runs = vec![Run::default(); 256];
        loop {
            let mut argument =
                Runs { runs: runs.as_mut_ptr() as u64, capacity: runs.len() as u64, count: 0 };
            match call(self.raw(), b'x', 7, &mut argument) {
                Ok(()) => {
                    runs.truncate(argument.count as usize);
                    return Ok(runs);
                }
                Err(error) if error.raw_os_error() == Some(libc::ENOSPC) => {
                    runs = vec![Run::default(); argument.count as usize * 2];
                }
                Err(error) => return Err(error),
            }
        }
    }

    pub fn fail(&self, reason: u32) -> Result<()> {
        call(self.raw(), b'x', 8, &mut Fail { reason, reserved: 0 })
    }
}

/// A layer read back through the storage device.
pub fn read_out(layer: Name, pages: usize) -> Answer<Vec<(usize, Vec<u8>)>> {
    let file = open_device(STORAGE)?;
    let mut argument = zeroed::<Open>();
    argument.layer = layer;
    call(file.as_raw_fd(), b'x', 1, &mut *argument)?;
    if argument.failure != 0 {
        return Ok(Err(Refused(argument.failure)));
    }
    let mut runs = vec![Run::default(); pages + 1];
    let mut listed = Runs { runs: runs.as_mut_ptr() as u64, capacity: runs.len() as u64, count: 0 };
    call(file.as_raw_fd(), b'x', 3, &mut listed)?;
    runs.truncate(listed.count as usize);
    let mut out = Vec::new();
    for run in runs {
        for page in run.from as usize / PAGE..(run.from + run.size) as usize / PAGE {
            let mut bytes = vec![0u8; PAGE];
            // SAFETY: the buffer has a page's room.
            let read =
                unsafe { libc::pread(file.as_raw_fd(), bytes.as_mut_ptr().cast(), PAGE, (page * PAGE) as i64) };
            if read != PAGE as isize {
                return Err(Error::last_os_error());
            }
            out.push((page, bytes));
        }
    }
    Ok(Ok(out))
}

/// A machine's memory taken and mapped, as a vmm or the storage server maps it.
pub struct Mapping {
    file: OwnedFd,
    at: *mut u8,
    size: usize,
}

// SAFETY: an address in shared memory; every access goes through crate::touch or the kernel.
unsafe impl Send for Mapping {}
// SAFETY: as above.
unsafe impl Sync for Mapping {}

#[repr(C)]
struct Take {
    memory: Name,
    size: u64,
    failure: u32,
    mode: u32,
}

/// Takes and maps a memory with nothing but system calls, so that a child made by fork() may do it too.
///
/// # Safety
/// `take` lives through the call.
pub unsafe fn take_and_map(memory: Name, size: usize) -> std::result::Result<(RawFd, *mut u8), i32> {
    // SAFETY: plain system calls on what this function made itself.
    unsafe {
        let file = libc::open(MEMORY.as_ptr(), libc::O_RDWR | libc::O_CLOEXEC);
        if file < 0 {
            return Err(*libc::__errno_location());
        }
        let mut take = Take { memory, size: 0, failure: 0, mode: 0 };
        if libc::ioctl(file, both::<Take>(1) as _, &raw mut take) != 0 {
            return Err(*libc::__errno_location());
        }
        if take.failure != 0 {
            return Err(-(take.failure as i32));
        }
        let protection = libc::PROT_READ | libc::PROT_WRITE;
        let at = libc::mmap(std::ptr::null_mut(), size, protection, libc::MAP_SHARED, file, 0);
        if at == libc::MAP_FAILED {
            return Err(*libc::__errno_location());
        }
        Ok((file, at.cast()))
    }
}

impl Mapping {
    pub fn of(memory: Name, pages: usize) -> Self {
        // SAFETY: nothing of the caller's is touched.
        match unsafe { take_and_map(memory, pages * PAGE) } {
            // SAFETY: the descriptor was just opened, for this mapping alone.
            Ok((file, at)) => Self { file: unsafe { OwnedFd::from_raw_fd(file) }, at, size: pages * PAGE },
            Err(error) => crate::report::wrong(&format!("the memory {memory} can't be mapped: {error}")),
        }
    }

    pub fn page(&self, page: usize) -> *mut u8 {
        assert!(page * PAGE < self.size);
        // SAFETY: inside the mapping.
        unsafe { self.at.add(page * PAGE) }
    }

    /// Gives pages back, as a guest's balloon does.
    pub fn release(&self, first: usize, count: usize) -> Result<u64> {
        let mut argument = Release { first: first as u64, count: count as u64, released: 0 };
        call(self.file.as_raw_fd(), b'x', 2, &mut argument)?;
        Ok(argument.released)
    }
}

impl Drop for Mapping {
    fn drop(&mut self) {
        // SAFETY: the mapping is ours, and nobody has an address in it any more.
        unsafe { libc::munmap(self.at.cast(), self.size) };
    }
}
