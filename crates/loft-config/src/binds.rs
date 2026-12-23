//! Loft's default shortcuts, read from shortcuts/shell-binds.kdl.in as KDL
//! `binds { COMBO props { action args } }`. A later bind of a key wins.
//!
//! The file, first found: `$LOFT_SHORTCUTS`, `~/.config/loft/shortcuts.kdl`
//! (written by the home-manager module, with the command that calls the
//! running shell filled in), else the copy built in here.

use std::collections::BTreeMap;
use std::path::PathBuf;

use anyhow::{Context, Result, anyhow};
use kdl::KdlDocument;
use serde::Serialize;
use serde_json::{Map, Value, json};

/// The built-in copy, for a shell that runs without the module.
const BUILTIN: &str = include_str!("../../../shortcuts/shell-binds.kdl.in");

#[derive(Debug, Clone, Serialize)]
pub struct Bind {
    /// As written in the file.
    pub key: String,
    /// Normalized: canonical modifier names and order (`Mod+Shift+T`).
    pub combo: String,
    pub modifiers: Vec<String>,
    pub trigger: String,
    /// The action node name (`spawn`, `focus-column-left`, …).
    pub action: String,
    pub args: Vec<Value>,
    pub action_props: Map<String, Value>,
    /// `spawn "foot" "-e" "htop"` — the action as KDL.
    pub action_text: String,
    /// `hotkey-overlay-title` (null when hidden with `=null`, absent when unset).
    pub title: Option<Value>,
    /// Other bind properties: repeat, cooldown-ms, allow-when-locked, …
    pub props: Map<String, Value>,
    pub file: String,
    pub line: usize,
    #[serde(skip)]
    pub shadowed: bool,
}

const MODS: &[(&[&str], &str)] = &[
    (&["mod"], "Mod"),
    (&["super", "win"], "Super"),
    (&["ctrl", "control"], "Ctrl"),
    (&["alt"], "Alt"),
    (&["shift"], "Shift"),
    (&["iso_level3_shift", "mod5"], "ISO_Level3_Shift"),
    (&["iso_level5_shift", "mod3"], "ISO_Level5_Shift"),
];

const TRIGGERS: &[&str] = &[
    "MouseLeft",
    "MouseRight",
    "MouseMiddle",
    "MouseBack",
    "MouseForward",
    "WheelScrollDown",
    "WheelScrollUp",
    "WheelScrollLeft",
    "WheelScrollRight",
    "TouchpadScrollDown",
    "TouchpadScrollUp",
    "TouchpadScrollLeft",
    "TouchpadScrollRight",
];

/// (modifiers in canonical order, trigger): modifiers are a set, key names
/// are case-insensitive.
pub fn normalize(key: &str) -> (Vec<String>, String) {
    let mut parts: Vec<&str> = key.split('+').collect();
    let trigger = parts.pop().unwrap_or("").trim();
    let mut mods: Vec<&str> = Vec::new();
    for p in parts {
        let p = p.trim().to_ascii_lowercase();
        match MODS.iter().find(|(names, _)| names.contains(&p.as_str())) {
            Some((_, canon)) => {
                if !mods.contains(canon) {
                    mods.push(canon);
                }
            }
            None => mods.push("?"),
        }
    }
    mods.sort_by_key(|m| MODS.iter().position(|(_, c)| c == m).unwrap_or(usize::MAX));
    let trigger = if let Some(t) = TRIGGERS.iter().find(|t| t.eq_ignore_ascii_case(trigger)) {
        t.to_string()
    } else if trigger.chars().count() == 1 {
        trigger.to_uppercase()
    } else if trigger.chars().all(|c| !c.is_uppercase()) {
        // `slash` and `Slash` are the same keysym; show it capitalized.
        let mut c = trigger.chars();
        c.next()
            .map(|f| f.to_uppercase().chain(c).collect())
            .unwrap_or_default()
    } else {
        trigger.to_string()
    };
    (mods.into_iter().map(String::from).collect(), trigger)
}

