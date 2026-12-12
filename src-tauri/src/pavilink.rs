//! Pavi in every Studio app (the same file in every app; JS: shared-link/pavilink.js). Until now the AI of the Studio
//! apps went through Agent Studio, so it had to be installed. With this file an app asks **Pavi** itself: Claude Code
//! (`claude -p`) or ChatGPT (OpenAI's Codex CLI, `codex exec`) runs right from the app, with the person's own sign-in,
//! as a Pavi that is made for just the app's task (e.g. "proofread texts" in Markdown Studio) — no Agent Studio needed.
//!
//! Which AI Pavi uses is one setting for all apps and the Pavi app itself: `<config dir>/Studio/pavi.json` (next to
//! shared.json), set in Agent Studio (Settings → Pavi):
//! `{"engine": "claude" | "chatgpt", "claudeModel": "", "chatgptModel": "", "claude": "<own path>", "codex": "<own path>"}`.
//! Without the file Pavi takes Claude, else ChatGPT — whichever is there.
//!
//! Rights: Pavi in an app may only read (the files and folders the app names) and has no internet unless the app asks
//! for it; what comes back is taken over by the app itself. No key or password is stored.

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::Mutex;
use tauri::{AppHandle, Emitter, Manager};

/// The one setting of Pavi's AI (pavi.json).
#[derive(Deserialize, Serialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct Settings {
    /// "claude" or "chatgpt" ("" = Claude first).
    pub engine: String,
    pub claude_model: String,
    pub chatgpt_model: String,
    /// Own paths of the programs (when they are not where they usually are).
    pub claude: String,
    pub codex: String,
}

pub fn file(app: &AppHandle) -> Option<PathBuf> {
    // Debug builds only: test copies use their own folder (like shared.rs and agentlink.rs), never the real one.
    #[cfg(debug_assertions)]
    if let Ok(d) = std::env::var("STUDIO_SHARED_DIR") { return Some(PathBuf::from(d).join("pavi.json")); }
    app.path().config_dir().ok().map(|d| d.join("Studio").join("pavi.json"))
}

pub fn read_from(p: &Path) -> Settings {
    std::fs::read_to_string(p).ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default()
}

pub fn write_to(p: &Path, s: &Settings) -> Result<(), String> {
    if let Some(d) = p.parent() { std::fs::create_dir_all(d).map_err(|e| e.to_string())?; }
    let tmp = p.with_extension("tmp");
    std::fs::write(&tmp, serde_json::to_string_pretty(s).map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
    std::fs::rename(&tmp, p).map_err(|e| e.to_string())
}

pub fn settings(app: &AppHandle) -> Settings { file(app).map(|p| read_from(&p)).unwrap_or_default() }

fn command(program: impl AsRef<std::ffi::OsStr>) -> Command {
    #[allow(unused_mut)]
    let mut c = Command::new(program);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        c.creation_flags(0x0800_0000);
    }
    c
}

