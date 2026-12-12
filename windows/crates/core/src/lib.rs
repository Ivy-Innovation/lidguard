//! lidguard for Windows: the guard's rules and its state machine, with no Windows calls in them.
//!
//! The service reads the machine (thermal zones, the battery, the lid, the power plan's lid actions) into a
//! [`Readings`], hands it to the [`Guard`] with the state it loaded, and carries out the [`Action`]s that come back.
//! Everything that decides lives here, so it runs and is tested on any platform. The rules, their order and their
//! defaults follow the macOS guard (`libexec/lidguard-guard`); where Windows reads differently, the module that does
//! the reading says how.

pub mod config;
pub mod duration;
pub mod guard;
pub mod heat;
pub mod protocol;
pub mod readings;
pub mod state;

pub use config::Config;
pub use guard::{Action, ArmRequest, Guard, Inputs, Off, OffReason, Outcome, Persist, Refusal};
pub use heat::Level;
pub use readings::{Lid, LidActions, Power, Readings, Zone};
pub use state::{Load, Mode, State};

/// Temperatures are whole hundredths of a degree Celsius throughout, as the macOS guard keeps them.
pub type Cc = i32;

/// A temperature in tenths of a kelvin (ACPI thermal zones and the battery IOCTL report this) in hundredths of a degree
/// Celsius. 3010 (301.0 K, a common firmware placeholder) is 2785, 27.85 C.
pub fn cc_from_deci_kelvin(dk: u32) -> Cc {
    (dk as i64 * 10 - 27315).clamp(i32::MIN as i64, i32::MAX as i64) as Cc
}

/// A temperature in hundredths of a degree as text with two decimals, as the macOS guard prints it: 2785 is "27.85".
pub fn celsius(cc: Cc) -> String {
    let sign = if cc < 0 { "-" } else { "" };
    let a = cc.unsigned_abs();
    format!("{sign}{}.{:02}", a / 100, a % 100)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deci_kelvin_converts_to_hundredths_celsius() {
        assert_eq!(cc_from_deci_kelvin(3010), 2785);
        assert_eq!(cc_from_deci_kelvin(2731), -5);
        assert_eq!(cc_from_deci_kelvin(3732), 10005);
        assert_eq!(cc_from_deci_kelvin(0), -27315);
    }

    #[test]
    fn celsius_prints_two_decimals() {
        assert_eq!(celsius(2785), "27.85");
        assert_eq!(celsius(4500), "45.00");
        assert_eq!(celsius(5), "0.05");
        assert_eq!(celsius(-5), "-0.05");
        assert_eq!(celsius(-250), "-2.50");
    }
}
