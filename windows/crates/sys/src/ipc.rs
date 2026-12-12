//! The named pipe `\\.\pipe\lidguard` (local only, one instance, created first by the service so nothing can sit on
//! the name), who is on the other end of it, and the SIDs that decide who may connect.

use std::ptr::{null, null_mut};

use windows_sys::Win32::Foundation::{
    CloseHandle, GetLastError, LocalFree, ERROR_MORE_DATA, ERROR_PIPE_BUSY, ERROR_PIPE_CONNECTED, GENERIC_READ,
    GENERIC_WRITE, HANDLE, HLOCAL, INVALID_HANDLE_VALUE,
};
use windows_sys::Win32::Security::Authorization::{
    ConvertSidToStringSidW, ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1,
};
use windows_sys::Win32::Security::{
    CheckTokenMembership, CreateWellKnownSid, GetTokenInformation, RevertToSelf, TokenUser,
    WinBuiltinAdministratorsSid, PSECURITY_DESCRIPTOR, SECURITY_ATTRIBUTES, TOKEN_QUERY, TOKEN_USER,
};
use windows_sys::Win32::Storage::FileSystem::{
    CreateFileW, FlushFileBuffers, ReadFile, WriteFile, FILE_FLAG_FIRST_PIPE_INSTANCE, OPEN_EXISTING,
    PIPE_ACCESS_DUPLEX,
};
use windows_sys::Win32::System::Pipes::{
    ConnectNamedPipe, CreateNamedPipeW, DisconnectNamedPipe, ImpersonateNamedPipeClient, WaitNamedPipeW,
    PIPE_READMODE_MESSAGE, PIPE_REJECT_REMOTE_CLIENTS, PIPE_TYPE_MESSAGE, PIPE_WAIT,
};
use windows_sys::Win32::System::Threading::{GetCurrentProcess, GetCurrentThread, OpenProcessToken, OpenThreadToken};

pub const PIPE_NAME: &str = r"\\.\pipe\lidguard";

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

/// A user SID as text, checked: `S-1-5-21-` and digits and dashes only, so it can go into an SDDL string safely.
pub fn valid_user_sid(s: &str) -> bool {
    s.len() <= 184 && s.starts_with("S-1-5-21-") && s[9..].bytes().all(|b| b.is_ascii_digit() || b == b'-')
}

fn token_user_sid(token: HANDLE) -> Option<String> {
    let mut buf = vec![0u8; 256];
    let mut len = 0u32;
    if unsafe { GetTokenInformation(token, TokenUser, buf.as_mut_ptr() as *mut _, buf.len() as u32, &mut len) } == 0 {
        return None;
    }
    let user = unsafe { &*(buf.as_ptr() as *const TOKEN_USER) };
    let mut text: *mut u16 = null_mut();
    if unsafe { ConvertSidToStringSidW(user.User.Sid, &mut text) } == 0 {
        return None;
    }
    let mut n = 0;
    while unsafe { *text.add(n) } != 0 {
        n += 1;
    }
    let s = String::from_utf16_lossy(unsafe { std::slice::from_raw_parts(text, n) });
    unsafe { LocalFree(text as HLOCAL) };
    Some(s)
}

fn token_is_admin(token: HANDLE) -> bool {
    let mut sid = [0u8; 68];
    let mut size = sid.len() as u32;
    if unsafe { CreateWellKnownSid(WinBuiltinAdministratorsSid, null_mut(), sid.as_mut_ptr() as *mut _, &mut size) }
        == 0
    {
        return false;
    }
    let mut member = 0;
    let ok = unsafe { CheckTokenMembership(token, sid.as_mut_ptr() as *mut _, &mut member) };
    ok != 0 && member != 0
}

/// This process's user SID.
pub fn current_user_sid() -> Option<String> {
    let mut token: HANDLE = null_mut();
    if unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) } == 0 {
        return None;
    }
    let sid = token_user_sid(token);
    unsafe { CloseHandle(token) };
    sid
}

/// Who sent a request: their SID, and whether their token is an elevated administrator's.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Caller {
    pub sid: Option<String>,
    pub admin: bool,
}

/// The service end of the pipe. The DACL lets SYSTEM, Administrators and `user_sid` (when given) connect.
pub struct PipeServer {
    handle: HANDLE,
}

// The pipe handle is used by one thread at a time: created on one, then moved to the thread that serves it.
unsafe impl Send for PipeServer {}

