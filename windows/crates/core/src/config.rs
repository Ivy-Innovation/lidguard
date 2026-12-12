//! The configuration: `%ProgramData%\lidguard\lidguard.conf`, one `KEY=whole number` per line.
//!
//! The keys and their bounds follow the macOS guard's table wherever the meaning is the same. Windows drops the fan
//! keys (lidguard never writes a fan there) and `HISTORY_POWERMETRICS_OFF`, renames `INTEL_SPEED_HEAVY_PCT` to
//! `SPEED_HEAVY_PCT` (it reads the processor's performance limit on x64 and Arm64 alike), replaces
//! `REQUIRE_IMMEDIATE_LOCK` with `REQUIRE_SIGN_IN`, and adds the keys for thermal zones: `CRITICAL_MARGIN_C`,
//! `PLACEHOLDER_SECONDS`, `LID_RISE_ZONE_SECONDS` and `REQUIRE_HEAT_SENSOR`.
//!
//! The file is parsed, never executed: a line counts only as `KEY=digits` for a known key within that key's bounds.
//! Anything else is named in a note and the default stands. Whether the file may be trusted at all (its owner and its
//! ACL) is the service's check, before it calls [`parse`].

/// One key: its default and its inclusive bounds.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Spec {
    pub key: &'static str,
    pub default: u32,
    pub low: u32,
    pub high: u32,
    pub about: &'static str,
}

const fn spec(key: &'static str, default: u32, low: u32, high: u32, about: &'static str) -> Spec {
    Spec { key, default, low, high, about }
}

/// Every key, in the order `lidguard config` prints them.
pub const SPECS: &[Spec] = &[
    spec("INTERVAL_SECONDS", 30, 10, 60, "seconds between the guard's passes"),
    spec("MAX_HOURS", 12, 1, 24, "the longest `lidguard on DURATION`, in hours"),
    spec("THERMAL_HEAVY_SECONDS", 60, 0, 300, "switch off after the heat level stays Heavy this long"),
    spec("BATTERY_HOT_C", 45, 35, 50, "switch off at once with the battery at or over this"),
    spec("BATTERY_WARM_C", 42, 30, 47, "the warm mark for the battery, below BATTERY_HOT_C"),
    spec("BATTERY_WARM_SECONDS", 90, 0, 600, "switch off after the battery stays at or over the warm mark this long"),
    spec("BATTERY_LOW_PCT", 15, 5, 50, "switch off on battery at or under this charge"),
    spec("LID_RISE_C", 5, 1, 15, "switch off when a closed lid on battery warms this much in its window"),
    spec("LID_RISE_SECONDS", 600, 60, 3600, "the window for a closed lid's rise, read from the battery"),
    spec("LID_RISE_ZONE_SECONDS", 300, 60, 3600, "the same window where a thermal zone stands in for the battery"),
    spec("UNREAD_SECONDS", 60, 30, 300, "switch off after a needed reading is missing this long"),
    spec("SPEED_HEAVY_PCT", 50, 10, 99, "a processor held at or under this share of its speed counts as Heavy"),
    spec("CRITICAL_MARGIN_C", 5, 1, 20, "a zone this close to its critical trip point counts as Trapping"),
    spec(
        "PLACEHOLDER_SECONDS",
        600,
        120,
        3600,
        "a zone that does not move this long while the processor works is unread",
    ),
    spec("REQUIRE_HEAT_SENSOR", 1, 0, 1, "0 lets lidguard on run without a live heat reading, for at most 2 hours"),
    spec("REQUIRE_SIGN_IN", 1, 0, 1, "1 refuses lidguard on for an account with no sign-in password or PIN"),
    spec("NOTIFY", 1, 0, 1, "1 shows a notification at a switch-off"),
    spec("HISTORY", 1, 0, 1, "1 records every pass's readings"),
    spec("HISTORY_DAYS", 7, 1, 30, "days of history to keep"),
    spec("HISTORY_MAX_MB", 8, 1, 64, "the most the history may take on disk"),
];

/// The longest run allowed without a live heat reading (`REQUIRE_HEAT_SENSOR=0`), in seconds. Not configurable.
pub const NO_HEAT_MAX_SECONDS: u64 = 2 * 3600;

pub fn spec_of(key: &str) -> Option<&'static Spec> {
    SPECS.iter().find(|s| s.key == key)
}

