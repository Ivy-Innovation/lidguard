//! The only writes lidguard makes on Windows, for the service: a power plan's lid-close action (read back after
//! every write), the system-required power request, and hibernation. Nothing in the probe calls these.

use std::ptr::null_mut;

use windows_sys::Win32::Foundation::{CloseHandle, GetLastError, HANDLE, INVALID_HANDLE_VALUE, LUID};
use windows_sys::Win32::Security::{
    AdjustTokenPrivileges, LookupPrivilegeValueW, LUID_AND_ATTRIBUTES, SE_PRIVILEGE_ENABLED, SE_SHUTDOWN_NAME,
    TOKEN_ADJUST_PRIVILEGES, TOKEN_PRIVILEGES, TOKEN_QUERY,
};
use windows_sys::Win32::System::Power::{
    PowerClearRequest, PowerCreateRequest, PowerRequestSystemRequired, PowerSetActiveScheme, PowerSetRequest,
    PowerWriteACValueIndex, PowerWriteDCValueIndex, SetSuspendState,
};
use windows_sys::Win32::System::Threading::{
    GetCurrentProcess, OpenProcessToken, POWER_REQUEST_CONTEXT_SIMPLE_STRING, REASON_CONTEXT, REASON_CONTEXT_0,
};

use crate::power::{guid_parse, LID_ACTION, SUB_BUTTONS};

/// Write a scheme's lid-close action for mains and battery, apply it, and read it back. `Err` names what failed;
/// a read-back that differs is an error too, and the caller keeps the user's saved values for the next try.
pub fn write_lid_actions(scheme: &str, ac: u32, dc: u32) -> Result<(), String> {
    let g = guid_parse(scheme).ok_or_else(|| format!("not a scheme GUID: {scheme}"))?;
    let rc = unsafe { PowerWriteACValueIndex(null_mut(), &g, &SUB_BUTTONS, &LID_ACTION, ac) };
    if rc != 0 {
        return Err(format!("PowerWriteACValueIndex failed ({rc})"));
    }
    let rc = unsafe { PowerWriteDCValueIndex(null_mut(), &g, &SUB_BUTTONS, &LID_ACTION, dc) };
    if rc != 0 {
        return Err(format!("PowerWriteDCValueIndex failed ({rc})"));
    }
    // A write to the active scheme takes effect once it is set active again; another scheme is left inactive.
    if crate::power::active_scheme().as_deref() == Some(scheme) {
        let rc = unsafe { PowerSetActiveScheme(null_mut(), &g) };
        if rc != 0 {
            return Err(format!("PowerSetActiveScheme failed ({rc})"));
        }
    }
    match crate::power::lid_actions(scheme) {
        (Ok(a), Ok(d)) if a == ac && d == dc => Ok(()),
        (a, d) => Err(format!("the lid action reads back as {a:?} / {d:?}, not {ac} / {dc}")),
    }
}

/// A system-required power request: idle sleep waits while it is held. Released on drop, and by Windows when the
/// process ends.
pub struct PowerRequest {
    handle: HANDLE,
    held: bool,
}

impl PowerRequest {
    pub fn new(reason: &str) -> Result<Self, String> {
        let mut text: Vec<u16> = reason.encode_utf16().chain(std::iter::once(0)).collect();
        let ctx = REASON_CONTEXT {
            Version: 0,
            Flags: POWER_REQUEST_CONTEXT_SIMPLE_STRING,
            Reason: REASON_CONTEXT_0 { SimpleReasonString: text.as_mut_ptr() },
        };
        let handle = unsafe { PowerCreateRequest(&ctx) };
        if handle.is_null() || handle == INVALID_HANDLE_VALUE {
            return Err(format!("PowerCreateRequest failed ({})", unsafe { GetLastError() }));
        }
        Ok(PowerRequest { handle, held: false })
    }

    pub fn hold(&mut self) -> Result<(), String> {
        if !self.held {
            if unsafe { PowerSetRequest(self.handle, PowerRequestSystemRequired) } == 0 {
                return Err(format!("PowerSetRequest failed ({})", unsafe { GetLastError() }));
            }
            self.held = true;
        }
        Ok(())
    }

    pub fn release(&mut self) {
        if self.held {
            unsafe { PowerClearRequest(self.handle, PowerRequestSystemRequired) };
            self.held = false;
        }
    }

    pub fn is_held(&self) -> bool {
        self.held
    }
}

impl Drop for PowerRequest {
    fn drop(&mut self) {
        self.release();
        unsafe { CloseHandle(self.handle) };
    }
}

fn enable_shutdown_privilege() -> Result<(), String> {
    let mut token: HANDLE = null_mut();
    if unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &mut token) } == 0 {
        return Err(format!("OpenProcessToken failed ({})", unsafe { GetLastError() }));
    }
    let mut luid = LUID { LowPart: 0, HighPart: 0 };
    let looked = unsafe { LookupPrivilegeValueW(std::ptr::null(), SE_SHUTDOWN_NAME, &mut luid) };
    let tp = TOKEN_PRIVILEGES {
        PrivilegeCount: 1,
        Privileges: [LUID_AND_ATTRIBUTES { Luid: luid, Attributes: SE_PRIVILEGE_ENABLED }],
    };
    let ok = looked != 0 && unsafe { AdjustTokenPrivileges(token, 0, &tp, 0, null_mut(), null_mut()) } != 0;
    let last = unsafe { GetLastError() };
    unsafe { CloseHandle(token) };
    // AdjustTokenPrivileges succeeds without granting when the token lacks the privilege (ERROR_NOT_ALL_ASSIGNED).
    if !ok || last == 1300 {
        return Err(format!("the shutdown privilege could not be enabled ({last})"));
    }
    Ok(())
}

/// Hibernate, or sleep when `hibernate` is false (hibernation off). Returns when the machine wakes.
pub fn suspend(hibernate: bool) -> Result<(), String> {
    enable_shutdown_privilege()?;
    if unsafe { SetSuspendState(hibernate, false, false) } {
        Ok(())
    } else {
        Err(format!("SetSuspendState failed ({})", unsafe { GetLastError() }))
    }
}
