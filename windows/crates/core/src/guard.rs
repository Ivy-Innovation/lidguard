//! The guard: one pass, switching on and switching off, as decisions. The service carries them out.
//!
//! Lid-closed running on Windows is the active power plan's lid action set to "do nothing" for mains and battery, plus
//! a system-required power request so idle sleep does not take the machine instead. Switching on saves the user's lid
//! actions first; every way out puts them back and releases the request, as `disablesleep 0` does on the Mac.
//!
//! While on, each pass takes the readings and switches off on the first rule that trips, in the macOS guard's order:
//!
//! | Order | Rule | Trips when (defaults) |
//! | --- | --- | --- |
//! | 1 | `thermal-critical` | A live zone is within 5 C of its critical trip point (the level is Trapping). At once. |
//! | 2 | `battery-hot` | The battery is at or over 45 C. At once. Skipped where the battery reports no temperature. |
//! | 3 | `battery-low` | On battery at or under 15%. |
//! | 4 | `thermal-heavy` | The level has been Heavy for 60 s: a zone at or over its passive trip point, or the processor held at or under half its speed. |
//! | 5 | `battery-warm` | The battery has been at or over 42 C for 90 s. Skipped as rule 2 is. |
//! | 6 | `lid-warming` | Lid closed on battery, warming 5 C from the lowest reading in the window: the battery over 10 minutes where it reports a temperature, the hottest live zone over 5 minutes otherwise. |
//! | 7 | `unread` | A reading the rules need has been missing for 60 s, a zone that stopped moving included. |
//! | 8 | `timer` | The time given to `lidguard on` has run out. |
//!
//! A switch-off by a rule with the lid closed hibernates the machine (sleep where hibernation is off): hibernation draws
//! nothing and Modern Standby's maintenance cannot wake it in a bag.

use crate::config::{Config, NO_HEAT_MAX_SECONDS};
use crate::heat::{self, Heat, Level, ZoneWatch};
use crate::readings::{Lid, LidActions, Power, Readings};
use crate::state::{Load, Mode, RiseFrom, State, SAMPLES_MAX};
use crate::{celsius, Cc};

/// Why lid-closed running ended. The first seven are trips: the guard's safety rules.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OffReason {
    ThermalCritical,
    BatteryHot,
    BatteryLow,
    ThermalHeavy,
    BatteryWarm,
    LidWarming,
    Unread,
    Timer,
    Asked,
    External,
    Restart,
    Corrupt,
}

impl OffReason {
    /// The reason as the macOS contract names it (`last_off.reason`, history `off` events).
    pub fn key(self) -> &'static str {
        match self {
            OffReason::ThermalCritical => "thermal-critical",
            OffReason::BatteryHot => "battery-hot",
            OffReason::BatteryLow => "battery-low",
            OffReason::ThermalHeavy => "thermal-heavy",
            OffReason::BatteryWarm => "battery-warm",
            OffReason::LidWarming => "lid-warming",
            OffReason::Unread => "unread",
            OffReason::Timer => "timer",
            OffReason::Asked => "asked",
            OffReason::External => "external",
            OffReason::Restart => "restart",
            OffReason::Corrupt => "corrupt",
        }
    }

    pub fn is_trip(self) -> bool {
        matches!(
            self,
            OffReason::ThermalCritical
                | OffReason::BatteryHot
                | OffReason::BatteryLow
                | OffReason::ThermalHeavy
                | OffReason::BatteryWarm
                | OffReason::LidWarming
                | OffReason::Unread
        )
    }
}

/// What the service does, in order. Every lid-action write is read back.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Action {
    /// Keep these as the user's lid actions, to put back later. Only ever asked when none are kept.
    SaveLidActions(LidActions),
    /// Write these lid actions to the active scheme and read them back. When switching on, a read-back that does not
    /// match means the service undoes the switch-on (the macOS guard's "pmset did not take disablesleep 1").
    SetLidActions(LidActions),
    /// Write these lid actions and read them back; only when they read back, forget the kept copy. Otherwise the kept
    /// copy stays and the next pass tries again.
    RestoreLidActions(LidActions),
    /// Forget the kept copy: nothing needs writing.
    ForgetSavedLidActions,
    /// Hold the system-required power request (idempotent).
    HoldPowerRequest,
    ReleasePowerRequest,
    /// Lock the signed-in session: the lid has just closed while on.
    LockSession,
    /// Hibernate now, or sleep where hibernation is off.
    Hibernate,
    /// A notification to the signed-in user (the tray app shows it).
    Notify(String),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Off {
    pub reason: OffReason,
    pub detail: String,
}

