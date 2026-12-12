//! Power capabilities, power plans and their lid-close action, the system power status, and awake time.

use std::ptr::{null, null_mut};

use windows_sys::core::GUID;
use windows_sys::Win32::Foundation::{LocalFree, HLOCAL};
use windows_sys::Win32::System::Power::{
    GetPwrCapabilities, GetSystemPowerStatus, PowerEnumerate, PowerGetActiveScheme, PowerReadACValueIndex,
    PowerReadDCValueIndex, PowerReadFriendlyName, ACCESS_SCHEME, SYSTEM_POWER_CAPABILITIES, SYSTEM_POWER_STATUS,
};
use windows_sys::Win32::System::SystemInformation::GetTickCount64;
use windows_sys::Win32::System::WindowsProgramming::QueryUnbiasedInterruptTime;

/// `GUID_SYSTEM_BUTTON_SUBGROUP` (SUB_BUTTONS).
pub(crate) const SUB_BUTTONS: GUID = GUID::from_u128(0x4f971e89_eebd_4455_a8de_9e59040e7347);
/// `GUID_LIDCLOSE_ACTION` (LIDACTION).
pub(crate) const LID_ACTION: GUID = GUID::from_u128(0x5ca83367_6e45_459f_a27b_476b1d01c936);

/// The parts of `SYSTEM_POWER_CAPABILITIES` lidguard cares about.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Capabilities {
    pub lid_present: bool,
    pub s3: bool,
    pub s4_hibernate: bool,
    pub hiberfile_present: bool,
    pub thermal_control: bool,
    pub processor_throttle: bool,
    pub modern_standby: bool,
    /// 0 none, 1 reduced, 2 full.
    pub hiberfile_type: u8,
    pub network_in_standby: bool,
    pub batteries_present: bool,
    pub batteries_short_term: bool,
}

pub fn capabilities() -> Option<Capabilities> {
    let mut c: SYSTEM_POWER_CAPABILITIES = unsafe { std::mem::zeroed() };
    if !unsafe { GetPwrCapabilities(&mut c) } {
        return None;
    }
    Some(Capabilities {
        lid_present: c.LidPresent,
        s3: c.SystemS3,
        s4_hibernate: c.SystemS4,
        hiberfile_present: c.HiberFilePresent,
        thermal_control: c.ThermalControl,
        processor_throttle: c.ProcessorThrottle,
        modern_standby: c.AoAc,
        hiberfile_type: c.HiberFileType,
        network_in_standby: c.AoAcConnectivitySupported,
        batteries_present: c.SystemBatteriesPresent,
        batteries_short_term: c.BatteriesAreShortTerm,
    })
}

pub fn guid_text(g: &GUID) -> String {
    format!(
        "{:08x}-{:04x}-{:04x}-{:02x}{:02x}-{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}",
        g.data1,
        g.data2,
        g.data3,
        g.data4[0],
        g.data4[1],
        g.data4[2],
        g.data4[3],
        g.data4[4],
        g.data4[5],
        g.data4[6],
        g.data4[7]
    )
}

pub(crate) fn guid_parse(s: &str) -> Option<GUID> {
    let hex: String = s.chars().filter(|c| c.is_ascii_hexdigit()).collect();
    if hex.len() != 32 {
        return None;
    }
    u128::from_str_radix(&hex, 16).ok().map(GUID::from_u128)
}

/// The active power scheme's GUID.
pub fn active_scheme() -> Option<String> {
    let mut p: *mut GUID = null_mut();
    if unsafe { PowerGetActiveScheme(null_mut(), &mut p) } != 0 || p.is_null() {
        return None;
    }
    let text = guid_text(unsafe { &*p });
    unsafe { LocalFree(p as HLOCAL) };
    Some(text)
}

/// Every power scheme's GUID.
pub fn schemes() -> Vec<String> {
    let mut out = Vec::new();
    for i in 0..64 {
        let mut g: GUID = GUID::from_u128(0);
        let mut size = std::mem::size_of::<GUID>() as u32;
        let rc = unsafe {
            PowerEnumerate(null_mut(), null(), null(), ACCESS_SCHEME, i, &mut g as *mut GUID as *mut u8, &mut size)
        };
        if rc != 0 {
            break;
        }
        out.push(guid_text(&g));
    }
    out
}

/// A scheme's friendly name.
pub fn scheme_name(id: &str) -> Option<String> {
    let g = guid_parse(id)?;
    let mut size = 0u32;
    unsafe { PowerReadFriendlyName(null_mut(), &g, null(), null(), null_mut(), &mut size) };
    if size == 0 || size > 4096 {
        return None;
    }
    let mut buf = vec![0u16; size as usize / 2 + 1];
    if unsafe { PowerReadFriendlyName(null_mut(), &g, null(), null(), buf.as_mut_ptr() as *mut u8, &mut size) } != 0 {
        return None;
    }
    let end = buf.iter().position(|c| *c == 0).unwrap_or(buf.len());
    Some(String::from_utf16_lossy(&buf[..end]))
}

/// A scheme's lid-close action on mains and on battery: the index, or the Win32 error.
pub fn lid_actions(id: &str) -> (Result<u32, u32>, Result<u32, u32>) {
    let Some(g) = guid_parse(id) else { return (Err(87), Err(87)) };
    let (mut ac, mut dc) = (0u32, 0u32);
    let ac_rc = unsafe { PowerReadACValueIndex(null_mut(), &g, &SUB_BUTTONS, &LID_ACTION, &mut ac) };
    let dc_rc = unsafe { PowerReadDCValueIndex(null_mut(), &g, &SUB_BUTTONS, &LID_ACTION, &mut dc) };
    (if ac_rc == 0 { Ok(ac) } else { Err(ac_rc) }, if dc_rc == 0 { Ok(dc) } else { Err(dc_rc) })
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PowerStatus {
    /// Some(true) on mains, Some(false) on battery, None unknown.
    pub on_mains: Option<bool>,
    pub charge_pct: Option<u32>,
    pub battery_flag: u8,
    pub no_battery: bool,
    pub saver_on: bool,
}

pub fn system_power_status() -> Option<PowerStatus> {
    let mut s: SYSTEM_POWER_STATUS = unsafe { std::mem::zeroed() };
    if unsafe { GetSystemPowerStatus(&mut s) } == 0 {
        return None;
    }
    Some(PowerStatus {
        on_mains: match s.ACLineStatus {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        },
        charge_pct: (s.BatteryLifePercent <= 100).then_some(s.BatteryLifePercent as u32),
        battery_flag: s.BatteryFlag,
        no_battery: s.BatteryFlag & 128 != 0,
        saver_on: s.SystemStatusFlag == 1,
    })
}

/// Seconds since boot the machine was awake (sleep and hibernation excluded).
pub fn awake_seconds() -> f64 {
    let mut t = 0u64;
    if unsafe { QueryUnbiasedInterruptTime(&mut t) } == 0 {
        return -1.0;
    }
    t as f64 / 1e7
}

/// Seconds since boot, sleep included.
pub fn uptime_seconds() -> f64 {
    unsafe { GetTickCount64() as f64 / 1000.0 }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn guids_round_trip() {
        let g = guid_parse("381b4222-f694-41f0-9685-ff5bb260df2e").unwrap();
        assert_eq!(guid_text(&g), "381b4222-f694-41f0-9685-ff5bb260df2e");
        assert_eq!(guid_text(&LID_ACTION), "5ca83367-6e45-459f-a27b-476b1d01c936");
    }
}
