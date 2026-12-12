//! A hidden window registered for power setting notifications: the lid switch, the power source and the console
//! display. Windows sends each one's current state at registration, then every change. One per process.

use std::ptr::{null, null_mut};
use std::sync::atomic::{AtomicI32, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use windows_sys::core::GUID;
use windows_sys::Win32::Foundation::{GetLastError, HWND, LPARAM, LRESULT, WPARAM};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::System::Power::{
    RegisterPowerSettingNotification, UnregisterPowerSettingNotification, HPOWERNOTIFY, POWERBROADCAST_SETTING,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, PeekMessageW, RegisterClassW, TranslateMessage,
    MSG, PBT_POWERSETTINGCHANGE, PM_REMOVE, WM_POWERBROADCAST, WNDCLASSW,
};

const LID_SWITCH: GUID = GUID::from_u128(0xba3e0f4d_b817_4094_a2d1_d56379e6a0f3);
const ACDC_SOURCE: GUID = GUID::from_u128(0x5d3e9a59_e9d5_4b00_a6bd_ff34ff516548);
const CONSOLE_DISPLAY: GUID = GUID::from_u128(0x6fe69556_704a_47a0_8f24_c28d936fda47);

static LID: AtomicI32 = AtomicI32::new(-1);
static SOURCE: AtomicI32 = AtomicI32::new(-1);
static DISPLAY: AtomicI32 = AtomicI32::new(-1);
static EVENTS: Mutex<Vec<String>> = Mutex::new(Vec::new());

fn same(a: &GUID, b: &GUID) -> bool {
    a.data1 == b.data1 && a.data2 == b.data2 && a.data3 == b.data3 && a.data4 == b.data4
}

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

unsafe extern "system" fn on_message(h: HWND, msg: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    if msg == WM_POWERBROADCAST && w == PBT_POWERSETTINGCHANGE as usize && l != 0 {
        let s = unsafe { &*(l as *const POWERBROADCAST_SETTING) };
        let data = unsafe { std::slice::from_raw_parts(s.Data.as_ptr(), s.DataLength as usize) };
        let v = match data.len() {
            n if n >= 4 => i32::from_le_bytes([data[0], data[1], data[2], data[3]]),
            n if n >= 1 => data[0] as i32,
            _ => -1,
        };
        let words = |names: &[&str]| names.get(v as usize).map(|s| s.to_string()).unwrap_or_else(|| v.to_string());
        let what = if same(&s.PowerSetting, &LID_SWITCH) {
            LID.store(v, Ordering::SeqCst);
            Some(format!("lid {}", words(&["closed", "open"])))
        } else if same(&s.PowerSetting, &ACDC_SOURCE) {
            SOURCE.store(v, Ordering::SeqCst);
            Some(format!("power {}", words(&["mains", "battery", "ups"])))
        } else if same(&s.PowerSetting, &CONSOLE_DISPLAY) {
            DISPLAY.store(v, Ordering::SeqCst);
            Some(format!("display {}", words(&["off", "on", "dimmed"])))
        } else {
            None
        };
        if let (Some(what), Ok(mut ev)) = (what, EVENTS.lock()) {
            ev.push(format!("{} {what}", crate::utc_now()));
        }
        return 1;
    }
    unsafe { DefWindowProcW(h, msg, w, l) }
}

/// The notification window. Call [`PowerEvents::pump`] to receive what Windows has sent.
pub struct PowerEvents {
    hwnd: HWND,
    registrations: Vec<HPOWERNOTIFY>,
    /// The last Win32 error from setting up, 0 when all went well.
    pub error: u32,
}

impl PowerEvents {
    pub fn new() -> Self {
        let class = wide(&format!("lidguard-power-events-{}", std::process::id()));
        let title = wide("lidguard");
        let instance = unsafe { GetModuleHandleW(null()) };
        let mut wc: WNDCLASSW = unsafe { std::mem::zeroed() };
        wc.lpfnWndProc = Some(on_message);
        wc.hInstance = instance;
        wc.lpszClassName = class.as_ptr();
        unsafe { RegisterClassW(&wc) };
        let hwnd = unsafe {
            CreateWindowExW(0, class.as_ptr(), title.as_ptr(), 0, 0, 0, 0, 0, null_mut(), null_mut(), instance, null())
        };
        let mut me = PowerEvents { hwnd, registrations: Vec::new(), error: 0 };
        if hwnd.is_null() {
            me.error = unsafe { GetLastError() };
            return me;
        }
        for g in [LID_SWITCH, ACDC_SOURCE, CONSOLE_DISPLAY] {
            let r = unsafe { RegisterPowerSettingNotification(hwnd, &g, 0) };
            if r == 0 {
                me.error = unsafe { GetLastError() };
            } else {
                me.registrations.push(r);
            }
        }
        me
    }

    /// Dispatch this thread's window messages for `for_ms` milliseconds.
    pub fn pump(&self, for_ms: u64) {
        let end = Instant::now() + Duration::from_millis(for_ms);
        loop {
            let mut m: MSG = unsafe { std::mem::zeroed() };
            while unsafe { PeekMessageW(&mut m, null_mut(), 0, 0, PM_REMOVE) } != 0 {
                unsafe {
                    TranslateMessage(&m);
                    DispatchMessageW(&m);
                }
            }
            if Instant::now() >= end {
                break;
            }
            std::thread::sleep(Duration::from_millis(25));
        }
    }

    /// 0 closed, 1 open; `None` when the lid switch has said nothing.
    pub fn lid(&self) -> Option<i32> {
        Some(LID.load(Ordering::SeqCst)).filter(|v| *v >= 0)
    }

    /// 0 mains, 1 battery, 2 UPS.
    pub fn source(&self) -> Option<i32> {
        Some(SOURCE.load(Ordering::SeqCst)).filter(|v| *v >= 0)
    }

    /// 0 off, 1 on, 2 dimmed.
    pub fn display(&self) -> Option<i32> {
        Some(DISPLAY.load(Ordering::SeqCst)).filter(|v| *v >= 0)
    }

    /// The events since the last call, oldest first.
    pub fn take_events(&self) -> Vec<String> {
        EVENTS.lock().map(|mut e| std::mem::take(&mut *e)).unwrap_or_default()
    }
}

impl Default for PowerEvents {
    fn default() -> Self {
        Self::new()
    }
}

impl Drop for PowerEvents {
    fn drop(&mut self) {
        for r in self.registrations.drain(..) {
            unsafe { UnregisterPowerSettingNotification(r) };
        }
        if !self.hwnd.is_null() {
            unsafe { DestroyWindow(self.hwnd) };
        }
    }
}
