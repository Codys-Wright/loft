//! loft-config: what the user changed about Loft's shortcuts and windows,
//! and the spaces library, as JSON. loft-kwin, `loft keys kwin` and the
//! shell apply it; this crate only reads and writes it.
//!
//! - `state`: `<state>/overrides/desktop.json`, and older installs' niri.json
//! - `binds` / `shortcuts`: the default shortcuts, the user's changes to them
//! - `window_rules`: translucent windows and per-app rules
//! - `spaces`: space documents (docs/SPACES.md)

pub mod binds;
pub mod shortcuts;
pub mod spaces;
pub mod state;
pub mod window_rules;

use std::path::Path;

use anyhow::{Result, bail};
use serde_json::{Map, Value, json};

use crate::state::{Overrides, PRESET_WIDTHS, Paths};

/// `s` as a regex that matches it exactly, valid in Rust and in the bridge's
/// JavaScript (`regex::escape` also escapes `-`, which JS may refuse).
pub fn regex_literal(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        if "\\.+*?()|[]{}^$".contains(c) {
            out.push('\\');
        }
        out.push(c);
    }
    out
}

/// Settings → Displays' main display: `overrides/shell.json` `displays.main`.
pub fn main_from_settings(state_dir: &Path) -> Option<String> {
    let text = std::fs::read_to_string(state_dir.join("overrides/shell.json")).ok()?;
    let v: Value = serde_json::from_str(&text).ok()?;
    v.pointer("/displays/main")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(String::from)
}

/// A batch of changes — what the shell sends (`loft-config apply DATA`):
///
/// ```json
/// { "bind_ops": [ { "op": "set", "id": "d:Mod+Shift+T", "combo": "Mod+Alt+T" } ],
///   "window_rules": { "<app-id>": { "open-on-desktop": 2, "glass": "opaque" } | null },
///   "window_glass": { "enabled": true, "focused": 0.9, "defaults-off": ["reaper"] },
///   "reset_window_rules": true,
///   "set": { "layout.preset-column-widths": [0.33, 0.5] },
///   "unset": [ "layout.preset-column-widths" ] }
/// ```
///
/// All of it or, on an error, none. What it doesn't know is left alone and
/// named in the result's `ignored`.
pub fn apply(paths: &Paths, data: &Value) -> Result<Value> {
    let Some(data) = data.as_object() else {
        bail!("expected a JSON object");
    };
    let prev = Overrides::open(paths)?;
    let mut ov = prev.clone();
    let mut ignored: Vec<String> = Vec::new();
    for (key, v) in data {
        match (key.as_str(), v) {
            ("bind_ops", Value::Array(ops)) => {
                let base = binds::parse(&binds::source()?)?;
                shortcuts::apply_ops(&mut ov, &base, ops)?;
            }
            // Fields merged per app (null drops one; null for an app drops all).
            ("window_rules", Value::Object(m)) => window_rules::apply_rules(&mut ov, m)?,
            ("window_glass", Value::Object(m)) => window_rules::apply_glass(&mut ov, m)?,
            ("reset_window_rules", Value::Bool(_)) => {}
            ("set", Value::Object(m)) => {
                for (k, v) in m {
                    if k == PRESET_WIDTHS {
                        ov.set(k, preset_widths(v)?);
                    } else {
                        ignored.push(k.clone());
                    }
                }
            }
            ("unset", Value::Array(ks)) => {
                for k in ks.iter().filter_map(Value::as_str) {
                    if k == PRESET_WIDTHS {
                        ov.remove(k);
                    } else {
                        ignored.push(k.to_string());
                    }
                }
            }
            (
                "bind_ops" | "window_rules" | "window_glass" | "reset_window_rules" | "set"
                | "unset",
                _,
            ) => {
                bail!("{key}: bad value {v}")
            }
            _ => ignored.push(key.clone()),
        }
    }
    if data.get("reset_window_rules") == Some(&Value::Bool(true)) {
        ov.remove(window_rules::RULES);
        ov.remove(window_rules::GLASS);
    }
    ov.prune();
    let changed = ov != prev;
    if changed {
        ov.save(&paths.json)?;
    }
    Ok(json!({ "ok": true, "changed": changed, "ignored": ignored }))
}

