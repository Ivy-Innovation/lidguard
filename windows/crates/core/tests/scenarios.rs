//! The guard pass by pass, 30 seconds apart, the way the service's loop runs it, against a fake machine: the Windows
//! counterpart of the macOS suite's guard_rules.bats and guard_safety.bats. Each pass writes the state file's text
//! and reads it back, so persistence is in every scenario.

use lidguard_core::config::{self, Config};
use lidguard_core::state::{self, Load};
use lidguard_core::{
    Action, ArmRequest, Guard, Inputs, Lid, LidActions, OffReason, Outcome, Persist, Power, Readings, Zone,
};

const USER: LidActions = LidActions { ac: 1, dc: 2 }; // sleep on mains, hibernate on battery
const BOOT: &str = "boot-1700000000";

/// The machine the actions land on.
#[derive(Debug)]
struct Machine {
    readings: Readings,
    /// A lid-action write that does not read back (something else owns the plan).
    writes_fail: bool,
    request_held: bool,
    hibernated: bool,
    locks: u32,
    notes: Vec<String>,
}

struct Sim {
    guard: Guard,
    machine: Machine,
    config: Config,
    state: Option<String>,
    saved: Option<LidActions>,
    now: u64,
    boot: Option<String>,
    log: Vec<String>,
    offs: Vec<(OffReason, String)>,
}

fn zone(cc: i32) -> Zone {
    Zone::new("TZ00", cc).trips(Some(9000), Some(10500))
}

/// A Modern Standby laptop on battery, lid open, cool, with a live zone and a battery that reports its temperature.
fn laptop() -> Readings {
    Readings {
        zones: vec![zone(4500)],
        speed_limit_pct: Some(100),
        cpu_busy_pct: Some(30),
        battery_cc: Some(3100),
        charge_pct: Some(80),
        power: Some(Power::Battery),
        has_battery: true,
        lid: Some(Lid::Open),
        lid_actions: Some(USER),
    }
}

impl Sim {
    fn new(readings: Readings) -> Self {
        Sim::with_config(readings, "")
    }

    fn with_config(readings: Readings, conf: &str) -> Self {
        let parsed = config::parse(conf);
        assert!(parsed.notes.is_empty(), "{:?}", parsed.notes);
        Sim {
            guard: Guard::default(),
            machine: Machine {
                readings,
                writes_fail: false,
                request_held: false,
                hibernated: false,
                locks: 0,
                notes: vec![],
            },
            config: parsed.config,
            state: None,
            saved: None,
            now: 1_700_000_000,
            boot: Some(BOOT.into()),
            log: vec![],
            offs: vec![],
        }
    }

