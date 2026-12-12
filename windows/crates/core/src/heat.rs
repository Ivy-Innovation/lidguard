//! The heat level, built from ACPI thermal zones because Windows has no single thermal pressure level.
//!
//! A zone at or over its passive trip point is Heavy; one within `CRITICAL_MARGIN_C` of its critical trip point is
//! Trapping. The processor's performance limit is the second signal, as `pmset -g therm` is on an Intel Mac: under
//! 100% is Moderate, at or under `SPEED_HEAVY_PCT` is Heavy. The level is the worst of the live zones and the limit.
//!
//! A zone counts only when it is live. Some firmware reports a fixed value that never moves, most often 27.85 C
//! (301.0 K). So a zone is not live when its temperature is implausible, when it sits on a known placeholder value and
//! has never been seen anywhere else, or when it has not moved by a tenth of a degree for `PLACEHOLDER_SECONDS` while
//! the processor was working at some point in that time. A machine with no live zone has no heat reading.

use std::collections::BTreeMap;
use std::ops::RangeInclusive;

use crate::config::Config;
use crate::readings::Zone;
use crate::{celsius, Cc};

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Level {
    Nominal,
    Moderate,
    Heavy,
    Trapping,
}

impl Level {
    pub fn name(self) -> &'static str {
        match self {
            Level::Nominal => "Nominal",
            Level::Moderate => "Moderate",
            Level::Heavy => "Heavy",
            Level::Trapping => "Trapping",
        }
    }
}

/// Temperatures a zone or a trip point can really have: 1 C to 150 C.
pub const PLAUSIBLE_CC: RangeInclusive<Cc> = 100..=15000;
/// Values firmware is known to report as a stand-in: 301.0 K.
pub const KNOWN_PLACEHOLDERS_CC: &[Cc] = &[2785];
/// A zone that moves less than this has not moved: a tenth of a degree.
pub const STILL_CC: Cc = 10;
/// The processor counts as working at or over this utility.
pub const WORKING_CPU_PCT: u32 = 20;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Verdict {
    Live,
    /// Outside 1 C to 150 C.
    Implausible,
    /// On a known placeholder value and never seen moving.
    Placeholder,
    /// Not moved for `PLACEHOLDER_SECONDS` while the processor worked.
    Stuck,
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Anchor {
    cc: Cc,
    since: u64,
    busy_seen: bool,
    moved: bool,
}

/// What the guard remembers about each zone between passes, to tell a live zone from a placeholder.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ZoneWatch {
    anchors: BTreeMap<String, Anchor>,
}

impl ZoneWatch {
    /// Take this pass's zones and say which are live. A zone not in this pass is forgotten.
    pub fn observe(&mut self, now: u64, zones: &[Zone], cpu_busy_pct: Option<u32>, still_for: u64) -> Vec<Verdict> {
        let busy = cpu_busy_pct.is_some_and(|p| p >= WORKING_CPU_PCT);
        self.anchors.retain(|name, _| zones.iter().any(|z| &z.name == name));
        zones
            .iter()
            .map(|z| {
                let a = self.anchors.entry(z.name.clone()).or_insert(Anchor {
                    cc: z.temp_cc,
                    since: now,
                    busy_seen: false,
                    moved: false,
                });
                if (z.temp_cc - a.cc).abs() >= STILL_CC || now < a.since {
                    *a = Anchor { cc: z.temp_cc, since: now, busy_seen: false, moved: true };
                }
                a.busy_seen |= busy;
                if !PLAUSIBLE_CC.contains(&z.temp_cc) {
                    Verdict::Implausible
                } else if !a.moved && KNOWN_PLACEHOLDERS_CC.contains(&z.temp_cc) {
                    Verdict::Placeholder
                } else if a.busy_seen && now - a.since >= still_for {
                    Verdict::Stuck
                } else {
                    Verdict::Live
                }
            })
            .collect()
    }
}

/// The heat this pass: the level, whether any zone is live, and what set the level, in words for a switch-off.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Heat {
    pub level: Option<Level>,
    pub live: bool,
    pub hottest_cc: Option<Cc>,
    pub why: String,
}

fn plausible(t: Option<Cc>) -> Option<Cc> {
    t.filter(|t| PLAUSIBLE_CC.contains(t))
}

/// One live zone's level, and why.
fn zone_level(z: &Zone, cfg: &Config) -> (Level, String) {
    let margin = cfg.critical_margin_c() as Cc * 100;
    if let Some(crit) = plausible(z.critical_cc) {
        if z.temp_cc >= crit - margin {
            return (
                Level::Trapping,
                format!("zone {} at {} C, critical {} C", z.name, celsius(z.temp_cc), celsius(crit)),
            );
        }
    }
    if let Some(passive) = plausible(z.passive_cc) {
        if z.temp_cc >= passive {
            return (
                Level::Heavy,
                format!("zone {} at {} C, passive {} C", z.name, celsius(z.temp_cc), celsius(passive)),
            );
        }
    }
    (Level::Nominal, format!("zone {} at {} C", z.name, celsius(z.temp_cc)))
}

