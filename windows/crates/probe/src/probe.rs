//! The probe on Windows: read every section, judge the thermal zones, write the document and the summary, and watch
//! if asked.

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, Instant};

use lidguard_core::cc_from_deci_kelvin;
use lidguard_sys as sys;
use serde_json::{json, Map, Value};

const VERSION: &str = env!("CARGO_PKG_VERSION");
/// 301.0 K, the placeholder some firmware reports and never updates.
const PLACEHOLDER_DK: i64 = 3010;

const USAGE: &str = "\
usage: lidguard-probe [--out-dir DIR] [--load-seconds N] [--watch-minutes N] [--interval-seconds N] [--sleep-study]

Reads what this laptop can tell lidguard and changes nothing. Writes lidguard-probe-<time>.json and .txt.
  --out-dir DIR          where to write the files (default: the current folder)
  --load-seconds N       processor load to see which thermal zones move, 0 to 120 (default 20)
  --watch-minutes N      then log a line every --interval-seconds for N minutes, 0 to 1440 (default 0)
  --interval-seconds N   the watch's interval, 5 to 300 (default 30)
  --sleep-study          also write powercfg's sleep study report (needs an administrator prompt)
Run it from an administrator prompt to read the thermal zones' trip points too.";

struct Args {
    out_dir: PathBuf,
    load_seconds: u64,
    watch_minutes: u64,
    interval_seconds: u64,
    sleep_study: bool,
}

fn parse_args() -> Result<Option<Args>, String> {
    let mut a = Args {
        out_dir: std::env::current_dir().map_err(|e| e.to_string())?,
        load_seconds: 20,
        watch_minutes: 0,
        interval_seconds: 30,
        sleep_study: false,
    };
    let mut it = std::env::args().skip(1);
    let number = |v: Option<String>, name: &str, lo: u64, hi: u64| -> Result<u64, String> {
        let v = v.ok_or(format!("{name} needs a number"))?;
        let n: u64 = v.parse().map_err(|_| format!("{name} takes a whole number, not {v}"))?;
        if n < lo || n > hi {
            return Err(format!("{name} is {lo} to {hi}"));
        }
        Ok(n)
    };
    while let Some(arg) = it.next() {
        match arg.as_str() {
            "--out-dir" => a.out_dir = PathBuf::from(it.next().ok_or("--out-dir needs a folder")?),
            "--load-seconds" => a.load_seconds = number(it.next(), "--load-seconds", 0, 120)?,
            "--watch-minutes" => a.watch_minutes = number(it.next(), "--watch-minutes", 0, 1440)?,
            "--interval-seconds" => a.interval_seconds = number(it.next(), "--interval-seconds", 5, 300)?,
            "--sleep-study" => a.sleep_study = true,
            "--version" => {
                println!("lidguard-probe {VERSION}");
                return Ok(None);
            }
            "--help" | "-h" | "/?" => {
                println!("{USAGE}");
                return Ok(None);
            }
            other => return Err(format!("unknown argument {other}")),
        }
    }
    Ok(Some(a))
}

pub fn run() -> i32 {
    let alone = sys::launched_alone();
    let code = match parse_args() {
        Ok(Some(args)) => match probe(&args) {
            Ok(()) => 0,
            Err(e) => {
                eprintln!("lidguard-probe: {e}");
                1
            }
        },
        Ok(None) => 0,
        Err(e) => {
            eprintln!("lidguard-probe: {e}\n\n{USAGE}");
            64
        }
    };
    if alone {
        println!("\nPress Enter to close this window.");
        let _ = std::io::stdin().read_line(&mut String::new());
    }
    code
}

fn celsius(dk: Option<i64>) -> Value {
    match dk {
        Some(dk) if dk > 0 && dk < 10_000 => json!(cc_from_deci_kelvin(dk as u32) as f64 / 100.0),
        _ => Value::Null,
    }
}

fn celsius_text(dk: i64) -> String {
    lidguard_core::celsius(cc_from_deci_kelvin(dk.clamp(0, 100_000) as u32))
}

fn lid_words(v: Option<u32>) -> &'static str {
    match v {
        Some(0) => "do nothing",
        Some(1) => "sleep",
        Some(2) => "hibernate",
        Some(3) => "shut down",
        _ => "unreadable",
    }
}

