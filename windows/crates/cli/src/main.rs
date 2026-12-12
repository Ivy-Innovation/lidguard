//! lidguard: the command, with the macOS command's verbs and grammar.
//!
//! Every action goes to the service over its named pipe, which is open only to the account lidguard was installed
//! for and to administrators, with a fixed list of requests. Install and uninstall ask for administrator rights
//! once (UAC); so does any verb from another account.

mod history;
#[cfg(windows)]
mod win;

use std::process::ExitCode;

use lidguard_core::config;
use lidguard_core::duration;

const VERSION: &str = env!("CARGO_PKG_VERSION");

const USAGE: &str = "\
usage: lidguard install            the service and the start-up reset task (one UAC prompt)
       lidguard on [DURATION]       keep running with the lid closed: 90m, 2h, 1h30m, or until `lidguard off`
       lidguard off                 back to normal: closing the lid does what your power plan says
       lidguard status [--json]     the mode, the guard and its latest readings
       lidguard config [KEY VALUE]  the settings in force, or set one
       lidguard history [--json] [--since 24h|7d]   what the guard recorded
       lidguard kick                one guard pass now
       lidguard uninstall           switch off, put the lid action back, remove the service
       lidguard version

Never put the laptop in a bag or a closed space while it is on.";

#[derive(Debug, PartialEq, Eq)]
enum Verb {
    Install { for_sid: Option<String> },
    On(Option<u64>),
    Off,
    Status { json: bool },
    Config(Option<(String, u32)>),
    History { json: bool, since: u64 },
    Kick,
    Uninstall,
    Version,
    Help,
}

/// Parse the arguments (with any `--report PATH` already taken off), or say what is wrong with them.
fn parse(args: &[&str]) -> Result<Verb, String> {
    match args {
        ["install"] => Ok(Verb::Install { for_sid: None }),
        ["install", "--for-sid", sid] => Ok(Verb::Install { for_sid: Some(sid.to_string()) }),
        ["on"] => Ok(Verb::On(None)),
        ["on", d] => duration::parse(d)
            .map(|s| Verb::On(Some(s)))
            .ok_or_else(|| format!("'{d}' is not a duration (90m, 2h, 1h30m)")),
        ["off"] => Ok(Verb::Off),
        ["status"] => Ok(Verb::Status { json: false }),
        ["status", "--json"] => Ok(Verb::Status { json: true }),
        ["history", rest @ ..] => {
            let (mut json, mut since) = (false, 86400);
            let mut it = rest.iter();
            while let Some(a) = it.next() {
                match *a {
                    "--json" => json = true,
                    "--since" => {
                        let v = it.next().ok_or("--since needs a span: 90m, 24h, 7d")?;
                        since = history::since_seconds(v)
                            .ok_or_else(|| format!("'{v}' is not a span of 1 minute to 30 days"))?;
                    }
                    other => return Err(format!("history does not take {other}")),
                }
            }
            Ok(Verb::History { json, since })
        }
        ["config"] => Ok(Verb::Config(None)),
        ["config", key, value] => {
            let spec = config::spec_of(key).ok_or_else(|| format!("{key} is not a setting"))?;
            let v: u32 = value
                .parse()
                .ok()
                .filter(|_| value.bytes().all(|b| b.is_ascii_digit()) && value.len() <= 5)
                .ok_or_else(|| format!("{key} takes a whole number"))?;
            if v < spec.low || v > spec.high {
                return Err(format!("{key} {v} is outside {} to {}", spec.low, spec.high));
            }
            Ok(Verb::Config(Some((key.to_string(), v))))
        }
        ["kick"] => Ok(Verb::Kick),
        ["uninstall"] => Ok(Verb::Uninstall),
        ["version"] | ["--version"] => Ok(Verb::Version),
        [] | ["help"] | ["--help"] | ["-h"] => Ok(Verb::Help),
        [v, ..] => Err(format!("unknown command or arguments: {v}")),
    }
}

/// Take `--report PATH` (added by an elevated re-run) off the end of the arguments.
fn split_report(mut args: Vec<String>) -> (Vec<String>, Option<std::path::PathBuf>) {
    let n = args.len();
    if n >= 2 && args[n - 2] == "--report" {
        let p = args.pop().map(std::path::PathBuf::from);
        args.pop();
        return (args, p);
    }
    (args, None)
}

