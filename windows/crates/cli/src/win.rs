//! The command on Windows: install and uninstall (elevated, one UAC prompt), and the verbs that reach the service
//! over its pipe.

use std::ffi::OsString;
use std::fs;
use std::os::windows::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, Instant};

use lidguard_core::protocol::Request;
use lidguard_sys::files::Files;
use lidguard_sys::{self as sys, PipeError};
use serde_json::Value;
use windows_service::service::{
    ServiceAccess, ServiceAction, ServiceActionType, ServiceErrorControl, ServiceFailureActions,
    ServiceFailureResetPeriod, ServiceInfo, ServiceStartType, ServiceState, ServiceType,
};
use windows_service::service_manager::{ServiceManager, ServiceManagerAccess};

pub const SERVICE: &str = "lidguard";
const TASK: &str = r"lidguard\reset";
const EXES: [&str; 2] = ["lidguard.exe", "lidguard-service.exe"];

/// Where the installed copies live: only administrators can write there.
pub fn install_dir() -> PathBuf {
    std::env::var_os("ProgramFiles")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(r"C:\Program Files"))
        .join("lidguard")
}

/// What an elevated run writes for the unelevated one to print, since its own window is hidden.
pub struct Report {
    path: Option<PathBuf>,
    text: String,
}

impl Report {
    pub fn new(path: Option<PathBuf>) -> Self {
        Report { path, text: String::new() }
    }
    pub fn say(&mut self, line: impl AsRef<str>) {
        if self.path.is_none() {
            println!("{}", line.as_ref());
        }
        self.text += line.as_ref();
        self.text.push('\n');
    }
    pub fn finish(&self) {
        if let Some(p) = &self.path {
            let _ = fs::write(p, &self.text);
        }
    }
}

/// Run `args` again elevated and print what it reported. Returns its exit code.
pub fn elevate(args: &[String]) -> u8 {
    let report = std::env::temp_dir().join(format!("lidguard-elevated-{}.txt", std::process::id()));
    let _ = fs::remove_file(&report);
    let mut all = args.to_vec();
    all.push("--report".into());
    all.push(report.to_string_lossy().into_owned());
    println!("lidguard: asking Windows for administrator rights (UAC)...");
    match sys::run_elevated(&all) {
        Ok(code) => {
            match fs::read_to_string(&report) {
                Ok(t) => print!("{t}"),
                Err(_) => println!("lidguard: the elevated run left no report (exit {code})"),
            }
            let _ = fs::remove_file(&report);
            code.min(255) as u8
        }
        Err(e) => {
            eprintln!("lidguard: {e}");
            1
        }
    }
}

fn run(cmd: &str, args: &[&str], raw: Option<&str>) -> Result<String, String> {
    let mut c = Command::new(cmd);
    c.args(args);
    if let Some(r) = raw {
        c.raw_arg(r);
    }
    let out = c.output().map_err(|e| format!("{cmd}: {e}"))?;
    let text = String::from_utf8_lossy(&out.stdout).into_owned() + &String::from_utf8_lossy(&out.stderr);
    if out.status.success() {
        Ok(text)
    } else {
        Err(format!("{cmd} failed: {}", text.trim()))
    }
}

fn manager(access: ServiceManagerAccess) -> Result<ServiceManager, String> {
    ServiceManager::local_computer(None::<&str>, access).map_err(|e| format!("the service manager: {e}"))
}

/// Whether the service is installed, and whether it runs.
pub fn service_state() -> Option<ServiceState> {
    let m = manager(ServiceManagerAccess::CONNECT).ok()?;
    let s = m.open_service(SERVICE, ServiceAccess::QUERY_STATUS).ok()?;
    s.query_status().ok().map(|st| st.current_state)
}

