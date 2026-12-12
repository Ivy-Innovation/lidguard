//! What one pass reads from the machine. The service fills it; nothing here calls Windows.
//!
//! | Field | Windows source |
//! | --- | --- |
//! | `zones` | Thermal Zone Information (the performance counter, high precision), trip points from `MSAcpi_ThermalZoneTemperature` |
//! | `speed_limit_pct`, `cpu_busy_pct` | Processor Information `% Performance Limit` and `% Processor Utility`, `_Total` |
//! | `battery_cc` | `IOCTL_BATTERY_QUERY_INFORMATION`, `BatteryTemperature` (many batteries do not report it) |
//! | `charge_pct`, `power`, `has_battery` | `GetSystemPowerStatus`, checked against the `BatteryStatus` WMI class |
//! | `lid` | `GUID_LIDSWITCH_STATE_CHANGE` notifications |
//! | `lid_actions` | `PowerReadACValueIndex` and `PowerReadDCValueIndex`, `SUB_BUTTONS` / `LIDACTION`, the active scheme |

use crate::Cc;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Power {
    Mains,
    Battery,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Lid {
    Open,
    Closed,
}

/// One ACPI thermal zone: its temperature and, where the firmware gives them, its trip points.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Zone {
    pub name: String,
    pub temp_cc: Cc,
    pub passive_cc: Option<Cc>,
    pub critical_cc: Option<Cc>,
}

impl Zone {
    pub fn new(name: &str, temp_cc: Cc) -> Self {
        Zone { name: name.to_string(), temp_cc, passive_cc: None, critical_cc: None }
    }

    pub fn trips(mut self, passive_cc: Option<Cc>, critical_cc: Option<Cc>) -> Self {
        self.passive_cc = passive_cc;
        self.critical_cc = critical_cc;
        self
    }
}

/// A power plan's lid-close action, for mains (AC) and for battery (DC). The values are Windows' own `LIDACTION`
/// indexes: 0 do nothing, 1 sleep, 2 hibernate, 3 shut down.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct LidActions {
    pub ac: u32,
    pub dc: u32,
}

impl LidActions {
    pub const DO_NOTHING: u32 = 0;
    pub const SLEEP: u32 = 1;
    /// What lidguard sets while it is on.
    pub const RUNNING: LidActions = LidActions { ac: Self::DO_NOTHING, dc: Self::DO_NOTHING };
    /// Windows' own default for a laptop, the fallback when the user's values were lost.
    pub const WINDOWS_DEFAULT: LidActions = LidActions { ac: Self::SLEEP, dc: Self::SLEEP };

    pub fn is_running(self) -> bool {
        self == Self::RUNNING
    }

    /// What to put back when lidguard ends: the saved value on each side that still reads "do nothing", and whatever
    /// is there on a side something else has changed since (a vendor utility, Group Policy, the user in Settings).
    /// lidguard ends its mode rather than fight such a change, and does not undo it either.
    pub fn restore_onto(self, current: LidActions) -> LidActions {
        LidActions {
            ac: if current.ac == Self::DO_NOTHING { self.ac } else { current.ac },
            dc: if current.dc == Self::DO_NOTHING { self.dc } else { current.dc },
        }
    }

    pub fn words(self) -> String {
        fn one(v: u32) -> &'static str {
            match v {
                0 => "do nothing",
                1 => "sleep",
                2 => "hibernate",
                3 => "shut down",
                _ => "unknown",
            }
        }
        format!("plugged in: {}, on battery: {}", one(self.ac), one(self.dc))
    }
}

/// One pass's readings. `None` is "could not be read", never zero.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Readings {
    pub zones: Vec<Zone>,
    pub speed_limit_pct: Option<u32>,
    pub cpu_busy_pct: Option<u32>,
    pub battery_cc: Option<Cc>,
    pub charge_pct: Option<u32>,
    pub power: Option<Power>,
    pub has_battery: bool,
    pub lid: Option<Lid>,
    pub lid_actions: Option<LidActions>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn restore_gives_back_only_the_sides_still_at_do_nothing() {
        let saved = LidActions { ac: 1, dc: 2 };
        assert_eq!(saved.restore_onto(LidActions::RUNNING), saved);
        assert_eq!(saved.restore_onto(LidActions { ac: 3, dc: 0 }), LidActions { ac: 3, dc: 2 });
        assert_eq!(saved.restore_onto(LidActions { ac: 0, dc: 1 }), LidActions { ac: 1, dc: 1 });
        // a user who chose "do nothing" themselves gets "do nothing" back
        assert_eq!(LidActions::RUNNING.restore_onto(LidActions::RUNNING), LidActions::RUNNING);
    }

    #[test]
    fn words() {
        assert_eq!(LidActions { ac: 0, dc: 2 }.words(), "plugged in: do nothing, on battery: hibernate");
        assert_eq!(LidActions { ac: 9, dc: 3 }.words(), "plugged in: unknown, on battery: shut down");
    }
}
