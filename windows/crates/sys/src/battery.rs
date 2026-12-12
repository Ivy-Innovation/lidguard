//! The battery driver itself, through `IOCTL_BATTERY_QUERY_INFORMATION`: the source the guard reads the battery's
//! temperature from. Many battery drivers do not report one; the error says so.

use std::ptr::{null, null_mut};

use windows_sys::core::GUID;
use windows_sys::Win32::Devices::DeviceAndDriverInstallation::{
    SetupDiDestroyDeviceInfoList, SetupDiEnumDeviceInterfaces, SetupDiGetClassDevsW, SetupDiGetDeviceInterfaceDetailW,
    DIGCF_DEVICEINTERFACE, DIGCF_PRESENT, SP_DEVICE_INTERFACE_DATA,
};
use windows_sys::Win32::Foundation::{CloseHandle, GetLastError, GENERIC_READ, INVALID_HANDLE_VALUE};
use windows_sys::Win32::Storage::FileSystem::{
    CreateFileW, FILE_ATTRIBUTE_NORMAL, FILE_SHARE_READ, FILE_SHARE_WRITE, OPEN_EXISTING,
};
use windows_sys::Win32::System::IO::DeviceIoControl;

/// `GUID_DEVCLASS_BATTERY`, also the battery device interface class.
const BATTERY_CLASS: GUID = GUID::from_u128(0x72631e54_78a4_11d0_bcf7_00aa00b7b32a);
const IOCTL_BATTERY_QUERY_TAG: u32 = 0x0029_4040;
const IOCTL_BATTERY_QUERY_INFORMATION: u32 = 0x0029_4044;
/// `BATTERY_QUERY_INFORMATION_LEVEL`: BatteryInformation and BatteryTemperature.
const LEVEL_INFORMATION: u32 = 0;
const LEVEL_TEMPERATURE: u32 = 2;

/// One battery as its driver reports it. Errors are Win32 error codes; 0 means none.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct BatteryReading {
    pub index: u32,
    pub opened: bool,
    pub open_error: u32,
    pub tagged: bool,
    pub tag_error: u32,
    pub chemistry: Option<String>,
    pub designed_capacity: Option<u32>,
    pub full_charged_capacity: Option<u32>,
    pub cycle_count: Option<u32>,
    /// Tenths of a kelvin; `None` when the driver does not report it (or reports 0).
    pub temperature_dk: Option<u32>,
    pub temperature_error: u32,
}

fn query(h: windows_sys::Win32::Foundation::HANDLE, code: u32, input: &[u8], out: &mut [u8]) -> Result<u32, u32> {
    let mut got = 0u32;
    let ok = unsafe {
        DeviceIoControl(
            h,
            code,
            input.as_ptr() as *const _,
            input.len() as u32,
            out.as_mut_ptr() as *mut _,
            out.len() as u32,
            &mut got,
            null_mut(),
        )
    };
    if ok == 0 {
        Err(unsafe { GetLastError() })
    } else {
        Ok(got)
    }
}

fn u32_at(b: &[u8], at: usize) -> u32 {
    u32::from_le_bytes([b[at], b[at + 1], b[at + 2], b[at + 3]])
}

/// Every battery the system lists, read once. Read access only.
pub fn read_batteries() -> Vec<BatteryReading> {
    let mut out = Vec::new();
    let set =
        unsafe { SetupDiGetClassDevsW(&BATTERY_CLASS, null(), null_mut(), DIGCF_PRESENT | DIGCF_DEVICEINTERFACE) };
    if set == -1 {
        return out;
    }
    for i in 0..8u32 {
        let mut data: SP_DEVICE_INTERFACE_DATA = unsafe { std::mem::zeroed() };
        data.cbSize = std::mem::size_of::<SP_DEVICE_INTERFACE_DATA>() as u32;
        if unsafe { SetupDiEnumDeviceInterfaces(set, null(), &BATTERY_CLASS, i, &mut data) } == 0 {
            break;
        }
        let mut r = BatteryReading { index: i, ..Default::default() };
        let mut required = 0u32;
        unsafe { SetupDiGetDeviceInterfaceDetailW(set, &data, null_mut(), 0, &mut required, null_mut()) };
        if required < 8 {
            r.open_error = unsafe { GetLastError() };
            out.push(r);
            continue;
        }
        // SP_DEVICE_INTERFACE_DETAIL_DATA_W: a u32 cbSize (8 on 64-bit) then the path, in a buffer aligned for u32.
        let mut buf = vec![0u32; (required as usize).div_ceil(4)];
        buf[0] = if cfg!(target_pointer_width = "64") { 8 } else { 6 };
        let detail = buf.as_mut_ptr() as *mut _;
        if unsafe { SetupDiGetDeviceInterfaceDetailW(set, &data, detail, required, &mut required, null_mut()) } == 0 {
            r.open_error = unsafe { GetLastError() };
            out.push(r);
            continue;
        }
        let path: Vec<u16> = {
            let words = unsafe { std::slice::from_raw_parts((buf.as_ptr() as *const u16).add(2), buf.len() * 2 - 2) };
            let end = words.iter().position(|w| *w == 0).unwrap_or(words.len());
            words[..end].iter().copied().chain(std::iter::once(0)).collect()
        };
        let h = unsafe {
            CreateFileW(
                path.as_ptr(),
                GENERIC_READ,
                FILE_SHARE_READ | FILE_SHARE_WRITE,
                null(),
                OPEN_EXISTING,
                FILE_ATTRIBUTE_NORMAL,
                null_mut(),
            )
        };
        if h == INVALID_HANDLE_VALUE {
            r.open_error = unsafe { GetLastError() };
            out.push(r);
            continue;
        }
        r.opened = true;
        let mut tag = [0u8; 4];
        match query(h, IOCTL_BATTERY_QUERY_TAG, &[0u8; 4], &mut tag) {
            Ok(_) if u32_at(&tag, 0) != 0 => {
                r.tagged = true;
                let mut q = [0u8; 12];
                q[..4].copy_from_slice(&tag);
                q[4..8].copy_from_slice(&LEVEL_INFORMATION.to_le_bytes());
                let mut info = [0u8; 36];
                if let Ok(n) = query(h, IOCTL_BATTERY_QUERY_INFORMATION, &q, &mut info) {
                    if n >= 36 {
                        let chem = String::from_utf8_lossy(&info[8..12]).trim_matches(['\0', ' ']).to_string();
                        r.chemistry = (!chem.is_empty()).then_some(chem);
                        r.designed_capacity = Some(u32_at(&info, 12));
                        r.full_charged_capacity = Some(u32_at(&info, 16));
                        r.cycle_count = Some(u32_at(&info, 32));
                    }
                }
                q[4..8].copy_from_slice(&LEVEL_TEMPERATURE.to_le_bytes());
                let mut temp = [0u8; 4];
                match query(h, IOCTL_BATTERY_QUERY_INFORMATION, &q, &mut temp) {
                    Ok(n) if n >= 4 && u32_at(&temp, 0) > 0 => r.temperature_dk = Some(u32_at(&temp, 0)),
                    Ok(_) => {}
                    Err(e) => r.temperature_error = e,
                }
            }
            Ok(_) => {}
            Err(e) => r.tag_error = e,
        }
        unsafe { CloseHandle(h) };
        out.push(r);
    }
    unsafe { SetupDiDestroyDeviceInfoList(set) };
    out
}
