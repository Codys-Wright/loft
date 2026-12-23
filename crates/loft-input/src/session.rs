//! Which desktop to talk to: a named loft-dev test session (its
//! `session.env`), or — only when asked with `--live` — the desktop this
//! process runs in.
//!
//! `loft-dev --session NAME` keeps its runtime dir at
//! `$XDG_RUNTIME_DIR/loft-dev-NAME` (the default session, `dev`, at
//! `$XDG_RUNTIME_DIR/loft-dev`), with a `session.env`:
//!
//! ```text
//! LOFT_SESSION=agent1
//! LOFT_DEV_COMPOSITOR=kwin
//! WAYLAND_DISPLAY=wayland-loft
//! LOFT_DEV_HOST_DISPLAY=wayland-1
//! LOFT_DEV_OUTPUT_RECTS=WL-0=0,0,1600x1000+WL-1=1600,0,1600x1000
//! KWIN_PID=1234
//! …
//! ```
//!
//! `WAYLAND_DISPLAY` is KWin's socket (for clients), `LOFT_DEV_HOST_DISPLAY`
//! the headless host KWin is a window in (where input and screenshots go),
//! `LOFT_DEV_OUTPUT_RECTS` the outputs' layout (`+`, so the file still
//! sources in a shell).

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use anyhow::{Context, Result, bail};

use crate::layout::{self, OutputRect, Rect};

pub const DEFAULT_SESSION: &str = "dev";

#[derive(Debug, Clone)]
pub struct Target {
    /// Session name, None for the live desktop.
    pub name: Option<String>,
    pub wayland_display: String,
    /// The session's outputs (None, live: KScreen's).
    pub fixed_outputs: Option<Vec<OutputRect>>,
    pub env: BTreeMap<String, String>,
}

impl Target {
    pub fn is_live(&self) -> bool {
        self.name.is_none()
    }

    /// Enabled outputs, left to right.
    pub fn outputs(&self) -> Result<Vec<OutputRect>> {
        match &self.fixed_outputs {
            Some(o) => Ok(o.clone()),
            None => layout::kscreen(),
        }
    }

    pub fn label(&self) -> String {
        match &self.name {
            Some(n) => format!("session `{n}` ({})", self.wayland_display),
            None => format!("the LIVE desktop ({})", self.wayland_display),
        }
    }

    /// Path of the Wayland socket.
    pub fn socket_path(&self) -> PathBuf {
        let d = Path::new(&self.wayland_display);
        if d.is_absolute() {
            d.to_path_buf()
        } else {
            runtime_dir().join(d)
        }
    }
}

pub fn runtime_dir() -> PathBuf {
    std::env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(format!("/run/user/{}", unsafe { libc::getuid() })))
}

pub fn valid_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 64
        && name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_' || c == '.')
        && !name.starts_with('.')
}

pub fn session_dir(name: &str) -> PathBuf {
    if name == DEFAULT_SESSION {
        runtime_dir().join("loft-dev")
    } else {
        runtime_dir().join(format!("loft-dev-{name}"))
    }
}

pub fn parse_env(text: &str) -> BTreeMap<String, String> {
    text.lines()
        .filter_map(|l| {
            let l = l.trim();
            if l.starts_with('#') {
                return None;
            }
            let (k, v) = l.split_once('=')?;
            Some((k.trim().to_string(), v.to_string()))
        })
        .collect()
}

fn pid_alive(pid: &str) -> bool {
    !pid.is_empty() && Path::new(&format!("/proc/{pid}")).exists()
}

/// `NAME=X,Y,WxH+…` (LOFT_DEV_OUTPUT_RECTS), left to right.
pub fn parse_output_rects(s: &str) -> Result<Vec<OutputRect>> {
    let mut out = Vec::new();
    for part in s.split(['+', ';']).filter(|p| !p.trim().is_empty()) {
        let (name, r) = part
            .split_once('=')
            .with_context(|| format!("bad output `{part}` (want NAME=X,Y,WxH)"))?;
        out.push(OutputRect {
            name: name.trim().to_string(),
            rect: Rect::parse(r)?,
            scale: 1.0,
        });
    }
    layout::sort(&mut out);
    Ok(out)
}

/// Whether a session's KWin, and the host it's a window in, still run.
fn alive(env: &BTreeMap<String, String>) -> bool {
    ["KWIN_PID", "LOFT_DEV_HOST_PID"]
        .iter()
        .all(|k| env.get(*k).is_some_and(|p| pid_alive(p)))
}

/// Every loft-dev session dir with a session.env: (name, dir, env, alive).
pub fn list() -> Vec<(String, PathBuf, BTreeMap<String, String>, bool)> {
    let mut out = Vec::new();
    let Ok(rd) = std::fs::read_dir(runtime_dir()) else {
        return out;
    };
    for e in rd.flatten() {
        let file = e.file_name().to_string_lossy().to_string();
        let name = if file == "loft-dev" {
            DEFAULT_SESSION.to_string()
        } else if let Some(n) = file.strip_prefix("loft-dev-") {
            n.to_string()
        } else {
            continue;
        };
        let Ok(text) = std::fs::read_to_string(e.path().join("session.env")) else {
            continue;
        };
        let env = parse_env(&text);
        let alive = alive(&env);
        out.push((name, e.path(), env, alive));
    }
    out.sort_by(|a, b| a.0.cmp(&b.0));
    out
}