/// The values in force.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Config {
    values: Vec<u32>,
}

impl Default for Config {
    fn default() -> Self {
        Config { values: SPECS.iter().map(|s| s.default).collect() }
    }
}

macro_rules! getters {
    ($($name:ident => $key:literal),* $(,)?) => {
        impl Config {
            $(pub fn $name(&self) -> u32 { self.get($key) })*
        }
    };
}

getters! {
    interval_seconds => "INTERVAL_SECONDS",
    max_hours => "MAX_HOURS",
    thermal_heavy_seconds => "THERMAL_HEAVY_SECONDS",
    battery_hot_c => "BATTERY_HOT_C",
    battery_warm_c => "BATTERY_WARM_C",
    battery_warm_seconds => "BATTERY_WARM_SECONDS",
    battery_low_pct => "BATTERY_LOW_PCT",
    lid_rise_c => "LID_RISE_C",
    lid_rise_seconds => "LID_RISE_SECONDS",
    lid_rise_zone_seconds => "LID_RISE_ZONE_SECONDS",
    unread_seconds => "UNREAD_SECONDS",
    speed_heavy_pct => "SPEED_HEAVY_PCT",
    critical_margin_c => "CRITICAL_MARGIN_C",
    placeholder_seconds => "PLACEHOLDER_SECONDS",
    require_heat_sensor => "REQUIRE_HEAT_SENSOR",
    require_sign_in => "REQUIRE_SIGN_IN",
    notify => "NOTIFY",
    history => "HISTORY",
    history_days => "HISTORY_DAYS",
    history_max_mb => "HISTORY_MAX_MB",
}

impl Config {
    /// The value of KEY. Panics on a key that is not in [`SPECS`]: every caller names a key from the table.
    pub fn get(&self, key: &str) -> u32 {
        let i = SPECS.iter().position(|s| s.key == key).unwrap_or_else(|| panic!("no config key {key}"));
        self.values[i]
    }

    /// Set KEY to VALUE when both are valid; the reason as a note otherwise.
    pub fn set(&mut self, key: &str, value: u32) -> Result<(), String> {
        let Some(i) = SPECS.iter().position(|s| s.key == key) else {
            return Err(format!("{key} is not a setting"));
        };
        let s = SPECS[i];
        if value < s.low || value > s.high {
            return Err(format!("{key} {value} is outside {} to {}", s.low, s.high));
        }
        self.values[i] = value;
        Ok(())
    }

    /// The pairs in force, in table order, for `lidguard config`.
    pub fn pairs(&self) -> impl Iterator<Item = (&'static str, u32)> + '_ {
        SPECS.iter().zip(self.values.iter()).map(|(s, v)| (s.key, *v))
    }
}

/// A parsed file: the values in force and a note for each line that was not taken.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Parsed {
    pub config: Config,
    pub notes: Vec<String>,
}

