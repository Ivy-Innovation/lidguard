//! The machine: elevation, architecture, registry values, a short processor load, and UTC time stamps.

use std::ptr::null_mut;
use std::time::{Duration, Instant};

use windows_sys::Win32::Foundation::{CloseHandle, HANDLE};
use windows_sys::Win32::Security::{GetTokenInformation, TokenElevation, TOKEN_ELEVATION, TOKEN_QUERY};
use windows_sys::Win32::System::Registry::{
    RegCloseKey, RegGetValueW, RegOpenKeyExW, HKEY, HKEY_LOCAL_MACHINE, KEY_READ, RRF_RT_REG_DWORD, RRF_RT_REG_SZ,
};
use windows_sys::Win32::System::SystemInformation::{GetNativeSystemInfo, SYSTEM_INFO};
use windows_sys::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

/// Whether this process runs elevated (an administrator PowerShell, or as SYSTEM).
pub fn is_admin() -> bool {
    let mut token: HANDLE = null_mut();
    if unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) } == 0 {
        return false;
    }
    let mut e = TOKEN_ELEVATION { TokenIsElevated: 0 };
    let mut len = 0u32;
    let ok = unsafe {
        GetTokenInformation(
            token,
            TokenElevation,
            &mut e as *mut _ as *mut _,
            std::mem::size_of::<TOKEN_ELEVATION>() as u32,
            &mut len,
        )
    };
    unsafe { CloseHandle(token) };
    ok != 0 && e.TokenIsElevated != 0
}

/// The machine's own architecture, whatever this process was built for: x64, arm64, x86 or a number.
pub fn native_architecture() -> String {
    let mut si: SYSTEM_INFO = unsafe { std::mem::zeroed() };
    unsafe { GetNativeSystemInfo(&mut si) };
    match unsafe { si.Anonymous.Anonymous.wProcessorArchitecture } {
        9 => "x64".into(),
        12 => "arm64".into(),
        0 => "x86".into(),
        n => n.to_string(),
    }
}

/// A DWORD under HKEY_LOCAL_MACHINE.
pub fn registry_dword(key: &str, name: &str) -> Option<u32> {
    let (k, n) = (wide(key), wide(name));
    let mut v = 0u32;
    let mut size = 4u32;
    let rc = unsafe {
        RegGetValueW(
            HKEY_LOCAL_MACHINE,
            k.as_ptr(),
            n.as_ptr(),
            RRF_RT_REG_DWORD,
            null_mut(),
            &mut v as *mut _ as *mut _,
            &mut size,
        )
    };
    (rc == 0).then_some(v)
}

/// A string under HKEY_LOCAL_MACHINE.
pub fn registry_string(key: &str, name: &str) -> Option<String> {
    let (k, n) = (wide(key), wide(name));
    let mut buf = vec![0u16; 512];
    let mut size = (buf.len() * 2) as u32;
    let rc = unsafe {
        RegGetValueW(
            HKEY_LOCAL_MACHINE,
            k.as_ptr(),
            n.as_ptr(),
            RRF_RT_REG_SZ,
            null_mut(),
            buf.as_mut_ptr() as *mut _,
            &mut size,
        )
    };
    if rc != 0 {
        return None;
    }
    let end = buf.iter().position(|c| *c == 0).unwrap_or(buf.len());
    Some(String::from_utf16_lossy(&buf[..end]))
}

/// Whether a key exists under HKEY_LOCAL_MACHINE.
pub fn registry_key_exists(key: &str) -> bool {
    let k = wide(key);
    let mut h: HKEY = null_mut();
    if unsafe { RegOpenKeyExW(HKEY_LOCAL_MACHINE, k.as_ptr(), 0, KEY_READ, &mut h) } != 0 {
        return false;
    }
    unsafe { RegCloseKey(h) };
    true
}

/// Work on every processor for `seconds`, on background threads, to see which thermal zones move. Changes nothing.
pub fn start_load(seconds: u64) {
    let until = Instant::now() + Duration::from_secs(seconds);
    let n = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4);
    for _ in 0..n {
        std::thread::spawn(move || {
            let mut x = 0f64;
            while Instant::now() < until {
                for j in 0..200_000 {
                    x = (x + j as f64).sqrt();
                }
            }
            std::hint::black_box(x);
        });
    }
}

/// Whether this process has its console to itself: started by a double-click in Explorer rather than from a shell,
/// so the window would close the moment it finishes.
pub fn launched_alone() -> bool {
    let mut ids = [0u32; 4];
    let n = unsafe { windows_sys::Win32::System::Console::GetConsoleProcessList(ids.as_mut_ptr(), ids.len() as u32) };
    n == 1
}