/// What to do with the state file.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub enum Persist {
    #[default]
    Unchanged,
    Save(State),
    Remove,
}

/// A refusal to switch on, keyed as the macOS guard keys them (`unread`, `thermal-heavy`, `too-long` ...).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Refusal {
    pub key: &'static str,
    pub detail: String,
}

/// The result of a pass, a switch-on or a switch-off.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Outcome {
    pub persist: Persist,
    pub actions: Vec<Action>,
    pub off: Option<Off>,
    /// Lines for the log, without time stamps.
    pub log: Vec<String>,
    /// The readings read into the guard's terms, for the history and `status`.
    pub assessment: Option<Assessment>,
}

/// What a pass needs besides the state.
#[derive(Clone, Copy, Debug)]
pub struct Inputs<'a> {
    pub now: u64,
    /// This boot, as the service names it (from the boot time); `None` when unreadable.
    pub boot: Option<&'a str>,
    pub readings: &'a Readings,
    /// The user's lid actions kept at switch-on and not yet put back.
    pub saved: Option<LidActions>,
    pub config: &'a Config,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ArmRequest {
    /// Seconds, 60 to `MAX_HOURS` hours.
    For(u64),
    /// Until `lidguard off` or the next restart.
    Indefinite,
}

/// The readings in the guard's terms.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Assessment {
    pub heat: Heat,
    pub laptop: bool,
    /// The readings the rules need that this pass could not take, in the order named.
    pub missing: Vec<&'static str>,
}

/// What the guard remembers across passes. The service keeps `laptop` and `battery_temp_known` on disk, as the macOS
/// guard keeps its laptop mark: a laptop whose battery stops answering is not taken for a desktop, and a battery that
/// once reported its temperature and stops is a missing reading, not a battery without one.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Guard {
    pub laptop: bool,
    pub battery_temp_known: bool,
    pub zones: ZoneWatch,
}

impl Guard {
    /// Read the pass into the guard's terms, and remember what is to be remembered. `excuse_heat` leaves a missing
    /// heat reading out of `missing` (a run switched on with `REQUIRE_HEAT_SENSOR=0`).
    fn observe(&mut self, inp: &Inputs, excuse_heat: bool) -> Assessment {
        let r = inp.readings;
        let cfg = inp.config;
        let verdicts = self.zones.observe(inp.now, &r.zones, r.cpu_busy_pct, cfg.placeholder_seconds() as u64);
        let heat = heat::assess(&r.zones, &verdicts, r.speed_limit_pct, cfg);
        if r.has_battery || r.lid.is_some() {
            self.laptop = true;
        }
        if r.battery_cc.is_some() {
            self.battery_temp_known = true;
        }
        let mut missing = Vec::new();
        if !heat.live && !excuse_heat {
            missing.push("heat");
        }
        if r.lid_actions.is_none() {
            missing.push("lid-action");
        }
        if r.power.is_none() {
            missing.push("power-source");
        }
        if self.laptop {
            if self.battery_temp_known && r.battery_cc.is_none() {
                missing.push("battery-temperature");
            }
            if r.lid.is_none() {
                missing.push("lid");
            }
            if r.power == Some(Power::Battery) && r.charge_pct.is_none() {
                missing.push("charge");
            }
        }
        Assessment { heat, laptop: self.laptop, missing }
    }