fn home() -> PathBuf { std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" }).map(PathBuf::from).unwrap_or_default() }

fn on_path(name: &str) -> Option<PathBuf> {
    let found = if cfg!(windows) {
        command("where").arg(name).output().ok()
    } else {
        let sh = std::env::var("SHELL").unwrap_or_else(|_| "/bin/sh".into());
        command(sh).args(["-lc", &format!("command -v {name}")]).output().ok()
    }?;
    String::from_utf8_lossy(&found.stdout).lines().map(str::trim).map(PathBuf::from).find(|p| p.is_file())
}

/// Where `claude` is: the own path, else the usual places (installer, npm, Homebrew, the Claude desktop app's own copy),
/// else what the login shell finds. The same search as in Agent Studio.
pub fn find_claude(own: &str) -> Option<PathBuf> {
    if !own.trim().is_empty() { return Some(PathBuf::from(own.trim())).filter(|p| p.is_file()); }
    let home = home();
    let mut c: Vec<PathBuf> = Vec::new();
    if cfg!(windows) {
        c.push(home.join(".local").join("bin").join("claude.exe"));
        if let Some(a) = std::env::var_os("APPDATA") { c.push(PathBuf::from(a).join("npm").join("claude.cmd")); }
    } else {
        c.extend([home.join(".local/bin/claude"), home.join(".claude/local/claude"), "/opt/homebrew/bin/claude".into(), "/usr/local/bin/claude".into(),
            home.join(".npm-global/bin/claude"), home.join(".bun/bin/claude")]);
    }
    if let Some(p) = c.into_iter().find(|p| p.is_file()) { return Some(p); }
    #[cfg(target_os = "macos")]
    if let Some(p) = desktop_copy(&home.join("Library/Application Support/Claude/claude-code")) { return Some(p); }
    on_path("claude")
}

#[cfg(target_os = "macos")]
fn desktop_copy(dir: &Path) -> Option<PathBuf> {
    let ver = |s: &str| s.split('.').map(|x| x.parse::<u32>().unwrap_or(0)).collect::<Vec<_>>();
    let mut vs: Vec<PathBuf> = std::fs::read_dir(dir).ok()?.flatten().map(|e| e.path()).filter(|p| p.is_dir()).collect();
    vs.sort_by_key(|p| ver(&p.file_name().unwrap_or_default().to_string_lossy()));
    vs.iter().rev().find_map(|v| std::fs::read_dir(v).ok()?.flatten().map(|e| e.path().join("claude.app/Contents/MacOS/claude")).find(|p| p.is_file()))
}

/// Where `codex` (for ChatGPT) is: the own path, else the usual places (npm, Homebrew, the Codex app), else the login shell.
pub fn find_codex(own: &str) -> Option<PathBuf> {
    if !own.trim().is_empty() { return Some(PathBuf::from(own.trim())).filter(|p| p.is_file()); }
    let home = home();
    let mut c: Vec<PathBuf> = Vec::new();
    if cfg!(windows) {
        if let Some(a) = std::env::var_os("APPDATA") { c.push(PathBuf::from(a).join("npm").join("codex.cmd")); }
    } else {
        c.extend([home.join(".local/bin/codex"), "/opt/homebrew/bin/codex".into(), "/usr/local/bin/codex".into(), home.join(".npm-global/bin/codex"),
            home.join(".bun/bin/codex"), "/Applications/Codex.app/Contents/Resources/codex".into()]);
    }
    c.into_iter().find(|p| p.is_file()).or_else(|| on_path("codex"))
}

/// Which AI answers: the one set when it is there, else the other one (Claude first); "" = none.
pub fn engine(wish: &str, claude: bool, codex: bool) -> &'static str {
    match (wish, claude, codex) {
        ("chatgpt", _, true) => "chatgpt",
        (_, true, _) => "claude",
        (_, _, true) => "chatgpt",
        _ => "",
    }
}

/// Removes what a surrounding Claude Code session put into the environment, so the run uses its own sign-in.
fn clean_env(c: &mut Command) {
    for (k, _) in std::env::vars_os() {
        let k = k.to_string_lossy();
        if k == "CLAUDECODE" || k.starts_with("CLAUDE_CODE_") || k.starts_with("CLAUDE_AGENT_SDK") || k == "CLAUDE_PID" || k == "CLAUDE_EFFORT" {
            c.env_remove(k.as_ref());
        }
    }
}

/// A request of an app to Pavi.
#[derive(Deserialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct Ask {
    pub id: String,
    /// The app's name ("Markdown Studio").
    pub app: String,
    /// What Pavi is there for in this app, in a few words ("Texte gegenlesen, zusammenfassen und verbessern").
    pub role: String,
    /// The request itself (the app puts the selection or text in it).
    pub task: String,
    /// Files Pavi may read (their folders are allowed).
    pub files: Vec<String>,
    /// Where Pavi starts (a folder of the app's documents); else the app's own data folder.
    pub dir: String,
    /// "de" or "en".
    pub lang: String,
    /// Internet (web search) allowed.
    pub web: bool,
}

