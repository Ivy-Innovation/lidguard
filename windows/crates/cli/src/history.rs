//! `lidguard history`: the guard's records, read from its history files (readable by any user), summarised or as
//! JSON.

use serde_json::{json, Value};

/// `24h`, `7d`, `90m`: seconds, 1 minute to 30 days.
pub fn since_seconds(s: &str) -> Option<u64> {
    let (n, unit) = s.split_at(s.len().checked_sub(1)?);
    if n.is_empty() || n.len() > 5 || !n.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let n: u64 = n.parse().ok()?;
    let secs = match unit {
        "m" => n * 60,
        "h" => n * 3600,
        "d" => n * 86400,
        _ => return None,
    };
    (60..=30 * 86400).contains(&secs).then_some(secs)
}

/// The records from `from` on, split into passes and events, oldest first; malformed lines counted.
pub fn select(lines: &[String], from: u64) -> (Vec<Value>, Vec<Value>, usize) {
    let (mut passes, mut events, mut bad) = (Vec::new(), Vec::new(), 0);
    for l in lines {
        match serde_json::from_str::<Value>(l) {
            Ok(v) if v["t"].as_u64().is_some() => {
                if v["t"].as_u64().unwrap() < from {
                    continue;
                }
                if v["kind"] == "pass" {
                    passes.push(v)
                } else {
                    events.push(v)
                }
            }
            _ => bad += 1,
        }
    }
    (passes, events, bad)
}

pub fn document(passes: &[Value], events: &[Value], bad: usize, from: u64, to: u64) -> Value {
    json!({
        "schema": "lidguard-windows-history/0",
        "from": from,
        "to": to,
        "samples": passes,
        "events": events,
        "malformed_lines": bad,
    })
}

fn range(passes: &[Value], key: &str) -> Option<(f64, f64)> {
    let v: Vec<f64> = passes.iter().filter_map(|p| p[key].as_f64()).collect();
    if v.is_empty() {
        return None;
    }
    Some((v.iter().cloned().fold(f64::INFINITY, f64::min), v.iter().cloned().fold(f64::NEG_INFINITY, f64::max)))
}

/// The summary for a terminal.
pub fn summary(passes: &[Value], events: &[Value], bad: usize, span: &str) -> String {
    let mut out = format!("lidguard history, the last {span}: {} passes, {} events", passes.len(), events.len());
    if bad > 0 {
        out += &format!(" ({bad} malformed lines skipped)");
    }
    out.push('\n');
    let on = passes.iter().filter(|p| p["on"] == true).count();
    out += &format!("  on for {on} of the passes\n");
    for (key, label, unit) in
        [("zone_c", "heat (hottest live zone)", " C"), ("battery_c", "battery", " C"), ("charge_pct", "charge", "%")]
    {
        match range(passes, key) {
            Some((lo, hi)) => out += &format!("  {label}: {lo} to {hi}{unit}\n"),
            None => out += &format!("  {label}: no readings\n"),
        }
    }
    let shown: Vec<&Value> = events.iter().rev().take(12).collect();
    if !shown.is_empty() {
        out += "  latest events:\n";
        for e in shown.into_iter().rev() {
            let t = e["t"].as_u64().map(lidguard_sys::utc_text).unwrap_or_default();
            let what = match e["kind"].as_str() {
                Some("off") => format!(
                    "off ({}){}: {}",
                    s(&e["reason"]),
                    if e["trip"] == true { ", a trip" } else { "" },
                    s(&e["detail"])
                ),
                Some("on") => match e["until"].as_u64() {
                    Some(u) => format!("on until {}", lidguard_sys::utc_text(u)),
                    None => "on until switched off or the next restart".into(),
                },
                Some("refused") => format!("refused ({}): {}", s(&e["reason"]), s(&e["detail"])),
                Some("config") => format!("config {}={}", s(&e["key"]), s(&e["value"])),
                other => other.unwrap_or("?").to_string(),
            };
            out += &format!("    {t}  {what}\n");
        }
    }
    out
}

fn s(v: &Value) -> String {
    match v {
        Value::String(t) => t.clone(),
        Value::Null => "?".into(),
        o => o.to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn since() {
        assert_eq!(since_seconds("24h"), Some(86400));
        assert_eq!(since_seconds("7d"), Some(7 * 86400));
        assert_eq!(since_seconds("1m"), Some(60));
        for bad in ["", "h", "0m", "31d", "2w", "1.5h", "-1h", "999999h"] {
            assert_eq!(since_seconds(bad), None, "{bad}");
        }
    }

    #[test]
    fn select_and_summarise() {
        let lines: Vec<String> = [
            r#"{"t":100,"kind":"pass","on":false,"zone_c":40.5,"battery_c":null,"charge_pct":80}"#,
            r#"{"t":200,"kind":"pass","on":true,"zone_c":55.0,"battery_c":null,"charge_pct":70}"#,
            r#"{"t":210,"kind":"off","reason":"timer","trip":false,"detail":"the timer ran out"}"#,
            "not json",
            r#"{"t":50,"kind":"pass"}"#,
        ]
        .iter()
        .map(|s| s.to_string())
        .collect();
        let (p, e, bad) = select(&lines, 90);
        assert_eq!((p.len(), e.len(), bad), (2, 1, 1));
        let text = summary(&p, &e, bad, "24h");
        assert!(text.contains("2 passes, 1 events (1 malformed lines skipped)"), "{text}");
        assert!(text.contains("heat (hottest live zone): 40.5 to 55 C"), "{text}");
        assert!(text.contains("battery: no readings"), "{text}");
        assert!(text.contains("off (timer): the timer ran out"), "{text}");
        assert_eq!(document(&p, &e, bad, 90, 300)["schema"], "lidguard-windows-history/0");
    }
}
