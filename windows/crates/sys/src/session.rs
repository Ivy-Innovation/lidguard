//! The signed-in user's console session, from the service in session 0: lock it on a lid closure (by disconnecting
//! it, which lands on the lock screen) and show a message in it.

use windows_sys::Win32::System::RemoteDesktop::{
    WTSDisconnectSession, WTSGetActiveConsoleSessionId, WTSSendMessageW, WTS_CURRENT_SERVER_HANDLE,
};

const NO_SESSION: u32 = 0xFFFF_FFFF;

pub fn console_session() -> Option<u32> {
    let id = unsafe { WTSGetActiveConsoleSessionId() };
    (id != NO_SESSION && id != 0).then_some(id)
}

/// Disconnect the console session: the screen goes to the lock screen and the session keeps running.
pub fn lock_console() -> Result<(), String> {
    let id = console_session().ok_or("no one is signed in at the console")?;
    if unsafe { WTSDisconnectSession(WTS_CURRENT_SERVER_HANDLE, id, 0) } == 0 {
        return Err(format!("WTSDisconnectSession failed ({})", std::io::Error::last_os_error()));
    }
    Ok(())
}

/// A message box in the console session that does not wait for an answer (the tray app's notifications replace it).
pub fn tell_console(title: &str, text: &str) -> Result<(), String> {
    let id = console_session().ok_or("no one is signed in at the console")?;
    let t: Vec<u16> = title.encode_utf16().collect();
    let m: Vec<u16> = text.encode_utf16().collect();
    let mut response = 0i32;
    // MB_OK | MB_ICONWARNING | MB_SETFOREGROUND, time out after 10 minutes, do not wait
    let ok = unsafe {
        WTSSendMessageW(
            WTS_CURRENT_SERVER_HANDLE,
            id,
            t.as_ptr(),
            (t.len() * 2) as u32,
            m.as_ptr(),
            (m.len() * 2) as u32,
            0x30 | 0x1_0000,
            600,
            &mut response as *mut i32 as *mut _,
            0,
        )
    };
    if ok == 0 {
        return Err(format!("WTSSendMessageW failed ({})", std::io::Error::last_os_error()));
    }
    Ok(())
}