/// What Pavi is told in an app: who it is, the one task it is there for, its rights and the language.
pub fn system_prompt(a: &Ask) -> String {
    let de = a.lang != "en";
    let app = if a.app.trim().is_empty() { "Studio" } else { a.app.trim() };
    let role = a.role.trim();
    if de {
        let mut s = format!("Du bist Pavi, der KI-Helfer in {app} (einer App der Studio-Reihe) — ohne Fenster, niemand kann dir während der Antwort antworten.");
        if !role.is_empty() {
            s += &format!(" Hier bist du nur für diese Aufgabe da: {role}. Bleib bei dieser Aufgabe; was nicht dazugehört, lehnst du in einem Satz freundlich ab und sagst, dass Pavi am Mac oder Agent Studio dabei hilft.");
        }
        s += " Du darfst nur Dateien lesen (die genannten Dateien und Ordner) und nichts ändern";
        s += if a.web { "; das Internet darfst du nutzen." } else { " und nicht ins Internet." };
        s += &format!(" {app} übernimmt deine Antwort selbst. Halte dich genau an das verlangte Format, antworte richtig, knapp und auf Deutsch.");
        s
    } else {
        let mut s = format!("You are Pavi, the AI helper in {app} (an app of the Studio family) — without a window, nobody can answer you while you answer.");
        if !role.is_empty() {
            s += &format!(" Here you are only there for this task: {role}. Keep to it; anything else you decline kindly in one sentence and say that Pavi on the Mac or Agent Studio helps with that.");
        }
        s += " You may only read files (the files and folders named) and change nothing";
        s += if a.web { "; you may use the internet." } else { " and not use the internet." };
        s += &format!(" {app} takes over your answer itself. Keep exactly to the format asked for, answer correctly, briefly and in English.");
        s
    }
}

/// The arguments of `claude` for one request (the prompt goes to its input): read-only, no settings of the person's own.
pub fn claude_args(a: &Ask, extra_dirs: &[String], model: &str) -> Vec<String> {
    let mut allow = vec!["Read", "Glob", "Grep", "LS"];
    let mut deny = vec!["Bash", "Edit", "Write", "MultiEdit", "NotebookEdit"];
    if a.web { allow.extend(["WebFetch", "WebSearch"]); } else { deny.extend(["WebFetch", "WebSearch"]); }
    let settings = json!({"permissions": {"allow": allow, "deny": deny, "additionalDirectories": extra_dirs}});
    let mut v: Vec<String> = ["-p", "--output-format", "json", "--permission-mode", "dontAsk", "--setting-sources", ""].map(String::from).to_vec();
    v.extend(["--settings".into(), settings.to_string(), "--append-system-prompt".into(), system_prompt(a)]);
    if !model.trim().is_empty() { v.extend(["--model".into(), model.trim().into()]); }
    v
}

/// A value for `codex -c key=value` (TOML; a JSON string is a valid TOML string).
fn toml_str(s: &str) -> String { serde_json::to_string(s).unwrap_or_else(|_| "\"\"".into()) }

