//! The state file, `%ProgramData%\lidguard\state`: what says lid-closed running is on.
//!
//! It is read as strictly as the macOS guard reads `/var/db/lidguard/state`: `key=value` lines with values of letters,
//! digits and `-` only, every key known, every number a number. A missing file is off; anything malformed is
//! [`Load::Corrupt`], which also counts as off. An open-ended mode carries the boot it was set in, so it ends at a
//! restart, a forced Windows Update restart included; a timed mode survives a restart while its deadline is ahead.

use crate::Cc;

/// Closed-lid samples kept at most, as on the Mac.
pub const SAMPLES_MAX: usize = 240;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Mode {
    Timed { deadline: u64 },
    Indefinite { boot: String },
}

/// Where the closed-lid rise is read from: the battery where it reports a temperature, a thermal zone otherwise.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RiseFrom {
    Battery,
    Zone,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct State {
    pub mode: Mode,
    pub since: u64,
    pub heavy_since: Option<u64>,
    pub warm_since: Option<u64>,
    pub unread_since: Option<u64>,
    /// The lock for this closure is done (once per closure, as `displaysleepnow` on the Mac).
    pub closure_done: bool,
    /// Switched on without a live heat reading (`REQUIRE_HEAT_SENSOR=0`): a missing heat reading does not trip.
    pub no_heat: bool,
    pub rise_from: Option<RiseFrom>,
    /// Closed-lid samples, `(time, temperature)`, oldest first.
    pub samples: Vec<(u64, Cc)>,
}

impl State {
    pub fn new(mode: Mode, since: u64, no_heat: bool) -> Self {
        State {
            mode,
            since,
            heavy_since: None,
            warm_since: None,
            unread_since: None,
            closure_done: false,
            no_heat,
            rise_from: None,
            samples: Vec::new(),
        }
    }

    pub fn deadline(&self) -> Option<u64> {
        match self.mode {
            Mode::Timed { deadline } => Some(deadline),
            Mode::Indefinite { .. } => None,
        }
    }

    /// The file's text.
    pub fn to_text(&self) -> String {
        let opt = |v: Option<u64>| v.map(|v| v.to_string()).unwrap_or_default();
        let mut s = String::from("version=1\n");
        match &self.mode {
            Mode::Timed { deadline } => s += &format!("mode=timed\nsince={}\ndeadline={deadline}\n", self.since),
            Mode::Indefinite { boot } => s += &format!("mode=indefinite\nsince={}\nboot={boot}\n", self.since),
        }
        s += &format!("heavy_since={}\n", opt(self.heavy_since));
        s += &format!("warm_since={}\n", opt(self.warm_since));
        s += &format!("unread_since={}\n", opt(self.unread_since));
        s += &format!("closure_done={}\n", self.closure_done as u8);
        s += &format!("no_heat={}\n", self.no_heat as u8);
        if let Some(r) = self.rise_from {
            s += &format!("rise_from={}\n", if r == RiseFrom::Battery { "battery" } else { "zone" });
        }
        for (t, cc) in &self.samples {
            s += &format!("sample={t}-{cc}\n");
        }
        s
    }
}

/// The state as loaded.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Load {
    /// No state file: lid-closed running is off.
    Off,
    /// A valid state. A timed mode whose deadline has passed is still `Armed`: the timer rule ends it, so a closed lid
    /// still gets its hibernation.
    Armed(State),
    /// An open-ended mode from an earlier boot.
    Rebooted,
    /// Unreadable or malformed.
    Corrupt,
}

impl Load {
    pub fn is_on(&self) -> bool {
        matches!(self, Load::Armed(_))
    }
}

fn uint(v: &str) -> Option<u64> {
    if v.is_empty() || v.len() > 12 || !v.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    v.parse().ok()
}

fn opt_uint(v: &str) -> Result<Option<u64>, ()> {
    if v.is_empty() {
        Ok(None)
    } else {
        uint(v).map(Some).ok_or(())
    }
}

/// Load the state from the file's text (`None`: there is no file) against the current boot (`None`: unreadable).
pub fn load(text: Option<&str>, boot_now: Option<&str>) -> Load {
    let Some(text) = text else { return Load::Off };
    parse(text, boot_now).unwrap_or(Load::Corrupt)
}