fn kdl_json(v: &kdl::KdlValue) -> Value {
    match v {
        kdl::KdlValue::String(s) => json!(s),
        kdl::KdlValue::Integer(i) => json!(*i as i64),
        kdl::KdlValue::Float(f) => json!(f),
        kdl::KdlValue::Bool(b) => json!(b),
        kdl::KdlValue::Null => Value::Null,
    }
}

fn action_text(name: &str, args: &[Value], props: &Map<String, Value>) -> String {
    let mut s = name.to_string();
    for a in args {
        s.push(' ');
        s.push_str(&a.to_string());
    }
    for (k, v) in props {
        s.push_str(&format!(" {k}={v}"));
    }
    s
}

/// Where the defaults are, and their text.
#[derive(Debug, Clone)]
pub struct Source {
    /// The file, or "built-in".
    pub path: String,
    pub text: String,
}

/// The shortcut file of this session (see the module docs).
pub fn source() -> Result<Source> {
    let var = |k: &str| {
        std::env::var_os(k)
            .filter(|v| !v.is_empty())
            .map(PathBuf::from)
    };
    let named = var("LOFT_SHORTCUTS");
    let installed = var("XDG_CONFIG_HOME")
        .or_else(|| std::env::home_dir().map(|h| h.join(".config")))
        .map(|d| d.join("loft/shortcuts.kdl"))
        .filter(|p| p.exists());
    if let Some(p) = named.or(installed) {
        let text =
            std::fs::read_to_string(&p).with_context(|| format!("reading {}", p.display()))?;
        return Ok(Source {
            path: p.display().to_string(),
            text,
        });
    }
    let shell = std::env::var("LOFT_SHELL_SRC").unwrap_or_default();
    Ok(Source {
        path: "built-in".into(),
        text: builtin(&shell),
    })
}