impl PipeServer {
    pub fn create(user_sid: Option<&str>) -> Result<Self, String> {
        let mut sddl = String::from("D:P(A;;GA;;;SY)(A;;GA;;;BA)");
        if let Some(sid) = user_sid {
            if !valid_user_sid(sid) {
                return Err(format!("not a user SID: {sid}"));
            }
            sddl += &format!("(A;;GRGW;;;{sid})");
        }
        let text = wide(&sddl);
        let mut sd: PSECURITY_DESCRIPTOR = null_mut();
        if unsafe {
            ConvertStringSecurityDescriptorToSecurityDescriptorW(text.as_ptr(), SDDL_REVISION_1, &mut sd, null_mut())
        } == 0
        {
            return Err(format!("the pipe's security descriptor failed ({})", unsafe { GetLastError() }));
        }
        let sa = SECURITY_ATTRIBUTES {
            nLength: std::mem::size_of::<SECURITY_ATTRIBUTES>() as u32,
            lpSecurityDescriptor: sd,
            bInheritHandle: 0,
        };
        let name = wide(PIPE_NAME);
        let handle = unsafe {
            CreateNamedPipeW(
                name.as_ptr(),
                PIPE_ACCESS_DUPLEX | FILE_FLAG_FIRST_PIPE_INSTANCE,
                PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
                1,
                65536,
                1024,
                0,
                &sa,
            )
        };
        let e = unsafe { GetLastError() };
        unsafe { LocalFree(sd as HLOCAL) };
        if handle == INVALID_HANDLE_VALUE {
            return Err(format!("could not create {PIPE_NAME} ({e}); is another lidguard service running?"));
        }
        Ok(PipeServer { handle })
    }

    /// Serve clients one after another, for ever: read one request, answer with `handle(request, caller)`.
    pub fn serve(&self, mut handle: impl FnMut(&[u8], &Caller) -> String) -> ! {
        loop {
            let connected = unsafe { ConnectNamedPipe(self.handle, null_mut()) } != 0
                || unsafe { GetLastError() } == ERROR_PIPE_CONNECTED;
            if connected {
                let mut buf = [0u8; 256];
                let mut got = 0u32;
                let read = unsafe {
                    ReadFile(self.handle, buf.as_mut_ptr() as *mut _, buf.len() as u32, &mut got, null_mut())
                };
                let caller = self.caller();
                let answer = if read != 0 {
                    handle(&buf[..got as usize], &caller)
                } else {
                    r#"{"ok":false,"error":"the request was too long or unreadable"}"#.to_string()
                };
                let mut wrote = 0u32;
                unsafe {
                    WriteFile(self.handle, answer.as_ptr(), answer.len() as u32, &mut wrote, null_mut());
                    FlushFileBuffers(self.handle);
                }
            }
            unsafe { DisconnectNamedPipe(self.handle) };
        }
    }

    fn caller(&self) -> Caller {
        if unsafe { ImpersonateNamedPipeClient(self.handle) } == 0 {
            return Caller { sid: None, admin: false };
        }
        let mut token: HANDLE = null_mut();
        let caller = if unsafe { OpenThreadToken(GetCurrentThread(), TOKEN_QUERY, 1, &mut token) } != 0 {
            let c = Caller { sid: token_user_sid(token), admin: token_is_admin(token) };
            unsafe { CloseHandle(token) };
            c
        } else {
            Caller { sid: None, admin: false }
        };
        unsafe { RevertToSelf() };
        caller
    }
}

/// Why a request did not reach the service.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PipeError {
    /// No pipe: the service is not running (or not installed).
    NotRunning,
    /// The pipe refused this account: not the installing user, not elevated.
    Denied,
    Other(String),
}

/// Send one request line and read the answer.
pub fn request(line: &str) -> Result<String, PipeError> {
    let name = wide(PIPE_NAME);
    let mut tries = 0;
    let h = loop {
        let h = unsafe {
            CreateFileW(name.as_ptr(), GENERIC_READ | GENERIC_WRITE, 0, null(), OPEN_EXISTING, 0, null_mut())
        };
        if h != INVALID_HANDLE_VALUE {
            break h;
        }
        match unsafe { GetLastError() } {
            2 => return Err(PipeError::NotRunning),
            5 => return Err(PipeError::Denied),
            e if e == ERROR_PIPE_BUSY && tries < 6 => {
                tries += 1;
                unsafe { WaitNamedPipeW(name.as_ptr(), 5000) };
            }
            e => return Err(PipeError::Other(format!("could not open {PIPE_NAME} ({e})"))),
        }
    };
    let mut wrote = 0u32;
    let ok = unsafe { WriteFile(h, line.as_ptr(), line.len() as u32, &mut wrote, null_mut()) } != 0;
    let mut out = Vec::new();
    let mut err = None;
    if ok {
        loop {
            let mut buf = [0u8; 8192];
            let mut got = 0u32;
            let r = unsafe { ReadFile(h, buf.as_mut_ptr() as *mut _, buf.len() as u32, &mut got, null_mut()) };
            out.extend_from_slice(&buf[..got as usize]);
            if r != 0 {
                break;
            }
            let e = unsafe { GetLastError() };
            if e != ERROR_MORE_DATA {
                err = Some(e);
                break;
            }
        }
    } else {
        err = Some(unsafe { GetLastError() });
    }
    unsafe { CloseHandle(h) };
    match err {
        Some(e) if out.is_empty() => Err(PipeError::Other(format!("the pipe failed ({e})"))),
        _ => Ok(String::from_utf8_lossy(&out).into_owned()),
    }
}