/// Shares of the work area's width (0–1), or `{"fixed": px}`.
fn preset_widths(v: &Value) -> Result<Value> {
    let good = |w: &Value| match w {
        Value::Object(o) => o
            .get("fixed")
            .and_then(Value::as_u64)
            .is_some_and(|n| n > 0),
        w => w.as_f64().is_some_and(|f| f > 0.0 && f <= 1.0),
    };
    match v.as_array() {
        Some(a) if !a.is_empty() && a.iter().all(good) => Ok(v.clone()),
        _ => bail!("{PRESET_WIDTHS}: expected shares (0–1) or {{\"fixed\": px}}, got {v}"),
    }
}

/// Settings → Keyboard Shortcuts: the defaults with the user's changes.
pub fn list_binds(paths: &Paths) -> Result<Value> {
    let src = binds::source()?;
    let all = binds::parse(&src)?;
    let ov = Overrides::open(paths)?;
    Ok(json!({
        "config": src.path,
        "binds": all,
        "shortcuts": shortcuts::rows(&all, &ov),
        "overrides_json": paths.json,
    }))
}

/// The window rules with the Nix seed under them, and that seed.
pub fn seeded_rules(paths: &Paths) -> Result<(Overrides, Overrides, Map<String, Value>)> {
    let ov = Overrides::open(paths)?;
    let seed = window_rules::load_seed(&window_rules::seed_path());
    Ok((window_rules::with_seed(&ov, &seed), ov, seed))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::state::tests::scratch;

    #[test]
    fn a_batch_applies_whole_or_not_at_all() {
        let paths = Paths::new(scratch("apply").join("state"));
        let r = apply(
            &paths,
            &json!({
                "bind_ops": [{ "op": "add", "combo": "mod+ctrl+x", "record": { "action": "spawn", "args": ["foot"] } }],
                "window_rules": { "foot": { "open-on-desktop": 2, "open-floating": true } },
                "set": { "layout.preset-column-widths": [0.4, { "fixed": 900 }], "layout.gaps": 8 },
                "outputs": {}, "render": true,
            }),
        )
        .unwrap();
        assert_eq!(r["changed"], true);
        assert_eq!(r["ignored"], json!(["outputs", "render", "layout.gaps"]));
        let saved = std::fs::read_to_string(&paths.json).unwrap();
        assert_eq!(
            serde_json::from_str::<Value>(&saved).unwrap(),
            json!({
                "binds": { "Mod+Ctrl+X": { "action": "spawn", "args": ["foot"] } },
                "window-rules": { "foot": { "open-on-desktop": 2 } },
                "layout": { "preset-column-widths": [0.4, { "fixed": 900 }] },
            })
        );
        for bad in [
            json!({ "window_rules": { "kate": { "blur": true }, "foot": { "nope": 1 } } }),
            json!({ "window_glass": { "enabled": false }, "set": { "layout.preset-column-widths": [2] } }),
            json!({ "window_rules": [] }),
            json!([]),
        ] {
            assert!(apply(&paths, &bad).is_err(), "{bad}");
            assert_eq!(std::fs::read_to_string(&paths.json).unwrap(), saved);
        }
        assert_eq!(
            apply(&paths, &json!({ "reset_window_rules": true })).unwrap()["changed"],
            true
        );
        assert!(
            Overrides::open(&paths)
                .unwrap()
                .get("window-rules")
                .is_none()
        );
        assert!(Overrides::open(&paths).unwrap().get("binds").is_some());
    }

    #[test]
    fn older_shortcuts_show_in_the_list() {
        let paths = Paths::new(scratch("older").join("state"));
        std::fs::create_dir_all(paths.legacy.parent().unwrap()).unwrap();
        std::fs::write(
            &paths.legacy,
            json!({ "binds": {
                "Mod+Shift+T": { "disabled": true, "moved_to": "Mod+Alt+T" },
                "Mod+Alt+T": { "action": "spawn", "args": ["x"], "moved_from": "Mod+Shift+T" },
                "Mod+Ctrl+Y": { "action": "spawn", "args": ["foot"], "title": "Foot" },
            }})
            .to_string(),
        )
        .unwrap();
        let v = list_binds(&paths).unwrap();
        let row = |id: &str| {
            v["shortcuts"]
                .as_array()
                .unwrap()
                .iter()
                .find(|r| r["id"] == id)
                .cloned()
                .unwrap_or_default()
        };
        assert_eq!(row("d:Mod+Shift+T")["combo"], "Mod+Alt+T");
        assert_eq!(row("d:Mod+Shift+T")["state"], "moved");
        assert_eq!(row("c:Mod+Ctrl+Y")["label"], "Foot");
        assert_eq!(row("d:Mod+H")["state"], "default");
    }
}
