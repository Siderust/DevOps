fn main() {
    // The host may use std even when the target uses this same crate without it.
    assert_eq!(probe::host_only(), 42);
}
