//! Pavi — the "Normal" tab: the everyday assistant with hand gestures and voice (macOS only).
//!
//! Pavi is a native Swift app (folder `pavi/` of this repository) that is part of Agent Studio — there is no Pavi app of
//! its own any more: the macOS release carries it as `Contents/Helpers/Pavi.app`, a development build uses the one
//! `pavi/build.sh` puts into Agent Studio's folder. It runs beside the window as a helper (it needs its own rights for
//! camera, microphone and accessibility) and keeps running in the menu bar when the window is closed.
//! Agent Studio talks to it through a Unix socket (`~/Library/Application Support/Pavi/control.sock`, see
//! `pavi/Sources/Pavi/ControlServer.swift`): one line of JSON per connection, one line of JSON back.

use serde::Serialize;
use serde_json::Value;
use tauri::{AppHandle, Emitter};

#[derive(Serialize, Default)]
pub struct PaviInfo {
    /// Pavi exists only on the Mac.
    supported: bool,
    /// The Pavi.app Agent Studio would start (one that can be steered), if any.
    app: Option<String>,
    /// An older Pavi.app without the control socket was found.
    outdated: Option<String>,
    /// Pavi answers on the socket.
    connected: bool,
    /// A Pavi process runs (maybe an old one that does not answer).
    running: bool,
    /// The Pavi sources are on this computer (development build): Agent Studio can build Pavi.
    source: Option<String>,
    /// A Pavi app of its own from before (~/Applications or /Applications), which Agent Studio replaces.
    standalone: Option<String>,
}

#[cfg(target_os = "macos")]
mod mac {
    use super::*;
    use std::path::PathBuf;
    use std::io::{BufRead, BufReader, Write};
    use std::os::unix::net::UnixStream;
    use std::process::Command;
    use std::time::Duration;

    fn home() -> PathBuf { PathBuf::from(std::env::var_os("HOME").unwrap_or_default()) }

    pub fn socket() -> PathBuf { home().join("Library/Application Support/Pavi/control.sock") }

    pub fn call(req: &Value) -> Result<Value, String> {
        let mut s = UnixStream::connect(socket()).map_err(|e| format!("Pavi läuft nicht ({e})"))?;
        s.set_read_timeout(Some(Duration::from_secs(5))).ok();
        s.set_write_timeout(Some(Duration::from_secs(3))).ok();
        let mut line = serde_json::to_string(req).map_err(|e| e.to_string())?;
        line.push('\n');
        s.write_all(line.as_bytes()).map_err(|e| e.to_string())?;
        let mut answer = String::new();
        BufReader::new(s).read_line(&mut answer).map_err(|e| e.to_string())?;
        serde_json::from_str(&answer).map_err(|e| format!("Pavi: unklare Antwort ({e})"))
    }

    /// Pavi.app with the control socket? (`PaviControl` in its Info.plist)
    fn steerable(app: &std::path::Path) -> bool {
        std::fs::read_to_string(app.join("Contents/Info.plist")).map(|s| s.contains("PaviControl")).unwrap_or(false)
    }

    /// Pavi inside Agent Studio (`Contents/Helpers/Pavi.app`, macOS release).
    fn bundled() -> Option<PathBuf> {
        let exe = std::env::current_exe().ok()?;
        Some(exe.parent()?.parent()?.join("Helpers/Pavi.app"))
    }

    /// Where `pavi/build.sh` puts Pavi for a development build: Agent Studio's own folder, not ~/Applications.
    pub fn dev_app() -> PathBuf { home().join("Library/Application Support/com.agentstudio.app/Pavi/Pavi.app") }

    /// Pavi apps of their own from before Pavi was part of Agent Studio.
    pub fn standalone() -> Option<PathBuf> {
        [home().join("Applications/Pavi.app"), PathBuf::from("/Applications/Pavi.app")]
            .into_iter()
            .find(|p| p.join("Contents/Info.plist").is_file())
    }

    /// The Pavi of Agent Studio: the one inside the app, else the one of a development build. Never one of its own.
    pub fn find() -> (Option<PathBuf>, Option<PathBuf>) {
        let candidates: Vec<PathBuf> = bundled().into_iter().chain([dev_app()]).collect();
        let found: Vec<PathBuf> = candidates.into_iter().filter(|p| p.join("Contents/Info.plist").is_file()).collect();
        let good = found.iter().find(|p| steerable(p)).cloned();
        let old = if good.is_none() { found.into_iter().next() } else { None };
        (good, old)
    }

