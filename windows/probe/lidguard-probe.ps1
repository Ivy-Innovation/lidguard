<#
.SYNOPSIS
    lidguard-probe: what this Windows laptop can tell lidguard. It reads; it changes nothing.

.DESCRIPTION
    Reads the power states (Modern Standby or S3), every power plan's lid-close action, hibernation, the thermal
    zones and their trip points (flagging firmware placeholders such as a fixed 27.85 C), the processor's performance
    limit, the battery (charge and, where the battery reports it, temperature), the lid, fans and whether a sleep study
    is available. It then puts the processor under load for a few seconds to see which thermal zones move.

    It writes two files to -OutDir: lidguard-probe-<time>.json (attach it to an issue) and lidguard-probe-<time>.txt
    (the summary printed at the end). Neither holds the computer's name, your user name or any serial number.

    Nothing is installed and no setting is changed. The load is ordinary work on every processor at below-normal
    priority for -LoadSeconds. Run it from an administrator PowerShell to read the thermal zones' trip points too;
    without administrator rights everything else still works.

    -WatchMinutes N then logs a line every -IntervalSeconds for N minutes to lidguard-watch-<time>.jsonl: the lid, the
    power source, the display, the charge, the heat and how much of the time the laptop was awake. Close the lid and
    leave it; the gaps and the awake share show whether it kept running.

.PARAMETER OutDir
    Where to write the files. The current directory by default.

.PARAMETER LoadSeconds
    Seconds of processor load to see which thermal zones move (0 to 120, default 20; 0 skips it).

.PARAMETER WatchMinutes
    After the probe, log every -IntervalSeconds for this many minutes (default 0: no watch).

.PARAMETER IntervalSeconds
    The watch's interval (5 to 300, default 30, the guard's own).

.PARAMETER SleepStudy
    Also write powercfg's sleep study report (HTML) to -OutDir. Needs an administrator PowerShell.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\lidguard-probe.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\lidguard-probe.ps1 -WatchMinutes 30
#>
[CmdletBinding()]
param(
    [string]$OutDir = (Get-Location).Path,
    [ValidateRange(0, 120)][int]$LoadSeconds = 20,
    [ValidateRange(0, 1440)][int]$WatchMinutes = 0,
    [ValidateRange(5, 300)][int]$IntervalSeconds = 30,
    [switch]$SleepStudy
)

Set-StrictMode -Version 1
$ErrorActionPreference = 'Stop'
$ProbeVersion = '0.1.0'

if ($env:OS -ne 'Windows_NT') {
    Write-Error 'lidguard-probe runs on Windows only.'
    exit 1
}

# ------------------------------------------------------------------------------------------------- the native readers

$native = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

namespace LidguardProbe
{
    public static class Native
    {
        [DllImport("powrprof.dll")]
        [return: MarshalAs(UnmanagedType.U1)]
        static extern bool GetPwrCapabilities(IntPtr caps);

        // SYSTEM_POWER_CAPABILITIES is 76 bytes; the probe reads it by offset.
        public static byte[] PowerCapabilities()
        {
            IntPtr p = Marshal.AllocHGlobal(256);
            try
            {
                for (int i = 0; i < 256; i++) Marshal.WriteByte(p, i, 0);
                if (!GetPwrCapabilities(p)) return null;
                byte[] b = new byte[76];
                Marshal.Copy(p, b, 0, 76);
                return b;
            }
            finally { Marshal.FreeHGlobal(p); }
        }

