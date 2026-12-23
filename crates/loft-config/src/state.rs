//! The user's desktop settings: `$LOFT_STATE_DIR/overrides/desktop.json`.
//!
//! ```json
//! {
//!   "binds": { "Mod+Shift+T": { "disabled": true, "moved_to": "Mod+Alt+T" } },
//!   "window-rules": { "org.kde.kate": { "open-on-activity": "Coding" } },
//!   "window-glass": { "enabled": true },
//!   "layout": { "preset-column-widths": [0.33333, 0.5, 0.66667] }
//! }
//! ```
//!
//! **Older installs** kept these in `overrides/niri.json`, with niri's own
//! settings next to them. The first read copies the sections above into
//! desktop.json; niri.json stays as it was, and is never read again.

use std::path::{Path, PathBuf};

use anyhow::{Context, Result};
use serde_json::{Map, Value};

pub fn state_dir(explicit: Option<&Path>) -> PathBuf {
    if let Some(p) = explicit {
        return p.to_path_buf();
    }
    if let Some(v) = std::env::var_os("LOFT_STATE_DIR").filter(|v| !v.is_empty()) {
        return PathBuf::from(v);
    }
    let base = std::env::var_os("XDG_STATE_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            std::env::home_dir()
                .unwrap_or_else(|| PathBuf::from("/tmp"))
                .join(".local/state")
        });
    base.join("loft")
}

#[derive(Debug, Clone)]
pub struct Paths {
    pub state: PathBuf,
    pub json: PathBuf,
    /// Where older installs kept the same settings (read once).
    pub legacy: PathBuf,
}

impl Paths {
    pub fn new(state: PathBuf) -> Self {
        let dir = state.join("overrides");
        Paths {
            json: dir.join("desktop.json"),
            legacy: dir.join("niri.json"),
            state,
        }
    }
}

/// The widths Mod+W goes through (cli/loft/kwinkeys.py `presets_of`).
pub const PRESET_WIDTHS: &str = "layout.preset-column-widths";
const SECTIONS: &[&str] = &["binds", "window-rules", "window-glass"];

#[derive(Debug, Clone, Default, PartialEq)]
pub struct Overrides(pub Map<String, Value>);

impl Overrides {
    /// The user's settings, brought over from an older install first when
    /// there is no desktop.json yet.
    pub fn open(paths: &Paths) -> Result<Self> {
        let mut ov = if !paths.json.exists() && paths.legacy.exists() {
            let ov = Self::load(&paths.legacy)?.carried_over();
            if let Err(e) = ov.save(&paths.json) {
                // Still usable: the next run tries again.
                eprintln!("loft-config: can't write {}: {e:#}", paths.json.display());
            }
            ov
        } else {
            Self::load(&paths.json)?
        };
        crate::window_rules::drop_retired(&mut ov);
        Ok(ov)
    }

    /// The sections of an older niri.json that still mean something.
    fn carried_over(&self) -> Self {
        let mut out = Self::default();
        for k in SECTIONS {
            if let Some(v) = self.0.get(*k) {
                out.0.insert((*k).to_string(), v.clone());
            }
        }
        if let Some(v) = self.get(PRESET_WIDTHS) {
            out.set(PRESET_WIDTHS, v.clone());
        }
        crate::window_rules::drop_retired(&mut out);
        out
    }

    pub fn load(path: &Path) -> Result<Self> {
        match std::fs::read_to_string(path) {
            Ok(text) if text.trim().is_empty() => Ok(Self::default()),
            Ok(text) => {
                let v: Value = serde_json::from_str(&text)
                    .with_context(|| format!("parsing {}", path.display()))?;
                match v {
                    Value::Object(m) => Ok(Overrides(m)),
                    _ => anyhow::bail!("{}: expected a JSON object", path.display()),
                }
            }
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Self::default()),
            Err(e) => Err(e).with_context(|| format!("reading {}", path.display())),
        }
    }

    pub fn save(&self, path: &Path) -> Result<()> {
        let mut text = serde_json::to_string_pretty(&Value::Object(self.0.clone()))?;
        text.push('\n');
        write_atomic(path, &text)
    }

    /// The value at a dotted key (`layout.struts.top`).
    pub fn get(&self, key: &str) -> Option<&Value> {
        let mut parts = key.split('.');
        let mut cur = self.0.get(parts.next()?)?;
        for p in parts {
            cur = cur.get(p)?;
        }
        Some(cur)
    }

    pub fn set(&mut self, key: &str, value: Value) {
        let parts: Vec<&str> = key.split('.').collect();
        let mut cur = &mut self.0;
        for p in &parts[..parts.len() - 1] {
            let e = cur
                .entry(p.to_string())
                .or_insert_with(|| Value::Object(Map::new()));
            if !e.is_object() {
                *e = Value::Object(Map::new());
            }
            cur = e.as_object_mut().unwrap();
        }
        cur.insert(parts[parts.len() - 1].to_string(), value);
    }

    /// Remove a dotted key or a whole section (`input`, `input.mouse`).
    /// Returns whether anything was removed.
    pub fn remove(&mut self, key: &str) -> bool {
        let parts: Vec<&str> = key.split('.').collect();
        let removed = remove_in(&mut self.0, &parts);
        prune(&mut self.0);
        removed
    }

    pub fn prune(&mut self) {
        prune(&mut self.0);
    }
}