fn err(e: impl ToString) -> Value {
    json!({ "ok": false, "error": e.to_string() })
}

fn run_text(cmd: &str, args: &[&str]) -> (Option<i32>, Vec<String>) {
    match Command::new(cmd).args(args).output() {
        Ok(o) => {
            let mut text = String::from_utf8_lossy(&o.stdout).into_owned();
            text.push_str(&String::from_utf8_lossy(&o.stderr));
            (o.status.code(), text.lines().map(|l| l.trim_end().to_string()).collect())
        }
        Err(e) => (None, vec![e.to_string()]),
    }
}

const CURRENT_VERSION: &str = "SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion";
const POWER_KEY: &str = "SYSTEM\\CurrentControlSet\\Control\\Power";
const LID_POLICY: &str = "SOFTWARE\\Policies\\Microsoft\\Power\\PowerSettings\\5ca83367-6e45-459f-a27b-476b1d01c936";

fn machine(w: &sys::Wmi) -> Value {
    let first = |q: &str| w.cimv2(q).ok().and_then(|r| r.into_iter().next());
    let Some(os) = first("SELECT Caption, Version, BuildNumber FROM Win32_OperatingSystem") else {
        return err("Win32_OperatingSystem did not answer");
    };
    let cs = first("SELECT Manufacturer, Model, PCSystemType FROM Win32_ComputerSystem").unwrap_or_default();
    let cpu = first("SELECT Name FROM Win32_Processor").unwrap_or_default();
    let build = sys::num(os.get("BuildNumber")).unwrap_or(0);
    json!({
        "ok": true,
        "windows": {
            "caption": sys::text(os.get("Caption")),
            "version": sys::text(os.get("Version")),
            "build": build,
            "ubr": sys::registry_dword(CURRENT_VERSION, "UBR"),
            "display_version": sys::registry_string(CURRENT_VERSION, "DisplayVersion"),
            "is_windows_11": build >= 22000,
        },
        "architecture": sys::native_architecture(),
        "manufacturer": sys::text(cs.get("Manufacturer")),
        "model": sys::text(cs.get("Model")),
        "pc_system_type": sys::num(cs.get("PCSystemType")),
        "processor": sys::text(cpu.get("Name")).map(|s| s.split_whitespace().collect::<Vec<_>>().join(" ")),
        "logical_processors": std::thread::available_parallelism().map(|n| n.get()).unwrap_or(0),
        "probe": "lidguard-probe.exe",
    })
}

fn power_caps(c: &Option<sys::Capabilities>) -> Value {
    let Some(c) = c else { return err("GetPwrCapabilities failed") };
    json!({
        "ok": true,
        "lid_present": c.lid_present,
        "s3": c.s3,
        "s4_hibernate": c.s4_hibernate,
        "hiberfile_present": c.hiberfile_present,
        "thermal_control": c.thermal_control,
        "processor_throttle": c.processor_throttle,
        "modern_standby": c.modern_standby,
        "hiberfile_type": hiberfile_type(c.hiberfile_type),
        "network_in_standby": c.network_in_standby,
        "batteries_present": c.batteries_present,
        "batteries_short_term": c.batteries_short_term,
    })
}

fn hiberfile_type(t: u8) -> &'static str {
    match t {
        1 => "reduced",
        2 => "full",
        _ => "none",
    }
}

fn powercfg_a() -> Value {
    let (code, lines) = run_text("powercfg.exe", &["/a"]);
    let mut available = Vec::new();
    let mut inside = false;
    for l in &lines {
        if l.contains("are available on this system") {
            inside = true;
            continue;
        }
        if l.contains("are not available on this system") || (inside && l.trim().is_empty() && !available.is_empty()) {
            inside = false;
            continue;
        }
        if inside && !l.trim().is_empty() {
            available.push(l.trim().to_string());
        }
    }
    json!({
        "ok": code == Some(0),
        "exit_code": code,
        "english": lines.iter().any(|l| l.contains("are available on this system")),
        "available": available,
        "text": lines,
    })
}