    fn inputs(&self) -> Inputs<'_> {
        Inputs {
            now: self.now,
            boot: self.boot.as_deref(),
            readings: &self.machine.readings,
            saved: self.saved,
            config: &self.config,
        }
    }

    fn apply(&mut self, out: Outcome) {
        for a in out.actions {
            match a {
                Action::SaveLidActions(v) => {
                    assert!(self.saved.is_none(), "saved twice");
                    self.saved = Some(v)
                }
                Action::SetLidActions(v) => {
                    if !self.machine.writes_fail {
                        self.machine.readings.lid_actions = Some(v)
                    }
                }
                Action::RestoreLidActions(v) => {
                    if !self.machine.writes_fail {
                        self.machine.readings.lid_actions = Some(v);
                        self.saved = None;
                    }
                }
                Action::ForgetSavedLidActions => self.saved = None,
                Action::HoldPowerRequest => self.machine.request_held = true,
                Action::ReleasePowerRequest => self.machine.request_held = false,
                Action::LockSession => self.machine.locks += 1,
                Action::Hibernate => self.machine.hibernated = true,
                Action::Notify(t) => self.machine.notes.push(t),
            }
        }
        match out.persist {
            Persist::Save(s) => self.state = Some(s.to_text()),
            Persist::Remove => self.state = None,
            Persist::Unchanged => {}
        }
        if let Some(off) = out.off {
            self.offs.push((off.reason, off.detail));
        }
        self.log.extend(out.log);
    }

    fn on(&mut self, req: ArmRequest) {
        let inp = self.inputs();
        let mut g = self.guard.clone();
        let out = g.arm(req, &inp).unwrap_or_else(|r| panic!("refused: {} {}", r.key, r.detail));
        self.guard = g;
        self.apply(out);
    }

    fn refused(&mut self, req: ArmRequest) -> (&'static str, String) {
        let inp = self.inputs();
        let mut g = self.guard.clone();
        let r = g.arm(req, &inp).expect_err("switched on");
        self.guard = g;
        (r.key, r.detail)
    }

    fn off(&mut self) {
        let was_on = self.state.is_some();
        let inp = self.inputs();
        let mut g = self.guard.clone();
        let out = g.disarm(was_on, &inp);
        self.guard = g;
        self.apply(out);
    }

    fn load(&self) -> Load {
        state::load(self.state.as_deref(), self.boot.as_deref())
    }

    /// One pass, `secs` after the last.
    fn pass(&mut self, secs: u64) {
        self.now += secs;
        let load = self.load();
        let inp = self.inputs();
        let mut g = self.guard.clone();
        let out = g.tick(load, &inp);
        self.guard = g;
        self.apply(out);
    }

    /// Passes every 30 s until one switches off, at most `max` of them; the reason, if any.
    fn run(&mut self, max: u32) -> Option<OffReason> {
        let before = self.offs.len();
        for _ in 0..max {
            self.pass(30);
            if self.offs.len() > before {
                return Some(self.offs.last().unwrap().0);
            }
        }
        None
    }

    fn is_on(&self) -> bool {
        self.load().is_on()
    }

    fn last_off(&self) -> &(OffReason, String) {
        self.offs.last().expect("nothing switched off")
    }

    /// Everything back as it was: the user's lid actions, no request, nothing kept.
    fn assert_restored(&self) {
        assert!(!self.is_on());
        assert_eq!(self.machine.readings.lid_actions, Some(USER));
        assert!(!self.machine.request_held);
        assert_eq!(self.saved, None);
    }
}

// ------------------------------------------------------------------------------------------------ switching on and off

#[test]
fn on_saves_the_users_lid_actions_sets_do_nothing_and_holds_the_request() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(7200));
    assert!(s.is_on());
    assert_eq!(s.saved, Some(USER));
    assert_eq!(s.machine.readings.lid_actions, Some(LidActions::RUNNING));
    assert!(s.machine.request_held);
    assert_eq!(s.run(10), None);
    assert!(s.is_on());
}

#[test]
fn off_puts_everything_back_and_is_no_trip() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::Indefinite);
    s.pass(30);
    s.machine.readings.lid = Some(Lid::Closed);
    s.off();
    s.assert_restored();
    assert_eq!(s.last_off().0, OffReason::Asked);
    assert!(!OffReason::Asked.is_trip());
    assert!(!s.machine.hibernated, "asking for off never hibernates");
    assert!(s.machine.notes.is_empty());
}

#[test]
fn re_arming_while_on_keeps_the_first_saved_lid_actions() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.pass(30);
    s.on(ArmRequest::For(7200));
    assert_eq!(s.saved, Some(USER), "lidguard's own do-nothing must never be saved as the user's");
    s.off();
    s.assert_restored();
}

#[test]
fn a_write_that_does_not_read_back_is_tried_again_every_pass() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.machine.writes_fail = true;
    s.off();
    assert_eq!(s.machine.readings.lid_actions, Some(LidActions::RUNNING));
    assert_eq!(s.saved, Some(USER), "kept until it reads back");
    s.pass(30);
    assert_eq!(s.saved, Some(USER));
    s.machine.writes_fail = false;
    s.pass(30);
    s.assert_restored();
    assert!(s.log.iter().any(|l| l.starts_with("RESET:")));
}

// --------------------------------------------------------------------------------------------------------- the rules