    /// One pass: what the loop runs every `INTERVAL_SECONDS`.
    pub fn tick(&mut self, load: Load, inp: &Inputs) -> Outcome {
        let mut out = Outcome::default();
        let state = match load {
            Load::Armed(s) => s,
            Load::Off => return self.off_pass(inp, out),
            Load::Corrupt => {
                out.log.push("the state file is unreadable or corrupt; lid-closed running counts as off".into());
                out.persist = Persist::Remove;
                out.off =
                    Some(Off { reason: OffReason::Corrupt, detail: "the state file was unreadable or corrupt".into() });
                return self.off_pass(inp, out);
            }
            Load::Rebooted => {
                out.log.push(
                    "Windows restarted since lid-closed running was switched on until further notice; that mode ends at a restart"
                        .into(),
                );
                out.persist = Persist::Remove;
                out.off = Some(Off {
                    reason: OffReason::Restart,
                    detail: "Windows restarted; lid-closed running until further notice ends at a restart".into(),
                });
                return self.off_pass(inp, out);
            }
        };
        self.on_pass(state, inp, out)
    }

    /// A pass while off: release any power request (a no-op when none is held, and the service may still hold one if
    /// the state went missing under it), take the readings (the history and the zone watch want them), and put back
    /// lid actions that lidguard left at "do nothing" (a crash, a power cut, a failed read-back).
    fn off_pass(&mut self, inp: &Inputs, mut out: Outcome) -> Outcome {
        out.actions.push(Action::ReleasePowerRequest);
        let a = self.observe(inp, false);
        out.assessment = Some(a);
        let Some(saved) = inp.saved else { return out };
        match inp.readings.lid_actions {
            Some(current) if saved.restore_onto(current) == current => out.actions.push(Action::ForgetSavedLidActions),
            current => {
                let target = current.map_or(saved, |c| saved.restore_onto(c));
                out.log.push(format!(
                    "RESET: the lid action was left at do nothing with lid-closed running off (a restart, a crash or a failed write); putting back {}",
                    target.words()
                ));
                out.actions.push(Action::RestoreLidActions(target));
                if out.off.is_none() && inp.config.notify() == 1 {
                    out.actions.push(Action::Notify(
                        "The lid was still set to do nothing with lidguard off. It is set back.".into(),
                    ));
                }
            }
        }
        out
    }

    fn on_pass(&mut self, mut s: State, inp: &Inputs, mut out: Outcome) -> Outcome {
        let a = self.observe(inp, s.no_heat);
        let r = inp.readings;
        let now = inp.now;
        let cfg = inp.config;

        // Something else changed the lid action: end the mode rather than fight it.
        if let Some(current) = r.lid_actions {
            if !current.is_running() {
                let detail = format!("the lid action was changed outside lidguard ({})", current.words());
                out.log.push(format!("{detail}; lid-closed running is off"));
                let saved = inp.saved.unwrap_or(LidActions::WINDOWS_DEFAULT);
                let target = saved.restore_onto(current);
                out.actions.push(if target == current {
                    Action::ForgetSavedLidActions
                } else {
                    Action::RestoreLidActions(target)
                });
                out.actions.push(Action::ReleasePowerRequest);
                out.persist = Persist::Remove;
                out.off = Some(Off { reason: OffReason::External, detail });
                out.assessment = Some(a);
                return out;
            }
        }

        update_windows(&mut s, &a, r, cfg, now);
        out.log.push(format!("pass: {}", pass_words(&a, r, &s, now)));
        if let Some((reason, detail)) = check_rules(&s, &a, r, cfg, now) {
            out.assessment = Some(a);
            return self.switch_off(reason, detail, inp, out);
        }
        out.actions.push(Action::HoldPowerRequest);
        match r.lid {
            Some(Lid::Closed) if !s.closure_done => {
                out.actions.push(Action::LockSession);
                s.closure_done = true;
                out.log.push("lid closed: the session is locked".into());
            }
            Some(Lid::Open) => s.closure_done = false,
            _ => {}
        }
        out.persist = Persist::Save(s);
        out.assessment = Some(a);
        out
    }

    /// Switch off for a rule: put the lid actions back, release the request, tell the user, and hibernate when the lid
    /// is closed.
    fn switch_off(&mut self, reason: OffReason, detail: String, inp: &Inputs, mut out: Outcome) -> Outcome {
        out.persist = Persist::Remove;
        out.actions.push(restore_action(inp, &mut out.log));
        out.actions.push(Action::ReleasePowerRequest);
        out.log.push(format!("OFF ({}): {detail}", reason.key()));
        if inp.config.notify() == 1 {
            out.actions.push(Action::Notify(format!("Lid-closed running switched off: {detail}")));
        }
        if inp.readings.lid == Some(Lid::Closed) {
            out.actions.push(Action::Hibernate);
        }
        out.off = Some(Off { reason, detail });
        out
    }