fn lid_actions() -> Value {
    let active = sys::active_scheme();
    let schemes: Vec<Value> = sys::schemes()
        .iter()
        .map(|id| {
            let (ac, dc) = sys::lid_actions(id);
            json!({
                "guid": id,
                "name": sys::scheme_name(id),
                "active": Some(id) == active.as_ref(),
                "ac": ac.ok(),
                "dc": dc.ok(),
                "ac_words": lid_words(ac.ok()),
                "dc_words": lid_words(dc.ok()),
                "ac_error": ac.err().unwrap_or(0),
                "dc_error": dc.err().unwrap_or(0),
            })
        })
        .collect();
    json!({
        "ok": active.is_some(),
        "active_scheme": active,
        "schemes": schemes,
        "policy": {
            "set": sys::registry_key_exists(LID_POLICY),
            "ac": sys::registry_dword(LID_POLICY, "ACSettingIndex"),
            "dc": sys::registry_dword(LID_POLICY, "DCSettingIndex"),
        },
    })
}

fn lid(events: &sys::PowerEvents) -> Value {
    let pick = |v: Option<i32>, names: &[&'static str]| -> Value {
        v.and_then(|v| names.get(v as usize).copied()).map(Value::from).unwrap_or(Value::Null)
    };
    json!({
        "ok": events.error == 0 || events.lid().is_some(),
        "state": pick(events.lid(), &["closed", "open"]),
        "power_source": pick(events.source(), &["mains", "battery", "ups"]),
        "display": pick(events.display(), &["off", "on", "dimmed"]),
        "register_error": events.error,
    })
}

fn processor_value(p: &Result<sys::Processor, String>) -> Value {
    match p {
        Ok(p) => json!({
            "utility_pct": p.utility_pct,
            "performance_pct": p.performance_pct,
            "limit_pct": p.limit_pct,
            "frequency_mhz": p.frequency_mhz,
        }),
        Err(e) => err(e),
    }
}

fn sample(w: &sys::Wmi, phase: &str, admin: bool) -> Value {
    let mut s = Map::new();
    s.insert("t".into(), json!(sys::utc_now()));
    s.insert("phase".into(), json!(phase));
    s.insert("processor".into(), processor_value(&sys::processor(w)));
    s.insert(
        "zones".into(),
        match sys::zone_counters(w) {
            Ok(z) => Value::Object(z.into_iter().map(|z| (z.key, json!(z.deci_kelvin))).collect()),
            Err(e) => err(e),
        },
    );
    if admin {
        s.insert(
            "acpi".into(),
            match sys::acpi_zones(w) {
                Ok(z) => Value::Object(z.into_iter().map(|z| (z.key, json!(z.deci_kelvin))).collect()),
                Err(e) => err(e),
            },
        );
    }
    Value::Object(s)
}

fn series(samples: &[Value], key: &str, source: &str) -> Vec<i64> {
    samples.iter().filter_map(|s| s.get(source)?.get(key)?.as_i64()).collect()
}

fn moved(v: &[i64]) -> bool {
    v.len() > 1 && v.iter().max().unwrap() - v.iter().min().unwrap() >= 1
}

struct Zones {
    verdicts: Vec<Value>,
    live: Vec<Value>,
}

fn judge_zones(
    counters: &Result<Vec<sys::ZoneCounter>, String>,
    acpi: &Result<Vec<sys::AcpiZone>, String>,
    samples: &[Value],
    load_seconds: u64,
    load_worked: bool,
) -> Zones {
    let mut keys: Vec<String> = Vec::new();
    for k in counters.iter().flatten().map(|z| z.key.clone()).chain(acpi.iter().flatten().map(|z| z.key.clone())) {
        if !keys.contains(&k) {
            keys.push(k);
        }
    }
    let mut verdicts = Vec::new();
    for k in keys {
        let counter = series(samples, &k, "zones");
        let acpi_series = series(samples, &k, "acpi");
        let all: Vec<i64> = counter.iter().chain(acpi_series.iter()).copied().collect();
        let zone = acpi.iter().flatten().find(|z| z.key == k);
        let mut flags: Vec<&str> = Vec::new();
        if all.is_empty() {
            flags.push("no-reading");
        }
        if !all.is_empty() && all.iter().all(|v| *v == PLACEHOLDER_DK) {
            flags.push("fixed-placeholder-27.85C");
        }
        if all.iter().any(|v| *v < 2741 || *v > 4231) {
            flags.push("implausible");
        }
        let (cm, am) = (moved(&counter), moved(&acpi_series));
        if load_seconds > 0 && load_worked && !cm && !am && !all.is_empty() {
            flags.push("did-not-move-under-load");
        }
        let passive = zone.and_then(|z| z.passive_dk);
        let critical = zone.and_then(|z| z.critical_dk);
        if passive.is_none() && critical.is_none() {
            flags.push("no-trip-points");
        }
        let bad = flags.iter().any(|f| *f != "no-trip-points");
        let live = !bad && (load_seconds == 0 || !load_worked || cm || am);
        verdicts.push(json!({
            "key": k,
            "min_celsius": celsius(all.iter().min().copied()),
            "max_celsius": celsius(all.iter().max().copied()),
            "counter_moved": cm,
            "acpi_moved": am,
            "passive_celsius": celsius(passive),
            "critical_celsius": celsius(critical),
            "flags": flags,
            "live": live,
        }));
    }
    let live = verdicts.iter().filter(|v| v["live"] == json!(true)).cloned().collect();
    Zones { verdicts, live }
}

