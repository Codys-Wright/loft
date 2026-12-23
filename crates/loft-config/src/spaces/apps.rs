//! A space's apps on a layout (docs/SPACES.md §4), as a pure function:
//! which app goes on which display role, and how to recognise its window.
//! loft-kwin starts and places them (crates/loft-kwin/src/spinup.rs).
//!
//! **Folds** (§3.3), for a role no display has: a `stack`ed role's apps go
//! to its own workspace on main's display; a `columns` role's apps join
//! main's: left / top roles before main's apps, the others after; `skip`
//! leaves them out.

use std::collections::BTreeSet;
use std::path::PathBuf;

use regex::Regex;
use serde::Serialize;
use serde_json::Value;

use super::model::{Fold, Space};
use super::roles::Resolution;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Default)]
#[serde(rename_all = "lowercase")]
pub enum Open {
    #[default]
    Normal,
    Maximized,
    Fullscreen,
    Floating,
}

#[derive(Debug, Clone, Default)]
pub struct Matcher {
    pub app_id: Option<Regex>,
    pub title: Option<Regex>,
    pub cwd: Option<PathBuf>,
}

/// One app of a space, resolved on the current layout.
#[derive(Debug, Clone, Serialize)]
pub struct AppSpec {
    pub space: String,
    pub app: String,
    /// The role it's declared on.
    pub role: String,
    /// The workspace it goes to now (main's for a `columns` fold).
    pub workspace: String,
    /// Position among the workspace's apps, 0-based.
    pub column: usize,
    pub exec: Vec<String>,
    /// Where it's spawned (`~` expanded).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cwd: Option<String>,
    pub launch: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub width: Option<f64>,
    pub open: Open,
    #[serde(skip)]
    pub matcher: Matcher,
    /// Folded into main's workspace as a column (`fold: "columns"`).
    pub folded: bool,
}

/// `~` / `~/…` → `$HOME/…`.
pub fn expand_home(s: &str, home: &str) -> String {
    if s == "~" {
        home.to_string()
    } else if let Some(rest) = s.strip_prefix("~/") {
        format!("{}/{rest}", home.trim_end_matches('/'))
    } else {
        s.to_string()
    }
}

fn matcher(m: Option<&Value>, home: &str) -> Result<Matcher, String> {
    let Some(Value::Object(m)) = m else {
        return Ok(Matcher::default());
    };
    let re = |k: &str| -> Result<Option<Regex>, String> {
        match m.get(k).and_then(Value::as_str).filter(|s| !s.is_empty()) {
            None => Ok(None),
            Some(s) => Regex::new(s)
                .map(Some)
                .map_err(|e| format!("match.{k} `{s}`: {e}")),
        }
    };
    Ok(Matcher {
        app_id: re("appId")?,
        title: re("title")?,
        cwd: m
            .get("cwd")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .map(|s| PathBuf::from(expand_home(s, home))),
    })
}

/// Roles that fold *before* main's apps as columns.
fn folds_before(role: &str) -> bool {
    role.starts_with("left") || role.starts_with("top")
}