    /// `lidguard on`: refuse on these readings, or switch on. Re-arming while on replaces the mode and keeps the lid
    /// actions saved the first time, never lidguard's own "do nothing".
    pub fn arm(&mut self, req: ArmRequest, inp: &Inputs) -> Result<Outcome, Refusal> {
        let cfg = inp.config;
        let max = cfg.max_hours() as u64 * 3600;
        if let ArmRequest::For(secs) = req {
            if !(60..=max).contains(&secs) {
                return Err(Refusal {
                    key: "too-long",
                    detail: format!("duration {secs} s is outside 60 s to {} h", cfg.max_hours()),
                });
            }
        }
        let may_run_without_heat = cfg.require_heat_sensor() == 0;
        let a = self.observe(inp, may_run_without_heat);
        if let Some(block) = arm_block(&a, inp.readings, cfg) {
            return Err(block);
        }
        let no_heat = !a.heat.live;
        if no_heat {
            let over = match req {
                ArmRequest::Indefinite => true,
                ArmRequest::For(secs) => secs > NO_HEAT_MAX_SECONDS,
            };
            if over {
                return Err(Refusal {
                    key: "no-heat-cap",
                    detail: "with no live heat reading, lidguard runs for at most 2 hours (REQUIRE_HEAT_SENSOR=0)"
                        .into(),
                });
            }
        }
        let mode = match req {
            ArmRequest::For(secs) => Mode::Timed { deadline: inp.now + secs },
            ArmRequest::Indefinite => match inp.boot.filter(|b| !b.is_empty()) {
                Some(b) => Mode::Indefinite { boot: b.to_string() },
                None => {
                    return Err(Refusal {
                        key: "boot-unreadable",
                        detail: "the boot time is unreadable, so an open-ended mode could outlive a restart".into(),
                    })
                }
            },
        };
        let current = inp.readings.lid_actions.expect("arm_block refuses an unreadable lid action");
        let mut out = Outcome::default();
        if inp.saved.is_none() {
            out.actions.push(Action::SaveLidActions(current));
        }
        out.actions.push(Action::SetLidActions(LidActions::RUNNING));
        out.actions.push(Action::HoldPowerRequest);
        out.log.push(match &mode {
            Mode::Timed { deadline } => format!("ON: until {deadline} ({} min)", (deadline - inp.now) / 60),
            Mode::Indefinite { .. } => "ON: until switched off or the next restart".into(),
        });
        if no_heat {
            out.log.push(
                "ON without a live heat reading (REQUIRE_HEAT_SENSOR=0): the battery rules and the timer only".into(),
            );
        }
        out.persist = Persist::Save(State::new(mode, inp.now, no_heat));
        out.assessment = Some(a);
        Ok(out)
    }

    /// `lidguard off`. `was_on` is whether a state file was there, valid or not.
    pub fn disarm(&mut self, was_on: bool, inp: &Inputs) -> Outcome {
        let mut out = Outcome { persist: Persist::Remove, ..Outcome::default() };
        if inp.saved.is_some() {
            out.actions.push(restore_action(inp, &mut out.log));
        }
        out.actions.push(Action::ReleasePowerRequest);
        out.log.push("OFF (asked): switched off by the user".into());
        if was_on {
            out.off = Some(Off { reason: OffReason::Asked, detail: "switched off by the user".into() });
        }
        out
    }
}

/// Put the saved lid actions back onto the sides still at "do nothing"; Windows' default where none were saved.
fn restore_action(inp: &Inputs, log: &mut Vec<String>) -> Action {
    let saved = inp.saved.unwrap_or_else(|| {
        log.push("ERROR: the saved lid actions are missing; putting back Windows' default (sleep)".into());
        LidActions::WINDOWS_DEFAULT
    });
    match inp.readings.lid_actions {
        Some(current) if saved.restore_onto(current) == current => Action::ForgetSavedLidActions,
        Some(current) => Action::RestoreLidActions(saved.restore_onto(current)),
        None => Action::RestoreLidActions(saved),
    }
}

