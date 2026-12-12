//! lidguard-probe: what this Windows laptop can tell lidguard. It reads; it changes nothing.
//!
//! One file to download and run (or double-click). It reads the power states, every power plan's lid-close action,
//! hibernation, the lid, the thermal zones and their trip points (flagging firmware placeholders such as a fixed
//! 27.85 C), the processor's performance limit, the battery and fans, puts the processor under load for a few seconds
//! to see which zones move, and writes `lidguard-probe-<time>.json` (a `lidguard-probe/1` document to send back) and
//! `.txt` (the summary). Neither holds the computer's name, the user's name or any serial number.

#[cfg(windows)]
mod probe;

fn main() {
    #[cfg(windows)]
    std::process::exit(probe::run());
    #[cfg(not(windows))]
    {
        eprintln!("lidguard-probe runs on Windows only");
        std::process::exit(1);
    }
}
