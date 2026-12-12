//! The write path on a real Windows: set the active plan's lid action to "do nothing" and put it back, and hold
//! and release a power request. It changes the machine, so it runs only where LIDGUARD_WRITE_TEST=1 is set, which
//! the CI workflow does on its throwaway runners and nothing else does.
#![cfg(windows)]

fn allowed() -> bool {
    std::env::var("LIDGUARD_WRITE_TEST").as_deref() == Ok("1")
}

#[test]
fn lid_action_write_reads_back_and_restores() {
    if !allowed() {
        eprintln!("skipped: set LIDGUARD_WRITE_TEST=1 to run (it changes the power plan)");
        return;
    }
    let scheme = lidguard_sys::active_scheme().expect("an active power scheme");
    let (ac, dc) = lidguard_sys::lid_actions(&scheme);
    let (ac, dc) = (ac.expect("readable AC lid action"), dc.expect("readable DC lid action"));
    lidguard_sys::write_lid_actions(&scheme, 0, 0).expect("write do nothing");
    assert_eq!(lidguard_sys::lid_actions(&scheme), (Ok(0), Ok(0)));
    lidguard_sys::write_lid_actions(&scheme, ac, dc).expect("put the original back");
    assert_eq!(lidguard_sys::lid_actions(&scheme), (Ok(ac), Ok(dc)));
}

#[test]
fn power_request_holds_and_releases() {
    if !allowed() {
        return;
    }
    let mut r = lidguard_sys::PowerRequest::new("lidguard test").expect("a power request");
    r.hold().expect("hold");
    assert!(r.is_held());
    r.hold().expect("holding twice is fine");
    r.release();
    assert!(!r.is_held());
}

#[test]
fn the_reader_reads_what_a_runner_has() {
    let mut reader = lidguard_sys::Reader::new();
    let r = reader.read();
    assert!(r.lid_actions.is_some(), "the active plan's lid action is readable: {r:?}");
    assert!(r.power.is_some(), "the power source is readable: {r:?}");
}