/// The heat level from the zones and their verdicts (in the same order) and the processor's performance limit.
pub fn assess(zones: &[Zone], verdicts: &[Verdict], speed_limit_pct: Option<u32>, cfg: &Config) -> Heat {
    let mut level: Option<Level> = None;
    let mut why = String::new();
    let mut hottest: Option<Cc> = None;
    let mut live = false;
    for (z, v) in zones.iter().zip(verdicts) {
        if *v != Verdict::Live {
            continue;
        }
        live = true;
        hottest = Some(hottest.map_or(z.temp_cc, |h| h.max(z.temp_cc)));
        let (l, w) = zone_level(z, cfg);
        if level.is_none_or(|m| l > m) {
            level = Some(l);
            why = w;
        }
    }
    if let Some(limit) = speed_limit_pct.filter(|p| *p <= 100) {
        let l = if limit <= cfg.speed_heavy_pct() {
            Level::Heavy
        } else if limit < 100 {
            Level::Moderate
        } else {
            Level::Nominal
        };
        if level.is_none_or(|m| l > m) {
            level = Some(l);
            why = format!("the processor held at {limit}% of its speed");
        }
    }
    Heat { level, live, hottest_cc: hottest, why }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cfg() -> Config {
        Config::default()
    }

    #[test]
    fn a_zone_against_its_trip_points() {
        let z = Zone::new("TZ00", 8000).trips(Some(9000), Some(10000));
        assert_eq!(zone_level(&z, &cfg()).0, Level::Nominal);
        let z = Zone::new("TZ00", 9000).trips(Some(9000), Some(10000));
        assert_eq!(zone_level(&z, &cfg()).0, Level::Heavy);
        let z = Zone::new("TZ00", 9500).trips(Some(9000), Some(10000));
        assert_eq!(zone_level(&z, &cfg()), (Level::Trapping, "zone TZ00 at 95.00 C, critical 100.00 C".to_string()));
        // trip points of zero or nonsense are no trip points
        let z = Zone::new("TZ00", 9900).trips(Some(0), Some(-27315));
        assert_eq!(zone_level(&z, &cfg()).0, Level::Nominal);
    }

    #[test]
    fn the_speed_limit_is_the_second_signal() {
        let h = assess(&[], &[], Some(100), &cfg());
        assert_eq!((h.level, h.live), (Some(Level::Nominal), false));
        assert_eq!(assess(&[], &[], Some(80), &cfg()).level, Some(Level::Moderate));
        let h = assess(&[], &[], Some(50), &cfg());
        assert_eq!((h.level, h.why.as_str()), (Some(Level::Heavy), "the processor held at 50% of its speed"));
        assert_eq!(assess(&[], &[], None, &cfg()).level, None);
        assert_eq!(assess(&[], &[], Some(250), &cfg()).level, None, "a limit over 100% is no reading");
    }

    #[test]
    fn the_level_is_the_worst_live_signal() {
        let zones = [
            Zone::new("A", 6000).trips(Some(9000), Some(10000)),
            Zone::new("B", 9200).trips(Some(9000), Some(10000)),
            Zone::new("C", 9900).trips(Some(9000), Some(10000)),
        ];
        let h = assess(&zones, &[Verdict::Live, Verdict::Live, Verdict::Stuck], Some(90), &cfg());
        assert_eq!(h.level, Some(Level::Heavy));
        assert_eq!(h.why, "zone B at 92.00 C, passive 90.00 C");
        assert_eq!(h.hottest_cc, Some(9200), "a stuck zone is not the hottest");
        assert!(h.live);
    }

    #[test]
    fn the_fixed_placeholder_is_not_live_until_it_moves() {
        let mut w = ZoneWatch::default();
        let z = |cc| vec![Zone::new("TZ00", cc)];
        assert_eq!(w.observe(0, &z(2785), Some(5), 600), vec![Verdict::Placeholder]);
        assert_eq!(w.observe(30, &z(2785), Some(90), 600), vec![Verdict::Placeholder]);
        assert_eq!(w.observe(60, &z(2810), Some(90), 600), vec![Verdict::Live]);
        // having moved once, the same value is an ordinary reading
        assert_eq!(w.observe(90, &z(2785), Some(90), 600), vec![Verdict::Live]);
    }

    #[test]
    fn a_zone_still_for_the_window_while_the_processor_works_is_stuck() {
        let mut w = ZoneWatch::default();
        let z = |cc| vec![Zone::new("TZ01", cc)];
        // idle: a still zone is believable
        for t in (0..=900).step_by(30) {
            assert_eq!(w.observe(t, &z(4000 + (t % 60 == 0) as Cc * 5), Some(3), 600), vec![Verdict::Live], "t={t}");
        }
        // busy, but less than the window since the anchor reset
        let mut w = ZoneWatch::default();
        assert_eq!(w.observe(0, &z(4000), Some(80), 600), vec![Verdict::Live]);
        assert_eq!(w.observe(570, &z(4009), Some(80), 600), vec![Verdict::Live]);
        assert_eq!(w.observe(600, &z(4000), Some(10), 600), vec![Verdict::Stuck]);
        // one move of a tenth of a degree makes it live again
        assert_eq!(w.observe(630, &z(4010), Some(80), 600), vec![Verdict::Live]);
    }

    #[test]
    fn implausible_zones_are_not_live_and_forgotten_zones_start_over() {
        let mut w = ZoneWatch::default();
        assert_eq!(w.observe(0, &[Zone::new("X", -27315)], None, 600), vec![Verdict::Implausible]);
        assert_eq!(w.observe(0, &[Zone::new("X", 20000)], None, 600), vec![Verdict::Implausible]);
        w.observe(0, &[Zone::new("A", 4000)], Some(90), 600);
        w.observe(30, &[Zone::new("B", 4000)], Some(90), 600);
        assert!(!w.anchors.contains_key("A"));
        // a clock that went backwards resets the anchor rather than underflowing
        assert_eq!(w.observe(10, &[Zone::new("B", 4000)], Some(90), 600), vec![Verdict::Live]);
    }
}
