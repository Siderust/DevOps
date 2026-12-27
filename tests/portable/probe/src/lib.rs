#![cfg_attr(not(feature = "std"), no_std)]

#[cfg(feature = "std")]
pub fn host_only() -> u32 {
    std::hint::black_box(42)
}

#[cfg(feature = "alloc")]
extern crate alloc;

pub fn double(value: u32) -> u32 {
    #[cfg(feature = "alloc")]
    let value = *core::hint::black_box(alloc::boxed::Box::new(value));
    value * 2
}
