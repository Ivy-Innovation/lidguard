//! lidguard-service: the guard, as a Windows service running as LocalSystem.
//!
//! The Windows counterpart of the macOS LaunchDaemon `lidguard-guard loop`: a pass every `INTERVAL_SECONDS` on its
//! own timer, and the only part of lidguard that changes the power plan's lid action. It also answers the
//! `lidguard` command over the named pipe `\\.\pipe\lidguard`, which is open to the installing user and to
//! administrators only, with a fixed list of requests.
//!
//!   lidguard-service            run as the service (the service control manager starts it so)
//!   lidguard-service reset      the start-up task: put the lid action back if lidguard left it changed
//!   lidguard-service version

#[cfg(windows)]
mod engine;

const VERSION: &str = env!("CARGO_PKG_VERSION");

#[cfg(windows)]
mod service {
    use std::ffi::OsString;
    use std::sync::mpsc::{self, RecvTimeoutError, Sender};
    use std::time::{Duration, Instant};

    use windows_service::service::{
        ServiceControl, ServiceControlAccept, ServiceExitCode, ServiceState, ServiceStatus, ServiceType,
    };
    use windows_service::service_control_handler::{self, ServiceControlHandlerResult};
    use windows_service::{define_windows_service, service_dispatcher};

    use crate::engine::Engine;
    use lidguard_sys::files::Files;

    pub const NAME: &str = "lidguard";

    enum Msg {
        /// Stop: switch off first when asked to stop (a stopped guard cannot watch), not at a shutdown, where a timed
        /// run carries on after the restart.
        Stop {
            switch_off: bool,
        },
        Request(Vec<u8>, lidguard_sys::Caller, Sender<String>),
    }

    define_windows_service!(ffi_service_main, service_main);

    pub fn run() -> windows_service::Result<()> {
        service_dispatcher::start(NAME, ffi_service_main)
    }

    fn service_main(_args: Vec<OsString>) {
        if let Err(e) = run_service() {
            Files::standard().log(&lidguard_sys::utc_now(), &format!("ERROR: the service stopped: {e}"));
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
        let (tx, rx) = mpsc::channel::<Msg>();
        let stop_tx = tx.clone();
        let handler = move |control| match control {
            ServiceControl::Stop => {
                let _ = stop_tx.send(Msg::Stop { switch_off: true });
                ServiceControlHandlerResult::NoError
            }
            ServiceControl::Shutdown | ServiceControl::Preshutdown => {
                let _ = stop_tx.send(Msg::Stop { switch_off: false });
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

        let files = Files::standard();
        let mut engine = Engine::new(files.clone());
        engine.log(&format!(
            "service: started (lidguard {}), a pass every {} s",
            crate::VERSION,
            engine.interval_seconds()
        ));
        match lidguard_sys::PipeServer::create(engine.pipe_user.as_deref()) {
            Ok(pipe) => {
                let tx = tx.clone();
                std::thread::spawn(move || {
                    pipe.serve(|raw, caller| {
                        let (rtx, rrx) = mpsc::channel();
                        if tx.send(Msg::Request(raw.to_vec(), caller.clone(), rtx)).is_err() {
                            return r#"{"ok":false,"error":"the service is stopping"}"#.into();
                        }
                        rrx.recv_timeout(Duration::from_secs(60))
                            .unwrap_or_else(|_| r#"{"ok":false,"error":"the service did not answer"}"#.into())
                    })
                });
            }
            Err(e) => engine.log(&format!("ERROR: {e}; the command cannot reach the service")),
        }

        let mut next = Instant::now();
        loop {
            if Instant::now() >= next {
                engine.pass();
                next = Instant::now() + Duration::from_secs(engine.interval_seconds());
            }
            match rx.recv_timeout(Duration::from_millis(250)) {
                Ok(Msg::Stop { switch_off }) => {
                    if switch_off {
                        engine.switch_off_for_stop();
                    }
                    break;
                }
                Err(RecvTimeoutError::Disconnected) => break,
                Ok(Msg::Request(raw, caller, reply)) => {
                    let _ = reply.send(engine.handle(&raw, &caller));
                }
                Err(RecvTimeoutError::Timeout) => {}
            }
            engine.pump();
        }
        engine.log("service: stopped (the state stays; the next start or the reset task carries on)");
        handle.set_service_status(status(ServiceState::Stopped, ServiceControlAccept::empty()))?;
        Ok(())
    }

    pub fn installed() -> bool {
        use windows_service::service::ServiceAccess;
        use windows_service::service_manager::{ServiceManager, ServiceManagerAccess};
        ServiceManager::local_computer(None::<&str>, ServiceManagerAccess::CONNECT)
            .and_then(|m| m.open_service(NAME, ServiceAccess::QUERY_STATUS))
            .is_ok()
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.iter().map(String::as_str).collect::<Vec<_>>().as_slice() {
        ["version"] | ["--version"] => println!("lidguard-service {VERSION}"),
        #[cfg(windows)]
        ["reset"] => std::process::exit(engine::reset(lidguard_sys::files::Files::standard(), service::installed())),
        #[cfg(windows)]
        [] => {
            if let Err(e) = service::run() {
                eprintln!("lidguard-service: {e} (it runs as a Windows service; install it with `lidguard install`)");
                std::process::exit(1);
            }
        }
        _ => {
            eprintln!("usage: lidguard-service [reset | version]  (Windows only; the service control manager starts it with no arguments)");
            std::process::exit(64);
        }
    }
}