        [DllImport("powrprof.dll")] static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr scheme);
        [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);
        [DllImport("powrprof.dll")] static extern uint PowerEnumerate(IntPtr root, IntPtr scheme, IntPtr sub, uint access, uint index, IntPtr buffer, ref uint size);
        [DllImport("powrprof.dll")] static extern uint PowerReadACValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, out uint value);
        [DllImport("powrprof.dll")] static extern uint PowerReadDCValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, out uint value);
        [DllImport("powrprof.dll")] static extern uint PowerReadFriendlyName(IntPtr root, ref Guid scheme, IntPtr sub, IntPtr setting, IntPtr buffer, ref uint size);

        public static string ActiveScheme()
        {
            IntPtr p;
            if (PowerGetActiveScheme(IntPtr.Zero, out p) != 0) return null;
            try { return ((Guid)Marshal.PtrToStructure(p, typeof(Guid))).ToString(); }
            finally { LocalFree(p); }
        }

        public static string[] Schemes()
        {
            List<string> list = new List<string>();
            IntPtr buf = Marshal.AllocHGlobal(16);
            try
            {
                for (uint i = 0; i < 64; i++)
                {
                    uint size = 16;
                    if (PowerEnumerate(IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 16, i, buf, ref size) != 0) break;
                    list.Add(((Guid)Marshal.PtrToStructure(buf, typeof(Guid))).ToString());
                }
            }
            finally { Marshal.FreeHGlobal(buf); }
            return list.ToArray();
        }

        public static string SchemeName(string id)
        {
            Guid scheme = new Guid(id);
            uint size = 0;
            PowerReadFriendlyName(IntPtr.Zero, ref scheme, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, ref size);
            if (size == 0 || size > 4096) return null;
            IntPtr buf = Marshal.AllocHGlobal((int)size);
            try
            {
                if (PowerReadFriendlyName(IntPtr.Zero, ref scheme, IntPtr.Zero, IntPtr.Zero, buf, ref size) != 0) return null;
                return Marshal.PtrToStringUni(buf);
            }
            finally { Marshal.FreeHGlobal(buf); }
        }

        // The lid-close action (SUB_BUTTONS / LIDACTION) of a scheme: ac, dc, and each call's error (0 is success).
        public static long[] LidActions(string id)
        {
            Guid scheme = new Guid(id);
            Guid sub = new Guid("4f971e89-eebd-4455-a8de-9e59040e7347");
            Guid setting = new Guid("5ca83367-6e45-459f-a27b-476b1d01c936");
            uint ac, dc;
            uint acRc = PowerReadACValueIndex(IntPtr.Zero, ref scheme, ref sub, ref setting, out ac);
            uint dcRc = PowerReadDCValueIndex(IntPtr.Zero, ref scheme, ref sub, ref setting, out dc);
            return new long[] { acRc == 0 ? (long)ac : -1, dcRc == 0 ? (long)dc : -1, acRc, dcRc };
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct PowerStatus
        {
            public byte ACLineStatus;
            public byte BatteryFlag;
            public byte BatteryLifePercent;
            public byte SystemStatusFlag;
            public int BatteryLifeTime;
            public int BatteryFullLifeTime;
        }

        [DllImport("kernel32.dll")] static extern bool GetSystemPowerStatus(out PowerStatus s);

        public static PowerStatus[] SystemPowerStatus()
        {
            PowerStatus s;
            return GetSystemPowerStatus(out s) ? new PowerStatus[] { s } : new PowerStatus[0];
        }

        [DllImport("kernel32.dll")] static extern bool QueryUnbiasedInterruptTime(out ulong t);
        [DllImport("kernel32.dll")] static extern ulong GetTickCount64();

        // Seconds since boot that the machine was awake (sleep and hibernation excluded).
        public static double AwakeSeconds()
        {
            ulong t;
            return QueryUnbiasedInterruptTime(out t) ? t / 1e7 : -1;
        }

        // Seconds since boot, sleep included.
        public static double UptimeSeconds() { return GetTickCount64() / 1000.0; }

        // Work on every processor at below-normal priority until the time is up. Changes nothing.
        public static void StartLoad(int seconds)
        {
            DateTime until = DateTime.UtcNow.AddSeconds(seconds);
            for (int i = 0; i < Environment.ProcessorCount; i++)
            {
                Thread t = new Thread(delegate ()
                {
                    double x = 0;
                    while (DateTime.UtcNow < until)
                    {
                        for (int j = 0; j < 200000; j++) x = Math.Sqrt(x + j);
                    }
                    GC.KeepAlive(x);
                });
                t.IsBackground = true;
                t.Priority = ThreadPriority.BelowNormal;
                t.Start();
            }
        }
    }

    public class BatteryReading
    {
        public int Index;
        public bool Opened;
        public int OpenError;
        public bool Tagged;
        public int TagError;
        public bool HasInformation;
        public int InformationError;
        public uint Capabilities;
        public string Chemistry;
        public uint DesignedCapacity;
        public uint FullChargedCapacity;
        public uint CycleCount;
        public bool HasTemperature;
        public int TemperatureError;
        public uint TemperatureDeciKelvin;
    }

    // The battery driver itself, through IOCTL_BATTERY_QUERY_INFORMATION: the source the guard will use.
    public static class Battery
    {
        static Guid DevClassBattery = new Guid("72631E54-78A4-11D0-BCF7-00AA00B7B32A");

        [StructLayout(LayoutKind.Sequential)]
        struct InterfaceData { public int cbSize; public Guid ClassGuid; public int Flags; public IntPtr Reserved; }

        [DllImport("setupapi.dll", SetLastError = true)] static extern IntPtr SetupDiGetClassDevsW(ref Guid cls, IntPtr enumerator, IntPtr parent, int flags);
        [DllImport("setupapi.dll", SetLastError = true)] static extern bool SetupDiEnumDeviceInterfaces(IntPtr set, IntPtr info, ref Guid cls, int index, ref InterfaceData data);
        [DllImport("setupapi.dll", SetLastError = true)] static extern bool SetupDiGetDeviceInterfaceDetailW(IntPtr set, ref InterfaceData data, IntPtr detail, int size, out int required, IntPtr info);
        [DllImport("setupapi.dll")] static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool DeviceIoControl(IntPtr h, uint code, byte[] inBuf, int inSize, byte[] outBuf, int outSize, out int returned, IntPtr overlapped);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

        const uint QueryTag = 0x294040;
        const uint QueryInformation = 0x294044;

        public static BatteryReading[] Read()
        {
            List<BatteryReading> list = new List<BatteryReading>();
            IntPtr set = SetupDiGetClassDevsW(ref DevClassBattery, IntPtr.Zero, IntPtr.Zero, 0x12);
            if (set == new IntPtr(-1)) return list.ToArray();
            try
            {
                for (int i = 0; i < 8; i++)
                {
                    InterfaceData data = new InterfaceData();
                    data.cbSize = Marshal.SizeOf(typeof(InterfaceData));
                    if (!SetupDiEnumDeviceInterfaces(set, IntPtr.Zero, ref DevClassBattery, i, ref data)) break;
                    BatteryReading r = new BatteryReading();
                    r.Index = i;
                    list.Add(r);
                    int required;
                    SetupDiGetDeviceInterfaceDetailW(set, ref data, IntPtr.Zero, 0, out required, IntPtr.Zero);
                    if (required <= 0) { r.OpenError = Marshal.GetLastWin32Error(); continue; }
                    string path;
                    IntPtr detail = Marshal.AllocHGlobal(required);
                    try
                    {
                        Marshal.WriteInt32(detail, IntPtr.Size == 8 ? 8 : 6);
                        if (!SetupDiGetDeviceInterfaceDetailW(set, ref data, detail, required, out required, IntPtr.Zero))
                        {
                            r.OpenError = Marshal.GetLastWin32Error();
                            continue;
                        }
                        path = Marshal.PtrToStringUni(new IntPtr(detail.ToInt64() + 4));
                    }
                    finally { Marshal.FreeHGlobal(detail); }
                    // GENERIC_READ, shared read and write, OPEN_EXISTING: read access is all these queries need.
                    IntPtr h = CreateFileW(path, 0x80000000, 3, IntPtr.Zero, 3, 0x80, IntPtr.Zero);
                    if (h == new IntPtr(-1)) { r.OpenError = Marshal.GetLastWin32Error(); continue; }
                    r.Opened = true;
                    try
                    {
                        int got;
                        byte[] wait = new byte[4];
                        byte[] tag = new byte[4];
                        if (!DeviceIoControl(h, QueryTag, wait, 4, tag, 4, out got, IntPtr.Zero) || BitConverter.ToUInt32(tag, 0) == 0)
                        {
                            r.TagError = Marshal.GetLastWin32Error();
                            continue;
                        }
                        r.Tagged = true;
                        byte[] q = new byte[12];
                        Array.Copy(tag, 0, q, 0, 4);
                        byte[] info = new byte[36];
                        if (DeviceIoControl(h, QueryInformation, q, 12, info, 36, out got, IntPtr.Zero) && got >= 36)
                        {
                            r.HasInformation = true;
                            r.Capabilities = BitConverter.ToUInt32(info, 0);
                            r.Chemistry = System.Text.Encoding.ASCII.GetString(info, 8, 4).Trim('\0', ' ');
                            r.DesignedCapacity = BitConverter.ToUInt32(info, 12);
                            r.FullChargedCapacity = BitConverter.ToUInt32(info, 16);
                            r.CycleCount = BitConverter.ToUInt32(info, 32);
                        }
                        else r.InformationError = Marshal.GetLastWin32Error();
                        BitConverter.GetBytes(2).CopyTo(q, 4); // BatteryTemperature
                        byte[] temp = new byte[4];
                        if (DeviceIoControl(h, QueryInformation, q, 12, temp, 4, out got, IntPtr.Zero) && got >= 4)
                        {
                            r.HasTemperature = true;
                            r.TemperatureDeciKelvin = BitConverter.ToUInt32(temp, 0);
                        }
                        else r.TemperatureError = Marshal.GetLastWin32Error();
                    }
                    finally { CloseHandle(h); }
                }
            }
            finally { SetupDiDestroyDeviceInfoList(set); }
            return list.ToArray();
        }
    }

    // A hidden window registered for the lid switch, the power source and the display: Windows sends each one's
    // current state at registration, then every change.
    public class PowerEvents : IDisposable
    {
        delegate IntPtr WndProc(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct WndClass
        {
            public uint style;
            public WndProc lpfnWndProc;
            public int cbClsExtra;
            public int cbWndExtra;
            public IntPtr hInstance;
            public IntPtr hIcon;
            public IntPtr hCursor;
            public IntPtr hbrBackground;
            public string lpszMenuName;
            public string lpszClassName;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct Msg { public IntPtr hwnd; public uint message; public IntPtr wParam; public IntPtr lParam; public uint time; public int x; public int y; public uint lPrivate; }

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern ushort RegisterClassW(ref WndClass wc);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateWindowExW(int ex, string cls, string name, int style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
        [DllImport("user32.dll")] static extern IntPtr DefWindowProcW(IntPtr h, uint m, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr h);
        [DllImport("user32.dll")] static extern bool PeekMessageW(out Msg m, IntPtr h, uint min, uint max, uint remove);
        [DllImport("user32.dll")] static extern bool TranslateMessage(ref Msg m);
        [DllImport("user32.dll")] static extern IntPtr DispatchMessageW(ref Msg m);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandleW(string n);
        [DllImport("user32.dll", SetLastError = true)] static extern IntPtr RegisterPowerSettingNotification(IntPtr h, ref Guid g, int flags);
        [DllImport("user32.dll")] static extern bool UnregisterPowerSettingNotification(IntPtr h);

        static readonly Guid LidSwitch = new Guid("BA3E0F4D-B817-4094-A2D1-D56379E6A0F3");
        static readonly Guid AcDcSource = new Guid("5D3E9A59-E9D5-4B00-A6BD-FF34FF516548");
        static readonly Guid ConsoleDisplay = new Guid("6FE69556-704A-47A0-8F24-C28D936FDA47");

        WndProc proc;
        IntPtr hwnd;
        List<IntPtr> registrations = new List<IntPtr>();

        public int Lid = -1;
        public int Source = -1;
        public int Display = -1;
        public int Error;
        public List<string> Events = new List<string>();

        public PowerEvents()
        {
            proc = new WndProc(OnMessage);
            WndClass wc = new WndClass();
            wc.lpfnWndProc = proc;
            wc.hInstance = GetModuleHandleW(null);
            wc.lpszClassName = "lidguard-probe-" + System.Diagnostics.Process.GetCurrentProcess().Id + "-" + DateTime.UtcNow.Ticks;
            RegisterClassW(ref wc);
            hwnd = CreateWindowExW(0, wc.lpszClassName, "lidguard-probe", 0, 0, 0, 0, 0, IntPtr.Zero, IntPtr.Zero, wc.hInstance, IntPtr.Zero);
            if (hwnd == IntPtr.Zero) { Error = Marshal.GetLastWin32Error(); return; }
            foreach (Guid g0 in new Guid[] { LidSwitch, AcDcSource, ConsoleDisplay })
            {
                Guid g = g0;
                IntPtr r = RegisterPowerSettingNotification(hwnd, ref g, 0);
                if (r != IntPtr.Zero) registrations.Add(r); else Error = Marshal.GetLastWin32Error();
            }
        }

        IntPtr OnMessage(IntPtr h, uint msg, IntPtr w, IntPtr l)
        {
            if (msg == 0x218 && w.ToInt64() == 0x8013 && l != IntPtr.Zero)
            {
                Guid g = (Guid)Marshal.PtrToStructure(l, typeof(Guid));
                int len = Marshal.ReadInt32(l, 16);
                int v = len >= 4 ? Marshal.ReadInt32(l, 20) : (len >= 1 ? (int)Marshal.ReadByte(l, 20) : -1);
                string what = null;
                if (g == LidSwitch) { Lid = v; what = "lid " + (v == 0 ? "closed" : v == 1 ? "open" : v.ToString()); }
                else if (g == AcDcSource) { Source = v; what = "power " + (v == 0 ? "mains" : v == 1 ? "battery" : v == 2 ? "ups" : v.ToString()); }
                else if (g == ConsoleDisplay) { Display = v; what = "display " + (v == 0 ? "off" : v == 1 ? "on" : v == 2 ? "dimmed" : v.ToString()); }
                if (what != null) Events.Add(DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ") + " " + what);
                return new IntPtr(1);
            }
            return DefWindowProcW(h, msg, w, l);
        }

        public void Pump(int milliseconds)
        {
            DateTime end = DateTime.UtcNow.AddMilliseconds(milliseconds);
            do
            {
                Msg m;
                while (PeekMessageW(out m, IntPtr.Zero, 0, 0, 1)) { TranslateMessage(ref m); DispatchMessageW(ref m); }
                Thread.Sleep(25);
            } while (DateTime.UtcNow < end);
        }

        public void Dispose()
        {
            foreach (IntPtr r in registrations) UnregisterPowerSettingNotification(r);
            registrations.Clear();
            if (hwnd != IntPtr.Zero) { DestroyWindow(hwnd); hwnd = IntPtr.Zero; }
        }
    }
}
'@

if (-not ('LidguardProbe.Native' -as [type])) {
    Add-Type -TypeDefinition $native -Language CSharp -IgnoreWarnings
}

# ------------------------------------------------------------------------------------------------------------ helpers

function Get-ErrorText($err) {
    (($err.Exception.Message) -replace '\s+', ' ').Trim()
}

# Run a reading; on failure, an object that says why instead of stopping the probe.
function Read-Safely([scriptblock]$Body) {
    try { & $Body } catch { [ordered]@{ ok = $false; error = (Get-ErrorText $_) } }
}

function ConvertTo-Celsius($deciKelvin) {
    if ($null -eq $deciKelvin) { return $null }
    [math]::Round(([double]$deciKelvin * 10 - 27315) / 100, 2)
}

function Get-ZoneKey([string]$Name) {
    (($Name -replace '^.*[\\.]', '') -replace '_\d+$', '')
}

function Get-LidWords($v) {
    switch ($v) { 0 { 'do nothing' } 1 { 'sleep' } 2 { 'hibernate' } 3 { 'shut down' } default { 'unreadable' } }
}

function Get-RegistryValue([string]$Path, [string]$Name) {
    try { (Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop).$Name } catch { $null }
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
$stamp = (Get-Date).ToUniversalTime()
$fileStamp = $stamp.ToString('yyyyMMdd-HHmmss')
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path

Write-Host "lidguard probe ${ProbeVersion}: reading this laptop (nothing is changed)..."

# ---------------------------------------------------------------------------------------------------------- the machine

$machine = Read-Safely {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem
    $cpu = @(Get-CimInstance -ClassName Win32_Processor)[0]
    $cv = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $build = [int]$os.BuildNumber
    $arch = $env:PROCESSOR_ARCHITECTURE
    if ($env:PROCESSOR_ARCHITEW6432) { $arch = $env:PROCESSOR_ARCHITEW6432 }
    [ordered]@{
        ok                 = $true
        windows            = [ordered]@{
            caption         = $os.Caption
            version         = $os.Version
            build           = $build
            ubr             = Get-RegistryValue $cv 'UBR'
            display_version = Get-RegistryValue $cv 'DisplayVersion'
            is_windows_11   = ($build -ge 22000)
        }
        architecture       = $arch
        manufacturer       = $cs.Manufacturer
        model              = $cs.Model
        pc_system_type     = $cs.PCSystemType
        processor          = ($cpu.Name -replace '\s+', ' ').Trim()
        logical_processors = [Environment]::ProcessorCount
        powershell         = $PSVersionTable.PSVersion.ToString()
    }
}

# ---------------------------------------------------------------------------------------------- power states and lid

$caps = Read-Safely {
    $b = [LidguardProbe.Native]::PowerCapabilities()
    if ($null -eq $b) { return [ordered]@{ ok = $false; error = 'GetPwrCapabilities failed' } }
    [ordered]@{
        ok                   = $true
        lid_present          = [bool]$b[2]
        s3                   = [bool]$b[5]
        s4_hibernate         = [bool]$b[6]
        hiberfile_present    = [bool]$b[8]
        thermal_control      = [bool]$b[13]
        processor_throttle   = [bool]$b[14]
        modern_standby       = [bool]$b[20]
        hiberfile_type       = switch ([int]$b[22]) { 1 { 'reduced' } 2 { 'full' } default { 'none' } }
        network_in_standby   = [bool]$b[23]
        batteries_present    = [bool]$b[30]
        batteries_short_term = [bool]$b[31]
    }
}

$powercfgA = Read-Safely {
    $lines = @(& powercfg.exe /a 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    $available = @()
    $section = $null
    foreach ($line in $lines) {
        if ($line -match 'are available on this system') { $section = 'available'; continue }
        if ($line -match 'are not available on this system') { $section = $null; continue }
        if ($section -eq 'available' -and $line.Trim()) { $available += $line.Trim() }
        if ($section -eq 'available' -and -not $line.Trim() -and $available.Count) { $section = $null }
    }
    [ordered]@{
        ok        = ($code -eq 0)
        exit_code = $code
        english   = [bool]($lines -match 'are available on this system')
        available = $available
        text      = $lines
    }
}

$hibernation = [ordered]@{
    available         = ($caps.ok -and $caps.s4_hibernate -and $caps.hiberfile_present)
    hiberfile_type    = $caps.hiberfile_type
    registry_enabled  = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled'
    registry_default  = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabledDefault'
}

$lidActions = Read-Safely {
    $active = [LidguardProbe.Native]::ActiveScheme()
    $schemes = @()
    foreach ($id in [LidguardProbe.Native]::Schemes()) {
        $v = [LidguardProbe.Native]::LidActions($id)
        $schemes += [ordered]@{
            guid     = $id
            name     = [LidguardProbe.Native]::SchemeName($id)
            active   = ($id -eq $active)
            ac       = if ($v[0] -ge 0) { [int]$v[0] } else { $null }
            dc       = if ($v[1] -ge 0) { [int]$v[1] } else { $null }
            ac_words = Get-LidWords $v[0]
            dc_words = Get-LidWords $v[1]
            ac_error = [int]$v[2]
            dc_error = [int]$v[3]
        }
    }
    $policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Power\PowerSettings\5ca83367-6e45-459f-a27b-476b1d01c936'
    [ordered]@{
        ok            = ($null -ne $active)
        active_scheme = $active
        schemes       = $schemes
        policy        = [ordered]@{
            set = (Test-Path -LiteralPath $policy)
            ac  = Get-RegistryValue $policy 'ACSettingIndex'
            dc  = Get-RegistryValue $policy 'DCSettingIndex'
        }
    }
}

$events = $null
$lid = Read-Safely {
    $script:events = New-Object LidguardProbe.PowerEvents
    $script:events.Pump(1500)
    [ordered]@{
        ok             = ($script:events.Error -eq 0 -or $script:events.Lid -ge 0)
        state          = switch ($script:events.Lid) { 0 { 'closed' } 1 { 'open' } default { $null } }
        power_source   = switch ($script:events.Source) { 0 { 'mains' } 1 { 'battery' } 2 { 'ups' } default { $null } }
        display        = switch ($script:events.Display) { 0 { 'off' } 1 { 'on' } 2 { 'dimmed' } default { $null } }
        register_error = $script:events.Error
    }
}

# ---------------------------------------------------------------------------------------------- heat, idle and loaded

function Read-ZoneCounters {
    foreach ($r in @(Get-CimInstance -ClassName Win32_PerfFormattedData_Counters_ThermalZoneInformation)) {
        $dk = $null
        if ($r.HighPrecisionTemperature) { $dk = [int]$r.HighPrecisionTemperature }
        elseif ($r.Temperature) { $dk = [int]$r.Temperature * 10 }
        [ordered]@{
            key               = Get-ZoneKey $r.Name
            name              = $r.Name
            deci_kelvin       = $dk
            celsius           = ConvertTo-Celsius $dk
            high_precision    = [bool]$r.HighPrecisionTemperature
            passive_limit_pct = $r.PercentPassiveLimit
            throttle_reasons  = $r.ThrottleReasons
        }
    }
}

function Read-ZoneAcpi {
    foreach ($r in @(Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature)) {
        [ordered]@{
            key              = Get-ZoneKey $r.InstanceName
            name             = $r.InstanceName
            deci_kelvin      = [int]$r.CurrentTemperature
            celsius          = ConvertTo-Celsius $r.CurrentTemperature
            passive_celsius  = if ($r.PassiveTripPoint) { ConvertTo-Celsius $r.PassiveTripPoint } else { $null }
            critical_celsius = if ($r.CriticalTripPoint) { ConvertTo-Celsius $r.CriticalTripPoint } else { $null }
            active_celsius   = @($r.ActiveTripPoint | Where-Object { $_ } | ForEach-Object { ConvertTo-Celsius $_ })
        }
    }
}

function Read-Processor {
    $p = Get-CimInstance -ClassName Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'"
    [ordered]@{
        utility_pct     = $p.PercentProcessorUtility
        performance_pct = $p.PercentProcessorPerformance
        limit_pct       = $p.PercentPerformanceLimit
        frequency_mhz   = $p.ProcessorFrequency
    }
}

function Read-Sample([string]$Phase) {
    $s = [ordered]@{ t = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'); phase = $Phase }
    $s.processor = Read-Safely { Read-Processor }
    $s.zones = Read-Safely { $z = [ordered]@{}; foreach ($r in @(Read-ZoneCounters)) { $z[$r.key] = $r.deci_kelvin }; $z }
    if ($isAdmin) {
        $s.acpi = Read-Safely { $z = [ordered]@{}; foreach ($r in @(Read-ZoneAcpi)) { $z[$r.key] = $r.deci_kelvin }; $z }
    }
    $s
}

$zoneCounters = Read-Safely { [ordered]@{ ok = $true; zones = @(Read-ZoneCounters) } }
$zoneAcpi = if ($isAdmin) {
    Read-Safely { [ordered]@{ ok = $true; needs_admin = $false; zones = @(Read-ZoneAcpi) } }
} else {
    [ordered]@{ ok = $false; needs_admin = $true; error = 'run from an administrator PowerShell to read trip points'; zones = @() }
}

$samples = New-Object System.Collections.ArrayList
for ($i = 0; $i -lt 3; $i++) { [void]$samples.Add((Read-Sample 'idle')); Start-Sleep -Milliseconds 700 }
if ($LoadSeconds -gt 0) {
    Write-Host "Putting the processor under load for $LoadSeconds s to see which thermal zones move..."
    [LidguardProbe.Native]::StartLoad($LoadSeconds)
    $until = (Get-Date).AddSeconds($LoadSeconds)
    while ((Get-Date) -lt $until) { [void]$samples.Add((Read-Sample 'load')); Start-Sleep -Seconds 2 }
    Start-Sleep -Seconds 3
    [void]$samples.Add((Read-Sample 'after'))
}

# Each zone over the samples: does it move, and is it a known placeholder?
function Get-Series($key, [string]$Source) {
    $vals = @()
    foreach ($s in $samples) {
        $set = $s[$Source]
        if ($set -and $set.Contains($key) -and $null -ne $set[$key]) { $vals += [int]$set[$key] }
    }
    $vals
}

$loadUtility = @($samples | Where-Object { $_.phase -eq 'load' -and $_.processor.utility_pct } |
        ForEach-Object { [double]$_.processor.utility_pct })
$loadWorked = ($loadUtility.Count -gt 0) -and (($loadUtility | Measure-Object -Maximum).Maximum -ge 50)

$keys = @()
if ($zoneCounters.zones) { $keys += @($zoneCounters.zones | ForEach-Object { $_.key }) }
if ($zoneAcpi.zones) { $keys += @($zoneAcpi.zones | ForEach-Object { $_.key }) }
$keys = @($keys | Select-Object -Unique)

$zoneVerdicts = @()
foreach ($k in $keys) {
    $flags = @()
    $series = Get-Series $k 'zones'
    $acpiSeries = Get-Series $k 'acpi'
    $all = @($series + $acpiSeries)
    $acpiZone = @($zoneAcpi.zones | Where-Object { $_.key -eq $k })[0]
    if ($all.Count -eq 0) { $flags += 'no-reading' }
    if ($all.Count -gt 0 -and @($all | Where-Object { $_ -ne 3010 }).Count -eq 0) { $flags += 'fixed-placeholder-27.85C' }
    if (@($all | Where-Object { $_ -lt 2741 -or $_ -gt 4231 }).Count -gt 0) { $flags += 'implausible' }
    $moved = $false
    if ($series.Count -gt 1) {
        $m = $series | Measure-Object -Minimum -Maximum
        $moved = ($m.Maximum - $m.Minimum) -ge 1
    }
    $acpiMoved = $false
    if ($acpiSeries.Count -gt 1) {
        $m = $acpiSeries | Measure-Object -Minimum -Maximum
        $acpiMoved = ($m.Maximum - $m.Minimum) -ge 1
    }
    if ($LoadSeconds -gt 0 -and $loadWorked -and -not $moved -and -not $acpiMoved -and $all.Count -gt 0) {
        $flags += 'did-not-move-under-load'
    }
    if (-not $acpiZone -or (-not $acpiZone.passive_celsius -and -not $acpiZone.critical_celsius)) {
        $flags += 'no-trip-points'
    }
    $bad = @($flags | Where-Object { $_ -in @('no-reading', 'fixed-placeholder-27.85C', 'implausible', 'did-not-move-under-load') })
    $min = $null; $max = $null
    if ($all.Count) { $m = $all | Measure-Object -Minimum -Maximum; $min = ConvertTo-Celsius $m.Minimum; $max = ConvertTo-Celsius $m.Maximum }
    $zoneVerdicts += [ordered]@{
        key              = $k
        min_celsius      = $min
        max_celsius      = $max
        counter_moved    = $moved
        acpi_moved       = $acpiMoved
        passive_celsius  = if ($acpiZone) { $acpiZone.passive_celsius } else { $null }
        critical_celsius = if ($acpiZone) { $acpiZone.critical_celsius } else { $null }
        flags            = $flags
        live             = ($bad.Count -eq 0 -and ($LoadSeconds -eq 0 -or -not $loadWorked -or $moved -or $acpiMoved))
    }
}

$limits = @($samples | Where-Object { $null -ne $_.processor.limit_pct } | ForEach-Object { [int]$_.processor.limit_pct })
$processor = [ordered]@{
    limit_readable      = ($limits.Count -gt 0)
    limit_idle_pct      = @($samples | Where-Object { $_.phase -eq 'idle' -and $null -ne $_.processor.limit_pct } | ForEach-Object { [int]$_.processor.limit_pct } | Select-Object -Last 1)[0]
    limit_lowest_pct    = if ($limits.Count) { ($limits | Measure-Object -Minimum).Minimum } else { $null }
    load_utility_max    = if ($loadUtility.Count) { [math]::Round(($loadUtility | Measure-Object -Maximum).Maximum) } else { $null }
    load_reached_half   = $loadWorked
}

# ------------------------------------------------------------------------------------------------ battery and fans

$power = Read-Safely {
    $s = @([LidguardProbe.Native]::SystemPowerStatus())
    if (-not $s.Count) { return [ordered]@{ ok = $false; error = 'GetSystemPowerStatus failed' } }
    $s = $s[0]
    [ordered]@{
        ok            = $true
        ac_line       = switch ([int]$s.ACLineStatus) { 0 { 'battery' } 1 { 'mains' } default { $null } }
        charge_pct    = if ($s.BatteryLifePercent -le 100) { [int]$s.BatteryLifePercent } else { $null }
        battery_flag  = [int]$s.BatteryFlag
        no_battery    = (([int]$s.BatteryFlag -band 128) -ne 0)
        saver_on      = ([int]$s.SystemStatusFlag -eq 1)
    }
}

$batteryIoctl = Read-Safely {
    [ordered]@{ ok = $true; batteries = @([LidguardProbe.Battery]::Read() | ForEach-Object {
            [ordered]@{
                index                = $_.Index
                opened               = $_.Opened
                open_error           = $_.OpenError
                tagged               = $_.Tagged
                tag_error            = $_.TagError
                chemistry            = $_.Chemistry
                designed_capacity    = if ($_.HasInformation) { $_.DesignedCapacity } else { $null }
                full_charge_capacity = if ($_.HasInformation) { $_.FullChargedCapacity } else { $null }
                cycle_count          = if ($_.HasInformation) { $_.CycleCount } else { $null }
                temperature_celsius  = if ($_.HasTemperature -and $_.TemperatureDeciKelvin -gt 0) { ConvertTo-Celsius $_.TemperatureDeciKelvin } else { $null }
                temperature_error    = $_.TemperatureError
            }
        }) }
}

function Read-WmiBattery([string]$Class, [string[]]$Fields) {
    Read-Safely {
        $rows = @(Get-CimInstance -Namespace root/wmi -ClassName $Class)
        [ordered]@{
            ok   = $true
            rows = @($rows | ForEach-Object { $r = $_; $o = [ordered]@{}; foreach ($f in $Fields) { $o[$f] = $r.$f }; $o })
        }
    }
}

$batteryWmi = [ordered]@{
    status       = Read-WmiBattery 'BatteryStatus' @('PowerOnline', 'Charging', 'Discharging', 'Critical', 'RemainingCapacity', 'ChargeRate', 'DischargeRate', 'Voltage')
    full_charged = Read-WmiBattery 'BatteryFullChargedCapacity' @('FullChargedCapacity')
    static       = Read-WmiBattery 'BatteryStaticData' @('DesignedCapacity', 'Chemistry', 'ManufactureName', 'DeviceName')
    temperature  = Read-WmiBattery 'BatteryTemperature' @('Temperature')
}
$win32Battery = Read-Safely {
    [ordered]@{
        ok   = $true
        rows = @(Get-CimInstance -ClassName Win32_Battery | ForEach-Object {
                [ordered]@{ charge_pct = $_.EstimatedChargeRemaining; status = $_.BatteryStatus; chemistry = $_.Chemistry }
            })
    }
}

$fans = Read-Safely {
    $rows = @(Get-CimInstance -ClassName Win32_Fan)
    [ordered]@{ ok = $true; reported = $rows.Count; rows = @($rows | ForEach-Object { [ordered]@{ name = $_.Name; active_cooling = $_.ActiveCooling; desired_speed = $_.DesiredSpeed; status = $_.Status } }) }
}

# ------------------------------------------------------------------------------------------------------- sleep study

$sleepStudy = [ordered]@{
    available     = ($caps.ok -and $caps.modern_standby)
    folder_exists = (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\SleepStudy'))
    report        = $null
}
if ($SleepStudy) {
    if (-not $isAdmin) {
        $sleepStudy.report = [ordered]@{ ok = $false; error = 'the sleep study report needs an administrator PowerShell' }
    } else {
        $path = Join-Path $OutDir "lidguard-sleepstudy-$fileStamp.html"
        $out = @(& powercfg.exe /sleepstudy /output $path /duration 7 2>&1 | ForEach-Object { "$_" })
        $sleepStudy.report = [ordered]@{ ok = ($LASTEXITCODE -eq 0); exit_code = $LASTEXITCODE; file = (Split-Path -Leaf $path); text = $out }
    }
}

# ------------------------------------------------------------------------------------------------------------ verdict

$batteryTemps = @()
if ($batteryIoctl.ok) { $batteryTemps += @($batteryIoctl.batteries | Where-Object { $null -ne $_.temperature_celsius } | ForEach-Object { $_.temperature_celsius }) }
if ($batteryWmi.temperature.ok) {
    $batteryTemps += @($batteryWmi.temperature.rows | Where-Object { $_.Temperature -gt 0 } | ForEach-Object { ConvertTo-Celsius $_.Temperature })
}
$liveZones = @($zoneVerdicts | Where-Object { $_.live })
$activeScheme = @($lidActions.schemes | Where-Object { $_.active })[0]

$summary = New-Object System.Collections.ArrayList
function Say([string]$Label, [string]$Text) { [void]$summary.Add(('{0,-13}{1}' -f $Label, $Text)) }

[void]$summary.Add("lidguard probe $ProbeVersion, $($stamp.ToString('yyyy-MM-dd HH:mm')) UTC. Read only: nothing on this laptop was changed.")
if ($machine.ok) {
    $w = $machine.windows
    $ver = if ($w.display_version) { " $($w.display_version)" } else { '' }
    [void]$summary.Add("$($w.caption)$ver (build $($w.build).$($w.ubr)), $($machine.architecture), $($machine.manufacturer) $($machine.model), administrator: $(if ($isAdmin) { 'yes' } else { 'no' })")
    if (-not $w.is_windows_11) { [void]$summary.Add('             Note: this is not Windows 11; lidguard for Windows targets Windows 11 only.') }
}
[void]$summary.Add('')

if ($caps.ok) {
    $standby = if ($caps.modern_standby) { "Modern Standby (S0 low power idle); network in standby: $(if ($caps.network_in_standby) { 'yes' } else { 'no' })" } else { 'no Modern Standby' }
    Say 'Standby' "$standby. S3: $(if ($caps.s3) { 'yes' } else { 'no' })."
} else { Say 'Standby' "unreadable ($($caps.error))" }

if ($hibernation.available) {
    Say 'Hibernation' "available ($($hibernation.hiberfile_type) hiberfile): a switch-off with the lid closed would hibernate"
} else {
    Say 'Hibernation' 'off or unavailable: a switch-off with the lid closed would sleep instead'
}

if ($lidActions.ok -and $activeScheme) {
    $pol = if ($lidActions.policy.set) { "set by policy (plugged in: $(Get-LidWords $lidActions.policy.ac), on battery: $(Get-LidWords $lidActions.policy.dc))" } else { 'none' }
    Say 'Lid action' "readable. Active plan `"$($activeScheme.name)`": plugged in $($activeScheme.ac_words), on battery $($activeScheme.dc_words). Policy override: $pol"
} else { Say 'Lid action' "unreadable ($($lidActions.error))" }

if ($lid.state) { Say 'Lid' "$($lid.state) (from the lid switch)" }
elseif ($caps.ok -and -not $caps.lid_present) { Say 'Lid' 'no lid switch reported' }
else { Say 'Lid' 'no state reported by the lid switch' }

$flagged = @($zoneVerdicts | Where-Object { -not $_.live })
$heat = "$($zoneVerdicts.Count) zone$(if ($zoneVerdicts.Count -ne 1) { 's' }); $($liveZones.Count) live"
if ($liveZones.Count) {
    $heat += ': ' + (($liveZones | ForEach-Object {
                $t = "$($_.key) $($_.min_celsius) to $($_.max_celsius) C"
                if ($_.passive_celsius) { $t += ", passive $($_.passive_celsius) C" }
                if ($_.critical_celsius) { $t += ", critical $($_.critical_celsius) C" }
                $t
            }) -join '; ')
}
Say 'Heat' $heat
foreach ($z in $flagged) { Say '' "$($z.key): $($z.flags -join ', ')" }
if ($liveZones.Count) {
    Say '' '-> lidguard on would switch on: it has a live heat reading'
} else {
    Say '' '-> lidguard on would refuse: no live heat reading (REQUIRE_HEAT_SENSOR=0 allows 2 hours of battery rules)'
}
if ($LoadSeconds -gt 0 -and -not $loadWorked) { Say '' "(the load reached only $($processor.load_utility_max)% utility, so 'moving' is not proven)" }
if (-not $isAdmin) { Say '' 'Trip points need an administrator PowerShell; without them rule 1 and the zone half of rule 4 cannot be judged.' }

if ($processor.limit_readable) {
    Say 'Speed limit' "readable: $($processor.limit_idle_pct)% idle, lowest $($processor.limit_lowest_pct)% (load reached $($processor.load_utility_max)% utility)"
} else { Say 'Speed limit' 'not readable: the Processor Information counter gave no performance limit' }

if ($batteryTemps.Count) {
    Say 'Battery temp' "reported: $($batteryTemps[0]) C. Rules 2 and 5 apply; rule 6 reads the battery"
} elseif ($caps.ok -and -not $caps.batteries_present) {
    Say 'Battery temp' 'no battery'
} else {
    Say 'Battery temp' 'not reported: rules 2 and 5 would be skipped, rule 6 would read the thermal zone'
}

if ($power.ok) {
    if ($power.no_battery) { Say 'Charge' "no battery; power: $($power.ac_line)" }
    else { Say 'Charge' "$($power.charge_pct)% on $($power.ac_line)$(if ($power.saver_on) { ', battery saver on' })" }
}
if ($fans.ok) {
    Say 'Fans' "$($fans.reported) reported through Win32_Fan (lidguard reads fans where offered and never writes them)"
}
$study = if ($sleepStudy.available) { 'available (Modern Standby)' } else { 'not available (no Modern Standby)' }
if ($sleepStudy.report -and $sleepStudy.report.file -and $sleepStudy.report.ok) { $study += "; report: $($sleepStudy.report.file)" }
elseif ($sleepStudy.available -and -not $SleepStudy) { $study += '; add -SleepStudy in an administrator PowerShell for the report' }
Say 'Sleep study' $study

# --------------------------------------------------------------------------------------------------------- the files

$jsonPath = Join-Path $OutDir "lidguard-probe-$fileStamp.json"
$textPath = Join-Path $OutDir "lidguard-probe-$fileStamp.txt"
Say 'Files' "$(Split-Path -Leaf $jsonPath), $(Split-Path -Leaf $textPath)"

$report = [ordered]@{
    schema         = 'lidguard-probe/1'
    probe_version  = $ProbeVersion
    generated_at   = $stamp.ToString('yyyy-MM-ddTHH:mm:ssZ')
    reads_only     = $true
    administrator  = $isAdmin
    load_seconds   = $LoadSeconds
    machine        = $machine
    power_caps     = $caps
    powercfg_a     = $powercfgA
    hibernation    = $hibernation
    lid_actions    = $lidActions
    lid            = $lid
    thermal        = [ordered]@{ counter = $zoneCounters; acpi = $zoneAcpi; zones = $zoneVerdicts; live_count = $liveZones.Count }
    processor      = $processor
    samples        = $samples
    power          = $power
    battery        = [ordered]@{ ioctl = $batteryIoctl; wmi = $batteryWmi; win32 = $win32Battery }
    fans           = $fans
    sleep_study    = $sleepStudy
    summary        = $summary
}

$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($jsonPath, ($report | ConvertTo-Json -Depth 10), $utf8)
[IO.File]::WriteAllText($textPath, (($summary -join "`r`n") + "`r`n"), $utf8)

Write-Host ''
$summary | ForEach-Object { Write-Host $_ }

# --------------------------------------------------------------------------------------------------------- the watch

if ($WatchMinutes -gt 0) {
    $watchPath = Join-Path $OutDir "lidguard-watch-$fileStamp.jsonl"
    Write-Host ''
    Write-Host "Watching for $WatchMinutes min, a line every $IntervalSeconds s, to $(Split-Path -Leaf $watchPath). Ctrl+C stops."
    $start = Get-Date
    $awake0 = [LidguardProbe.Native]::AwakeSeconds()
    $wall0 = [LidguardProbe.Native]::UptimeSeconds()
    $last = $null
    $longestGap = 0
    $count = 0
    try {
        while (((Get-Date) - $start).TotalMinutes -lt $WatchMinutes) {
            $events.Pump(200)
            $wall = [LidguardProbe.Native]::UptimeSeconds()
            if ($null -ne $last -and ($wall - $last) -lt $IntervalSeconds) { continue }
            $gap = if ($null -ne $last) { [math]::Round($wall - $last, 1) } else { 0 }
            if ($gap -gt $longestGap) { $longestGap = $gap }
            $last = $wall
            $ps = @([LidguardProbe.Native]::SystemPowerStatus())[0]
            $bt = @([LidguardProbe.Battery]::Read() | Where-Object { $_.HasTemperature -and $_.TemperatureDeciKelvin -gt 0 })[0]
            $zones = [ordered]@{}
            try { foreach ($r in @(Read-ZoneCounters)) { $zones[$r.key] = $r.celsius } } catch { }
            $proc = Read-Safely { Read-Processor }
            $line = [ordered]@{
                t             = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
                since_start_s = [math]::Round($wall - $wall0)
                awake_s       = [math]::Round([LidguardProbe.Native]::AwakeSeconds() - $awake0)
                gap_s         = $gap
                lid           = switch ($events.Lid) { 0 { 'closed' } 1 { 'open' } default { $null } }
                power         = switch ($events.Source) { 0 { 'mains' } 1 { 'battery' } 2 { 'ups' } default { $null } }
                display       = switch ($events.Display) { 0 { 'off' } 1 { 'on' } 2 { 'dimmed' } default { $null } }
                charge_pct    = if ($ps -and $ps.BatteryLifePercent -le 100) { [int]$ps.BatteryLifePercent } else { $null }
                battery_c     = if ($bt) { ConvertTo-Celsius $bt.TemperatureDeciKelvin } else { $null }
                zones_c       = $zones
                limit_pct     = $proc.limit_pct
                utility_pct   = $proc.utility_pct
                events        = @($events.Events)
            }
            $events.Events.Clear()
            [IO.File]::AppendAllText($watchPath, (($line | ConvertTo-Json -Depth 4 -Compress) + "`n"), $utf8)
            $count++
            Write-Host ('{0}  lid {1,-6} power {2,-7} display {3,-6} charge {4,4}  awake {5,6} of {6,6} s  gap {7} s' -f
                $line.t, $line.lid, $line.power, $line.display, $line.charge_pct, $line.awake_s, $line.since_start_s, $gap)
        }
    } finally {
        $wallAll = [LidguardProbe.Native]::UptimeSeconds() - $wall0
        $awakeAll = [LidguardProbe.Native]::AwakeSeconds() - $awake0
        $share = if ($wallAll -gt 0) { [math]::Round(100 * $awakeAll / $wallAll) } else { 0 }
        Write-Host "Watch: $count lines; awake $([math]::Round($awakeAll)) of $([math]::Round($wallAll)) s ($share%); longest gap $longestGap s."
        if ($events) { $events.Dispose() }
    }
} elseif ($events) {
    $events.Dispose()
}
