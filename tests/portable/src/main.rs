#![cfg_attr(not(feature = "host"), no_std, no_main)]

#[cfg(feature = "host")]
fn main() {
    assert_eq!(probe::double(21), probe::host_only());
}

#[cfg(not(feature = "host"))]
#[no_mangle]
pub extern "C" fn _start() -> ! {
    assert_eq!(probe::double(core::hint::black_box(21)), 42);
    loop {
        core::hint::spin_loop();
    }
}

#[cfg(not(feature = "host"))]
#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    loop {
        core::hint::spin_loop();
    }
}

#[cfg(all(feature = "heap", not(feature = "host")))]
mod heap {
    use core::alloc::{GlobalAlloc, Layout};

    #[global_allocator]
    static ALLOCATOR: SingleUse = SingleUse;

    struct SingleUse;

    // SAFETY: this single-threaded, interrupt-free link fixture has just one
    // slot. Never reuse it, and reject any unsupported size or alignment.
    unsafe impl GlobalAlloc for SingleUse {
        unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
            static mut SLOT: u32 = 0;
            static mut USED: bool = false;
            if USED || layout.size() > 4 || layout.align() > align_of::<u32>() {
                return core::ptr::null_mut();
            }
            USED = true;
            (&raw mut SLOT).cast()
        }

        unsafe fn dealloc(&self, _: *mut u8, _: Layout) {}
    }
}
