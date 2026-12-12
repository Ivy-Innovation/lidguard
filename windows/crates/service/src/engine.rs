//! The guard at work: one pass, and the pipe's requests, carried out on the machine. Runs on the service's main
//! thread, which owns the WMI connections and the lid notification window.

use lidguard_core::config::{self, Config};
use lidguard_core::guard::Assessment;
use lidguard_core::protocol::{self, Request};
use lidguard_core::state::{self, Load, Mode};
use lidguard_core::{celsius, Action, ArmRequest, Guard, Inputs, Lid, LidActions, Outcome, Persist, Power, Readings};
use lidguard_sys as sys;
use serde_json::{json, Value};

use lidguard_sys::files::{Files, Saved};

pub const VERSION: &str = env!("CARGO_PKG_VERSION");
const HISTORY_KEEP: usize = 7;

pub struct Engine {
    pub files: Files,
    guard: Guard,
    reader: sys::Reader,
    wmi: sys::Wmi,
    request: Option<sys::PowerRequest>,
    config: Config,
    notes: Vec<String>,
    /// The pipe's user, read once at start.
    pub pipe_user: Option<String>,
}

fn now() -> u64 {
    sys::unix_now()
}

impl Engine {
    pub fn new(files: Files) -> Self {
        let guard = Guard {
            laptop: files.exists("laptop"),
            battery_temp_known: files.exists("battery-temp-known"),
            ..Guard::default()
        };
        let pipe_user = files.read("pipe-user").map(|s| s.trim().to_string()).filter(|s| sys::valid_user_sid(s));
        let mut e = Engine {
            files,
            guard,
            reader: sys::Reader::new(),
            wmi: sys::Wmi::new(),
            request: None,
            config: Config::default(),
            notes: Vec::new(),
            pipe_user,
        };
        e.load_config();
        e
    }

    pub fn interval_seconds(&self) -> u64 {
        self.config.interval_seconds() as u64
    }

    /// Dispatch the lid notifications that have arrived.
    pub fn pump(&self) {
        self.reader.events().pump(0);
    }

    pub fn log(&self, line: &str) {
        self.files.log(&sys::utc_now(), line);
    }

    fn load_config(&mut self) {
        let parsed = config::parse(&self.files.read("lidguard.conf").unwrap_or_default());
        if parsed.notes != self.notes {
            for n in &parsed.notes {
                self.log(&format!("config: {n}"));
            }
            self.notes = parsed.notes;
        }
        self.config = parsed.config;
    }

    fn load_state(&self, boot: Option<&str>) -> Load {
        state::load(self.files.read("state").as_deref(), boot)
    }

