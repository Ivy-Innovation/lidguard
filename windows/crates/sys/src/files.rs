//! lidguard's files under `%ProgramData%\lidguard\`. The installer gives the directory an ACL of SYSTEM and
//! Administrators full control and Users read, so the service's state and configuration can only be changed by an
//! administrator, and `lidguard status` and `history` can read them. Every write is atomic: a reader sees the old
//! file or the new one.

use std::fs;
use std::io::Write;
use std::path::PathBuf;

use lidguard_core::LidActions;

/// History files are rotated at this size, and this many old ones kept.
const HISTORY_SEGMENT_BYTES: u64 = 1024 * 1024;
const LOG_MAX_BYTES: u64 = 1024 * 1024;

#[derive(Clone, Debug)]
pub struct Files {
    pub dir: PathBuf,
}

/// The lid actions kept at switch-on, with the power scheme they were read from.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Saved {
    pub scheme: String,
    pub actions: LidActions,
}

impl Files {
    pub fn new(dir: impl Into<PathBuf>) -> Self {
        Files { dir: dir.into() }
    }

    /// `%ProgramData%\lidguard`.
    pub fn standard() -> Self {
        let base =
            std::env::var_os("ProgramData").map(PathBuf::from).unwrap_or_else(|| PathBuf::from(r"C:\ProgramData"));
        Files::new(base.join("lidguard"))
    }

    pub fn path(&self, name: &str) -> PathBuf {
        self.dir.join(name)
    }

    pub fn read(&self, name: &str) -> Option<String> {
        let p = self.path(name);
        let meta = fs::symlink_metadata(&p).ok()?;
        if !meta.is_file() || meta.len() > 4 * 1024 * 1024 {
            return Some(String::from("\u{0}unreadable"));
        }
        fs::read_to_string(p).ok()
    }

    pub fn exists(&self, name: &str) -> bool {
        self.path(name).exists()
    }

    pub fn write(&self, name: &str, text: &str) -> std::io::Result<()> {
        fs::create_dir_all(&self.dir)?;
        let tmp = self.path(&format!(".{name}.{}", std::process::id()));
        {
            let mut f = fs::File::create(&tmp)?;
            f.write_all(text.as_bytes())?;
            f.sync_all()?;
        }
        fs::rename(&tmp, self.path(name))
    }

    pub fn remove(&self, name: &str) {
        let _ = fs::remove_file(self.path(name));
    }

    pub fn saved(&self) -> Option<Saved> {
        let text = self.read("saved-lid-actions")?;
        let get = |k: &str| text.lines().find_map(|l| l.strip_prefix(&format!("{k}="))).map(str::to_string);
        let num = |k: &str| get(k).and_then(|v| v.parse::<u32>().ok()).filter(|v| *v <= 3);
        let scheme =
            get("scheme").filter(|s| s.len() == 36 && s.bytes().all(|b| b.is_ascii_hexdigit() || b == b'-'))?;
        Some(Saved { scheme, actions: LidActions { ac: num("ac")?, dc: num("dc")? } })
    }

    pub fn save(&self, s: &Saved) -> std::io::Result<()> {
        self.write("saved-lid-actions", &format!("scheme={}\nac={}\ndc={}\n", s.scheme, s.actions.ac, s.actions.dc))
    }

    pub fn mark(&self, name: &str) {
        if !self.exists(name) {
            let _ = self.write(name, "");
        }
    }

    /// Append one line to the history, rotating it by size: history.jsonl, then history.1.jsonl (newest) up to
    /// `keep` old files.
    pub fn history_append(&self, line: &str, keep: usize) {
        let _ = fs::create_dir_all(&self.dir);
        let p = self.path("history.jsonl");
        if fs::metadata(&p).map(|m| m.len() > HISTORY_SEGMENT_BYTES).unwrap_or(false) {
            for i in (1..keep).rev() {
                let _ = fs::rename(
                    self.path(&format!("history.{i}.jsonl")),
                    self.path(&format!("history.{}.jsonl", i + 1)),
                );
            }
            let _ = fs::rename(&p, self.path("history.1.jsonl"));
            let _ = fs::remove_file(self.path(&format!("history.{}.jsonl", keep + 1)));
        }
        if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(&p) {
            let _ = writeln!(f, "{line}");
        }
    }