    pub fn running() -> bool {
        Command::new("/usr/bin/pgrep").args(["-x", "Pavi"]).output().map(|o| o.status.success()).unwrap_or(false)
    }

    /// The program files of the running Pavi processes.
    fn running_paths() -> Vec<PathBuf> {
        let Ok(o) = Command::new("/usr/bin/pgrep").args(["-x", "Pavi"]).output() else { return vec![] };
        String::from_utf8_lossy(&o.stdout)
            .split_whitespace()
            .filter_map(|pid| Command::new("/bin/ps").args(["-o", "comm=", "-p", pid]).output().ok())
            .map(|o| PathBuf::from(String::from_utf8_lossy(&o.stdout).trim()))
            .filter(|p| !p.as_os_str().is_empty())
            .collect()
    }

    /// A Pavi runs that is not Agent Studio's (e.g. the old app of its own in ~/Applications).
    fn foreign_running(app: &std::path::Path) -> bool {
        running_paths().iter().any(|p| !p.starts_with(app))
    }

    fn quit_all() {
        let _ = Command::new("/usr/bin/osascript").args(["-e", "tell application id \"app.pavi.Pavi\" to quit"]).output();
        for _ in 0..30 {
            if !running() { break; }
            std::thread::sleep(Duration::from_millis(100));
        }
    }

    /// Moves the old Pavi app of its own to the Trash (Finder, so it can be put back), after quitting it.
    pub fn retire_standalone() -> Result<(), String> {
        let Some(old) = standalone() else { return Ok(()) };
        if running_paths().iter().any(|p| p.starts_with(&old)) { quit_all(); }
        let script = format!("tell application \"Finder\" to delete (POSIX file \"{}\" as alias)",
            old.to_string_lossy().replace('\\', "\\\\").replace('"', "\\\""));
        let o = Command::new("/usr/bin/osascript").args(["-e", &script]).output().map_err(|e| e.to_string())?;
        if o.status.success() && !old.exists() { Ok(()) } else {
            Err(format!("Die alte Pavi-App ließ sich nicht in den Papierkorb legen: {}", String::from_utf8_lossy(&o.stderr).trim()))
        }
    }

    pub fn source() -> Option<PathBuf> {
        let p = PathBuf::from(concat!(env!("CARGO_MANIFEST_DIR"), "/../pavi"));
        p.join("build.sh").is_file().then(|| p.canonicalize().unwrap_or(p))
    }

    pub fn launch() -> Result<(), String> {
        let (app, _) = find();
        let app = app.ok_or("Pavi fehlt in dieser Agent-Studio-Version")?;
        let answers = call(&serde_json::json!({"cmd": "status"})).is_ok();
        if answers && !foreign_running(&app) { return Ok(()); }
        // An older Pavi (without the socket, or the app of its own) would keep the place: ask it to quit first.
        if running() { quit_all(); }
        let ok = Command::new("/usr/bin/open").arg("-g").arg(&app).status().map(|s| s.success()).unwrap_or(false);
        if !ok { return Err("Pavi ließ sich nicht starten".into()); }
        let started = std::time::SystemTime::now();
        let mut gone = 0;
        for _ in 0..50 {
            std::thread::sleep(Duration::from_millis(200));
            if call(&serde_json::json!({"cmd": "status"})).is_ok() { return Ok(()); }
            // Pavi ended right after the start (a crash): say so at once instead of waiting 10 s.
            gone = if running() { 0 } else { gone + 1 };
            if gone >= 8 { return Err(crash_reason(started)); }
        }
        Err("Pavi wurde gestartet, antwortet aber nicht".into())
    }

    /// Why Pavi ended right after the start, from macOS' crash report (written after `since`), if there is one.
    fn crash_reason(since: std::time::SystemTime) -> String {
        let dir = home().join("Library/Logs/DiagnosticReports");
        let report = std::fs::read_dir(&dir).into_iter().flatten().flatten()
            .filter(|e| e.file_name().to_string_lossy().starts_with("Pavi"))
            .filter_map(|e| Some((e.metadata().ok()?.modified().ok()?, e.path())))
            .filter(|(t, _)| *t >= since)
            .max_by_key(|(t, _)| *t)
            .and_then(|(_, p)| std::fs::read_to_string(p).ok());
        crash_text(report.as_deref())
    }

