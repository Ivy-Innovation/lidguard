//! lidguard: the command, with the macOS command's verbs and grammar.
//!
//! The verbs are parsed and checked here; the ones that act reach the service over a named pipe open only to the
//! installing user, with a fixed list of verbs and no free arguments. Until the service is built they say so and change
//! nothing.

use std::process::ExitCode;

use lidguard_core::config::{self, Config};
use lidguard_core::duration;

const VERSION: &str = env!("CARGO_PKG_VERSION");

const USAGE: &str = "\
usage: lidguard install            the service and the reset task (one UAC prompt)
       lidguard on [DURATION]       keep running with the lid closed: 90m, 2h, 1h30m, or until `lidguard off`
       lidguard off                 back to normal: closing the lid does what your power plan says
       lidguard status [--json]     the mode, the guard and its latest readings
       lidguard config [KEY VALUE]  the settings in force, or set one
       lidguard history [--json]    the readings the guard recorded
       lidguard uninstall           switch off and remove the service
       lidguard version";

/// A verb, checked.
#[derive(Debug, PartialEq, Eq)]
enum Verb {
    Install,
    On(Option<u64>),
    Off,
    Status { json: bool },
    Config(Option<(String, u32)>),
    History { json: bool },
    Uninstall,
    Version,
    Help,
}

impl Verb {
    fn name(&self) -> &'static str {
        match self {
            Verb::Install => "install",
            Verb::On(_) => "on",
            Verb::Off => "off",
            Verb::Status { .. } => "status",
            Verb::Config(_) => "config",
            Verb::History { .. } => "history",
            Verb::Uninstall => "uninstall",
            Verb::Version => "version",
            Verb::Help => "help",
        }
    }
}

/// Parse the arguments, or say what is wrong with them.
fn parse(args: &[&str]) -> Result<Verb, String> {
    let json = |rest: &[&str], v: &str| match rest {
        [] => Ok(false),
        ["--json"] => Ok(true),
        _ => Err(format!("{v} takes only --json")),
    };
    match args {
        ["install"] => Ok(Verb::Install),
        ["on"] => Ok(Verb::On(None)),
        ["on", d] => duration::parse(d)
            .map(|s| Verb::On(Some(s)))
            .ok_or_else(|| format!("'{d}' is not a duration (90m, 2h, 1h30m)")),
        ["off"] => Ok(Verb::Off),
        ["status", rest @ ..] => json(rest, "status").map(|json| Verb::Status { json }),
        ["history", rest @ ..] => json(rest, "history").map(|json| Verb::History { json }),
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
        ["uninstall"] => Ok(Verb::Uninstall),
        ["version"] | ["--version"] => Ok(Verb::Version),
        [] | ["help"] | ["--help"] | ["-h"] => Ok(Verb::Help),
        [v, ..] => Err(format!("unknown command or arguments: {v}")),
    }
}

fn main() -> ExitCode {
    let owned: Vec<String> = std::env::args().skip(1).collect();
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
            println!("lidguard {VERSION} (Windows, in development)");
            ExitCode::SUCCESS
        }
        Verb::Help => {
            println!("{USAGE}");
            ExitCode::SUCCESS
        }
        Verb::Config(None) => {
            println!("# the defaults; the service's own configuration is not read yet");
            for (k, v) in Config::default().pairs() {
                println!("{k}={v}");
            }
            ExitCode::SUCCESS
        }
        other => {
            eprintln!(
                "lidguard: this Windows build is in development and has no service yet, so `lidguard {}` changed nothing.",
                other.name()
            );
            ExitCode::from(1)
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
        assert_eq!(parse(&["history"]), Ok(Verb::History { json: false }));
        assert_eq!(parse(&["config", "MAX_HOURS", "8"]), Ok(Verb::Config(Some(("MAX_HOURS".into(), 8)))));
        assert_eq!(parse(&[]), Ok(Verb::Help));
    }

    #[test]
    fn what_is_refused_before_anything_runs() {
        assert!(parse(&["on", "2"]).is_err());
        assert!(parse(&["on", "2h", "extra"]).is_err());
        assert!(parse(&["status", "--yaml"]).is_err());
        assert!(parse(&["config", "FAN_CONTROL", "1"]).is_err());
        assert!(parse(&["config", "MAX_HOURS", "99"]).is_err());
        assert!(parse(&["config", "MAX_HOURS", "+8"]).is_err());
        assert!(parse(&["config", "MAX_HOURS"]).is_err());
        assert!(parse(&["fan", "auto"]).is_err());
        assert!(parse(&["install", "--passwordless"]).is_err());
    }
}