#[test]
fn the_timer_ends_it_and_a_closed_lid_hibernates() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(120));
    s.machine.readings.lid = Some(Lid::Closed);
    s.pass(30);
    assert_eq!(s.machine.locks, 1, "the session locks at the closure");
    assert_eq!(s.run(10), Some(OffReason::Timer));
    assert_eq!(s.last_off().1, "the timer ran out");
    assert!(!OffReason::Timer.is_trip());
    assert!(s.machine.hibernated);
    s.assert_restored();
    assert_eq!(s.machine.notes, vec!["Lid-closed running switched off: the timer ran out"]);
}

#[test]
fn the_session_locks_once_per_closure() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.machine.readings.lid = Some(Lid::Closed);
    s.run(4);
    assert_eq!(s.machine.locks, 1);
    s.machine.readings.lid = Some(Lid::Open);
    s.pass(30);
    s.machine.readings.lid = Some(Lid::Closed);
    s.pass(30);
    s.pass(30);
    assert_eq!(s.machine.locks, 2);
}

#[test]
fn critical_heat_trips_at_once() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.machine.readings.zones = vec![zone(10000)]; // within 5 C of the 105 C critical trip point
    assert_eq!(s.run(1), Some(OffReason::ThermalCritical));
    assert_eq!(s.last_off().1, "heat level Trapping (zone TZ00 at 100.00 C, critical 105.00 C)");
    s.assert_restored();
}

#[test]
fn a_hot_battery_trips_at_once() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.machine.readings.battery_cc = Some(4500);
    assert_eq!(s.run(1), Some(OffReason::BatteryHot));
    assert_eq!(s.last_off().1, "battery at 45.00 C (limit 45 C)");
}

#[test]
fn a_low_battery_trips_on_battery_only() {
    let mut s = Sim::new(Readings { power: Some(Power::Mains), ..laptop() });
    s.on(ArmRequest::For(3600));
    s.machine.readings.charge_pct = Some(10);
    assert_eq!(s.run(5), None, "on mains a low charge is not a reason");
    s.machine.readings.power = Some(Power::Battery);
    assert_eq!(s.run(1), Some(OffReason::BatteryLow));
    assert_eq!(s.last_off().1, "charge at 10% on battery (floor 15%)");
}

#[test]
fn heavy_heat_trips_after_its_window_and_a_dip_restarts_it() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.machine.readings.zones = vec![zone(9100)];
    s.pass(30);
    s.pass(30);
    s.machine.readings.zones = vec![zone(8000)];
    s.pass(30);
    assert!(s.is_on());
    s.machine.readings.zones = vec![zone(9100)];
    s.pass(30);
    s.pass(30);
    assert!(s.is_on(), "30 s of Heavy is not 60");
    s.pass(30);
    assert_eq!(s.last_off().0, OffReason::ThermalHeavy);
    assert_eq!(s.last_off().1, "heat level Heavy for 60 s (zone TZ00 at 91.00 C, passive 90.00 C)");
}

#[test]
fn a_processor_held_at_half_speed_is_heavy() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.machine.readings.speed_limit_pct = Some(45);
    assert_eq!(s.run(5), Some(OffReason::ThermalHeavy));
    assert!(s.last_off().1.ends_with("(the processor held at 45% of its speed)"));
}

#[test]
fn a_warm_battery_trips_after_90_seconds() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.machine.readings.battery_cc = Some(4250);
    assert_eq!(s.run(10), Some(OffReason::BatteryWarm));
    assert_eq!(s.last_off().1, "battery at or over 42 C for 90 s");
}

#[test]
fn a_warming_closed_lid_on_battery_is_the_bag_rule() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(7200));
    s.machine.readings.lid = Some(Lid::Closed);
    let mut cc = 3000;
    let mut reason = None;
    for _ in 0..20 {
        s.machine.readings.battery_cc = Some(cc);
        s.pass(30);
        if !s.is_on() {
            reason = Some(s.last_off().0);
            break;
        }
        cc += 30; // 0.3 C a pass: 5 C in under 9 minutes, and never warm enough for rule 5
    }
    assert_eq!(reason, Some(OffReason::LidWarming));
    assert!(s.last_off().1.starts_with("lid closed on battery and the battery warmed 5.10 C in 8 min"));
    assert!(s.machine.hibernated, "in a bag it hibernates rather than sleeps");
    s.assert_restored();
}