    fn inputs<'a>(&'a self, readings: &'a Readings, boot: Option<&'a str>) -> Inputs<'a> {
        Inputs { now: now(), boot, readings, saved: self.files.saved().map(|s| s.actions), config: &self.config }
    }

    /// One pass of the loop.
    pub fn pass(&mut self) {
        self.load_config();
        let readings = self.reader.read();
        let boot = sys::boot_id(&self.wmi);
        let load = self.load_state(boot.as_deref());
        let inp = self.inputs(&readings, boot.as_deref());
        let mut guard = self.guard.clone();
        let out = guard.tick(load, &inp);
        self.guard = guard;
        let on = matches!(out.persist, Persist::Save(_));
        let _ = self.apply(out, &readings, on);
    }

    /// Carry out an outcome: the actions in order, the state file, the history, the log, and last of all a
    /// hibernation, which returns only when the machine wakes.
    fn apply(&mut self, out: Outcome, readings: &Readings, on: bool) -> Result<(), String> {
        let mut hibernate = false;
        let mut failed = None;
        for a in &out.actions {
            match a {
                Action::SaveLidActions(v) => {
                    let scheme = sys::active_scheme().ok_or("the active power scheme is unreadable")?;
                    self.files.save(&Saved { scheme, actions: *v }).map_err(|e| e.to_string())?;
                }
                Action::SetLidActions(v) => {
                    let scheme = sys::active_scheme().ok_or("the active power scheme is unreadable")?;
                    if let Err(e) = sys::write_lid_actions(&scheme, v.ac, v.dc) {
                        self.log(&format!("ERROR: setting the lid action: {e}"));
                        failed = Some(e);
                    }
                }
                Action::RestoreLidActions(fallback) => self.restore(*fallback),
                Action::ForgetSavedLidActions => self.files.remove("saved-lid-actions"),
                Action::HoldPowerRequest => {
                    if self.request.is_none() {
                        self.request = sys::PowerRequest::new("lidguard: running with the lid closed").ok();
                    }
                    if let Some(Err(e)) = self.request.as_mut().map(|r| r.hold()) {
                        self.log(&format!("ERROR: the power request: {e}"));
                    }
                }
                Action::ReleasePowerRequest => {
                    if let Some(r) = self.request.as_mut() {
                        r.release();
                    }
                }
                Action::LockSession => {
                    if let Err(e) = sys::lock_console() {
                        self.log(&format!("lock on close: {e}"));
                    }
                }
                Action::Hibernate => hibernate = true,
                Action::Notify(text) => {
                    if let Err(e) = sys::tell_console("lidguard", text) {
                        self.log(&format!("notify: {e}"));
                    }
                }
            }
        }
        match &out.persist {
            Persist::Save(s) => {
                if let Err(e) = self.files.write("state", &s.to_text()) {
                    self.log(&format!("ERROR: writing the state: {e}"));
                }
            }
            Persist::Remove => self.files.remove("state"),
            Persist::Unchanged => {}
        }
        if self.guard.laptop {
            self.files.mark("laptop");
        }
        if self.guard.battery_temp_known {
            self.files.mark("battery-temp-known");
        }
        for l in &out.log {
            self.log(l);
        }
        let t = now();
        if let Some(a) = &out.assessment {
            let line = pass_json(t, on, a, readings);
            let _ = self.files.write("last-pass.json", &line.to_string());
            if self.config.history() == 1 {
                self.files.history_append(&line.to_string(), HISTORY_KEEP);
            }
        }
        if let Some(off) = &out.off {
            let ev = json!({ "t": t, "kind": "off", "reason": off.reason.key(), "trip": off.reason.is_trip(), "detail": off.detail });
            let _ = self.files.write("last-off", &ev.to_string());
            self.files.history_append(&ev.to_string(), HISTORY_KEEP);
        }
        if hibernate {
            let can = sys::capabilities().is_some_and(|c| c.s4_hibernate && c.hiberfile_present);
            self.log(if can { "lid closed: hibernating" } else { "lid closed: sleeping (hibernation is off)" });
            if let Err(e) = sys::suspend(can) {
                self.log(&format!("ERROR: {e}"));
            }
        }
        match failed {
            Some(e) => Err(e),
            None => Ok(()),
        }
    }

    /// Put the saved lid actions back on the scheme they came from, onto the sides still at "do nothing"; forget
    /// them once they read back.
    fn restore(&mut self, fallback: LidActions) {
        let (scheme, target) = match self.files.saved() {
            Some(s) => {
                let current = match sys::lid_actions(&s.scheme) {
                    (Ok(ac), Ok(dc)) => Some(LidActions { ac, dc }),
                    _ => None,
                };
                (Some(s.scheme), current.map_or(s.actions, |c| s.actions.restore_onto(c)))
            }
            None => (sys::active_scheme(), fallback),
        };
        let Some(scheme) = scheme else {
            self.log("ERROR: no power scheme to put the lid action back on; trying again next pass");
            return;
        };
        match sys::write_lid_actions(&scheme, target.ac, target.dc) {
            Ok(()) => self.files.remove("saved-lid-actions"),
            Err(e) => self
                .log(&format!("ERROR: putting the lid action back ({}): {e}; trying again next pass", target.words())),
        }
    }

    /// One request from the pipe, answered as one JSON line.
    pub fn handle(&mut self, raw: &[u8], caller: &sys::Caller) -> String {
        let allowed = caller.admin || (caller.sid.is_some() && caller.sid == self.pipe_user);
        let answer = match protocol::parse(raw) {
            Err(e) => json!({ "ok": false, "error": e }),
            Ok(_) if !allowed => {
                json!({ "ok": false, "error": "this account may not use lidguard (ask an administrator, or run it elevated)" })
            }
            Ok(req) => self.request(req),
        };
        answer.to_string()
    }

    fn request(&mut self, req: Request) -> Value {
        self.load_config();
        match req {
            Request::Version => json!({ "ok": true, "version": VERSION }),
            Request::Status => self.status(),
            Request::Kick => {
                self.pass();
                json!({ "ok": true, "status": self.status() })
            }
            Request::Config(key, value) => {
                let mut c = self.config.clone();
                if let Err(e) = c.set(&key, value) {
                    return json!({ "ok": false, "error": e });
                }
                let text = files_config_with(&self.files, &key, value);
                if let Err(e) = self.files.write("lidguard.conf", &text) {
                    return json!({ "ok": false, "error": e.to_string() });
                }
                self.log(&format!("config: {key}={value}"));
                self.files.history_append(
                    &json!({ "t": now(), "kind": "config", "key": key, "value": value }).to_string(),
                    HISTORY_KEEP,
                );
                self.load_config();
                json!({ "ok": true, "set": format!("{key}={value}"), "notes": self.notes })
            }
            Request::Off => {
                let readings = self.reader.read();
                let was_on = self.files.exists("state");
                let inp = self.inputs(&readings, None);
                let mut guard = self.guard.clone();
                let out = guard.disarm(was_on, &inp);
                self.guard = guard;
                let _ = self.apply(out, &readings, false);
                let restored = self.files.saved().is_none();
                json!({ "ok": restored, "message": if restored { "off: closing the lid does what your power plan says" } else { "off, but the lid action did not read back; the guard tries again every pass" } })
            }
            Request::On(secs) => self.arm(secs),
        }
    }

    /// The service is being stopped: a stopped guard cannot watch, so lid-closed running ends first.
    pub fn switch_off_for_stop(&mut self) {
        if !self.files.exists("state") && self.files.saved().is_none() {
            return;
        }
        let readings = self.reader.read();
        let inp = self.inputs(&readings, None);
        let mut guard = self.guard.clone();
        let mut out = guard.disarm(true, &inp);
        self.guard = guard;
        out.log = vec!["OFF (stopped): the service was stopped, so lid-closed running ends".into()];
        if let Some(off) = out.off.as_mut() {
            off.detail = "the guard service was stopped".into();
        }
        let _ = self.apply(out, &readings, false);
    }

    fn arm(&mut self, secs: Option<u64>) -> Value {
        let readings = self.reader.read();
        let boot = sys::boot_id(&self.wmi);
        let req = secs.map_or(ArmRequest::Indefinite, ArmRequest::For);
        let inp = self.inputs(&readings, boot.as_deref());
        let mut guard = self.guard.clone();
        let result = guard.arm(req, &inp);
        self.guard = guard;
        let t = now();
        match result {
            Err(r) => {
                let ev = json!({ "t": t, "kind": "refused", "reason": r.key, "detail": r.detail });
                let _ = self.files.write("last-refused", &ev.to_string());
                self.files.history_append(&ev.to_string(), HISTORY_KEEP);
                self.log(&format!("REFUSED on: {}", r.detail));
                json!({ "ok": false, "refused": r.key, "error": r.detail })
            }
            Ok(out) => {
                let mode = match &out.persist {
                    Persist::Save(s) => s.mode.clone(),
                    _ => Mode::Indefinite { boot: String::new() },
                };
                if let Err(e) = self.apply(out, &readings, true) {
                    // the lid action did not take: undo the switch-on, as the Mac guard does when pmset does not
                    let inp = self.inputs(&readings, None);
                    let mut guard = self.guard.clone();
                    let undo = guard.disarm(false, &inp);
                    self.guard = guard;
                    let _ = self.apply(undo, &readings, false);
                    return json!({ "ok": false, "error": format!("the lid action did not take ({e}); nothing changed") });
                }
                self.files.remove("last-refused");
                let until = match mode {
                    Mode::Timed { deadline } => Some(deadline),
                    Mode::Indefinite { .. } => None,
                };
                self.files.history_append(&json!({ "t": t, "kind": "on", "mode": if until.is_some() { "timed" } else { "indefinite" }, "until": until }).to_string(), HISTORY_KEEP);
                json!({ "ok": true, "until": until })
            }
        }
    }

    pub fn status(&mut self) -> Value {
        let boot = sys::boot_id(&self.wmi);
        let load = self.load_state(boot.as_deref());
        let (on, mode, since, until) = match &load {
            Load::Armed(s) => {
                (true, Some(if s.deadline().is_some() { "timed" } else { "indefinite" }), Some(s.since), s.deadline())
            }
            _ => (false, None, None, None),
        };
        let parse = |name: &str| self.files.read(name).and_then(|t| serde_json::from_str::<Value>(&t).ok());
        let current = sys::active_scheme().and_then(|s| match sys::lid_actions(&s) {
            (Ok(ac), Ok(dc)) => Some(LidActions { ac, dc }),
            _ => None,
        });
        json!({
            "schema": "lidguard-windows-status/0",
            "version": VERSION,
            "on": on,
            "mode": mode,
            "since": since,
            "until": until,
            "now": now(),
            "guard": { "running": true, "interval_s": self.interval_seconds(), "pipe_user_set": self.pipe_user.is_some() },
            "lid_action": current.map(|c| c.words()),
            "lid_action_saved": self.files.saved().map(|s| s.actions.words()),
            "readings": parse("last-pass.json"),
            "last_off": parse("last-off"),
            "refused": parse("last-refused"),
            "config": self.config.pairs().map(|(k, v)| (k.to_string(), json!(v))).collect::<serde_json::Map<_, _>>(),
            "config_notes": self.notes,
        })
    }
}