/// The arguments of `codex` for one request (the prompt goes to its input): read-only sandbox, no config or rules of
/// the person's own. Images are given to it directly (it can't look at them with its shell).
pub fn codex_args(a: &Ask, images: &[String], model: &str) -> Vec<String> {
    let mut v: Vec<String> = vec!["exec".into()];
    // `--image` takes several values, so it comes before the other options (which end it).
    for i in images { v.extend(["--image".into(), i.clone()]); }
    v.extend(["--json", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules", "--sandbox", "read-only"].map(String::from));
    for (k, val) in [("approval_policy", toml_str("never")), ("web_search", toml_str(if a.web { "live" } else { "disabled" })),
        ("developer_instructions", toml_str(&system_prompt(a)))] {
        v.extend(["-c".into(), format!("{k}={val}")]);
    }
    if !model.trim().is_empty() && model.trim() != "chatgpt" { v.extend(["--model".into(), model.trim().into()]); }
    v.push("-".into());
    v
}

/// Claude's answer from its JSON output: (text, is it an error).
pub fn claude_result(out: &str) -> (String, bool) {
    // The JSON result is the last line that parses (some versions print warnings before it).
    for line in out.lines().rev() {
        if let Ok(j) = serde_json::from_str::<Value>(line.trim()) {
            if j.get("type").and_then(Value::as_str) == Some("result") || j.get("result").is_some() {
                let text = j.get("result").and_then(Value::as_str).unwrap_or("").trim().to_string();
                let err = j.get("is_error").and_then(Value::as_bool).unwrap_or(false) || j.get("subtype").and_then(Value::as_str).is_some_and(|s| s.starts_with("error"));
                return (text, err);
            }
        }
    }
    (out.trim().chars().take(2000).collect(), true)
}

/// Codex's answer from `codex exec --json` (one event per line): the agent's last message, or the error.
pub fn codex_result(out: &str) -> (String, bool) {
    let (mut last, mut error, mut failed) = (String::new(), String::new(), false);
    for line in out.lines() {
        let Ok(j) = serde_json::from_str::<Value>(line.trim()) else { continue };
        let msg = |p: &str| j.pointer(p).and_then(Value::as_str).unwrap_or("").trim().to_string();
        match j.get("type").and_then(Value::as_str) {
            Some("item.completed") if j.pointer("/item/type").and_then(Value::as_str) == Some("agent_message") && !msg("/item/text").is_empty() => last = msg("/item/text"),
            Some("turn.completed") => { let empty = last.is_empty(); return (last, empty); }
            Some("turn.failed") => { failed = true; error = msg("/error/message"); }
            Some("error") => error = msg("/message"),
            _ => {}
        }
    }
    if !failed && !last.is_empty() { return (last, false); }
    (if error.is_empty() { out.trim().chars().take(2000).collect() } else { error }, true)
}

const IMAGE_EXT: [&str; 5] = ["png", "jpg", "jpeg", "gif", "webp"];

fn is_image(f: &str) -> bool {
    Path::new(f).extension().map(|e| e.to_string_lossy().to_lowercase()).is_some_and(|e| IMAGE_EXT.contains(&e.as_str()))
}

static RUNNING: Mutex<Option<HashMap<String, u32>>> = Mutex::new(None);

#[derive(Serialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct Status {
    /// The AI Pavi uses ("claude", "chatgpt"; "" = none is there).
    engine: String,
    /// What is set in Agent Studio ("" = nothing set: Claude first).
    wish: String,
    claude: Option<String>,
    claude_signed_in: bool,
    codex: Option<String>,
    codex_signed_in: bool,
}

/// Whether Claude Code and Codex are there and someone is signed in, and which AI Pavi uses in the apps.
#[tauri::command]
pub async fn pavi_ai_status(app: AppHandle) -> Status {
    let s = settings(&app);
    tauri::async_runtime::spawn_blocking(move || {
        let claude = find_claude(&s.claude);
        let codex = find_codex(&s.codex);
        let claude_signed_in = claude.as_ref().and_then(|p| { let mut c = command(p); c.args(["auth", "status"]); clean_env(&mut c); c.output().ok() })
            .and_then(|o| serde_json::from_slice::<Value>(&o.stdout).ok()).and_then(|v| v.get("loggedIn").and_then(Value::as_bool)).unwrap_or(false);
        let codex_signed_in = codex.as_ref().and_then(|p| command(p).args(["login", "status"]).output().ok()).is_some_and(|o| {
            let out = format!("{}\n{}", String::from_utf8_lossy(&o.stderr), String::from_utf8_lossy(&o.stdout));
            o.status.success() && out.lines().map(str::trim).any(|l| l.starts_with("Logged in") || l.starts_with("API key"))
        });
        Status {
            engine: engine(&s.engine, claude_signed_in, codex_signed_in).into(),
            wish: s.engine.clone(),
            claude: claude.map(|p| p.to_string_lossy().into_owned()),
            claude_signed_in,
            codex: codex.map(|p| p.to_string_lossy().into_owned()),
            codex_signed_in,
        }
    })
    .await
    .unwrap_or_default()
}

/// Asks Pavi; the answer comes as a "pavi-done" event {id, ok, text, engine} (or {id, ok: false, stopped: true}).
#[tauri::command]
pub fn pavi_ai_ask(app: AppHandle, ask: Ask) -> Result<(), String> {
    let de = ask.lang != "en";
    if ask.id.trim().is_empty() || ask.task.trim().is_empty() { return Err("id and task are needed".into()); }
    let s = settings(&app);
    let claude = find_claude(&s.claude);
    let codex = find_codex(&s.codex);
    let eng = engine(&s.engine, claude.is_some(), codex.is_some());
    let exe = match eng {
        "claude" => claude.unwrap_or_default(),
        "chatgpt" => codex.unwrap_or_default(),
        _ => return Err(if de { "Pavi braucht Claude Code oder ChatGPT (Codex) auf diesem Computer — einrichten in Agent Studio → Einstellungen → Pavi oder mit dem Installer von Claude Code" }
            else { "Pavi needs Claude Code or ChatGPT (Codex) on this computer — set it up in Agent Studio → Settings → Pavi or with Claude Code's installer" }.into()),
    };
    let cwd = if !ask.dir.trim().is_empty() && Path::new(&ask.dir).is_dir() { PathBuf::from(&ask.dir) } else {
        let d = app.path().app_data_dir().map_err(|e| e.to_string())?.join("pavi");
        std::fs::create_dir_all(&d).map_err(|e| e.to_string())?;
        d
    };
    let files: Vec<String> = ask.files.iter().filter(|f| Path::new(f).is_file()).take(20).cloned().collect();
    let mut extra: Vec<String> = Vec::new();
    for f in &files {
        if let Some(parent) = Path::new(f).parent() {
            let p = parent.to_string_lossy().into_owned();
            if !parent.starts_with(&cwd) && !extra.contains(&p) { extra.push(p); }
        }
    }
    let mut prompt = ask.task.clone();
    if !files.is_empty() { prompt += &format!("\n\n{}\n{}", if de { "Dateien:" } else { "Files:" }, files.join("\n")); }
    let chatgpt = eng == "chatgpt";
    let images: Vec<String> = files.iter().filter(|f| is_image(f)).cloned().collect();
    let mut c = command(&exe);
    c.args(if chatgpt { codex_args(&ask, &images, &s.chatgpt_model) } else { claude_args(&ask, &extra, &s.claude_model) })
        .current_dir(&cwd).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped());
    clean_env(&mut c);
    let mut child = c.spawn().map_err(|e| e.to_string())?;
    if let Some(mut i) = child.stdin.take() { let _ = i.write_all(prompt.as_bytes()); }
    let id = ask.id.clone();
    RUNNING.lock().unwrap().get_or_insert_with(HashMap::new).insert(id.clone(), child.id());
    std::thread::spawn(move || {
        let out = child.wait_with_output();
        let stopped = RUNNING.lock().unwrap().get_or_insert_with(HashMap::new).remove(&id).is_none();
        let ev = match out {
            _ if stopped => json!({"id": id, "ok": false, "stopped": true, "text": "", "engine": eng}),
            Ok(o) => {
                let out = String::from_utf8_lossy(&o.stdout);
                let (text, err) = if chatgpt { codex_result(&out) } else { claude_result(&out) };
                let err = err || (!o.status.success() && text.is_empty());
                let text = if err && text.is_empty() { String::from_utf8_lossy(&o.stderr).trim().chars().take(1500).collect() } else { text };
                json!({"id": id, "ok": !err, "text": text, "engine": eng})
            }
            Err(e) => json!({"id": id, "ok": false, "text": e.to_string(), "engine": eng}),
        };
        let _ = app.emit("pavi-done", ev);
    });
    Ok(())
}