    /// Every history line, oldest first.
    pub fn history_lines(&self) -> Vec<String> {
        let mut files: Vec<PathBuf> =
            (1..=64).map(|i| self.path(&format!("history.{i}.jsonl"))).filter(|p| p.exists()).collect();
        files.reverse();
        files.push(self.path("history.jsonl"));
        files
            .iter()
            .filter_map(|p| fs::read_to_string(p).ok())
            .flat_map(|t| t.lines().map(str::to_string).collect::<Vec<_>>())
            .collect()
    }

    /// A line in lidguard.log, kept to about a megabyte with one old file.
    pub fn log(&self, stamp: &str, line: &str) {
        let _ = fs::create_dir_all(&self.dir);
        let p = self.path("lidguard.log");
        if fs::metadata(&p).map(|m| m.len() > LOG_MAX_BYTES).unwrap_or(false) {
            let _ = fs::rename(&p, self.path("lidguard.log.1"));
        }
        if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(&p) {
            let _ = writeln!(f, "{stamp} {line}");
        }
    }

    /// The configuration file with KEY set to VALUE: the key's line replaced, or added.
    pub fn config_with(current: &str, key: &str, value: u32) -> String {
        let mut out = String::new();
        let mut done = false;
        for line in current.lines() {
            let k = line.split('=').next().unwrap_or("").trim();
            if k == key && !line.trim_start().starts_with('#') {
                if !done {
                    out += &format!("{key}={value}\n");
                    done = true;
                }
            } else {
                out += line;
                out.push('\n');
            }
        }
        if !done {
            if out.is_empty() {
                out += "# lidguard for Windows: `lidguard config KEY VALUE` writes this file. Each line is KEY=whole number.\n";
            }
            out += &format!("{key}={value}\n");
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(name: &str) -> Files {
        let d = std::env::temp_dir().join(format!("lidguard-files-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        Files::new(d)
    }

    #[test]
    fn saved_lid_actions_round_trip_and_reject_junk() {
        let f = tmp("saved");
        assert_eq!(f.saved(), None);
        let s = Saved { scheme: "381b4222-f694-41f0-9685-ff5bb260df2e".into(), actions: LidActions { ac: 1, dc: 2 } };
        f.save(&s).unwrap();
        assert_eq!(f.saved(), Some(s));
        f.write("saved-lid-actions", "scheme=nope\nac=1\ndc=2\n").unwrap();
        assert_eq!(f.saved(), None);
        f.write("saved-lid-actions", "scheme=381b4222-f694-41f0-9685-ff5bb260df2e\nac=9\ndc=2\n").unwrap();
        assert_eq!(f.saved(), None);
    }

    #[test]
    fn history_rotates_and_reads_oldest_first() {
        let f = tmp("history");
        let big = "x".repeat(600 * 1024);
        f.history_append("first", 3);
        f.history_append(&big, 3);
        f.history_append(&big, 3);
        f.history_append("after-rotation", 3);
        let lines = f.history_lines();
        assert_eq!(lines.first().map(String::as_str), Some("first"));
        assert_eq!(lines.last().map(String::as_str), Some("after-rotation"));
        assert!(f.exists("history.1.jsonl"));
    }

    #[test]
    fn config_with_replaces_or_adds_one_key() {
        assert_eq!(Files::config_with("", "MAX_HOURS", 8).lines().last(), Some("MAX_HOURS=8"));
        let c = Files::config_with("# note\nMAX_HOURS=4\nNOTIFY=0\nMAX_HOURS=5\n", "MAX_HOURS", 8);
        assert_eq!(c, "# note\nMAX_HOURS=8\nNOTIFY=0\n");
        assert_eq!(Files::config_with("NOTIFY=0\n", "MAX_HOURS", 8), "NOTIFY=0\nMAX_HOURS=8\n");
    }

    #[test]
    fn a_directory_in_place_of_a_file_reads_as_unreadable() {
        let f = tmp("dir");
        fs::create_dir_all(f.path("state")).unwrap();
        assert_eq!(f.read("state").as_deref(), Some("\u{0}unreadable"));
    }
}