#[test]
fn the_bag_rule_needs_the_lid_closed_and_battery_power() {
    for (lid, power) in [(Lid::Open, Power::Battery), (Lid::Closed, Power::Mains)] {
        let mut s = Sim::new(Readings { lid: Some(lid), power: Some(power), ..laptop() });
        s.on(ArmRequest::For(7200));
        for i in 0..20 {
            s.machine.readings.battery_cc = Some(3000 + i * 30);
            s.pass(30);
        }
        assert!(s.is_on(), "{lid:?} {power:?}");
    }
}

#[test]
fn without_a_battery_temperature_the_zone_stands_in_over_a_tighter_window() {
    let mut s = Sim::new(Readings { battery_cc: None, ..laptop() });
    s.on(ArmRequest::For(7200));
    s.machine.readings.lid = Some(Lid::Closed);
    // a slow climb, 5 C over 10 minutes, does not trip the 5-minute zone window
    for i in 0..21 {
        s.machine.readings.zones = vec![zone(4000 + i * 25)];
        s.pass(30);
    }
    assert!(s.is_on());
    // a fast one does
    let mut cc = 4500;
    let mut tripped = false;
    for _ in 0..12 {
        cc += 60;
        s.machine.readings.zones = vec![zone(cc)];
        s.pass(30);
        if !s.is_on() {
            tripped = true;
            break;
        }
    }
    assert!(tripped);
    assert_eq!(s.last_off().0, OffReason::LidWarming);
    assert!(s.last_off().1.contains("the thermal zone warmed"), "{}", s.last_off().1);
}

#[test]
fn a_battery_that_never_reported_a_temperature_skips_its_rules() {
    let mut s = Sim::new(Readings { battery_cc: None, ..laptop() });
    s.on(ArmRequest::For(3600));
    assert_eq!(s.run(10), None);
}

#[test]
fn a_battery_that_stops_reporting_its_temperature_is_an_unread_sensor() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.machine.readings.battery_cc = None;
    assert_eq!(s.run(10), Some(OffReason::Unread));
    assert_eq!(s.last_off().1, "could not read battery-temperature for 60 s");
    s.assert_restored();
}

#[test]
fn a_zone_that_freezes_while_the_processor_works_is_unread() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(7200));
    s.machine.readings.cpu_busy_pct = Some(80);
    // 10 minutes still, then 60 s of unread
    assert_eq!(s.run(40), Some(OffReason::Unread));
    assert!(s.last_off().1.starts_with("could not read heat for 60 s"), "{}", s.last_off().1);
}

#[test]
fn a_still_zone_on_an_idle_processor_is_believed() {
    let mut s = Sim::new(Readings { cpu_busy_pct: Some(2), ..laptop() });
    s.on(ArmRequest::For(7200));
    assert_eq!(s.run(60), None);
}

#[test]
fn an_unreadable_lid_action_trips_the_fail_safe() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.machine.readings.lid_actions = None;
    assert_eq!(s.run(10), Some(OffReason::Unread));
    assert_eq!(s.last_off().1, "could not read lid-action for 60 s");
}

#[test]
fn rules_trip_in_the_macos_order() {
    // critical heat and a low battery at once: rule 1 first
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(120));
    s.machine.readings.zones = vec![zone(10400)];
    s.machine.readings.charge_pct = Some(5);
    assert_eq!(s.run(1), Some(OffReason::ThermalCritical));

    // the timer runs out on the same pass as 60 s of an unread sensor: rule 7 before rule 8
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(120));
    s.pass(30);
    s.machine.readings.power = None;
    s.pass(30);
    s.pass(30);
    assert!(s.is_on());
    s.pass(30);
    assert_eq!(s.last_off().0, OffReason::Unread);
}

// ------------------------------------------------------------------------------------- the ways out the guard did not pick