/// Stops a request to Pavi (its "pavi-done" comes with `stopped`).
#[tauri::command]
pub fn pavi_ai_stop(id: String) {
    let pid = RUNNING.lock().unwrap().get_or_insert_with(HashMap::new).remove(&id);
    let Some(pid) = pid else { return };
    #[cfg(windows)]
    { let _ = command("taskkill").args(["/PID", &pid.to_string(), "/T", "/F"]).status(); }
    #[cfg(not(windows))]
    { let _ = command("kill").arg(pid.to_string()).status(); }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ask(lang: &str, web: bool) -> Ask {
        Ask { id: "1".into(), app: "Markdown Studio".into(), role: "Texte gegenlesen".into(), task: "Lies gegen".into(), lang: lang.into(), web, ..Default::default() }
    }

    #[test]
    fn engine_follows_the_setting_and_falls_back() {
        assert_eq!(engine("chatgpt", true, true), "chatgpt");
        assert_eq!(engine("chatgpt", true, false), "claude", "ChatGPT set but not there: Claude");
        assert_eq!(engine("", true, true), "claude", "nothing set: Claude first");
        assert_eq!(engine("claude", false, true), "chatgpt");
        assert_eq!(engine("claude", false, false), "");
    }

    #[test]
    fn pavi_is_made_for_the_apps_task() {
        let p = system_prompt(&ask("de", false));
        assert!(p.contains("Pavi") && p.contains("Markdown Studio") && p.contains("Texte gegenlesen"));
        assert!(p.contains("nicht ins Internet") && p.contains("Deutsch"));
        let e = system_prompt(&ask("en", true));
        assert!(e.contains("may use the internet") && e.contains("English"));
    }

    #[test]
    fn claude_only_reads() {
        let a = claude_args(&ask("de", false), &["/x".into()], "sonnet");
        let settings: Value = serde_json::from_str(&a[a.iter().position(|x| x == "--settings").unwrap() + 1]).unwrap();
        let deny = settings["permissions"]["deny"].as_array().unwrap();
        for t in ["Bash", "Edit", "Write", "WebSearch"] { assert!(deny.iter().any(|d| d == t), "{t} is refused"); }
        assert_eq!(settings["permissions"]["additionalDirectories"][0], "/x");
        assert!(a.windows(2).any(|w| w[0] == "--model" && w[1] == "sonnet"));
        let web = claude_args(&ask("de", true), &[], "");
        assert!(!web.contains(&"--model".to_string()));
        assert!(web.iter().any(|x| x.contains("WebSearch") && x.contains("allow")));
    }

    #[test]
    fn codex_reads_only_and_takes_images_first() {
        let a = codex_args(&ask("de", false), &["/b.png".into()], "gpt-6.1-sol");
        assert_eq!(&a[..3], ["exec", "--image", "/b.png"]);
        assert!(a.windows(2).any(|w| w[0] == "--sandbox" && w[1] == "read-only"));
        assert!(a.contains(&"web_search=\"disabled\"".to_string()));
        assert!(a.windows(2).any(|w| w[0] == "--model" && w[1] == "gpt-6.1-sol"));
        assert_eq!(a.last().unwrap(), "-");
        assert!(!codex_args(&ask("de", false), &[], "chatgpt").contains(&"--model".to_string()));
    }

    #[test]
    fn answers_are_read() {
        assert_eq!(claude_result("warn\n{\"type\":\"result\",\"result\":\" Ok. \",\"is_error\":false}"), ("Ok.".into(), false));
        assert!(claude_result("{\"type\":\"result\",\"subtype\":\"error_max_turns\",\"result\":\"\"}").1);
        let ok = "{\"type\":\"thread.started\",\"thread_id\":\"t\"}\n{\"type\":\"item.completed\",\"item\":{\"type\":\"agent_message\",\"text\":\" Fertig. \"}}\n{\"type\":\"turn.completed\"}";
        assert_eq!(codex_result(ok), ("Fertig.".into(), false));
        assert_eq!(codex_result("{\"type\":\"turn.failed\",\"error\":{\"message\":\"nope\"}}"), ("nope".into(), true));
    }

    #[test]
    fn settings_round_trip() {
        let p = std::env::temp_dir().join(format!("pavilink-test-{}", std::process::id())).join("pavi.json");
        assert_eq!(read_from(&p), Settings::default(), "no file: nothing set");
        let s = Settings { engine: "chatgpt".into(), chatgpt_model: "gpt-6.1-sol".into(), ..Default::default() };
        write_to(&p, &s).unwrap();
        assert_eq!(read_from(&p), s);
        let raw: Value = serde_json::from_str(&std::fs::read_to_string(&p).unwrap()).unwrap();
        assert_eq!(raw["chatgptModel"], "gpt-6.1-sol", "camelCase on disk (Pavi and the apps read it)");
        let _ = std::fs::remove_file(&p);
    }
}
