//! The version resource Windows shows in a file's properties, and which code signing checks: product name, version
//! and description. Built on Windows hosts only (it needs the SDK's resource compiler).

fn main() {
    #[cfg(windows)]
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        let mut res = winresource::WindowsResource::new();
        res.set("ProductName", "lidguard")
            .set("FileDescription", "lidguard probe: reads what this laptop can tell lidguard")
            .set("CompanyName", "Ivy Innovation")
            .set("LegalCopyright", "MIT licence")
            .set_icon("../../tray/icons/icon.ico");
        res.compile().expect("the version resource");
    }
}