/// The temperature the closed-lid rule watches: the battery's where it reports one, else the hottest live zone.
fn rise_reading(a: &Assessment, r: &Readings) -> Option<(RiseFrom, Cc)> {
    match r.battery_cc {
        Some(cc) => Some((RiseFrom::Battery, cc)),
        None => a.heat.hottest_cc.map(|cc| (RiseFrom::Zone, cc)),
    }
}

fn rise_window(from: RiseFrom, cfg: &Config) -> u64 {
    match from {
        RiseFrom::Battery => cfg.lid_rise_seconds() as u64,
        RiseFrom::Zone => cfg.lid_rise_zone_seconds() as u64,
    }
}

/// Update the rules' windows from this pass's readings.
fn update_windows(s: &mut State, a: &Assessment, r: &Readings, cfg: &Config, now: u64) {
    let since = |w: Option<u64>, holds: bool| if holds { Some(w.unwrap_or(now)) } else { None };
    s.heavy_since = since(s.heavy_since, a.heat.level == Some(Level::Heavy));
    let warm = r.battery_cc.is_some_and(|cc| cc >= cfg.battery_warm_c() as Cc * 100);
    s.warm_since = since(s.warm_since, warm);
    s.unread_since = since(s.unread_since, !a.missing.is_empty());

    let closed_on_battery = r.lid == Some(Lid::Closed) && r.power == Some(Power::Battery);
    match rise_reading(a, r).filter(|_| closed_on_battery) {
        Some((from, cc)) if cc >= 0 => {
            if s.rise_from != Some(from) {
                s.samples.clear();
                s.rise_from = Some(from);
            }
            let win = rise_window(from, cfg);
            s.samples.retain(|(t, _)| *t <= now && now - t <= win);
            s.samples.push((now, cc));
            if s.samples.len() > SAMPLES_MAX {
                s.samples.drain(..s.samples.len() - SAMPLES_MAX);
            }
        }
        _ => {
            s.samples.clear();
            s.rise_from = None;
        }
    }
}

/// The rise over the window: the latest sample less the lowest (the earliest of equal lows), and the seconds between.
pub fn lid_rise(samples: &[(u64, Cc)]) -> (Cc, u64) {
    if samples.len() < 2 {
        return (0, 0);
    }
    let (mut low, mut at) = (samples[0].1, samples[0].0);
    for &(t, cc) in &samples[1..] {
        if cc < low {
            low = cc;
            at = t;
        }
    }
    let (t, last) = *samples.last().unwrap();
    (last - low, t.saturating_sub(at))
}

/// The first rule that trips, in order.
fn check_rules(s: &State, a: &Assessment, r: &Readings, cfg: &Config, now: u64) -> Option<(OffReason, String)> {
    if a.heat.level == Some(Level::Trapping) {
        return Some((OffReason::ThermalCritical, format!("heat level Trapping ({})", a.heat.why)));
    }
    if let Some(cc) = r.battery_cc.filter(|cc| *cc >= cfg.battery_hot_c() as Cc * 100) {
        return Some((
            OffReason::BatteryHot,
            format!("battery at {} C (limit {} C)", celsius(cc), cfg.battery_hot_c()),
        ));
    }
    if r.power == Some(Power::Battery) {
        if let Some(pct) = r.charge_pct.filter(|p| *p <= cfg.battery_low_pct()) {
            return Some((
                OffReason::BatteryLow,
                format!("charge at {pct}% on battery (floor {}%)", cfg.battery_low_pct()),
            ));
        }
    }
    if let Some(t) = s.heavy_since.filter(|t| now.saturating_sub(*t) >= cfg.thermal_heavy_seconds() as u64) {
        return Some((
            OffReason::ThermalHeavy,
            format!("heat level Heavy for {} s ({})", now.saturating_sub(t), a.heat.why),
        ));
    }
    if let Some(t) = s.warm_since.filter(|t| now.saturating_sub(*t) >= cfg.battery_warm_seconds() as u64) {
        return Some((
            OffReason::BatteryWarm,
            format!("battery at or over {} C for {} s", cfg.battery_warm_c(), now.saturating_sub(t)),
        ));
    }
    let (rise, over) = lid_rise(&s.samples);
    if rise >= cfg.lid_rise_c() as Cc * 100 {
        let what = if s.rise_from == Some(RiseFrom::Zone) { "the thermal zone" } else { "the battery" };
        return Some((
            OffReason::LidWarming,
            format!("lid closed on battery and {what} warmed {} C in {} min (in a bag?)", celsius(rise), over / 60),
        ));
    }
    if let Some(t) = s.unread_since.filter(|t| now.saturating_sub(*t) >= cfg.unread_seconds() as u64) {
        return Some((
            OffReason::Unread,
            format!("could not read {} for {} s", a.missing.join(" "), now.saturating_sub(t)),
        ));
    }
    if let Mode::Timed { deadline } = s.mode {
        if now >= deadline {
            return Some((OffReason::Timer, "the timer ran out".into()));
        }
    }
    None
}

