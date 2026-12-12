//! `lidguard on DURATION`: `90m`, `2h`, `1h30m`, the macOS command's grammar exactly.

/// The duration in seconds, or `None` when the text is not one. Hours take at most four digits and minutes six, the
/// hours come before the minutes, and the total must be above zero. The range (1 minute to `MAX_HOURS`) is the guard's
/// check, not the grammar's.
pub fn parse(text: &str) -> Option<u64> {
    if text.is_empty() || !text.bytes().all(|b| b.is_ascii_digit() || b == b'h' || b == b'm') {
        return None;
    }
    if text.starts_with(['h', 'm']) || text.contains("hh") || text.contains("mm") {
        return None;
    }
    // an m before an h (`30m2h`) is refused
    if let (Some(m), Some(h)) = (text.find('m'), text.rfind('h')) {
        if m < h {
            return None;
        }
    }
    let (h, m) = match text.strip_suffix('m') {
        Some(rest) => rest.split_once('h').unwrap_or(("", rest)),
        None => (text.strip_suffix('h')?, ""),
    };
    let digits = |s: &str| s.bytes().all(|b| b.is_ascii_digit());
    if !digits(h) || !digits(m) || h.len() > 4 || m.len() > 6 {
        return None;
    }
    // `1hm`: an h and an m with no minutes between them
    if text.ends_with("hm") {
        return None;
    }
    let h: u64 = if h.is_empty() { 0 } else { h.parse().ok()? };
    let m: u64 = if m.is_empty() { 0 } else { m.parse().ok()? };
    let total = h * 3600 + m * 60;
    (total > 0).then_some(total)
}

#[cfg(test)]
mod tests {
    use super::parse;

    #[test]
    fn the_forms_the_mac_takes() {
        assert_eq!(parse("90m"), Some(5400));
        assert_eq!(parse("2h"), Some(7200));
        assert_eq!(parse("1h30m"), Some(5400));
        assert_eq!(parse("0h1m"), Some(60));
        assert_eq!(parse("1m"), Some(60));
        assert_eq!(parse("0012h"), Some(43200));
        assert_eq!(parse("9999h"), Some(9999 * 3600));
        assert_eq!(parse("999999m"), Some(999999 * 60));
    }

    #[test]
    fn what_it_refuses() {
        for bad in [
            "", "h", "m", "2", "1h30", "30m2h", "2hh", "2mm", "1hm", "0h", "0m", "0h0m", "2 h", "-2h", "1.5h", "2H",
            "10000h", "1000000m", "h30m", "1h2h", "2h30m30m",
        ] {
            assert_eq!(parse(bad), None, "{bad:?}");
        }
    }
}