#[test]
fn a_lid_action_changed_by_something_else_ends_the_mode_without_a_fight() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.machine.readings.lid = Some(Lid::Closed);
    s.pass(30);
    // a vendor utility sets the mains action to shut down
    s.machine.readings.lid_actions = Some(LidActions { ac: 3, dc: 0 });
    s.pass(30);
    let (reason, detail) = s.last_off().clone();
    assert_eq!(reason, OffReason::External);
    assert!(!reason.is_trip());
    assert_eq!(detail, "the lid action was changed outside lidguard (plugged in: shut down, on battery: do nothing)");
    assert_eq!(s.machine.readings.lid_actions, Some(LidActions { ac: 3, dc: 2 }), "their side kept, ours put back");
    assert!(!s.machine.hibernated);
    assert!(!s.machine.request_held);
    assert_eq!(s.saved, None);
}

#[test]
fn an_open_ended_mode_ends_at_a_restart_and_the_lid_actions_come_back() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::Indefinite);
    s.pass(30);
    // a restart: new boot, the process (and its power request) gone, the lid action still at do nothing
    s.boot = Some("boot-1700090000".into());
    s.machine.request_held = false;
    s.pass(30);
    assert_eq!(s.last_off().0, OffReason::Restart);
    s.assert_restored();
}

#[test]
fn a_timed_mode_survives_a_restart() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(7200));
    s.boot = Some("boot-1700090000".into());
    s.pass(30);
    assert!(s.is_on());
    assert!(s.machine.request_held, "the new service process takes the request again");
}

#[test]
fn a_corrupt_state_counts_as_off_and_puts_things_back() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.state = Some("version=1\nmode=timed\nsince=1;rm\n".into());
    s.pass(30);
    assert_eq!(s.last_off().0, OffReason::Corrupt);
    s.assert_restored();
}

#[test]
fn a_crash_that_lost_the_state_is_reset_at_the_next_pass() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.state = None; // gone, but the lid is still at do nothing and the user's values are kept
    s.pass(30);
    s.assert_restored();
    assert_eq!(s.machine.notes, vec!["The lid was still set to do nothing with lidguard off. It is set back."]);
}

#[test]
fn the_reset_leaves_a_side_the_user_changed_since() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.state = None;
    s.machine.readings.lid_actions = Some(LidActions { ac: 2, dc: 0 });
    s.pass(30);
    assert_eq!(s.machine.readings.lid_actions, Some(LidActions { ac: 2, dc: 2 }));
    assert_eq!(s.saved, None);
}

#[test]
fn off_with_nothing_saved_never_touches_a_do_nothing_the_user_chose() {
    let mut s = Sim::new(Readings { lid_actions: Some(LidActions::RUNNING), ..laptop() });
    s.run(5);
    assert_eq!(s.machine.readings.lid_actions, Some(LidActions::RUNNING));
    // and switching on and off again gives the user's own do-nothing back
    s.on(ArmRequest::For(3600));
    s.off();
    assert_eq!(s.machine.readings.lid_actions, Some(LidActions::RUNNING));
}

// ---------------------------------------------------------------------------------------------------- refusing to start

#[test]
fn on_refuses_what_would_switch_off_within_a_window() {
    let cases: Vec<(Readings, &str)> = vec![
        (Readings { zones: vec![zone(10200)], ..laptop() }, "thermal-critical"),
        (Readings { zones: vec![zone(9200)], ..laptop() }, "thermal-heavy"),
        (Readings { speed_limit_pct: Some(40), ..laptop() }, "thermal-heavy"),
        (Readings { battery_cc: Some(4300), ..laptop() }, "battery-warm"),
        (Readings { charge_pct: Some(15), ..laptop() }, "battery-low"),
        (Readings { lid_actions: None, ..laptop() }, "unread"),
        (Readings { lid: None, ..laptop() }, "unread"),
        (Readings { power: None, ..laptop() }, "unread"),
        (Readings { charge_pct: None, ..laptop() }, "unread"),
    ];
    for (r, key) in cases {
        let mut s = Sim::new(r.clone());
        assert_eq!(s.refused(ArmRequest::For(3600)).0, key, "{r:?}");
        assert!(!s.is_on());
        assert_eq!(s.saved, None, "a refusal changes nothing");
        assert_eq!(s.machine.readings.lid_actions, r.lid_actions);
    }
}