/// Why switching on is refused on these readings. A windowed rule whose condition holds now refuses too, so switching
/// on is never one window away from switching off.
fn arm_block(a: &Assessment, r: &Readings, cfg: &Config) -> Option<Refusal> {
    let refuse = |key, detail| Some(Refusal { key, detail });
    if !a.missing.is_empty() {
        return refuse("unread", format!("cannot read: {}", a.missing.join(" ")));
    }
    match a.heat.level {
        Some(Level::Trapping) => {
            return refuse("thermal-critical", format!("the heat level is Trapping ({})", a.heat.why))
        }
        Some(Level::Heavy) => return refuse("thermal-heavy", format!("the heat level is Heavy ({})", a.heat.why)),
        _ => {}
    }
    if let Some(cc) = r.battery_cc.filter(|cc| *cc >= cfg.battery_warm_c() as Cc * 100) {
        return refuse(
            "battery-warm",
            format!("the battery is at {} C (warm mark {} C)", celsius(cc), cfg.battery_warm_c()),
        );
    }
    if r.power == Some(Power::Battery) {
        if let Some(pct) = r.charge_pct.filter(|p| *p <= cfg.battery_low_pct()) {
            return refuse(
                "battery-low",
                format!("the charge is {pct}% on battery (floor {}%)", cfg.battery_low_pct()),
            );
        }
    }
    None
}

fn pass_words(a: &Assessment, r: &Readings, s: &State, now: u64) -> String {
    let heat = match a.heat.level {
        Some(l) if a.heat.live => format!("{} ({})", l.name(), a.heat.why),
        Some(l) => format!("{} ({}; no live zone)", l.name(), a.heat.why),
        None => "?".into(),
    };
    let na = |laptop: bool, v: Option<String>| if laptop { v.unwrap_or_else(|| "?".into()) } else { "n/a".into() };
    let battery = na(a.laptop, r.battery_cc.map(|cc| format!("{} C", celsius(cc))));
    let charge = na(a.laptop, r.charge_pct.map(|p| format!("{p}%")));
    let lid = na(a.laptop, r.lid.map(|l| if l == Lid::Closed { "closed".into() } else { "open".into() }));
    let power = match r.power {
        Some(Power::Mains) => "mains",
        Some(Power::Battery) => "battery",
        None => "?",
    };
    let mode = match s.mode {
        Mode::Timed { deadline } => format!("timed, {} s left", deadline.saturating_sub(now)),
        Mode::Indefinite { .. } => "indefinite".into(),
    };
    format!("heat={heat} battery={battery} charge={charge} power={power} lid={lid} mode={mode}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rise_is_latest_less_the_earliest_lowest() {
        assert_eq!(lid_rise(&[]), (0, 0));
        assert_eq!(lid_rise(&[(0, 3000)]), (0, 0));
        assert_eq!(lid_rise(&[(0, 3000), (30, 2900), (60, 2900), (90, 3500)]), (600, 60));
        assert_eq!(lid_rise(&[(0, 3500), (30, 3000)]), (0, 0), "falling: the latest is the lowest");
    }

    #[test]
    fn trips_are_the_seven_safety_rules() {
        use OffReason::*;
        let trips = [ThermalCritical, BatteryHot, BatteryLow, ThermalHeavy, BatteryWarm, LidWarming, Unread];
        let others = [Timer, Asked, External, Restart, Corrupt];
        assert!(trips.iter().all(|r| r.is_trip()));
        assert!(others.iter().all(|r| !r.is_trip()));
    }
}
