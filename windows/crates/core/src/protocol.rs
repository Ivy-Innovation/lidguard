//! The named pipe between `lidguard` and the service: one request line, one answer.
//!
//! The service runs as SYSTEM and the pipe is open to the installing user, so any program running as that user can
//! send it anything. A request is therefore a fixed verb with at most a fixed argument, at most 64 bytes of ASCII,
//! and anything else is refused before it is acted on, as the macOS guard refuses unexpected arguments.

/// The longest request line, in bytes.
pub const MAX_REQUEST: usize = 64;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Request {
    /// `on SECONDS` or `on indefinite`.
    On(Option<u64>),
    Off,
    Status,
    Kick,
    /// `config KEY VALUE`: a key from the table and a whole number of at most five digits (the range is checked when
    /// it is set).
    Config(String, u32),
    Version,
}

impl Request {
    pub fn to_line(&self) -> String {
        match self {
            Request::On(Some(s)) => format!("on {s}"),
            Request::On(None) => "on indefinite".into(),
            Request::Off => "off".into(),
            Request::Status => "status".into(),
            Request::Kick => "kick".into(),
            Request::Config(k, v) => format!("config {k} {v}"),
            Request::Version => "version".into(),
        }
    }
}

/// Parse one request line (a trailing newline is allowed).
pub fn parse(raw: &[u8]) -> Result<Request, &'static str> {
    if raw.len() > MAX_REQUEST + 2 {
        return Err("request too long");
    }
    let line = std::str::from_utf8(raw).map_err(|_| "not text")?;
    let line = line.strip_suffix('\n').unwrap_or(line);
    let line = line.strip_suffix('\r').unwrap_or(line);
    if line.len() > MAX_REQUEST || !line.bytes().all(|b| b == b' ' || b.is_ascii_alphanumeric() || b == b'_') {
        return Err("only letters, digits, _ and single spaces");
    }
    let words: Vec<&str> = line.split(' ').collect();
    // a canonical whole number: digits only, no leading zero, so each value has one spelling
    let digits = |s: &str, max: usize| {
        !s.is_empty() && s.len() <= max && s.bytes().all(|b| b.is_ascii_digit()) && (s == "0" || !s.starts_with('0'))
    };
    match words.as_slice() {
        ["on", "indefinite"] => Ok(Request::On(None)),
        ["on", s] if digits(s, 6) => Ok(Request::On(Some(s.parse().map_err(|_| "bad number")?))),
        ["off"] => Ok(Request::Off),
        ["status"] => Ok(Request::Status),
        ["kick"] => Ok(Request::Kick),
        ["version"] => Ok(Request::Version),
        ["config", k, v] if crate::config::spec_of(k).is_some() && digits(v, 5) => {
            Ok(Request::Config(k.to_string(), v.parse().map_err(|_| "bad number")?))
        }
        _ => Err("unknown request"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_request_round_trips() {
        for r in [
            Request::On(Some(7200)),
            Request::On(None),
            Request::Off,
            Request::Status,
            Request::Kick,
            Request::Version,
            Request::Config("MAX_HOURS".into(), 8),
        ] {
            assert_eq!(parse(r.to_line().as_bytes()), Ok(r.clone()));
            assert_eq!(parse(format!("{}\r\n", r.to_line()).as_bytes()), Ok(r));
        }
    }

    #[test]
    fn what_is_refused() {
        for bad in [
            "",
            " ",
            "on",
            "on 2h",
            "on -5",
            "on 1234567",
            "on  60",
            " off",
            "off ",
            "off now",
            "status --json",
            "config FAN_CONTROL 1",
            "config MAX_HOURS",
            "config MAX_HOURS 123456",
            "config max_hours 8",
            "kick\nkick",
            "on 060",
            "config MAX_HOURS 08",
            "on 60;del",
            "on\t60",
            "uninstall",
            "passwordless on",
            "config MAX_HOURS 8 9",
        ] {
            assert!(parse(bad.as_bytes()).is_err(), "{bad:?}");
        }
        assert!(parse(&[0xff, 0xfe]).is_err());
        assert!(parse("status".repeat(20).as_bytes()).is_err());
    }

    /// Random bytes and random mutations of good requests: never a panic, and anything accepted prints back as
    /// exactly what was sent.
    #[test]
    fn fuzz() {
        let mut x: u64 = 0x9e37_79b9_7f4a_7c15;
        let mut next = move || {
            x ^= x << 13;
            x ^= x >> 7;
            x ^= x << 17;
            x
        };
        let seeds = ["on 3600", "on indefinite", "off", "status", "kick", "version", "config BATTERY_HOT_C 43"];
        for i in 0..200_000 {
            let mut buf: Vec<u8> = if i % 2 == 0 {
                (0..(next() % 80)).map(|_| next() as u8).collect()
            } else {
                seeds[(next() % seeds.len() as u64) as usize].as_bytes().to_vec()
            };
            for _ in 0..(next() % 4) {
                if buf.is_empty() {
                    break;
                }
                let at = (next() as usize) % buf.len();
                match next() % 3 {
                    0 => buf[at] = next() as u8,
                    1 => {
                        buf.remove(at);
                    }
                    _ => buf.insert(at, b"0 a\n_9"[(next() % 6) as usize]),
                }
            }
            if let Ok(r) = parse(&buf) {
                let sent = std::str::from_utf8(&buf).unwrap().trim_end_matches(['\n', '\r']);
                assert_eq!(r.to_line(), sent, "{buf:?}");
            }
        }
    }
}