fn parse(text: &str, boot_now: Option<&str>) -> Result<Load, ()> {
    let mut mode: Option<&str> = None;
    let mut since: Option<u64> = None;
    let mut deadline: Option<u64> = None;
    let mut boot: Option<&str> = None;
    let mut st = State::new(Mode::Timed { deadline: 0 }, 0, false);
    let mut version = false;
    for line in text.lines() {
        let (key, value) = line.split_once('=').ok_or(())?;
        if !value.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-') {
            return Err(());
        }
        match key {
            "version" if value == "1" => version = true,
            "mode" => mode = Some(value),
            "since" => since = Some(uint(value).ok_or(())?),
            "deadline" => deadline = Some(uint(value).ok_or(())?),
            "boot" => boot = Some(value),
            "heavy_since" => st.heavy_since = opt_uint(value)?,
            "warm_since" => st.warm_since = opt_uint(value)?,
            "unread_since" => st.unread_since = opt_uint(value)?,
            "closure_done" => {
                st.closure_done = match value {
                    "0" => false,
                    "1" => true,
                    _ => return Err(()),
                }
            }
            "no_heat" => {
                st.no_heat = match value {
                    "0" => false,
                    "1" => true,
                    _ => return Err(()),
                }
            }
            "rise_from" => {
                st.rise_from = Some(match value {
                    "battery" => RiseFrom::Battery,
                    "zone" => RiseFrom::Zone,
                    _ => return Err(()),
                })
            }
            "sample" => {
                let (t, cc) = value.split_once('-').ok_or(())?;
                let cc = uint(cc).ok_or(())?;
                st.samples.push((uint(t).ok_or(())?, Cc::try_from(cc).map_err(|_| ())?));
            }
            _ => return Err(()),
        }
    }
    if !version {
        return Err(());
    }
    st.since = since.ok_or(())?;
    if st.samples.len() > SAMPLES_MAX {
        st.samples.drain(..st.samples.len() - SAMPLES_MAX);
    }
    match mode.ok_or(())? {
        "timed" => {
            st.mode = Mode::Timed { deadline: deadline.ok_or(())? };
            Ok(Load::Armed(st))
        }
        "indefinite" => match (boot, boot_now) {
            (Some(b), Some(now)) if !b.is_empty() && b == now => {
                st.mode = Mode::Indefinite { boot: b.to_string() };
                Ok(Load::Armed(st))
            }
            _ => Ok(Load::Rebooted),
        },
        _ => Err(()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn timed() -> State {
        let mut s = State::new(Mode::Timed { deadline: 9000 }, 1000, false);
        s.heavy_since = Some(1030);
        s.closure_done = true;
        s.rise_from = Some(RiseFrom::Zone);
        s.samples = vec![(1000, 3150), (1030, 3200)];
        s
    }

    #[test]
    fn a_state_round_trips() {
        let s = timed();
        assert_eq!(load(Some(&s.to_text()), Some("boot-1")), Load::Armed(s));
        let s = State::new(Mode::Indefinite { boot: "boot-1".into() }, 5, true);
        assert_eq!(load(Some(&s.to_text()), Some("boot-1")), Load::Armed(s));
    }

    #[test]
    fn no_file_is_off() {
        assert_eq!(load(None, Some("boot-1")), Load::Off);
    }

    #[test]
    fn an_open_ended_mode_ends_at_a_restart() {
        let s = State::new(Mode::Indefinite { boot: "boot-1".into() }, 5, false);
        assert_eq!(load(Some(&s.to_text()), Some("boot-2")), Load::Rebooted);
        assert_eq!(load(Some(&s.to_text()), None), Load::Rebooted, "an unreadable boot cannot vouch for it");
        assert_eq!(load(Some("version=1\nmode=indefinite\nsince=5\nboot=\n"), Some("")), Load::Rebooted);
    }

    #[test]
    fn a_timed_mode_survives_a_restart_and_an_expired_one_is_still_armed() {
        let s = State::new(Mode::Timed { deadline: 10 }, 5, false);
        assert!(load(Some(&s.to_text()), Some("another-boot")).is_on());
    }

    #[test]
    fn anything_malformed_is_corrupt() {
        let good = timed().to_text();
        for bad in [
            String::new(),
            "garbage".to_string(),
            good.replace("version=1", "version=2"),
            good.replace("version=1\n", ""),
            good.replace("mode=timed", "mode=forever"),
            good.replace("since=1000", "since=abc"),
            good.replace("since=1000\n", ""),
            good.replace("deadline=9000\n", ""),
            good.replace("heavy_since=1030", "heavy_since=10 30"),
            good.replace("closure_done=1", "closure_done=2"),
            good.replace("no_heat=0", "no_heat=yes"),
            good.replace("rise_from=zone", "rise_from=fan"),
            good.replace("sample=1000-3150", "sample=1000--3150"),
            good.replace("sample=1000-3150", "sample=1000"),
            good.clone() + "extra=1\n",
            good.clone() + "mode=timed;rm\n",
            good.replace("since=1000", "since=99999999999999"),
        ] {
            assert_eq!(load(Some(&bad), Some("boot-1")), Load::Corrupt, "{bad:?}");
        }
    }

    #[test]
    fn samples_are_capped() {
        let mut s = timed();
        s.samples = (0..300).map(|i| (i, 3000)).collect();
        let Load::Armed(back) = load(Some(&s.to_text()), None) else { panic!() };
        assert_eq!(back.samples.len(), SAMPLES_MAX);
        assert_eq!(back.samples[0].0, 60);
    }
}
