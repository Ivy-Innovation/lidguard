//! lidguard-service: the guard, as a Windows service running as LocalSystem.
//!
//! The service is the Windows counterpart of the macOS LaunchDaemon `lidguard-guard loop`: a pass every
//! `INTERVAL_SECONDS` on its own timer, the only part of lidguard that changes the power plan's lid action. Every pass
//! hands its readings to `lidguard_core::Guard` and carries out the actions that come back.
//!
//! This is the skeleton: it registers with the service control manager, runs its loop, answers stop and shutdown at
//! once rather than after the sleep, and changes nothing on the machine. The readings and the actions come next.

use lidguard_core::Config;

const VERSION: &str = env!("CARGO_PKG_VERSION");

#[cfg(windows)]
mod service {
    use std::ffi::OsString;
    use std::sync::mpsc::{self, RecvTimeoutError};
    use std::time::Duration;

    use windows_service::service::{
        ServiceControl, ServiceControlAccept, ServiceExitCode, ServiceState, ServiceStatus, ServiceType,
    };
    use windows_service::service_control_handler::{self, ServiceControlHandlerResult};
    use windows_service::{define_windows_service, service_dispatcher};

    pub const NAME: &str = "lidguard";

    define_windows_service!(ffi_service_main, service_main);

    /// Hand the process to the service control manager. Fails when not started by it.
    pub fn run() -> windows_service::Result<()> {
        service_dispatcher::start(NAME, ffi_service_main)
    }

    fn service_main(_args: Vec<OsString>) {
        if let Err(e) = run_service() {
            eprintln!("lidguard-service: {e}");
        }
    }

    fn status(state: ServiceState, accept: ServiceControlAccept) -> ServiceStatus {
        ServiceStatus {
            service_type: ServiceType::OWN_PROCESS,
            current_state: state,
            controls_accepted: accept,
            exit_code: ServiceExitCode::Win32(0),
            checkpoint: 0,
            wait_hint: Duration::default(),
            process_id: None,
        }
    }

    fn run_service() -> windows_service::Result<()> {
        let (stop_tx, stop_rx) = mpsc::channel();
        let handler = move |control| match control {
            ServiceControl::Stop | ServiceControl::Shutdown => {
                let _ = stop_tx.send(());
                ServiceControlHandlerResult::NoError
            }
            ServiceControl::Interrogate => ServiceControlHandlerResult::NoError,
            _ => ServiceControlHandlerResult::NotImplemented,
        };
        let handle = service_control_handler::register(NAME, handler)?;
        handle.set_service_status(status(
            ServiceState::Running,
            ServiceControlAccept::STOP | ServiceControlAccept::SHUTDOWN,
        ))?;
        let interval = Duration::from_secs(super::interval_seconds());
        // A pass, then wait one interval or until stop, whichever is first: stop is answered at once, never after
        // the wait. The pass goes here; until it does, the loop keeps its rhythm and changes nothing.
        while let Err(RecvTimeoutError::Timeout) = stop_rx.recv_timeout(interval) {}
        handle.set_service_status(status(ServiceState::Stopped, ServiceControlAccept::empty()))?;
        Ok(())
    }
}

/// The loop's interval: the configuration's default until the service reads its file.
fn interval_seconds() -> u64 {
    Config::default().interval_seconds() as u64
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.iter().map(String::as_str).collect::<Vec<_>>().as_slice() {
        ["version"] | ["--version"] => {
            println!("lidguard-service {VERSION}");
            return;
        }
        [] => {}
        _ => {
            eprintln!("usage: lidguard-service [version]  (the service control manager starts it with no arguments)");
            std::process::exit(64);
        }
    }
    #[cfg(windows)]
    if let Err(e) = service::run() {
        eprintln!("lidguard-service: {e} (it runs as a Windows service; install it with `lidguard install`)");
        std::process::exit(1);
    }
    #[cfg(not(windows))]
    {
        eprintln!("lidguard-service runs on Windows only (interval {} s)", interval_seconds());
        std::process::exit(1);
    }
}