fn main() -> ExitCode {
    let (owned, report) = split_report(std::env::args().skip(1).collect());
    let args: Vec<&str> = owned.iter().map(String::as_str).collect();
    let verb = match parse(&args) {
        Ok(v) => v,
        Err(e) => {
            eprintln!("lidguard: {e}\n{USAGE}");
            return ExitCode::from(64);
        }
    };
    match verb {
        Verb::Version => {
            println!("lidguard {VERSION} (Windows preview)");
            ExitCode::SUCCESS
        }
        Verb::Help => {
            println!("{USAGE}");
            ExitCode::SUCCESS
        }
        Verb::History { json, since } => {
            let files = lidguard_sys::files::Files::standard();
            let now = lidguard_sys::unix_now();
            let from = now.saturating_sub(since);
            let (p, e, bad) = history::select(&files.history_lines(), from);
            if json {
                println!("{}", history::document(&p, &e, bad, from, now));
            } else {
                let span =
                    args.iter().position(|a| *a == "--since").and_then(|i| args.get(i + 1)).copied().unwrap_or("24h");
                print!("{}", history::summary(&p, &e, bad, span));
            }
            ExitCode::SUCCESS
        }
        #[cfg(windows)]
        other => ExitCode::from(windows::run(other, &owned, report)),
        #[cfg(not(windows))]
        _ => {
            let _ = report;
            eprintln!("lidguard: this is the Windows edition; it runs on Windows only");
            ExitCode::from(1)
        }
    }
}

#[cfg(windows)]
mod windows {
    use lidguard_core::protocol::Request;
    use lidguard_sys::PipeError;
    use serde_json::Value;

    use super::Verb;
    use crate::win::{self, Report};

    fn s(v: &Value) -> String {
        match v {
            Value::String(t) => t.clone(),
            Value::Null => "?".into(),
            o => o.to_string(),
        }
    }

    pub fn run(verb: Verb, args: &[String], report: Option<std::path::PathBuf>) -> u8 {
        let mut r = Report::new(report);
        let code = match verb {
            Verb::Install { for_sid } => {
                if !lidguard_sys::is_admin() {
                    let sid = lidguard_sys::current_user_sid().unwrap_or_default();
                    return win::elevate(&["install".into(), "--for-sid".into(), sid]);
                }
                outcome(win::install(for_sid.as_deref(), &mut r), &mut r)
            }
            Verb::Uninstall => {
                if !lidguard_sys::is_admin() {
                    return win::elevate(&["uninstall".into()]);
                }
                outcome(win::uninstall(&mut r), &mut r)
            }
            Verb::On(secs) => send(Request::On(secs), args, &mut r, |v, r| {
                match v["until"].as_u64() {
                    Some(u) => r.say(format!(
                        "on: the laptop keeps running with the lid closed until {} at the latest",
                        lidguard_sys::utc_text(u)
                    )),
                    None => r.say(
                        "on: the laptop keeps running with the lid closed until `lidguard off` or the next restart",
                    ),
                }
                r.say("Never put it in a bag or a closed space while it is on.");
            }),
            Verb::Off => send(Request::Off, args, &mut r, |v, r| r.say(s(&v["message"]))),
            Verb::Kick => send(Request::Kick, args, &mut r, |v, r| status_text(&v["status"], r)),
            Verb::Config(Some((k, val))) => send(Request::Config(k, val), args, &mut r, |v, r| {
                r.say(format!("set {}", s(&v["set"])));
                for n in v["notes"].as_array().into_iter().flatten() {
                    r.say(format!("note: {}", s(n)));
                }
            }),
            Verb::Config(None) => match win::ask(&Request::Status) {
                Ok(v) => {
                    for (k, val) in v["config"].as_object().into_iter().flatten() {
                        r.say(format!("{k}={val}"));
                    }
                    0
                }
                Err(_) => {
                    let text = lidguard_sys::files::Files::standard().read("lidguard.conf").unwrap_or_default();
                    let p = lidguard_core::config::parse(&text);
                    r.say("# the service is not answering; this is the configuration file read directly");
                    for (k, val) in p.config.pairs() {
                        r.say(format!("{k}={val}"));
                    }
                    0
                }
            },
            Verb::Status { json } => status(json, &mut r),
            _ => 64,
        };
        r.finish();
        code
    }

    fn outcome(res: Result<(), String>, r: &mut Report) -> u8 {
        match res {
            Ok(()) => 0,
            Err(e) => {
                r.say(format!("lidguard: {e}"));
                1
            }
        }
    }

    /// Send a request; elevate once if the pipe refuses this account.
    fn send(req: Request, args: &[String], r: &mut Report, ok: impl FnOnce(&Value, &mut Report)) -> u8 {
        match win::ask(&req) {
            Ok(v) if v["ok"] == true => {
                ok(&v, r);
                0
            }
            Ok(v) => {
                let refused = v["refused"].as_str().map(|k| format!(" ({k})")).unwrap_or_default();
                r.say(format!("lidguard: refused{refused}: {}", s(&v["error"])));
                2
            }
            Err(PipeError::Denied) if !lidguard_sys::is_admin() => win::elevate(args),
            Err(PipeError::NotRunning) => {
                r.say(match win::service_state() {
                    None => "lidguard: the guard is not installed; run `lidguard install`",
                    Some(_) => {
                        "lidguard: the guard is installed but not running (see %ProgramData%\\lidguard\\lidguard.log)"
                    }
                });
                1
            }
            Err(e) => {
                r.say(format!("lidguard: {e:?}"));
                1
            }
        }
    }