fn stop_service(r: &mut Report) {
    let Ok(m) = manager(ServiceManagerAccess::CONNECT) else { return };
    let Ok(s) = m.open_service(SERVICE, ServiceAccess::QUERY_STATUS | ServiceAccess::STOP) else { return };
    if s.query_status().map(|st| st.current_state != ServiceState::Stopped).unwrap_or(false) {
        let _ = s.stop();
        let until = Instant::now() + Duration::from_secs(20);
        while Instant::now() < until
            && s.query_status().map(|st| st.current_state != ServiceState::Stopped).unwrap_or(false)
        {
            std::thread::sleep(Duration::from_millis(250));
        }
        r.say("stopped the running service");
    }
}

/// `lidguard install`, elevated.
pub fn install(for_sid: Option<&str>, r: &mut Report) -> Result<(), String> {
    if !sys::is_admin() {
        return Err("install runs elevated".into());
    }
    let sid = match for_sid {
        Some(s) => s.to_string(),
        None => sys::current_user_sid().unwrap_or_default(),
    };
    if !sys::valid_user_sid(&sid) {
        return Err(format!("not a user account to open the pipe to: {sid}"));
    }
    let here = std::env::current_exe().map_err(|e| e.to_string())?;
    let from = here.parent().ok_or("no folder for this program")?.to_path_buf();
    for exe in EXES {
        if !from.join(exe).is_file() {
            return Err(format!("{} is missing beside this program", exe));
        }
    }
    stop_service(r);
    let dest = install_dir();
    fs::create_dir_all(&dest).map_err(|e| format!("{}: {e}", dest.display()))?;
    if !same_dir(&from, &dest) {
        for exe in EXES {
            fs::copy(from.join(exe), dest.join(exe)).map_err(|e| format!("copying {exe}: {e}"))?;
        }
        r.say(format!("copied the command and the service to {}", dest.display()));
    }
    let files = Files::standard();
    fs::create_dir_all(&files.dir).map_err(|e| format!("{}: {e}", files.dir.display()))?;
    let dir = files.dir.to_string_lossy().into_owned();
    // SYSTEM and Administrators full control, Users read; nothing inherited from ProgramData.
    run(
        "icacls",
        &[
            &dir,
            "/inheritance:r",
            "/grant:r",
            "*S-1-5-18:(OI)(CI)F",
            "*S-1-5-32-544:(OI)(CI)F",
            "*S-1-5-32-545:(OI)(CI)RX",
        ],
        None,
    )?;
    run("icacls", &[&dir, "/setowner", "*S-1-5-32-544", "/T", "/C", "/Q"], None)?;
    files.write("pipe-user", &format!("{sid}\n")).map_err(|e| e.to_string())?;
    r.say(format!("state folder {dir}: administrators write, users read"));

    let service_exe = dest.join("lidguard-service.exe");
    let m = manager(ServiceManagerAccess::CONNECT | ServiceManagerAccess::CREATE_SERVICE)?;
    let info = ServiceInfo {
        name: OsString::from(SERVICE),
        display_name: OsString::from("lidguard guard"),
        service_type: ServiceType::OWN_PROCESS,
        start_type: ServiceStartType::AutoStart,
        error_control: ServiceErrorControl::Normal,
        executable_path: service_exe.clone(),
        launch_arguments: vec![],
        dependencies: vec![],
        account_name: None,
        account_password: None,
    };
    let access = ServiceAccess::QUERY_STATUS | ServiceAccess::START | ServiceAccess::CHANGE_CONFIG;
    let service = match m.open_service(SERVICE, access) {
        Ok(s) => {
            s.change_config(&info).map_err(|e| format!("updating the service: {e}"))?;
            s
        }
        Err(_) => m.create_service(&info, access).map_err(|e| format!("creating the service: {e}"))?,
    };
    let _ = service.set_description("Watches heat, battery and the lid while lidguard keeps the laptop running with the lid closed, and puts the lid action back.");
    let restart = ServiceAction { action_type: ServiceActionType::Restart, delay: Duration::from_secs(10) };
    service
        .update_failure_actions(ServiceFailureActions {
            reset_period: ServiceFailureResetPeriod::After(Duration::from_secs(86400)),
            reboot_msg: None,
            command: None,
            actions: Some(vec![restart.clone(), restart.clone(), restart]),
        })
        .map_err(|e| format!("setting restart on failure: {e}"))?;
    let tr = format!("/TR \"\\\"{}\\\" reset\"", service_exe.display());
    run("schtasks", &["/Create", "/F", "/TN", TASK, "/SC", "ONSTART", "/RU", "SYSTEM", "/RL", "HIGHEST"], Some(&tr))?;
    r.say("the start-up reset task is in place");
    service.start::<&str>(&[]).map_err(|e| format!("starting the service: {e}"))?;
    let until = Instant::now() + Duration::from_secs(20);
    while Instant::now() < until {
        if sys::request("version").is_ok() {
            r.say("installed: the guard is running. `lidguard on 2h` switches lid-closed running on.");
            return Ok(());
        }
        std::thread::sleep(Duration::from_millis(300));
    }
    Err("the service started but does not answer on its pipe; see %ProgramData%\\lidguard\\lidguard.log".into())
}