/// The space's apps on this layout, in plan order (main's workspace first,
/// then the others; columns in declared order), plus notes on what was
/// left out.
pub fn specs(space: &Space, res: &Resolution, home: &str) -> (Vec<AppSpec>, Vec<String>) {
    let mut notes = Vec::new();
    let main_ws = space.main_workspace().map(String::from);
    // workspace → [(sort key, role, app json)]
    type Column = ((i32, usize), String, Value, bool);
    let mut lists: Vec<(String, Vec<Column>)> = Vec::new();
    let mut push = |ws: &str, key: (i32, usize), role: &str, app: &Value, folded: bool| {
        let i = match lists.iter().position(|(w, _)| w == ws) {
            Some(i) => i,
            None => {
                lists.push((ws.to_string(), Vec::new()));
                lists.len() - 1
            }
        };
        lists[i]
            .1
            .push((key, role.to_string(), app.clone(), folded));
    };
    for (role, b) in space.workspaces() {
        if b.apps.is_empty() {
            continue;
        }
        let placed = res
            .placements
            .iter()
            .any(|p| p.role.as_deref() == Some(role) && p.workspace.is_some());
        let fold = res.folded.iter().find(|f| f.role == role).map(|f| f.fold);
        let (ws, group) = match (placed, fold) {
            (true, _) | (false, Some(Fold::Stack)) => (b.workspace.clone(), 1),
            (false, Some(Fold::Columns)) => match &main_ws {
                Some(m) if role != "main" => (m.clone(), if folds_before(role) { 0 } else { 2 }),
                _ => {
                    notes.push(format!(
                        "{role}: folded into columns, but no main workspace"
                    ));
                    continue;
                }
            },
            (false, Some(Fold::Skip)) => {
                notes.push(format!("{role}: no display, skipped (fold: skip)"));
                continue;
            }
            (false, None) => {
                notes.push(format!("{role}: no display takes it"));
                continue;
            }
        };
        // Columns from several folded roles: in role order, by side.
        let rank = space
            .workspaces()
            .iter()
            .position(|(r, _)| *r == role)
            .unwrap_or(0);
        for (i, app) in b.apps.iter().enumerate() {
            let group = if role == "main" { 1 } else { group };
            push(&ws, (group, rank * 1000 + i), role, app, group != 1);
        }
    }
    let mut out = Vec::new();
    let mut seen = BTreeSet::new();
    // main's workspace first.
    lists.sort_by_key(|(w, _)| Some(w) != main_ws.as_ref());
    for (ws, mut apps) in lists {
        apps.sort_by_key(|(k, ..)| *k);
        for (column, (_, role, a, folded)) in apps.into_iter().enumerate() {
            let id = a["id"].as_str().unwrap_or_default().to_string();
            if !seen.insert(id.clone()) {
                notes.push(format!(
                    "app `{id}` is declared twice; the second is ignored"
                ));
                continue;
            }
            let m = match matcher(a.get("match"), home) {
                Ok(m) => m,
                Err(e) => {
                    notes.push(format!("app `{id}`: {e}"));
                    continue;
                }
            };
            let cwd = a
                .get("cwd")
                .or_else(|| space.doc.get("cwd"))
                .and_then(Value::as_str)
                .filter(|s| !s.is_empty())
                .map(|s| expand_home(s, home));
            let exec: Vec<String> = a
                .get("exec")
                .and_then(Value::as_array)
                .map(|v| {
                    v.iter()
                        .filter_map(Value::as_str)
                        .map(|s| expand_home(s, home))
                        .collect()
                })
                .unwrap_or_default();
            let open = match a.get("open").and_then(Value::as_str) {
                Some("maximized") => Open::Maximized,
                Some("fullscreen") => Open::Fullscreen,
                Some("floating") => Open::Floating,
                _ => Open::Normal,
            };
            out.push(AppSpec {
                space: space.id.clone(),
                role,
                workspace: ws.clone(),
                column,
                launch: a.get("launch").is_none_or(super::expr::truthy) && !exec.is_empty(),
                exec,
                cwd,
                width: a.get("width").and_then(Value::as_f64),
                open,
                matcher: m,
                folded,
                app: id,
            });
        }
    }
    (out, notes)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::spaces::model::tests::{catalog, env};
    use crate::spaces::roles::{self, Display, tests::desk};

    fn laptop() -> Vec<Display> {
        vec![Display {
            name: "eDP-1".into(),
            identity: "BOE".into(),
            x: 0,
            y: 0,
            width: 1920,
            height: 1200,
        }]
    }

    fn summary(specs: &[AppSpec]) -> Vec<String> {
        specs
            .iter()
            .map(|s| format!("{}:{}@{}#{}", s.role, s.app, s.workspace, s.column))
            .collect()
    }

    #[test]
    fn specs_follow_the_layout() {
        let cat = catalog();
        let loft = cat.find("proj-loft").unwrap();
        let res = roles::resolve(loft, &desk(), None);
        let (specs, notes) = specs(loft, &res, &env().home);
        assert!(notes.is_empty(), "{notes:?}");
        assert_eq!(
            summary(&specs),
            [
                "main:editor@loft#0",
                "main:debug@loft#1",
                "left:docs@loft/left#0",
                "right:preview@loft/right#0",
            ]
        );
        let ed = &specs[0];
        // `~` is expanded for exec and cwd; the space's cwd is the default.
        assert_eq!(ed.exec, ["zeditor", "/home/u/Development/loft"]);
        assert_eq!(ed.cwd.as_deref(), Some("/home/u/Development/loft"));
        assert_eq!(ed.width, Some(0.67));
        assert_eq!(specs[2].open, Open::Maximized);
        // Chromium: one profile per instance *and* app (the docs window
        // must not hand off to the preview's browser process).
        assert!(
            specs[2]
                .exec
                .contains(&"--user-data-dir=/state/browser/proj-loft/docs".to_string())
        );
        // A native preview window is only gathered.
        let inf = cat.find("proj-inferno").unwrap();
        let res = roles::resolve(inf, &desk(), None);
        let (specs, _) = super::specs(inf, &res, "/home/u");
        let app = specs.iter().find(|s| s.app == "preview-app").unwrap();
        assert!(!app.launch);
        assert_eq!(
            app.matcher.app_id.as_ref().unwrap().as_str(),
            "^inferno-gui$"
        );
    }

    #[test]
    fn folds_on_a_laptop() {
        let cat = catalog();
        let mut loft = cat.find("proj-loft").unwrap().clone();
        let res = |s: &Space| roles::resolve(s, &laptop(), None);
        // stack (default): each role's apps on its own workspace, stacked on main's display.
        let (s, _) = specs(&loft, &res(&loft), "/h");
        assert_eq!(
            summary(&s),
            [
                "main:editor@loft#0",
                "main:debug@loft#1",
                "left:docs@loft/left#0",
                "right:preview@loft/right#0",
            ]
        );
        // columns: left before main's apps, right after, all on main's workspace.
        loft.fold = Fold::Columns;
        let (s, notes) = specs(&loft, &res(&loft), "/h");
        assert!(notes.is_empty());
        assert_eq!(
            summary(&s),
            [
                "left:docs@loft#0",
                "main:editor@loft#1",
                "main:debug@loft#2",
                "right:preview@loft#3",
            ]
        );
        // skip: only main's.
        loft.fold = Fold::Skip;
        let (s, notes) = specs(&loft, &res(&loft), "/h");
        assert_eq!(summary(&s), ["main:editor@loft#0", "main:debug@loft#1"]);
        assert_eq!(notes.len(), 2);
    }
}