pub fn load(name: &str) -> Result<Target> {
    if !valid_name(name) {
        bail!("bad session name `{name}` (letters, digits, - _ .)");
    }
    let dir = session_dir(name);
    let file = dir.join("session.env");
    let text = std::fs::read_to_string(&file).with_context(|| {
        format!("no loft-dev session `{name}` ({} missing) — start one with `loft-dev --session {name}`", file.display())
    })?;
    let env = parse_env(&text);
    let var = |k: &str| {
        env.get(k)
            .with_context(|| format!("{} has no {k}", file.display()))
    };
    if !alive(&env) {
        bail!(
            "session `{name}` is not running (KWin exited); restart it with `loft-dev --session {name}`"
        );
    }
    let display = var("LOFT_DEV_HOST_DISPLAY")?.clone();
    let outputs = parse_output_rects(var("LOFT_DEV_OUTPUT_RECTS")?)?;
    Ok(Target {
        name: Some(name.to_string()),
        wayland_display: display,
        fixed_outputs: Some(outputs),
        env,
    })
}

/// The desktop this process runs in ($WAYLAND_DISPLAY).
pub fn live() -> Result<Target> {
    let display = std::env::var("WAYLAND_DISPLAY")
        .ok()
        .filter(|v| !v.is_empty())
        .context("$WAYLAND_DISPLAY is not set")?;
    Ok(Target {
        name: None,
        wayland_display: display,
        fixed_outputs: None,
        env: BTreeMap::new(),
    })
}

/// How a command picks its target.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Fallback {
    /// Without --session/--live/$LOFT_SESSION: only $WAYLAND_DISPLAY when
    /// that is itself a loft-dev session (running inside one). Input uses this.
    RefuseLive,
    /// Without a choice: the default `dev` session (loft-shot's old
    /// behaviour).
    DefaultSession,
}

pub fn resolve(session: Option<&str>, live_flag: bool, fallback: Fallback) -> Result<Target> {
    if session.is_some() && live_flag {
        bail!("--session and --live are exclusive");
    }
    if let Some(n) = session {
        return load(n);
    }
    if live_flag {
        return live();
    }
    if let Some(n) = std::env::var("LOFT_SESSION").ok().filter(|v| !v.is_empty()) {
        return load(&n);
    }
    // Running inside a session (a terminal in it, or a script it spawned).
    if let Ok(d) = std::env::var("WAYLAND_DISPLAY")
        && let Some((name, ..)) = list()
            .into_iter()
            .find(|(_, _, env, alive)| *alive && env.get("WAYLAND_DISPLAY") == Some(&d))
    {
        return load(&name);
    }
    match fallback {
        Fallback::DefaultSession => load(DEFAULT_SESSION).map_err(|e| {
            e.context("pass --session NAME for a test session, or --live for this desktop")
        }),
        Fallback::RefuseLive => {
            let running: Vec<String> = list().into_iter().filter(|s| s.3).map(|s| s.0).collect();
            bail!(
                "no target: pass --session NAME (running: {}), or --live to drive the desktop you are sitting at ({})",
                if running.is_empty() {
                    "none".to_string()
                } else {
                    running.join(", ")
                },
                std::env::var("WAYLAND_DISPLAY").unwrap_or_default()
            )
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_session_env() {
        let env = parse_env("WAYLAND_DISPLAY=wayland-3\n# c\nLOFT_THEME_PATH=a:b=c\n");
        assert_eq!(env["WAYLAND_DISPLAY"], "wayland-3");
        assert_eq!(env["LOFT_THEME_PATH"], "a:b=c");
    }

    #[test]
    fn kwin_session_env() {
        let env = parse_env(
            "LOFT_DEV_COMPOSITOR=kwin\nKWIN_PID=999999999\nLOFT_DEV_HOST_PID=1\nLOFT_DEV_OUTPUT_RECTS=WL-1=1600,0,1280x800+WL-0=0,0,1600x1000\n",
        );
        assert!(!alive(&env));
        let o = parse_output_rects(&env["LOFT_DEV_OUTPUT_RECTS"]).unwrap();
        assert_eq!(o[0].name, "WL-0");
        assert_eq!(o[1].rect, Rect::new(1600.0, 0.0, 1280.0, 800.0));
    }

    #[test]
    fn names() {
        assert!(valid_name("agent-1"));
        assert!(valid_name("a_b.c"));
        assert!(!valid_name("../x"));
        assert!(!valid_name("a/b"));
        assert!(!valid_name(""));
        assert!(session_dir("dev").ends_with("loft-dev"));
        assert!(session_dir("x").ends_with("loft-dev-x"));
    }
}