fn same_dir(a: &Path, b: &Path) -> bool {
    match (a.canonicalize(), b.canonicalize()) {
        (Ok(a), Ok(b)) => a == b,
        _ => false,
    }
}

/// `lidguard uninstall`, elevated: switch off, put the lid action back, remove the service, the task, the state
/// and the installed copies. The log and the configuration stay, as on the Mac.
pub fn uninstall(r: &mut Report) -> Result<(), String> {
    if !sys::is_admin() {
        return Err("uninstall runs elevated".into());
    }
    match sys::request(&Request::Off.to_line()) {
        Ok(_) => r.say("switched off"),
        Err(PipeError::NotRunning) => r.say("the service was not running"),
        Err(e) => r.say(format!("could not reach the service ({e:?}); putting things back directly")),
    }
    let files = Files::standard();
    if let Some(saved) = files.saved() {
        let current = match sys::lid_actions(&saved.scheme) {
            (Ok(ac), Ok(dc)) => lidguard_core::LidActions { ac, dc },
            _ => saved.actions,
        };
        let target = saved.actions.restore_onto(current);
        sys::write_lid_actions(&saved.scheme, target.ac, target.dc)
            .map_err(|e| format!("putting the lid action back: {e}; nothing was removed"))?;
        r.say(format!("lid action put back ({})", target.words()));
    }
    stop_service(r);
    if let Ok(m) = manager(ServiceManagerAccess::CONNECT) {
        if let Ok(s) = m.open_service(SERVICE, ServiceAccess::DELETE) {
            s.delete().map_err(|e| format!("removing the service: {e}"))?;
            r.say("removed the service");
        }
    }
    if run("schtasks", &["/Delete", "/F", "/TN", TASK], None).is_ok() {
        r.say("removed the start-up reset task");
    }
    if let Ok(entries) = fs::read_dir(&files.dir) {
        for e in entries.flatten() {
            let name = e.file_name().to_string_lossy().into_owned();
            if !name.starts_with("lidguard.log") && name != "lidguard.conf" {
                let _ = fs::remove_file(e.path());
            }
        }
    }
    let dest = install_dir();
    for exe in EXES {
        let p = dest.join(exe);
        // a copy in use (this command, run from there) goes at the next restart
        if p.exists() && fs::remove_file(&p).is_err() {
            sys::delete_at_restart(&p);
        }
    }
    let _ = fs::remove_dir(&dest);
    r.say(format!("uninstalled. Left in place: the log and any configuration in {}.", files.dir.display()));
    Ok(())
}

/// Send a request to the service. A refusal by the pipe means this account is not the one lidguard was installed
/// for; the caller may then elevate.
pub fn ask(req: &Request) -> Result<Value, PipeError> {
    let text = sys::request(&req.to_line())?;
    serde_json::from_str(&text).map_err(|_| PipeError::Other(format!("an unreadable answer: {text}")))
}
