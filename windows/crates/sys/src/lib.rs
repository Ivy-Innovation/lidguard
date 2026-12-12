//! What lidguard reads from Windows, through documented interfaces that read the same in any display language:
//! the power capabilities, every power plan's lid-close action, the system power status, the battery driver, power
//! setting notifications for the lid, WMI for thermal zones and the processor, and the registry. Every function here
//! only reads. The probe uses them as they are; the service will turn them into `lidguard_core::Readings`.
//!
//! Empty on other platforms, apart from `zone_key`, so the workspace still builds and tests there.

pub mod files;

#[cfg(windows)]
mod actions;
#[cfg(windows)]
mod battery;
#[cfg(windows)]
mod events;
#[cfg(windows)]
mod ipc;
#[cfg(windows)]
mod machine;
#[cfg(windows)]
mod power;
#[cfg(windows)]
mod reader;
#[cfg(windows)]
mod session;
#[cfg(windows)]
mod wmi_read;

#[cfg(windows)]
pub use actions::{suspend, write_lid_actions, PowerRequest};
#[cfg(windows)]
pub use battery::{read_batteries, BatteryReading};
#[cfg(windows)]
pub use events::PowerEvents;
#[cfg(windows)]
pub use ipc::{current_user_sid, request, valid_user_sid, Caller, PipeError, PipeServer, PIPE_NAME};
#[cfg(windows)]
pub use machine::{
    delete_at_restart, is_admin, launched_alone, native_architecture, registry_dword, registry_key_exists,
    registry_string, run_elevated, start_load,
};
#[cfg(windows)]
pub use power::{
    active_scheme, awake_seconds, capabilities, lid_actions, scheme_name, schemes, system_power_status, uptime_seconds,
    Capabilities, PowerStatus,
};
#[cfg(windows)]
pub use reader::Reader;
#[cfg(windows)]
pub use session::{console_session, lock_console, tell_console};
#[cfg(windows)]
pub use wmi_read::{
    acpi_zones, boot_id, num, nums, processor, text, zone_counters, AcpiZone, Processor, Row, Wmi, ZoneCounter,
};

use std::time::{SystemTime, UNIX_EPOCH};

/// Seconds since 1970 as `2026-12-12T14:30:00Z`.
pub fn utc_text(secs: u64) -> String {
    let days = (secs / 86400) as i64;
    let rem = secs % 86400;
    // civil from days (Howard Hinnant's algorithm)
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!("{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z", rem / 3600, rem % 3600 / 60, rem % 60)
}

pub fn unix_now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

pub fn utc_now() -> String {
    utc_text(unix_now())
}

/// A zone's key from its name: `\_TZ.TZ00` and `ACPI\ThermalZone\TZ00_0` are both `TZ00`.
pub fn zone_key(name: &str) -> String {
    let last = name.rsplit(['\\', '.']).next().unwrap_or(name);
    match last.rsplit_once('_') {
        Some((head, tail)) if !head.is_empty() && !tail.is_empty() && tail.bytes().all(|b| b.is_ascii_digit()) => {
            head.to_string()
        }
        _ => last.to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::{utc_text, zone_key};

    #[test]
    fn utc_text_is_iso_8601() {
        assert_eq!(utc_text(0), "1970-01-01T00:00:00Z");
        assert_eq!(utc_text(1_765_549_800), "2025-12-12T14:30:00Z");
        assert_eq!(utc_text(951_782_400), "2000-02-29T00:00:00Z");
    }

    #[test]
    fn zone_keys_match_across_the_counter_and_acpi() {
        assert_eq!(zone_key("\\_TZ.TZ00"), "TZ00");
        assert_eq!(zone_key("ACPI\\ThermalZone\\TZ00_0"), "TZ00");
        assert_eq!(zone_key("\\_TZ.THM_"), "THM_");
        assert_eq!(zone_key("CPUZ"), "CPUZ");
    }
}