/// Parse the file's text. Never fails: what is not understood is noted and the default stands.
pub fn parse(text: &str) -> Parsed {
    let mut config = Config::default();
    let mut notes = Vec::new();
    for (i, raw) in text.split('\n').enumerate() {
        let n = i + 1;
        let line = raw.trim_end_matches('\r').trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let Some((key, value)) = line.split_once('=') else {
            notes.push(format!("line {n} is not KEY=value; ignored"));
            continue;
        };
        let key = key.trim_end();
        let value = value.trim_start();
        let Some(s) = spec_of(key) else {
            notes.push(format!("line {n}: unknown key; ignored"));
            continue;
        };
        if value.is_empty() || value.len() > 12 || !value.bytes().all(|b| b.is_ascii_digit()) {
            notes.push(format!("line {n}: {key} is not a whole number; the default {} is used", s.default));
            continue;
        }
        let v: u64 = value.parse().unwrap_or(u64::MAX);
        if v < s.low as u64 || v > s.high as u64 {
            notes.push(format!(
                "line {n}: {key} {v} is outside {} to {}; the default {} is used",
                s.low, s.high, s.default
            ));
            continue;
        }
        config.set(key, v as u32).expect("checked against the spec");
    }
    if config.battery_warm_c() >= config.battery_hot_c() {
        notes.push("BATTERY_WARM_C is not below BATTERY_HOT_C; both defaults are used".to_string());
        let d = Config::default();
        config.set("BATTERY_WARM_C", d.battery_warm_c()).unwrap();
        config.set("BATTERY_HOT_C", d.battery_hot_c()).unwrap();
    }
    Parsed { config, notes }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn defaults_match_the_macos_guard_where_the_key_is_shared() {
        let c = Config::default();
        assert_eq!(c.interval_seconds(), 30);
        assert_eq!(c.max_hours(), 12);
        assert_eq!(c.thermal_heavy_seconds(), 60);
        assert_eq!(c.battery_hot_c(), 45);
        assert_eq!(c.battery_warm_c(), 42);
        assert_eq!(c.battery_warm_seconds(), 90);
        assert_eq!(c.battery_low_pct(), 15);
        assert_eq!(c.lid_rise_c(), 5);
        assert_eq!(c.lid_rise_seconds(), 600);
        assert_eq!(c.unread_seconds(), 60);
        assert_eq!(c.speed_heavy_pct(), 50);
        assert_eq!(c.require_heat_sensor(), 1);
    }

    #[test]
    fn every_default_is_inside_its_bounds_and_keys_are_unique() {
        for s in SPECS {
            assert!(s.low <= s.default && s.default <= s.high, "{}", s.key);
            assert_eq!(SPECS.iter().filter(|t| t.key == s.key).count(), 1, "{}", s.key);
        }
    }

    #[test]
    fn a_good_file_is_read() {
        let p = parse("# comment\n\nBATTERY_HOT_C=43\r\n  MAX_HOURS = 8  \nREQUIRE_HEAT_SENSOR=0\n");
        assert!(p.notes.is_empty(), "{:?}", p.notes);
        assert_eq!(p.config.battery_hot_c(), 43);
        assert_eq!(p.config.max_hours(), 8);
        assert_eq!(p.config.require_heat_sensor(), 0);
    }

    #[test]
    fn bad_lines_are_noted_and_the_default_stands() {
        let p =
            parse("nonsense\nNOPE=1\nMAX_HOURS=abc\nMAX_HOURS=99\nINTERVAL_SECONDS=-5\nBATTERY_LOW_PCT=\nNOTIFY=0x1\n");
        assert_eq!(p.config, Config::default());
        assert_eq!(
            p.notes,
            vec![
                "line 1 is not KEY=value; ignored",
                "line 2: unknown key; ignored",
                "line 3: MAX_HOURS is not a whole number; the default 12 is used",
                "line 4: MAX_HOURS 99 is outside 1 to 24; the default 12 is used",
                "line 5: INTERVAL_SECONDS is not a whole number; the default 30 is used",
                "line 6: BATTERY_LOW_PCT is not a whole number; the default 15 is used",
                "line 7: NOTIFY is not a whole number; the default 1 is used",
            ]
        );
    }

    #[test]
    fn a_huge_number_is_out_of_range_not_a_wrap() {
        let p = parse("MAX_HOURS=999999999999\nMAX_HOURS=9999999999999\n");
        assert_eq!(p.config.max_hours(), 12);
        assert_eq!(p.notes.len(), 2);
    }

    #[test]
    fn a_warm_mark_not_below_the_hot_mark_resets_both() {
        let p = parse("BATTERY_WARM_C=44\nBATTERY_HOT_C=44\n");
        assert_eq!(p.config.battery_warm_c(), 42);
        assert_eq!(p.config.battery_hot_c(), 45);
        assert_eq!(p.notes, vec!["BATTERY_WARM_C is not below BATTERY_HOT_C; both defaults are used"]);
    }

    #[test]
    fn the_fan_keys_do_not_exist_on_windows() {
        assert!(spec_of("FAN_CONTROL").is_none());
        assert!(spec_of("FAN_HOLD_MINUTES").is_none());
        let p = parse("FAN_CONTROL=1\n");
        assert_eq!(p.notes, vec!["line 1: unknown key; ignored"]);
    }

    #[test]
    fn set_checks_the_key_and_the_range() {
        let mut c = Config::default();
        assert!(c.set("MAX_HOURS", 25).is_err());
        assert!(c.set("NOPE", 1).is_err());
        assert!(c.set("MAX_HOURS", 24).is_ok());
        assert_eq!(c.max_hours(), 24);
        assert_eq!(c.pairs().count(), SPECS.len());
    }
}