    pub fn crash_text(report: Option<&str>) -> String {
        match report {
            Some(r) if r.contains("UsageDescription") => "Pavi ist beim Start abgestürzt: macOS hat den Zugriff auf Kamera/Mikrofon \
                gesperrt, weil dieser Agent-Studio-Version die nötigen Angaben fehlen. Installiere die aktuelle Version von Agent Studio.".into(),
            Some(_) => "Pavi ist beim Start abgestürzt (Absturzbericht in ~/Library/Logs/DiagnosticReports).".into(),
            None => "Pavi hat sich gleich nach dem Start wieder beendet.".into(),
        }
    }
}

#[tauri::command]
pub async fn pavi_info() -> PaviInfo {
    #[cfg(target_os = "macos")]
    {
        tauri::async_runtime::spawn_blocking(|| {
            let (app, old) = mac::find();
            let connected = mac::call(&serde_json::json!({"cmd": "status"})).is_ok();
            PaviInfo {
                supported: true,
                app: app.map(|p| p.to_string_lossy().into_owned()),
                outdated: old.map(|p| p.to_string_lossy().into_owned()),
                connected,
                running: connected || mac::running(),
                source: mac::source().map(|p| p.to_string_lossy().into_owned()),
                standalone: mac::standalone().map(|p| p.to_string_lossy().into_owned()),
            }
        })
        .await
        .unwrap_or_default()
    }
    #[cfg(not(target_os = "macos"))]
    {
        PaviInfo::default()
    }
}

/// One request to Pavi, e.g. `{"cmd": "status"}` or `{"cmd": "ask", "text": "Wie wird das Wetter?"}`.
#[tauri::command]
pub async fn pavi_call(req: Value) -> Result<Value, String> {
    #[cfg(target_os = "macos")]
    {
        tauri::async_runtime::spawn_blocking(move || mac::call(&req)).await.map_err(|e| e.to_string())?
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = req;
        Err("Pavi gibt es nur auf dem Mac".into())
    }
}

#[tauri::command]
pub async fn pavi_launch() -> Result<(), String> {
    #[cfg(target_os = "macos")]
    {
        tauri::async_runtime::spawn_blocking(mac::launch).await.map_err(|e| e.to_string())?
    }
    #[cfg(not(target_os = "macos"))]
    {
        Err("Pavi gibt es nur auf dem Mac".into())
    }
}

/// Moves the old Pavi app of its own (~/Applications/Pavi.app) to the Trash: Pavi is part of Agent Studio now.
/// Settings, memory and history stay (they are in ~/Library/Application Support/Pavi).
#[tauri::command]
pub async fn pavi_retire_standalone() -> Result<(), String> {
    #[cfg(target_os = "macos")]
    {
        tauri::async_runtime::spawn_blocking(mac::retire_standalone).await.map_err(|e| e.to_string())?
    }
    #[cfg(not(target_os = "macos"))]
    {
        Ok(())
    }
}

/// Builds Pavi from `pavi/` and puts it into Agent Studio's folder (development builds only, needs the Xcode Command
/// Line Tools; see `mac::dev_app`). The output goes to the window as `pavi-build-output`, the end as `pavi-build-done` (true = it worked).
#[tauri::command]
pub fn pavi_build(app: AppHandle) -> Result<(), String> {
    #[cfg(target_os = "macos")]
    {
        use std::io::BufRead;
        use std::process::{Command, Stdio};
        let src = mac::source().ok_or("Die Pavi-Quellen fehlen")?;
        let mut child = Command::new("/bin/zsh")
            .arg(src.join("build.sh"))
            .current_dir(&src)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| e.to_string())?;
        let out = child.stdout.take();
        let err = child.stderr.take();
        let a2 = app.clone();
        if let Some(err) = err {
            std::thread::spawn(move || {
                for l in std::io::BufReader::new(err).lines().map_while(Result::ok) { let _ = a2.emit("pavi-build-output", l); }
            });
        }
        std::thread::spawn(move || {
            if let Some(out) = out {
                for l in std::io::BufReader::new(out).lines().map_while(Result::ok) { let _ = app.emit("pavi-build-output", l); }
            }
            let ok = child.wait().map(|s| s.success()).unwrap_or(false);
            let _ = app.emit("pavi-build-done", ok);
        });
        Ok(())
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = app;
        Err("Pavi gibt es nur auf dem Mac".into())
    }
}