/// The built-in file, calling the shell at `shell` (its QML directory).
fn builtin(shell: &str) -> String {
    let quote = |s: &str| format!("\"{}\"", s.replace('\\', "\\\\").replace('"', "\\\""));
    let ipc = match shell {
        "" => r#""quickshell" "ipc" "call""#.to_string(),
        s => format!(r#""quickshell" "ipc" "--path" {} "call""#, quote(s)),
    };
    BUILTIN.replace("@IPC@", &ipc)
}

pub fn parse(src: &Source) -> Result<Vec<Bind>> {
    let doc = KdlDocument::parse_v1(&src.text).map_err(|e| {
        let d = e.diagnostics.first();
        let at = d.map_or(0, |d| d.span.offset()).min(src.text.len());
        let line = src.text.as_bytes()[..at]
            .iter()
            .filter(|b| **b == b'\n')
            .count()
            + 1;
        let msg = d
            .and_then(|d| d.message.clone())
            .unwrap_or_else(|| e.to_string());
        anyhow!("{}:{line}: {msg}", src.path)
    })?;
    let line_of = |n: &kdl::KdlNode| {
        let at = n.span().offset().min(src.text.len());
        src.text.as_bytes()[..at]
            .iter()
            .filter(|b| **b == b'\n')
            .count()
            + 1
    };
    let mut binds = Vec::new();
    for section in doc.nodes().iter().filter(|n| n.name().value() == "binds") {
        for n in section.iter_children() {
            let key = n.name().value().to_string();
            let (modifiers, trigger) = normalize(&key);
            let combo = modifiers
                .iter()
                .cloned()
                .chain(std::iter::once(trigger.clone()))
                .collect::<Vec<_>>()
                .join("+");
            let mut props = Map::new();
            let mut title = None;
            for e in n.entries() {
                match e.name().map(|k| k.value()) {
                    Some("hotkey-overlay-title") => title = Some(kdl_json(e.value())),
                    Some(k) => {
                        props.insert(k.to_string(), kdl_json(e.value()));
                    }
                    None => {}
                }
            }
            let (action, args, action_props) = match n.iter_children().next() {
                Some(a) => {
                    let mut args = Vec::new();
                    let mut ap = Map::new();
                    for e in a.entries() {
                        match e.name() {
                            Some(k) => {
                                ap.insert(k.value().to_string(), kdl_json(e.value()));
                            }
                            None => args.push(kdl_json(e.value())),
                        }
                    }
                    (a.name().value().to_string(), args, ap)
                }
                None => (String::new(), Vec::new(), Map::new()),
            };
            binds.push(Bind {
                action_text: action_text(&action, &args, &action_props),
                key,
                combo,
                modifiers,
                trigger,
                action,
                args,
                action_props,
                title,
                props,
                file: src.path.clone(),
                line: line_of(n),
                shadowed: false,
            });
        }
    }
    // The last definition of a key wins.
    let mut last: BTreeMap<String, usize> = BTreeMap::new();
    for (i, b) in binds.iter().enumerate() {
        last.insert(b.combo.to_lowercase(), i);
    }
    for i in 0..binds.len() {
        let w = last[&binds[i].combo.to_lowercase()];
        binds[i].shadowed = w != i;
    }
    Ok(binds)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalizes_modifiers() {
        assert_eq!(
            normalize("shift+Mod+t"),
            (vec!["Mod".into(), "Shift".into()], "T".into())
        );
        assert_eq!(
            normalize("Control+Alt+Delete"),
            (vec!["Ctrl".into(), "Alt".into()], "Delete".into())
        );
        assert_eq!(normalize("Mod+wheelscrolldown").1, "WheelScrollDown");
        assert_eq!(
            normalize("XF86AudioRaiseVolume"),
            (vec![], "XF86AudioRaiseVolume".into())
        );
    }

    fn src(text: &str) -> Source {
        Source {
            path: "t.kdl".into(),
            text: text.into(),
        }
    }

    #[test]
    fn reads_binds_and_the_last_one_wins() {
        let b = parse(&src(r#"// comment
binds {
    Mod+T hotkey-overlay-title="Terminal" { spawn "foot" "-e"; }
    Mod+Q repeat=false { close-window; }
    shift+mod+slash hotkey-overlay-title=null { spawn "help"; }
    mod+t { spawn "kitty"; }
}
"#))
        .unwrap();
        let summary: Vec<_> = b
            .iter()
            .map(|b| (b.combo.as_str(), b.action_text.as_str(), b.line, b.shadowed))
            .collect();
        assert_eq!(
            summary,
            [
                ("Mod+T", r#"spawn "foot" "-e""#, 3, true),
                ("Mod+Q", "close-window", 4, false),
                ("Mod+Shift+Slash", r#"spawn "help""#, 5, false),
                ("Mod+T", r#"spawn "kitty""#, 6, false),
            ]
        );
        assert_eq!(b[0].title, Some(json!("Terminal")));
        assert_eq!(b[2].title, Some(Value::Null));
        assert_eq!(b[1].props["repeat"], json!(false));
        let e = parse(&src("binds {\n    Mod+T {\n")).unwrap_err();
        assert!(e.to_string().starts_with("t.kdl:"), "{e}");
    }

    #[test]
    fn the_built_in_file_is_complete() {
        let b = parse(&src(&builtin(r#"/a "b"/src"#))).unwrap();
        assert!(b.len() > 50, "{}", b.len());
        assert!(b.iter().all(|b| !b.shadowed), "a key is bound twice");
        assert!(b.iter().all(|b| !b.action_text.contains("niri")));
        let r = b.iter().find(|b| b.combo == "Mod+Shift+R").unwrap();
        assert_eq!(
            r.args[4..],
            [
                json!("quickshell"),
                json!("ipc"),
                json!("--path"),
                json!(r#"/a "b"/src"#),
                json!("call"),
                json!("shell"),
                json!("reload")
            ]
        );
    }
}
