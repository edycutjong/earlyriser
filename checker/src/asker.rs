//! The test module of `asker/`: asks for pages as KVM's worker does, and as a caller does that can't let go of its lock.

use std::os::fd::{AsRawFd, OwnedFd};
use std::time::Duration;

use crate::module::{call, open_device};
use crate::report::wrong;

#[repr(C)]
struct Ask {
    addresses: u64,
    answers: u64,
    count: u32,
    how: u32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Answered {
    answer: i64,
    took_ns: u64,
}

/// What one was told: a page (true) or an error, and after how long.
#[derive(Clone, Copy, Debug)]
pub struct Told {
    pub served: bool,
    pub took: Duration,
}

pub struct Asker(OwnedFd);

impl Asker {
    pub fn open() -> Self {
        Self(open_device(c"/dev/earlyriser-asker").unwrap_or_else(|error| {
            wrong(&format!("/dev/earlyriser-asker: {error}; checker/run loads the module for it"))
        }))
    }

    fn ask(&self, how: u32, pages: &[*mut u8]) -> Vec<Told> {
        let addresses: Vec<u64> = pages.iter().map(|page| *page as u64).collect();
        let mut answers = vec![Answered::default(); pages.len()];
        let mut ask = Ask {
            addresses: addresses.as_ptr() as u64,
            answers: answers.as_mut_ptr() as u64,
            count: pages.len() as u32,
            how,
        };
        call(self.0.as_raw_fd(), b'e', 1, &mut ask).unwrap_or_else(|error| wrong(&format!("the asker: {error}")));
        answers
            .into_iter()
            .map(|one| match one.answer {
                1 => Told { served: true, took: Duration::from_nanos(one.took_ns) },
                // -EFAULT: what a fault that can't be served comes to.
                -14 => Told { served: false, took: Duration::from_nanos(one.took_ns) },
                other => wrong(&format!("the asker was answered {other}")),
            })
            .collect()
    }

    pub fn as_a_worker(&self, pages: &[*mut u8]) -> Vec<Told> {
        self.ask(0, pages)
    }

    pub fn holding_the_lock(&self, page: *mut u8) -> Told {
        self.ask(1, &[page])[0]
    }
}