fn rows(r: Result<Vec<sys::Row>, String>, fields: &[&str]) -> Value {
    match r {
        Ok(rows) => json!({
            "ok": true,
            "rows": rows.iter().map(|row| {
                Value::Object(fields.iter().map(|f| (f.to_string(), match sys::text(row.get(*f)) {
                    Some(t) => t.parse::<i64>().map(Value::from).unwrap_or(Value::from(t)),
                    None => Value::Null,
                })).collect())
            }).collect::<Vec<_>>(),
        }),
        Err(e) => err(e),
    }
}

/// The summary: a label column and a line of words.
struct Summary(Vec<String>);

impl Summary {
    fn line(&mut self, s: impl Into<String>) {
        self.0.push(s.into());
    }
    fn say(&mut self, label: &str, text: impl AsRef<str>) {
        self.0.push(format!("{label:<13}{}", text.as_ref()));
    }
}

fn s(v: &Value) -> String {
    match v {
        Value::String(t) => t.clone(),
        Value::Null => "?".into(),
        other => other.to_string(),
    }
}

fn probe(a: &Args) -> Result<(), String> {
    let admin = sys::is_admin();
    let now = sys::unix_now();
    let stamp = sys::utc_text(now);
    let file_stamp: String = stamp.replace(['-', ':'], "").replace('T', "-").trim_end_matches('Z').to_string();
    fs::create_dir_all(&a.out_dir).map_err(|e| format!("{}: {e}", a.out_dir.display()))?;
    println!("lidguard probe {VERSION}: reading this laptop (nothing is changed)...");

    let w = sys::Wmi::new();
    let machine = machine(&w);
    let caps = sys::capabilities();
    let caps_v = power_caps(&caps);
    let powercfg = powercfg_a();
    let hibernation = json!({
        "available": caps.as_ref().is_some_and(|c| c.s4_hibernate && c.hiberfile_present),
        "hiberfile_type": caps.as_ref().map(|c| hiberfile_type(c.hiberfile_type)),
        "registry_enabled": sys::registry_dword(POWER_KEY, "HibernateEnabled"),
        "registry_default": sys::registry_dword(POWER_KEY, "HibernateEnabledDefault"),
    });
    let lid_actions = lid_actions();
    let events = sys::PowerEvents::new();
    events.pump(1500);
    let lid = lid(&events);

    let counters = sys::zone_counters(&w);
    let acpi =
        if admin { sys::acpi_zones(&w) } else { Err("run from an administrator prompt to read trip points".into()) };
    let mut samples = Vec::new();
    for _ in 0..3 {
        samples.push(sample(&w, "idle", admin));
        std::thread::sleep(Duration::from_millis(700));
    }
    if a.load_seconds > 0 {
        println!("Putting the processor under load for {} s to see which thermal zones move...", a.load_seconds);
        sys::start_load(a.load_seconds);
        let until = Instant::now() + Duration::from_secs(a.load_seconds);
        while Instant::now() < until {
            samples.push(sample(&w, "load", admin));
            std::thread::sleep(Duration::from_secs(2));
        }
        std::thread::sleep(Duration::from_secs(3));
        samples.push(sample(&w, "after", admin));
    }
    let load_utility: Vec<i64> = samples
        .iter()
        .filter(|s| s["phase"] == "load")
        .filter_map(|s| s["processor"]["utility_pct"].as_i64())
        .collect();
    let load_max = load_utility.iter().max().copied();
    let load_worked = load_max.is_some_and(|m| m >= 50);
    let zones = judge_zones(&counters, &acpi, &samples, a.load_seconds, load_worked);
    let limits: Vec<i64> = samples.iter().filter_map(|s| s["processor"]["limit_pct"].as_i64()).collect();
    let limit_idle = samples
        .iter()
        .filter(|s| s["phase"] == "idle")
        .filter_map(|s| s["processor"]["limit_pct"].as_i64())
        .next_back();
    let processor = json!({
        "limit_readable": !limits.is_empty(),
        "limit_idle_pct": limit_idle,
        "limit_lowest_pct": limits.iter().min(),
        "load_utility_max": load_max,
        "load_reached_half": load_worked,
    });

    let ps = sys::system_power_status();
    let power = match &ps {
        Some(p) => json!({
            "ok": true,
            "ac_line": p.on_mains.map(|m| if m { "mains" } else { "battery" }),
            "charge_pct": p.charge_pct,
            "battery_flag": p.battery_flag,
            "no_battery": p.no_battery,
            "saver_on": p.saver_on,
        }),
        None => err("GetSystemPowerStatus failed"),
    };
    let batteries = sys::read_batteries();
    let battery_temps: Vec<i64> = batteries.iter().filter_map(|b| b.temperature_dk.map(i64::from)).collect();
    let wmi_temp = w.root_wmi("SELECT Temperature FROM BatteryTemperature");
    let wmi_temps: Vec<i64> = wmi_temp
        .as_ref()
        .map(|r| r.iter().filter_map(|row| sys::num(row.get("Temperature"))).filter(|t| *t > 0).collect())
        .unwrap_or_default();
    let battery = json!({
        "ioctl": {
            "ok": true,
            "batteries": batteries.iter().map(|b| json!({
                "index": b.index,
                "opened": b.opened,
                "open_error": b.open_error,
                "tagged": b.tagged,
                "tag_error": b.tag_error,
                "chemistry": b.chemistry,
                "designed_capacity": b.designed_capacity,
                "full_charge_capacity": b.full_charged_capacity,
                "cycle_count": b.cycle_count,
                "temperature_celsius": celsius(b.temperature_dk.map(i64::from)),
                "temperature_error": b.temperature_error,
            })).collect::<Vec<_>>(),
        },
        "wmi": {
            "status": rows(w.root_wmi("SELECT * FROM BatteryStatus"), &["PowerOnline", "Charging", "Discharging", "Critical", "RemainingCapacity", "ChargeRate", "DischargeRate", "Voltage"]),
            "temperature": rows(wmi_temp, &["Temperature"]),
        },
        "win32": rows(w.cimv2("SELECT EstimatedChargeRemaining, BatteryStatus, Chemistry FROM Win32_Battery"), &["EstimatedChargeRemaining", "BatteryStatus", "Chemistry"]),
    });
    let fan_rows = w.cimv2("SELECT Name, ActiveCooling, DesiredSpeed, Status FROM Win32_Fan");
    let fans_reported = fan_rows.as_ref().map(|r| r.len()).ok();
    let mut fans = rows(fan_rows, &["Name", "ActiveCooling", "DesiredSpeed", "Status"]);
    fans["reported"] = json!(fans_reported);

    let modern = caps.as_ref().is_some_and(|c| c.modern_standby);
    let windir = std::env::var("SystemRoot").unwrap_or_else(|_| "C:\\Windows".into());
    let mut sleep_study = json!({
        "available": modern,
        "folder_exists": Path::new(&windir).join("System32\\SleepStudy").exists(),
        "report": null,
    });
    if a.sleep_study {
        sleep_study["report"] = if !admin {
            err("the sleep study report needs an administrator prompt")
        } else {
            let file = format!("lidguard-sleepstudy-{file_stamp}.html");
            let path = a.out_dir.join(&file);
            let (code, text) =
                run_text("powercfg.exe", &["/sleepstudy", "/output", &path.to_string_lossy(), "/duration", "7"]);
            json!({ "ok": code == Some(0), "exit_code": code, "file": file, "text": text })
        };
    }

    // ------------------------------------------------------------------------------------------------- the summary
    let mut sum = Summary(Vec::new());
    sum.line(format!(
        "lidguard probe {VERSION}, {} UTC. Read only: nothing on this laptop was changed.",
        stamp[..16].replace('T', " ")
    ));
    if machine["ok"] == true {
        let wv = &machine["windows"];
        let ver = wv["display_version"].as_str().map(|v| format!(" {v}")).unwrap_or_default();
        sum.line(format!(
            "{}{ver} (build {}.{}), {}, {} {}, administrator: {}",
            s(&wv["caption"]),
            s(&wv["build"]),
            s(&wv["ubr"]),
            s(&machine["architecture"]),
            s(&machine["manufacturer"]),
            s(&machine["model"]),
            if admin { "yes" } else { "no" }
        ));
        if wv["is_windows_11"] != true {
            sum.line("             Note: this is not Windows 11; lidguard for Windows targets Windows 11 only.");
        }
    }
    sum.line("");
    match &caps {
        Some(c) => sum.say(
            "Standby",
            format!(
                "{}. S3: {}.",
                if c.modern_standby {
                    format!(
                        "Modern Standby (S0 low power idle); network in standby: {}",
                        if c.network_in_standby { "yes" } else { "no" }
                    )
                } else {
                    "no Modern Standby".into()
                },
                if c.s3 { "yes" } else { "no" }
            ),
        ),
        None => sum.say("Standby", "unreadable"),
    }
    if hibernation["available"] == true {
        sum.say(
            "Hibernation",
            format!(
                "available ({} hiberfile): a switch-off with the lid closed would hibernate",
                s(&hibernation["hiberfile_type"])
            ),
        );
    } else {
        sum.say("Hibernation", "off or unavailable: a switch-off with the lid closed would sleep instead");
    }
    let active = lid_actions["schemes"].as_array().and_then(|v| v.iter().find(|x| x["active"] == true)).cloned();
    match active {
        Some(sch) => {
            let p = &lid_actions["policy"];
            let pol = if p["set"] == true {
                format!(
                    "set by policy (plugged in: {}, on battery: {})",
                    lid_words(p["ac"].as_u64().map(|v| v as u32)),
                    lid_words(p["dc"].as_u64().map(|v| v as u32))
                )
            } else {
                "none".into()
            };
            sum.say(
                "Lid action",
                format!(
                    "readable. Active plan \"{}\": plugged in {}, on battery {}. Policy override: {pol}",
                    s(&sch["name"]),
                    s(&sch["ac_words"]),
                    s(&sch["dc_words"])
                ),
            );
        }
        None => sum.say("Lid action", "unreadable"),
    }
    if let Some(state) = lid["state"].as_str() {
        sum.say("Lid", format!("{state} (from the lid switch)"));
    } else if caps.as_ref().is_some_and(|c| !c.lid_present) {
        sum.say("Lid", "no lid switch reported");
    } else {
        sum.say("Lid", "no state reported by the lid switch");
    }
    let n = zones.verdicts.len();
    let mut heat = format!("{n} zone{}; {} live", if n == 1 { "" } else { "s" }, zones.live.len());
    if !zones.live.is_empty() {
        let parts: Vec<String> = zones
            .live
            .iter()
            .map(|z| {
                let mut t = format!("{} {} to {} C", s(&z["key"]), s(&z["min_celsius"]), s(&z["max_celsius"]));
                if !z["passive_celsius"].is_null() {
                    t += &format!(", passive {} C", s(&z["passive_celsius"]));
                }
                if !z["critical_celsius"].is_null() {
                    t += &format!(", critical {} C", s(&z["critical_celsius"]));
                }
                t
            })
            .collect();
        heat += &format!(": {}", parts.join("; "));
    }
    sum.say("Heat", heat);
    for z in zones.verdicts.iter().filter(|z| z["live"] != true) {
        let flags: Vec<String> = z["flags"].as_array().map(|f| f.iter().map(s).collect()).unwrap_or_default();
        sum.say("", format!("{}: {}", s(&z["key"]), flags.join(", ")));
    }
    if zones.live.is_empty() {
        sum.say(
            "",
            "-> lidguard on would refuse: no live heat reading (REQUIRE_HEAT_SENSOR=0 allows 2 hours of battery rules)",
        );
    } else {
        sum.say("", "-> lidguard on would switch on: it has a live heat reading");
    }
    if a.load_seconds > 0 && !load_worked {
        sum.say("", format!("(the load reached only {}% utility, so 'moving' is not proven)", s(&json!(load_max))));
    }
    if !admin {
        sum.say("", "Trip points need an administrator prompt; without them rule 1 and the zone half of rule 4 cannot be judged.");
    }
    if limits.is_empty() {
        sum.say("Speed limit", "not readable: the Processor Information counter gave no performance limit");
    } else {
        sum.say(
            "Speed limit",
            format!(
                "readable: {}% idle, lowest {}% (load reached {}% utility)",
                s(&json!(limit_idle)),
                s(&json!(limits.iter().min())),
                s(&json!(load_max))
            ),
        );
    }
    let temp = battery_temps.first().or(wmi_temps.first()).copied();
    if let Some(dk) = temp {
        sum.say(
            "Battery temp",
            format!("reported: {} C. Rules 2 and 5 apply; rule 6 reads the battery", celsius_text(dk)),
        );
    } else if caps.as_ref().is_some_and(|c| !c.batteries_present) {
        sum.say("Battery temp", "no battery");
    } else {
        sum.say("Battery temp", "not reported: rules 2 and 5 would be skipped, rule 6 would read the thermal zone");
    }
    if let Some(p) = &ps {
        let line = p.on_mains.map(|m| if m { "mains" } else { "battery" }).unwrap_or("unknown power");
        if p.no_battery {
            sum.say("Charge", format!("no battery; power: {line}"));
        } else {
            sum.say(
                "Charge",
                format!("{}% on {line}{}", s(&json!(p.charge_pct)), if p.saver_on { ", battery saver on" } else { "" }),
            );
        }
    }
    if let Some(n) = fans_reported {
        sum.say(
            "Fans",
            format!("{n} reported through Win32_Fan (lidguard reads fans where offered and never writes them)"),
        );
    }
    let mut study =
        if modern { "available (Modern Standby)".to_string() } else { "not available (no Modern Standby)".to_string() };
    if let Some(f) = sleep_study["report"]["file"].as_str().filter(|_| sleep_study["report"]["ok"] == true) {
        study += &format!("; report: {f}");
    } else if modern && !a.sleep_study {
        study += "; add --sleep-study in an administrator prompt for the report";
    }
    sum.say("Sleep study", study);
    let json_name = format!("lidguard-probe-{file_stamp}.json");
    let text_name = format!("lidguard-probe-{file_stamp}.txt");
    sum.say("Files", format!("{json_name}, {text_name} in {}", a.out_dir.display()));

    let report = json!({
        "schema": "lidguard-probe/1",
        "probe_version": VERSION,
        "generated_at": stamp,
        "reads_only": true,
        "administrator": admin,
        "load_seconds": a.load_seconds,
        "machine": machine,
        "power_caps": caps_v,
        "powercfg_a": powercfg,
        "hibernation": hibernation,
        "lid_actions": lid_actions,
        "lid": lid,
        "thermal": {
            "counter": match &counters {
                Ok(z) => json!({ "ok": true, "zones": z.iter().map(|z| json!({
                    "key": z.key, "name": z.name, "deci_kelvin": z.deci_kelvin, "celsius": celsius(z.deci_kelvin),
                    "high_precision": z.high_precision, "passive_limit_pct": z.passive_limit_pct,
                    "throttle_reasons": z.throttle_reasons,
                })).collect::<Vec<_>>() }),
                Err(e) => err(e),
            },
            "acpi": match &acpi {
                Ok(z) => json!({ "ok": true, "needs_admin": false, "zones": z.iter().map(|z| json!({
                    "key": z.key, "name": z.name, "deci_kelvin": z.deci_kelvin, "celsius": celsius(z.deci_kelvin),
                    "passive_celsius": celsius(z.passive_dk), "critical_celsius": celsius(z.critical_dk),
                    "active_celsius": z.active_dk.iter().map(|d| celsius(Some(*d))).collect::<Vec<_>>(),
                })).collect::<Vec<_>>() }),
                Err(e) => json!({ "ok": false, "needs_admin": !admin, "error": e, "zones": [] }),
            },
            "zones": zones.verdicts,
            "live_count": zones.live.len(),
        },
        "processor": processor,
        "samples": samples,
        "power": power,
        "battery": battery,
        "fans": fans,
        "sleep_study": sleep_study,
        "summary": sum.0,
    });
    let json_path = a.out_dir.join(&json_name);
    let text_path = a.out_dir.join(&text_name);
    fs::write(&json_path, serde_json::to_string_pretty(&report).unwrap())
        .map_err(|e| format!("{}: {e}", json_path.display()))?;
    fs::write(&text_path, sum.0.join("\r\n") + "\r\n").map_err(|e| format!("{}: {e}", text_path.display()))?;
    println!();
    for l in &sum.0 {
        println!("{l}");
    }

    if a.watch_minutes > 0 {
        watch(a, &w, &events, &file_stamp)?;
    }
    Ok(())
}

