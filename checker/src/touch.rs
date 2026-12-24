//! Loads and stores in a machine's memory. A page that will never come is a SIGBUS in user code; the copy below then
//! stops and says how far it got, instead of ending the checker.

use std::sync::atomic::{AtomicU64, Ordering};

/// How often a SIGBUS ended a copy.
pub static BUS: AtomicU64 = AtomicU64::new(0);

unsafe extern "C" {
    /// Copies `words` 8-byte words, first word first; how many are left when a fault can't be served.
    fn er_copy(to: *mut u64, from: *const u64, words: usize) -> usize;
    static er_copy_begin: u8;
    static er_copy_end: u8;
    static er_copy_stop: u8;
}

#[cfg(target_arch = "aarch64")]
std::arch::global_asm!(
    ".global er_copy, er_copy_begin, er_copy_end, er_copy_stop",
    "er_copy:",
    "er_copy_begin:",
    "cbz x2, er_copy_stop",
    "ldr x3, [x1], #8",
    "str x3, [x0], #8",
    "sub x2, x2, #1",
    "b er_copy_begin",
    "er_copy_end:",
    "er_copy_stop:",
    "mov x0, x2",
    "ret",
);

#[cfg(target_arch = "x86_64")]
std::arch::global_asm!(
    ".global er_copy, er_copy_begin, er_copy_end, er_copy_stop",
    "er_copy:",
    "er_copy_begin:",
    "test rdx, rdx",
    "jz er_copy_stop",
    "mov rcx, [rsi]",
    "mov [rdi], rcx",
    "add rsi, 8",
    "add rdi, 8",
    "dec rdx",
    "jmp er_copy_begin",
    "er_copy_end:",
    "er_copy_stop:",
    "mov rax, rdx",
    "ret",
);

#[cfg(target_arch = "aarch64")]
fn counter(context: &mut libc::ucontext_t) -> &mut u64 {
    &mut context.uc_mcontext.pc
}

#[cfg(target_arch = "x86_64")]
fn counter(context: &mut libc::ucontext_t) -> &mut u64 {
    // SAFETY: an i64 and a u64 have the same size and place.
    unsafe { &mut *(&raw mut context.uc_mcontext.gregs[libc::REG_RIP as usize]).cast() }
}

extern "C" fn on_bus(_: i32, _: *mut libc::siginfo_t, context: *mut libc::c_void) {
    // SAFETY: the kernel gives the handler the context it returns to.
    let at = counter(unsafe { &mut *context.cast() });
    let (begin, end, stop) =
        (&raw const er_copy_begin as u64, &raw const er_copy_end as u64, &raw const er_copy_stop as u64);
    if (begin..end).contains(at) {
        BUS.fetch_add(1, Ordering::Relaxed);
        *at = stop;
        return;
    }
    let text = b"checker: SIGBUS outside its own copy\n";
    // SAFETY: both may be called in a handler.
    unsafe {
        libc::write(2, text.as_ptr().cast(), text.len());
        libc::_exit(4);
    }
}

extern "C" fn on_nudge(_: i32) {}

/// Sets the handlers: SIGBUS as above, and SIGUSR1, which does nothing but interrupt, as virtax's worker signals the
/// threads of a machine it pauses.
pub fn prepare() {
    // SAFETY: the structs are filled before they are used; the handlers only do what a handler may.
    unsafe {
        let mut action: libc::sigaction = std::mem::zeroed();
        action.sa_sigaction = on_bus as *const () as usize;
        action.sa_flags = libc::SA_SIGINFO;
        assert_eq!(libc::sigaction(libc::SIGBUS, &action, std::ptr::null_mut()), 0);
        action.sa_sigaction = on_nudge as *const () as usize;
        action.sa_flags = 0;
        assert_eq!(libc::sigaction(libc::SIGUSR1, &action, std::ptr::null_mut()), 0);
    }
}

/// Copies words from the machine's memory; false when a fault wasn't served.
///
/// # Safety
/// `from` is in a mapping with that many words, `into` is not shared.
pub unsafe fn load(into: &mut [u64], from: *const u8) -> bool {
    // SAFETY: as the caller promises.
    unsafe { er_copy(into.as_mut_ptr(), from.cast(), into.len()) == 0 }
}

/// Copies words into the machine's memory; false when a fault wasn't served.
///
/// # Safety
/// `into` is in a mapping with that many words.
pub unsafe fn store(into: *mut u8, from: &[u64]) -> bool {
    // SAFETY: as the caller promises.
    unsafe { er_copy(into.cast(), from.as_ptr(), from.len()) == 0 }
}