/// Pavi's AI (Settings → Pavi): Claude or ChatGPT, for the Pavi app and Pavi in the other Studio apps
/// (`Studio/pavi.json`, see pavilink.rs).
#[tauri::command]
pub fn pavi_ai_get(app: AppHandle) -> crate::pavilink::Settings { crate::pavilink::settings(&app) }

/// Sets Pavi's AI: engine ("claude" / "chatgpt") and the models; the paths of the programs come from Agent Studio's own.
#[tauri::command]
pub fn pavi_ai_set(app: AppHandle, engine: String, claude_model: String, chatgpt_model: String) -> Result<crate::pavilink::Settings, String> {
    let p = crate::pavilink::file(&app).ok_or("no config folder")?;
    let mut s = crate::pavilink::read_from(&p);
    s.engine = if engine == "chatgpt" { "chatgpt".into() } else { "claude".into() };
    s.claude_model = clean_model(&claude_model);
    s.chatgpt_model = clean_model(&chatgpt_model);
    crate::pavilink::write_to(&p, &s)?;
    // A running Pavi reads the file before each question; nothing else to tell it.
    Ok(s)
}

/// A model name as it goes to a command line: letters, digits, ".", "-", "_" only.
fn clean_model(m: &str) -> String {
    m.trim().chars().filter(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_')).take(60).collect()
}

/// Agent Studio's own paths of `claude` and `codex` (Settings → Claude / ChatGPT) go to pavi.json too.
pub fn share_paths(app: &AppHandle, claude: &str, codex: &str) {
    let Some(p) = crate::pavilink::file(app) else { return };
    let mut s = crate::pavilink::read_from(&p);
    if s.claude == claude.trim() && s.codex == codex.trim() { return; }
    s.claude = claude.trim().into();
    s.codex = codex.trim().into();
    let _ = crate::pavilink::write_to(&p, &s);
}

#[cfg(all(test, target_os = "macos"))]
mod tests {
    use super::*;

    #[test]
    fn models_are_cleaned() {
        assert_eq!(clean_model(" gpt-6.1-sol "), "gpt-6.1-sol");
        assert_eq!(clean_model("sonnet; rm -rf ~"), "sonnetrm-rf");
    }

    #[test]
    fn socket_is_in_pavis_folder() {
        assert!(mac::socket().ends_with("Library/Application Support/Pavi/control.sock"));
    }

    #[test]
    fn never_an_app_of_its_own() {
        let (app, old) = mac::find();
        for p in app.iter().chain(old.iter()) {
            assert!(!p.starts_with(std::path::Path::new("/Applications")), "{p:?}");
            let home = std::path::PathBuf::from(std::env::var_os("HOME").unwrap_or_default());
            assert!(!p.starts_with(home.join("Applications")), "{p:?}");
        }
        assert!(mac::dev_app().ends_with("Application Support/com.agentstudio.app/Pavi/Pavi.app"));
    }

    #[test]
    fn crash_is_explained() {
        assert!(mac::crash_text(Some("must contain an NSCameraUsageDescription key")).contains("Kamera"));
        assert!(mac::crash_text(Some("EXC_BAD_ACCESS")).contains("abgestürzt"));
        assert!(mac::crash_text(None).contains("beendet"));
    }

    /// Pavi runs inside Agent Studio, so macOS asks Agent Studio's Info.plist for the camera / microphone texts.
    #[test]
    fn agent_studio_explains_pavis_privacy_access() {
        let plist = include_str!("../Info.plist");
        for key in ["NSCameraUsageDescription", "NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"] {
            assert!(plist.contains(key), "{key} missing in src-tauri/Info.plist");
        }
    }

    #[test]
    fn sources_are_found_in_the_repository() {
        assert!(mac::source().is_some(), "pavi/build.sh should be next to src-tauri");
    }
}
