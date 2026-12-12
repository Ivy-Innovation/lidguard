//! lidguard-tray: the tray icon and its panel, a thin client of the `lidguard` command that decides nothing itself.
//!
//! The skeleton: a tray icon with the guard on its night tile, a menu, and a panel in WebView2 drawn with the site's
//! CSS. Left click shows or hides the panel; closing it hides it. The panel shows no readings yet: the service it will
//! read them from comes first.

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Manager, WindowEvent};

fn toggle_panel(app: &AppHandle) {
    let Some(panel) = app.get_webview_window("panel") else { return };
    if panel.is_visible().unwrap_or(false) {
        let _ = panel.hide();
    } else {
        let _ = panel.show();
        let _ = panel.set_focus();
    }
}

fn main() {
    tauri::Builder::default()
        .setup(|app| {
            let show = MenuItem::with_id(app, "panel", "Show lidguard", true, None::<&str>)?;
            let quit =
                MenuItem::with_id(app, "quit", "Quit the tray app (the guard keeps running)", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&show, &quit])?;
            let icon = app.default_window_icon().cloned().ok_or("the bundle has no icon")?;
            TrayIconBuilder::with_id("lidguard")
                .icon(icon)
                .tooltip("lidguard")
                .menu(&menu)
                .show_menu_on_left_click(false)
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "panel" => toggle_panel(app),
                    "quit" => app.exit(0),
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left, button_state: MouseButtonState::Up, ..
                    } = event
                    {
                        toggle_panel(tray.app_handle());
                    }
                })
                .build(app)?;
            Ok(())
        })
        .on_window_event(|window, event| {
            if let WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
                let _ = window.hide();
            }
        })
        .run(tauri::generate_context!())
        .expect("lidguard-tray could not start");
}