#[test]
fn on_refuses_a_duration_outside_one_minute_to_max_hours() {
    let mut s = Sim::new(laptop());
    assert_eq!(s.refused(ArmRequest::For(59)).0, "too-long");
    assert_eq!(
        s.refused(ArmRequest::For(12 * 3600 + 1)),
        ("too-long", "duration 43201 s is outside 60 s to 12 h".into())
    );
    s.on(ArmRequest::For(12 * 3600));
}

#[test]
fn an_open_ended_mode_needs_a_readable_boot() {
    let mut s = Sim::new(laptop());
    s.boot = None;
    assert_eq!(s.refused(ArmRequest::Indefinite).0, "boot-unreadable");
    s.on(ArmRequest::For(3600));
}

#[test]
fn no_live_heat_reading_refuses_by_default() {
    for zones in [vec![], vec![Zone::new("TZ00", 2785)], vec![Zone::new("TZ00", -27315)]] {
        let mut s = Sim::new(Readings { zones, speed_limit_pct: None, ..laptop() });
        assert_eq!(s.refused(ArmRequest::For(3600)), ("unread", "cannot read: heat".into()));
    }
}

#[test]
fn require_heat_sensor_0_allows_two_hours_of_battery_rules_and_the_timer() {
    let r = Readings { zones: vec![Zone::new("TZ00", 2785)], speed_limit_pct: None, ..laptop() };
    let mut s = Sim::with_config(r, "REQUIRE_HEAT_SENSOR=0\n");
    assert_eq!(s.refused(ArmRequest::Indefinite).0, "no-heat-cap");
    assert_eq!(s.refused(ArmRequest::For(2 * 3600 + 60)).0, "no-heat-cap");
    s.on(ArmRequest::For(2 * 3600));
    assert!(s.log.iter().any(|l| l.contains("without a live heat reading")));
    assert_eq!(s.run(20), None, "missing heat does not trip this run");
    s.machine.readings.battery_cc = Some(4600);
    assert_eq!(s.run(1), Some(OffReason::BatteryHot));
}

#[test]
fn heat_that_comes_alive_during_a_no_heat_run_is_still_watched() {
    let r = Readings { zones: vec![], speed_limit_pct: None, ..laptop() };
    let mut s = Sim::with_config(r, "REQUIRE_HEAT_SENSOR=0\n");
    s.on(ArmRequest::For(3600));
    s.machine.readings.zones = vec![zone(10300)];
    assert_eq!(s.run(1), Some(OffReason::ThermalCritical));
}

#[test]
fn require_heat_sensor_0_does_not_excuse_a_live_machine() {
    let mut s = Sim::with_config(laptop(), "REQUIRE_HEAT_SENSOR=0\n");
    s.on(ArmRequest::Indefinite);
    s.machine.readings.zones = vec![];
    assert_eq!(s.run(5), Some(OffReason::Unread), "switched on with heat, it must keep heat");
}

#[test]
fn a_desktop_skips_the_battery_and_lid_rules() {
    let r = Readings {
        battery_cc: None,
        charge_pct: None,
        power: Some(Power::Mains),
        has_battery: false,
        lid: None,
        ..laptop()
    };
    let mut s = Sim::new(r);
    s.on(ArmRequest::For(3600));
    assert_eq!(s.run(10), None);
    assert!(!s.guard.laptop);
}

#[test]
fn a_laptop_stays_a_laptop_when_its_battery_and_lid_stop_answering() {
    let mut s = Sim::new(laptop());
    s.on(ArmRequest::For(3600));
    s.machine.readings.has_battery = false;
    s.machine.readings.lid = None;
    assert_eq!(s.run(10), Some(OffReason::Unread));
    assert!(s.last_off().1.contains("lid"), "{}", s.last_off().1);
}