fn remove_in(m: &mut Map<String, Value>, parts: &[&str]) -> bool {
    match parts {
        [] => false,
        [last] => m.remove(*last).is_some(),
        [first, rest @ ..] => m
            .get_mut(*first)
            .and_then(Value::as_object_mut)
            .is_some_and(|sub| remove_in(sub, rest)),
    }
}

fn prune(m: &mut Map<String, Value>) {
    m.retain(|_, v| {
        if let Value::Object(sub) = v {
            prune(sub);
            !sub.is_empty()
        } else {
            true
        }
    });
}

/// Write via a temp file + rename, so readers never see a partial file.
pub fn write_atomic(path: &Path, text: &str) -> Result<()> {
    let dir = path.parent().context("path has no parent")?;
    std::fs::create_dir_all(dir)?;
    let tmp = dir.join(format!(
        ".{}.tmp-{}",
        path.file_name().unwrap().to_string_lossy(),
        std::process::id()
    ));
    std::fs::write(&tmp, text)?;
    std::fs::rename(&tmp, path)?;
    Ok(())
}

#[cfg(test)]
pub mod tests {
    use super::*;
    use serde_json::json;

    /// A fresh scratch directory for one test.
    pub fn scratch(name: &str) -> PathBuf {
        let d =
            std::env::temp_dir().join(format!("loft-config-test-{}-{name}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn dotted_set_get_remove_prunes() {
        let mut o = Overrides::default();
        o.set("window-glass.focused", json!(0.8));
        o.set(PRESET_WIDTHS, json!([0.5]));
        assert_eq!(o.get("window-glass.focused"), Some(&json!(0.8)));
        assert!(o.remove("window-glass.focused"));
        assert!(
            !o.0.contains_key("window-glass"),
            "empty sections are pruned"
        );
        assert_eq!(
            Value::Object(o.0),
            json!({ "layout": { "preset-column-widths": [0.5] } })
        );
    }

    #[test]
    fn settings_of_an_older_install_are_carried_over_once() {
        let paths = Paths::new(scratch("carry").join("state"));
        let old = json!({
            "binds": { "Mod+Ctrl+X": { "action": "spawn", "args": ["kitty"], "title": "Kitty" } },
            "window-rules": {
                "code": { "open-on-output": "right", "open-floating": true },
                "foot": { "default-column-width": 0.5 },
                // Nothing applies these under KWin yet: kept all the same.
                "zen": { "glass": "custom", "opacity": 0.9, "opacity-unfocused": 0.8, "blur": true },
            },
            "window-glass": { "enabled": false, "focused": 0.95, "unfocused": 0.85, "blur": false },
            "layout": { "gaps": 8, "preset-column-widths": [0.4, 0.6] },
            "outputs": { "Dell": { "scale": 2 } },
            "input": { "mouse": { "accel-speed": 0.2 } },
        });
        let text = old.to_string();
        std::fs::create_dir_all(paths.legacy.parent().unwrap()).unwrap();
        std::fs::write(&paths.legacy, &text).unwrap();

        let want = json!({
            "binds": old["binds"],
            "window-rules": {
                "code": { "open-on-output": "right" },
                "zen": old["window-rules"]["zen"],
            },
            "window-glass": old["window-glass"],
            "layout": { "preset-column-widths": [0.4, 0.6] },
        });
        assert_eq!(Value::Object(Overrides::open(&paths).unwrap().0), want);
        assert_eq!(Value::Object(Overrides::load(&paths.json).unwrap().0), want);
        assert_eq!(
            std::fs::read_to_string(&paths.legacy).unwrap(),
            text,
            "the old file stays as it was"
        );

        // From here on only desktop.json counts, even when it's empty.
        Overrides::default().save(&paths.json).unwrap();
        assert_eq!(Overrides::open(&paths).unwrap(), Overrides::default());
    }

    #[test]
    fn a_broken_older_file_is_reported_not_replaced() {
        let paths = Paths::new(scratch("broken").join("state"));
        std::fs::create_dir_all(paths.legacy.parent().unwrap()).unwrap();
        std::fs::write(&paths.legacy, "{ nope").unwrap();
        assert!(Overrides::open(&paths).is_err());
        assert!(!paths.json.exists());
    }
}