    fn status(json: bool, r: &mut Report) -> u8 {
        match win::ask(&Request::Status) {
            Ok(v) => {
                if json {
                    r.say(v.to_string());
                } else {
                    status_text(&v, r);
                }
                0
            }
            Err(PipeError::NotRunning) => {
                let installed = win::service_state().is_some();
                if json {
                    r.say(
                        serde_json::json!({ "schema": "lidguard-windows-status/0", "on": false, "guard": { "installed": installed, "running": false } })
                            .to_string(),
                    );
                } else if installed {
                    r.say("lidguard: the guard is installed but not running");
                } else {
                    r.say("lidguard: not installed (run `lidguard install`)");
                }
                if installed {
                    1
                } else {
                    2
                }
            }
            Err(PipeError::Denied) => {
                r.say("lidguard: this account may not ask the guard (lidguard was installed for another account); run it elevated");
                1
            }
            Err(e) => {
                r.say(format!("lidguard: {e:?}"));
                1
            }
        }
    }

    fn status_text(v: &Value, r: &mut Report) {
        let now = v["now"].as_u64().unwrap_or(0);
        if v["on"] == true {
            match v["until"].as_u64() {
                Some(u) => {
                    r.say(format!("on until {} ({} min left)", lidguard_sys::utc_text(u), u.saturating_sub(now) / 60))
                }
                None => r.say("on until `lidguard off` or the next restart"),
            }
        } else {
            r.say("off: closing the lid does what your power plan says");
        }
        r.say(format!("lid action: {}", s(&v["lid_action"])));
        let p = &v["readings"];
        if p.is_object() {
            let age = now.saturating_sub(p["t"].as_u64().unwrap_or(now));
            r.say(format!(
                "heat: {} ({}){}",
                s(&p["heat"]),
                s(&p["heat_why"]),
                if p["heat_live"] == true { "" } else { ", no live thermal zone" }
            ));
            r.say(format!(
                "battery: {} C  charge: {}%  power: {}  lid: {}",
                s(&p["battery_c"]),
                s(&p["charge_pct"]),
                s(&p["power"]),
                s(&p["lid"])
            ));
            let missing: Vec<String> = p["missing"].as_array().into_iter().flatten().map(s).collect();
            if !missing.is_empty() {
                r.say(format!("cannot read: {}", missing.join(" ")));
            }
            r.say(format!("checked {age} s ago by the guard"));
        }
        if let Some(o) = v["last_off"].as_object() {
            r.say(format!(
                "last switch-off: {} at {}{}: {}",
                s(&o["reason"]),
                o["t"].as_u64().map(lidguard_sys::utc_text).unwrap_or_default(),
                if o["trip"] == true { " (a trip)" } else { "" },
                s(&o["detail"])
            ));
        }
        if let Some(o) = v["refused"].as_object() {
            r.say(format!("last refusal: {} ({})", s(&o["detail"]), s(&o["reason"])));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn verbs_and_their_arguments() {
        assert_eq!(parse(&["on"]), Ok(Verb::On(None)));
        assert_eq!(parse(&["on", "1h30m"]), Ok(Verb::On(Some(5400))));
        assert_eq!(parse(&["status", "--json"]), Ok(Verb::Status { json: true }));
        assert_eq!(parse(&["history"]), Ok(Verb::History { json: false, since: 86400 }));
        assert_eq!(parse(&["history", "--since", "7d", "--json"]), Ok(Verb::History { json: true, since: 7 * 86400 }));
        assert_eq!(parse(&["config", "MAX_HOURS", "8"]), Ok(Verb::Config(Some(("MAX_HOURS".into(), 8)))));
        assert_eq!(
            parse(&["install", "--for-sid", "S-1-5-21-1-2-3-1001"]),
            Ok(Verb::Install { for_sid: Some("S-1-5-21-1-2-3-1001".into()) })
        );
        assert_eq!(parse(&["kick"]), Ok(Verb::Kick));
        assert_eq!(parse(&[]), Ok(Verb::Help));
    }

    #[test]
    fn what_is_refused_before_anything_runs() {
        for bad in [
            &["on", "2"][..],
            &["on", "2h", "extra"],
            &["status", "--yaml"],
            &["config", "FAN_CONTROL", "1"],
            &["config", "MAX_HOURS", "99"],
            &["config", "MAX_HOURS", "+8"],
            &["config", "MAX_HOURS"],
            &["fan", "auto"],
            &["history", "--since"],
            &["history", "--since", "2w"],
        ] {
            assert!(parse(bad).is_err(), "{bad:?}");
        }
    }

    #[test]
    fn the_report_path_is_taken_off_the_end() {
        let (a, p) = split_report(vec!["on".into(), "2h".into(), "--report".into(), "C:\\t.txt".into()]);
        assert_eq!(a, vec!["on", "2h"]);
        assert_eq!(p, Some(std::path::PathBuf::from("C:\\t.txt")));
        assert_eq!(split_report(vec!["off".into()]), (vec!["off".to_string()], None));
    }
}