fn files_config_with(files: &Files, key: &str, value: u32) -> String {
    Files::config_with(&files.read("lidguard.conf").unwrap_or_default(), key, value)
}

/// One pass as a history line.
pub fn pass_json(t: u64, on: bool, a: &Assessment, r: &Readings) -> Value {
    let c = |cc: Option<i32>| cc.map(|v| celsius(v).parse::<f64>().unwrap_or(0.0));
    json!({
        "t": t,
        "kind": "pass",
        "on": on,
        "heat": a.heat.level.map(|l| l.name()),
        "heat_live": a.heat.live,
        "heat_why": a.heat.why,
        "zone_c": c(a.heat.hottest_cc),
        "battery_c": c(r.battery_cc),
        "charge_pct": r.charge_pct,
        "power": r.power.map(|p| if p == Power::Mains { "mains" } else { "battery" }),
        "lid": r.lid.map(|l| if l == Lid::Closed { "closed" } else { "open" }),
        "lid_action": r.lid_actions.map(|l| format!("{}/{}", l.ac, l.dc)),
        "speed_limit_pct": r.speed_limit_pct,
        "laptop": a.laptop,
        "missing": a.missing,
    })
}

/// The boot task: put the lid action back if lidguard left it at "do nothing" and the guard cannot (the service is
/// gone, or the state is missing, stale or corrupt). A valid state with the service in place is left to the service.
pub fn reset(files: Files, service_installed: bool) -> i32 {
    let wmi = sys::Wmi::new();
    let boot = sys::boot_id(&wmi);
    let load = state::load(files.read("state").as_deref(), boot.as_deref());
    if load.is_on() && service_installed {
        return 0;
    }
    let mut reader = sys::Reader::new();
    let readings = reader.read();
    let config = config::parse(&files.read("lidguard.conf").unwrap_or_default()).config;
    let inp = Inputs {
        now: now(),
        boot: boot.as_deref(),
        readings: &readings,
        saved: files.saved().map(|s| s.actions),
        config: &config,
    };
    let mut guard = Guard::default();
    let out = if load.is_on() { guard.disarm(true, &inp) } else { guard.tick(load, &inp) };
    let needs = out.actions.iter().any(|a| matches!(a, Action::RestoreLidActions(_) | Action::ForgetSavedLidActions));
    if !needs && !matches!(out.persist, Persist::Remove) {
        return 0;
    }
    let mut e = Engine { files, guard, reader, wmi, request: None, config, notes: Vec::new(), pipe_user: None };
    e.log("reset task: putting the lid action back at start-up");
    match e.apply(out, &readings, false) {
        Ok(()) => 0,
        Err(_) => 1,
    }
}