/// A line every interval: the lid, the power, the display, the charge, the heat, and how much of the time the
/// laptop was awake. Each line is written as it is taken, so a run cut short keeps what it saw.
fn watch(a: &Args, w: &sys::Wmi, events: &sys::PowerEvents, file_stamp: &str) -> Result<(), String> {
    let path = a.out_dir.join(format!("lidguard-watch-{file_stamp}.jsonl"));
    let mut file = fs::File::create(&path).map_err(|e| format!("{}: {e}", path.display()))?;
    println!(
        "\nWatching for {} min, a line every {} s, to {}. Ctrl+C stops.",
        a.watch_minutes,
        a.interval_seconds,
        path.file_name().unwrap().to_string_lossy()
    );
    events.take_events();
    let (wall0, awake0) = (sys::uptime_seconds(), sys::awake_seconds());
    let end = wall0 + (a.watch_minutes * 60) as f64;
    let mut last: Option<f64> = None;
    let (mut longest, mut count) = (0f64, 0u32);
    loop {
        events.pump(200);
        let wall = sys::uptime_seconds();
        if wall >= end {
            break;
        }
        if last.is_some_and(|l| wall - l < a.interval_seconds as f64) {
            continue;
        }
        let gap = last.map(|l| ((wall - l) * 10.0).round() / 10.0).unwrap_or(0.0);
        longest = longest.max(gap);
        last = Some(wall);
        let ps = sys::system_power_status();
        let battery_c = sys::read_batteries().iter().find_map(|b| b.temperature_dk).map(|d| celsius(Some(d as i64)));
        let zones: Map<String, Value> = sys::zone_counters(w)
            .map(|z| z.into_iter().map(|z| (z.key, celsius(z.deci_kelvin))).collect())
            .unwrap_or_default();
        let p = sys::processor(w).unwrap_or_default();
        let pick = |v: Option<i32>, names: &[&'static str]| -> Value {
            v.and_then(|v| names.get(v as usize).copied()).map(Value::from).unwrap_or(Value::Null)
        };
        let line = json!({
            "t": sys::utc_now(),
            "since_start_s": (wall - wall0).round(),
            "awake_s": (sys::awake_seconds() - awake0).round(),
            "gap_s": gap,
            "lid": pick(events.lid(), &["closed", "open"]),
            "power": pick(events.source(), &["mains", "battery", "ups"]),
            "display": pick(events.display(), &["off", "on", "dimmed"]),
            "charge_pct": ps.as_ref().and_then(|p| p.charge_pct),
            "battery_c": battery_c,
            "zones_c": zones,
            "limit_pct": p.limit_pct,
            "utility_pct": p.utility_pct,
            "events": events.take_events(),
        });
        writeln!(file, "{line}").and_then(|_| file.flush()).map_err(|e| e.to_string())?;
        count += 1;
        println!(
            "{}  lid {:<6} power {:<7} display {:<6} charge {:>4}  awake {:>6} of {:>6} s  gap {gap} s",
            s(&line["t"]),
            s(&line["lid"]),
            s(&line["power"]),
            s(&line["display"]),
            s(&line["charge_pct"]),
            s(&line["awake_s"]),
            s(&line["since_start_s"])
        );
    }
    let wall_all = sys::uptime_seconds() - wall0;
    let awake_all = sys::awake_seconds() - awake0;
    let share = if wall_all > 0.0 { (100.0 * awake_all / wall_all).round() } else { 0.0 };
    println!(
        "Watch: {count} lines; awake {} of {} s ({share}%); longest gap {longest} s.",
        awake_all.round(),
        wall_all.round()
    );
    Ok(())
}
