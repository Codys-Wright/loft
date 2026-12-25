//! Settings → Window Rules: translucent windows ("window glass") and what
//! each app's windows do when they open.
//!
//! Stored in desktop.json:
//!
//! ```json
//! "window-glass": { "enabled": true, "focused": 0.9, "unfocused": 0.8, "blur": true,
//!                   "defaults-off": ["reaper"] },
//! "window-rules": {
//!   "org.gnome.Nautilus": { "open-on-desktop": "Two" },
//!   "com.mitchellh.ghostty": { "glass": "native" },
//!   "code": { "glass": "custom", "opacity": 0.97, "open-maximized": true }
//! }
//! ```
//!
//! - `window-glass`: the user's global values; a missing opacity falls back
//!   to the theme's (`windows` in `<state>/current/theme.json`, the material
//!   facet's `windows`), then to [`GlassTheme::default`]. Only the user turns
//!   it on: themes made their windows see-through for a compositor that
//!   blurs behind them, and KWin blurs only where an app asks. `defaults-off`:
//!   built-in "keep opaque" entries ([`DEFAULT_OPAQUE`]) the user turned off.
//! - `glass` per app: absent = the global look; `opaque`; `custom` = its own
//!   `opacity` / `opacity-unfocused` (also with the global look off);
//!   `native` = left at 100 %, for apps that draw their own translucent
//!   background. Applied by loft-bridge.js from [`kwin_looks`].
//! - `block-out-from`: hidden from screenshots and screencasts alike (KWin
//!   has one switch for both).
//! - `square-corners` and `blur` (global and per app) are kept but do nothing: KWin
//!   can't blur behind a window that doesn't ask for it, and the corners are
//!   the decoration's.
//!
//! **Where a window opens** (docs/KWIN.md §4.17), done by loft-bridge.js from
//! [`kwin_rules`]. A record's key is the app id it matches exactly, unless
//! `match-app-id` (a regex) replaces that; then the key is just the rule's
//! name (`agents-coding`). `match-title` adds a title regex, `exclude-app-id`
//! / `exclude-title` leave windows out. Then:
//!
//! | field | |
//! |---|---|
//! | `open-on-output` | connector / identity, or a display role (`main`, `right`, …) |
//! | `open-on-desktop` | virtual desktop: number (1 = first) or name |
//! | `open-on-workspace` | the same by name (older records), when there is no `open-on-desktop` |
//! | `open-on-activity` | the KDE Activity, by name (case and `-`/`_`/space ignored) |
//! | `open-fullscreen` / `open-maximized` | |
//! | `open-size` | `WxH` / `W%xH%`: the frame's size |
//! | `open-position` | `center`, `left` / `right` (that half of the work area), `X,Y` (in the output) |
//! | `keep-above` | |
//! | `follow` | true: switch to its Activity / desktop and focus it; false: you stay where you are |
//!
//! [`RETIRED_FIELDS`] meant something to niri only: they're accepted and
//! dropped, so older files and Nix configs keep working.
//!
//! **Nix seed.** `programs.loft.windowRules` writes the same records to
//! `$XDG_CONFIG_HOME/loft/window-rules.json` ([`seed_path`]); per field the
//! runtime record (Settings, `loft windows rule`) wins over it.

use std::collections::BTreeMap;
use std::path::Path;

use anyhow::{Result, bail};
use serde_json::{Map, Value, json};

use crate::state::Overrides;

pub const GLASS: &str = "window-glass";
pub const RULES: &str = "window-rules";

/// Fields a per-app record may carry (anything else is kept but ignored).
pub const RULE_FIELDS: &[&str] = &[
    "open-on-workspace",
    "open-on-output",
    "glass",
    "opacity",
    "opacity-unfocused",
    "blur",
    "open-maximized",
    "open-fullscreen",
    "square-corners",
    "block-out-from",
    "match-app-id",
    "match-title",
    "exclude-app-id",
    "exclude-title",
    "open-on-activity",
    "open-on-desktop",
    "open-size",
    "open-position",
    "keep-above",
    "follow",
];

/// Fields without a meaning under KWin, where every window floats.
pub const RETIRED_FIELDS: &[&str] = &["open-floating", "default-column-width"];

/// Forget the retired fields of saved records.
pub fn drop_retired(ov: &mut Overrides) {
    let Some(rules) = ov.0.get_mut(RULES).and_then(Value::as_object_mut) else {
        return;
    };
    rules.retain(|_, r| {
        let Some(r) = r.as_object_mut() else {
            return true;
        };
        let had = !r.is_empty();
        r.retain(|k, _| !RETIRED_FIELDS.contains(&k.as_str()));
        // A record of nothing else goes too.
        !(had && r.is_empty())
    });
    ov.prune();
}

/// One built-in "keep opaque" entry: apps where see-through windows hurt
/// (video, games, color-critical and pro-audio/video work).
pub struct DefaultOpaque {
    pub id: &'static str,
    pub label: &'static str,
    /// App id regexes (any of them).
    pub app_ids: &'static [&'static str],
    /// Or a `title` regex (any app).
    pub titles: &'static [&'static str],
}

pub const DEFAULT_OPAQUE: &[DefaultOpaque] = &[
    DefaultOpaque {
        id: "mpv",
        label: "mpv",
        app_ids: &["^mpv$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "vlc",
        label: "VLC",
        app_ids: &["^vlc$", "^org\\.videolan\\.VLC$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "celluloid",
        label: "Celluloid",
        app_ids: &["^io\\.github\\.celluloid_player\\.Celluloid$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "gnome-videos",
        label: "Videos (Totem, Showtime)",
        app_ids: &["^org\\.gnome\\.Totem$", "^org\\.gnome\\.Showtime$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "haruna",
        label: "Haruna",
        app_ids: &["^org\\.kde\\.haruna$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "pip",
        label: "Picture-in-Picture",
        app_ids: &[],
        titles: &["^Picture-in-Picture$"],
    },
    DefaultOpaque {
        id: "steam-games",
        label: "Steam games",
        app_ids: &["^steam_app_", "^steam_proton$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "gamescope",
        label: "gamescope",
        app_ids: &["^gamescope$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "wine",
        label: "Wine / Proton programs (.exe)",
        app_ids: &["\\.exe$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "reaper",
        label: "REAPER",
        app_ids: &["^REAPER$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "obs",
        label: "OBS Studio",
        app_ids: &["^com\\.obsproject\\.Studio$", "^obs$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "resolve",
        label: "DaVinci Resolve",
        app_ids: &["^resolve$", "^DaVinci Resolve"],
        titles: &[],
    },
    DefaultOpaque {
        id: "blender",
        label: "Blender",
        app_ids: &["^blender$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "gimp",
        label: "GIMP",
        app_ids: &["^gimp", "^org\\.gimp\\.GIMP$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "krita",
        label: "Krita",
        app_ids: &["^krita$", "^org\\.kde\\.krita$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "inkscape",
        label: "Inkscape",
        app_ids: &["^org\\.inkscape\\.Inkscape$"],
        titles: &[],
    },
    DefaultOpaque {
        id: "image-viewers",
        label: "Image viewers (Loupe, Eye of GNOME, Gwenview, imv, feh, swayimg)",
        app_ids: &[
            "^org\\.gnome\\.Loupe$",
            "^org\\.gnome\\.eog$",
            "^org\\.kde\\.gwenview$",
            "^imv$",
            "^feh$",
            "^swayimg$",
        ],
        titles: &[],
    },
];

/// Global translucency: the theme's values (or the user's).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct GlassTheme {
    pub enabled: bool,
    pub focused: f64,
    pub unfocused: f64,
    pub blur: bool,
    /// Reduce Transparency: nothing is see-through, whatever the user set.
    pub reduced: bool,
}

impl Default for GlassTheme {
    /// Opacities as in cli/loft/facets/defaults/material.json `windows`.
    fn default() -> Self {
        GlassTheme {
            enabled: false,
            focused: 0.9,
            unfocused: 0.8,
            blur: true,
            reduced: false,
        }
    }
}

impl GlassTheme {
    /// `windows` of the rendered theme.json (`opacity.focused`,
    /// `opacity.unfocused`, `blur`; not `translucent`, see the module's
    /// `window-glass`) and `transparency.reduced`; missing keys keep the
    /// defaults.
    pub fn from_theme_json(v: &Value) -> Self {
        let mut g = GlassTheme {
            reduced: v.pointer("/transparency/reduced").and_then(Value::as_bool) == Some(true),
            ..Default::default()
        };
        let Some(w) = v.get("windows") else { return g };
        if let Some(f) = w.pointer("/opacity/focused").and_then(Value::as_f64) {
            g.focused = clamp(f);
        }
        if let Some(f) = w.pointer("/opacity/unfocused").and_then(Value::as_f64) {
            g.unfocused = clamp(f);
        }
        if let Some(b) = w.get("blur").and_then(Value::as_bool) {
            g.blur = b;
        }
        g
    }

    /// The active theme's values: `<state>/current/theme.json`.
    pub fn load(state: &Path) -> Self {
        std::fs::read_to_string(state.join("current").join("theme.json"))
            .ok()
            .and_then(|t| serde_json::from_str::<Value>(&t).ok())
            .map(|v| Self::from_theme_json(&v))
            .unwrap_or_default()
    }

    fn json(&self) -> Value {
        json!({ "enabled": self.enabled, "focused": self.focused, "unfocused": self.unfocused, "blur": self.blur })
    }
}

fn clamp(f: f64) -> f64 {
    (f.clamp(0.05, 1.0) * 1000.0).round() / 1000.0
}

fn glass_section(ov: &Overrides) -> Option<&Map<String, Value>> {
    ov.0.get(GLASS).and_then(Value::as_object)
}

/// The theme's values with the user's on top.
pub fn effective(ov: &Overrides, theme: &GlassTheme) -> GlassTheme {
    let mut g = *theme;
    if let Some(u) = glass_section(ov) {
        if let Some(b) = u.get("enabled").and_then(Value::as_bool) {
            g.enabled = b;
        }
        if let Some(f) = u.get("focused").and_then(Value::as_f64) {
            g.focused = clamp(f);
        }
        if let Some(f) = u.get("unfocused").and_then(Value::as_f64) {
            g.unfocused = clamp(f);
        }
        if let Some(b) = u.get("blur").and_then(Value::as_bool) {
            g.blur = b;
        }
    }
    g.enabled &= !g.reduced;
    g
}

pub fn defaults_off(ov: &Overrides) -> Vec<String> {
    glass_section(ov)
        .and_then(|g| g.get("defaults-off"))
        .and_then(Value::as_array)
        .map(|a| {
            a.iter()
                .filter_map(Value::as_str)
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default()
}

pub fn default_by_id(id: &str) -> Option<&'static DefaultOpaque> {
    DEFAULT_OPAQUE.iter().find(|d| d.id == id)
}

/// The built-in entry whose app-id regexes match this app id.
pub fn default_for_app(app_id: &str) -> Option<&'static DefaultOpaque> {
    DEFAULT_OPAQUE.iter().find(|d| {
        d.app_ids
            .iter()
            .any(|r| regex::Regex::new(r).is_ok_and(|re| re.is_match(app_id)))
    })
}

fn rules(ov: &Overrides) -> BTreeMap<&String, &Map<String, Value>> {
    ov.0.get(RULES)
        .and_then(Value::as_object)
        .map(|m| {
            m.iter()
                .filter_map(|(k, v)| Some((k, v.as_object()?)))
                .collect()
        })
        .unwrap_or_default()
}

fn str_field<'a>(rec: &'a Map<String, Value>, k: &str) -> Option<&'a str> {
    rec.get(k).and_then(Value::as_str).filter(|s| !s.is_empty())
}

/// The app-id regex a record matches: `match-app-id`, else its key exactly.
pub fn app_id_regex(app: &str, rec: &Map<String, Value>) -> String {
    str_field(rec, "match-app-id").map_or_else(
        || format!("^{}$", crate::regex_literal(app)),
        str::to_string,
    )
}

/// One side of `open-size`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Dim {
    Px(u32),
    /// Share of the output's work area, 0–1.
    Share(f64),
}

impl Dim {
    fn parse(s: &str) -> Option<Dim> {
        let s = s.trim();
        if let Some(p) = s.strip_suffix('%') {
            let f: f64 = p.trim().parse().ok()?;
            return (f > 0.0 && f <= 100.0).then_some(Dim::Share(f / 100.0));
        }
        let n: u32 = s.parse().ok()?;
        (n > 0 && n <= 32768).then_some(Dim::Px(n))
    }

    fn json(self) -> Value {
        match self {
            Dim::Px(n) => json!({ "px": n }),
            Dim::Share(f) => json!({ "share": f }),
        }
    }
}

/// `open-size`: `1200x800`, `60%x80%`, `50%x900`.
pub fn parse_size(s: &str) -> Option<(Dim, Dim)> {
    let (w, h) = s.split_once(['x', 'X', '×'])?;
    Some((Dim::parse(w)?, Dim::parse(h)?))
}

/// `open-position`: `center`, `left`, `right` (that half), or `X,Y`.
pub fn parse_position(s: &str) -> Option<Value> {
    match s.trim() {
        p @ ("center" | "left" | "right") => Some(json!(p)),
        p => {
            let (x, y) = p.split_once(',')?;
            let x: i32 = x.trim().parse().ok()?;
            let y: i32 = y.trim().parse().ok()?;
            Some(json!([x, y]))
        }
    }
}

/// connector → its display roles (crate::spaces::roles), for `open-on-output`.
pub type RoleMap = BTreeMap<String, Vec<String>>;

/// `open-on-output`: a connector / identity as is; a role → the connector
/// that has it (None: no display has that role now).
pub fn resolve_output(target: &str, roles: &RoleMap) -> Option<String> {
    let t = target.trim();
    if roles.contains_key(t) {
        return Some(t.to_string());
    }
    if crate::spaces::roles::is_known_role(t) {
        // `*`: any, so no constraint worth writing.
        if t == "*" {
            return None;
        }
        return roles
            .iter()
            .find(|(_, rs)| rs.iter().any(|r| r == t))
            .map(|(c, _)| c.clone());
    }
    Some(t.to_string())
}

/// Where the Nix seed (`programs.loft.windowRules`) is: $LOFT_WINDOW_RULES,
/// else $XDG_CONFIG_HOME/loft/window-rules.json, else ~/.config/loft/….
pub fn seed_path() -> std::path::PathBuf {
    if let Some(p) = std::env::var_os("LOFT_WINDOW_RULES").filter(|p| !p.is_empty()) {
        return p.into();
    }
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .filter(|d| !d.is_empty())
        .map(std::path::PathBuf::from)
        .unwrap_or_else(|| {
            std::path::PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".config")
        });
    base.join("loft").join("window-rules.json")
}

/// The seed's records (`{name: {field: value}}`); none when it's missing.
/// A bad file is reported on stderr and ignored.
pub fn load_seed(path: &Path) -> Map<String, Value> {
    let Ok(text) = std::fs::read_to_string(path) else {
        return Map::new();
    };
    match serde_json::from_str::<Value>(&text) {
        Ok(Value::Object(m)) => {
            // `{"window-rules": {...}}` too.
            match m.get(RULES) {
                Some(Value::Object(r)) => r.clone(),
                _ => m,
            }
        }
        Ok(_) | Err(_) => {
            eprintln!(
                "loft-config: {}: expected {{\"app\": {{field: value}}}}; ignored",
                path.display()
            );
            Map::new()
        }
    }
}

/// The overrides with the seed's records under them: per field, the
/// runtime record wins. Bad seed fields are dropped (with a note).
pub fn with_seed(ov: &Overrides, seed: &Map<String, Value>) -> Overrides {
    if seed.is_empty() {
        return ov.clone();
    }
    let mut out = ov.clone();
    let mut merged: Map<String, Value> = Map::new();
    for (app, rec) in seed {
        let Some(rec) = rec.as_object() else { continue };
        let mut clean = Map::new();
        for (k, v) in rec {
            if RETIRED_FIELDS.contains(&k.as_str()) {
                continue;
            }
            match validate_field(app, k, v) {
                Ok(()) => drop(clean.insert(k.clone(), v.clone())),
                Err(e) => eprintln!("loft-config: window-rules seed: {e}"),
            }
        }
        if !clean.is_empty() {
            merged.insert(app.clone(), Value::Object(clean));
        }
    }
    if let Some(runtime) = ov.0.get(RULES).and_then(Value::as_object) {
        for (app, rec) in runtime {
            let Some(rec) = rec.as_object() else { continue };
            let entry = merged
                .entry(app.clone())
                .or_insert_with(|| Value::Object(Map::new()));
            let e = entry.as_object_mut().unwrap();
            for (k, v) in rec {
                e.insert(k.clone(), v.clone());
            }
        }
    }
    out.0.insert(RULES.into(), Value::Object(merged));
    out
}

/// The records as loft-bridge.js applies them under KWin (docs/KWIN.md
/// §4.17): only records that place windows, with JS-ready regexes and the
/// output resolved on `roles` (`output_role` keeps what was asked).
pub fn kwin_rules(ov: &Overrides, roles: &RoleMap) -> Value {
    let mut out = Vec::new();
    for (app, rec) in rules(ov) {
        let b = |k: &str| rec.get(k).and_then(Value::as_bool);
        let open = if b("open-fullscreen") == Some(true) {
            "fullscreen"
        } else if b("open-maximized") == Some(true) {
            "maximized"
        } else {
            ""
        };
        let desktop = rec
            .get("open-on-desktop")
            .filter(|v| v.is_u64() || v.as_str().is_some_and(|s| !s.is_empty()))
            .cloned()
            .or_else(|| str_field(rec, "open-on-workspace").map(|s| json!(s)));
        let role = str_field(rec, "open-on-output");
        let size = str_field(rec, "open-size").and_then(parse_size);
        let position = str_field(rec, "open-position").and_then(parse_position);
        let activity = str_field(rec, "open-on-activity");
        let keep_above = b("keep-above");
        let places = !open.is_empty()
            || desktop.is_some()
            || role.is_some()
            || size.is_some()
            || position.is_some()
            || activity.is_some()
            || keep_above.is_some();
        if !places {
            continue;
        }
        out.push(json!({
            "name": app,
            "appId": app_id_regex(app, rec),
            "title": str_field(rec, "match-title"),
            "excludeAppId": str_field(rec, "exclude-app-id"),
            "excludeTitle": str_field(rec, "exclude-title"),
            "activityName": activity,
            "desktop": desktop,
            "output": role.and_then(|r| resolve_output(r, roles)),
            "outputRole": role,
            "open": open,
            "size": size.map(|(w, h)| json!({ "w": w.json(), "h": h.json() })),
            "position": position,
            "keepAbove": keep_above,
            "follow": b("follow").unwrap_or(false),
        }));
    }
    Value::Array(out)
}

/// How open windows look, as loft-bridge.js applies it: the global opacity
/// (`null` = off) and what overrides it, later entries winning. An entry
/// matches by app id or by title; `titles` of a built-in one match any app.
/// `noCapture` hides the window from screenshots and screencasts.
/// Reduce Transparency: no opacity at all.
pub fn kwin_looks(ov: &Overrides, theme: &GlassTheme) -> Value {
    let g = effective(ov, theme);
    let mut apps = Vec::new();
    if g.enabled {
        let off = defaults_off(ov);
        // The shell's own windows have their own glass.
        apps.push(json!({ "appIds": ["^org\\.quickshell$"], "focused": 1.0, "unfocused": 1.0 }));
        for d in DEFAULT_OPAQUE {
            if !off.iter().any(|o| o == d.id) {
                apps.push(json!({ "appIds": d.app_ids, "titles": d.titles, "focused": 1.0, "unfocused": 1.0 }));
            }
        }
    }
    for (app, rec) in rules(ov) {
        let no_capture = str_field(rec, "block-out-from").is_some();
        let opacity = match str_field(rec, "glass") {
            _ if g.reduced => None,
            Some("opaque" | "native") => Some((1.0, 1.0)),
            Some("custom") => {
                let f = |k: &str| rec.get(k).and_then(Value::as_f64).map(clamp);
                let focused = f("opacity").unwrap_or(g.focused);
                Some((focused, f("opacity-unfocused").unwrap_or(focused)))
            }
            _ => None,
        };
        if opacity.is_none() && !no_capture {
            continue;
        }
        apps.push(json!({
            "appIds": [app_id_regex(app, rec)],
            "title": str_field(rec, "match-title"),
            "excludeAppId": str_field(rec, "exclude-app-id"),
            "excludeTitle": str_field(rec, "exclude-title"),
            "focused": opacity.map(|o| o.0),
            "unfocused": opacity.map(|o| o.1),
            "noCapture": no_capture,
        }));
    }
    let global = g
        .enabled
        .then(|| json!({ "focused": g.focused, "unfocused": g.unfocused }));
    json!({ "global": global, "apps": apps })
}

fn validate_field(app: &str, k: &str, v: &Value) -> Result<()> {
    let ok = match k {
        "open-on-workspace" | "open-on-output" | "open-on-activity" => v.is_string(),
        "match-app-id" | "match-title" | "exclude-app-id" | "exclude-title" => {
            let Some(r) = v.as_str() else {
                bail!("window_rules.{app}.{k}: expected a regex string")
            };
            if let Err(e) = regex::Regex::new(r) {
                bail!("window_rules.{app}.{k}: bad regex `{r}`: {e}");
            }
            true
        }
        "open-on-desktop" => {
            v.as_u64().is_some_and(|n| n >= 1) || v.as_str().is_some_and(|s| !s.trim().is_empty())
        }
        "open-size" => v.as_str().is_some_and(|s| parse_size(s).is_some()),
        "open-position" => v.as_str().is_some_and(|s| parse_position(s).is_some()),
        "keep-above" | "follow" => v.is_boolean(),
        "glass" => matches!(v.as_str(), Some("opaque" | "custom" | "native")),
        "opacity" | "opacity-unfocused" => v.as_f64().is_some_and(|f| (0.0..=1.0).contains(&f)),
        "blur" | "open-maximized" | "open-fullscreen" | "square-corners" => v.is_boolean(),
        "block-out-from" => matches!(v.as_str(), Some("screencast" | "screen-capture")),
        _ => bail!(
            "window_rules.{app}: unknown field `{k}` (known: {})",
            RULE_FIELDS.join(", ")
        ),
    };
    if !ok {
        bail!("window_rules.{app}.{k}: bad value {v}");
    }
    Ok(())
}

/// `window_rules` of an apply batch: per app, fields merged (`null` drops a
/// field); `null` for the whole app drops its record.
pub fn apply_rules(ov: &mut Overrides, m: &Map<String, Value>) -> Result<()> {
    for (app, v) in m {
        if app.trim().is_empty() {
            bail!("window_rules: empty app id");
        }
        match v {
            Value::Null => {
                if let Some(sec) = ov.0.get_mut(RULES).and_then(Value::as_object_mut) {
                    sec.remove(app);
                }
            }
            Value::Object(fields) => {
                let fields: Map<String, Value> = fields
                    .iter()
                    .filter(|(k, _)| !RETIRED_FIELDS.contains(&k.as_str()))
                    .map(|(k, v)| (k.clone(), v.clone()))
                    .collect();
                for (k, x) in &fields {
                    if !x.is_null() {
                        validate_field(app, k, x)?;
                    }
                }
                let sec =
                    ov.0.entry(RULES)
                        .or_insert_with(|| Value::Object(Map::new()));
                if !sec.is_object() {
                    *sec = Value::Object(Map::new());
                }
                let rec = sec
                    .as_object_mut()
                    .unwrap()
                    .entry(app.clone())
                    .or_insert_with(|| Value::Object(Map::new()));
                if !rec.is_object() {
                    *rec = Value::Object(Map::new());
                }
                let rec = rec.as_object_mut().unwrap();
                for (k, x) in &fields {
                    if x.is_null() {
                        rec.remove(k);
                    } else {
                        rec.insert(k.clone(), x.clone());
                    }
                }
                // Custom opacity without `glass: custom` means nothing.
                if rec.get("glass").and_then(Value::as_str) != Some("custom") {
                    rec.remove("opacity");
                    rec.remove("opacity-unfocused");
                }
            }
            _ => bail!("window_rules.{app}: expected an object or null"),
        }
    }
    Ok(())
}

/// `window_glass` of an apply batch: `enabled`, `focused`, `unfocused`,
/// `blur` (null = the theme's), `defaults-off` (the whole list).
pub fn apply_glass(ov: &mut Overrides, m: &Map<String, Value>) -> Result<()> {
    for (k, v) in m {
        let ok = v.is_null()
            || match k.as_str() {
                "enabled" | "blur" => v.is_boolean(),
                "focused" | "unfocused" => v.as_f64().is_some_and(|f| (0.05..=1.0).contains(&f)),
                "defaults-off" => v.as_array().is_some_and(|a| {
                    a.iter()
                        .all(|x| x.as_str().is_some_and(|s| default_by_id(s).is_some()))
                }),
                _ => bail!(
                    "window_glass: unknown key `{k}` (enabled, focused, unfocused, blur, defaults-off)"
                ),
            };
        if !ok {
            bail!("window_glass.{k}: bad value {v}");
        }
        if v.is_null() || v.as_array().is_some_and(Vec::is_empty) {
            ov.remove(&format!("{GLASS}.{k}"));
        } else {
            let sec =
                ov.0.entry(GLASS)
                    .or_insert_with(|| Value::Object(Map::new()));
            if !sec.is_object() {
                *sec = Value::Object(Map::new());
            }
            sec.as_object_mut().unwrap().insert(k.clone(), v.clone());
        }
    }
    Ok(())
}

/// Whether this app is kept opaque (a per-app `glass: opaque`, or a built-in
/// entry that is on), and through what.
pub fn opaque_state(ov: &Overrides, app: &str) -> (bool, Option<&'static str>) {
    let rec = rules(ov).get(&app.to_string()).copied();
    if let Some(g) = rec.and_then(|r| r.get("glass")).and_then(Value::as_str) {
        return (g == "opaque", None);
    }
    match default_for_app(app) {
        Some(d) => (!defaults_off(ov).iter().any(|o| o == d.id), Some(d.id)),
        None => (false, None),
    }
}

/// The batch that keeps an app opaque (or not): through its built-in entry
/// when it has one (and no per-app glass choice), else its own record.
pub fn opaque_batch(ov: &Overrides, app: &str, on: bool) -> Value {
    let rec_glass = rules(ov)
        .get(&app.to_string())
        .and_then(|r| r.get("glass"))
        .and_then(Value::as_str)
        .map(str::to_string);
    match (default_for_app(app), rec_glass.as_deref()) {
        (Some(d), None | Some("opaque")) => {
            let mut off = defaults_off(ov);
            off.retain(|o| o != d.id);
            if !on {
                off.push(d.id.to_string());
            }
            let mut b = json!({ "window_glass": { "defaults-off": off } });
            if rec_glass.is_some() {
                b["window_rules"] = json!({ app: { "glass": null } });
            }
            b
        }
        // custom / native on a built-in app: already not opaque.
        (Some(_), Some(_)) if !on => json!({}),
        _ => {
            json!({ "window_rules": { app: { "glass": if on { json!("opaque") } else { Value::Null } } } })
        }
    }
}

/// Everything the Window Rules page shows.
pub fn list(ov: &Overrides, theme: &GlassTheme) -> Value {
    let g = effective(ov, theme);
    let off = defaults_off(ov);
    let user = glass_section(ov).cloned().unwrap_or_default();
    let defaults: Vec<Value> = DEFAULT_OPAQUE
        .iter()
        .map(|d| {
            json!({
                "id": d.id, "label": d.label, "app_ids": d.app_ids, "titles": d.titles,
                "on": !off.iter().any(|o| o == d.id),
            })
        })
        .collect();
    json!({
        "glass": {
            "effective": g.json(),
            "theme": theme.json(),
            "user": user,
        },
        "defaults": defaults,
        "rules": ov.0.get(RULES).cloned().unwrap_or_else(|| json!({})),
        "fields": RULE_FIELDS,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ov(v: Value) -> Overrides {
        Overrides(v.as_object().unwrap().clone())
    }

    #[test]
    fn retired_fields_are_accepted_and_forgotten() {
        let mut o = ov(json!({ "window-rules": {
            "code": { "open-floating": true, "open-maximized": true },
            "foot": { "default-column-width": 0.5 },
        }}));
        drop_retired(&mut o);
        assert_eq!(
            Value::Object(o.0.clone()),
            json!({ "window-rules": { "code": { "open-maximized": true } } })
        );
        // Any value: an older caller's batch still goes through.
        let batch = json!({ "code": { "open-floating": false, "default-column-width": null, "blur": true } });
        apply_rules(&mut o, batch.as_object().unwrap()).unwrap();
        assert_eq!(
            o.0[RULES]["code"],
            json!({ "open-maximized": true, "blur": true })
        );
        let seeded = with_seed(
            &Overrides::default(),
            json!({ "a": { "open-floating": true, "follow": true } })
                .as_object()
                .unwrap(),
        );
        assert_eq!(seeded.0[RULES]["a"], json!({ "follow": true }));
        assert!(!RULE_FIELDS.iter().any(|f| RETIRED_FIELDS.contains(f)));
    }

    #[test]
    fn looks_for_kwin() {
        let theme = GlassTheme::from_theme_json(&json!({
            "windows": { "translucent": true, "opacity": { "focused": 0.95, "unfocused": 0.7 }, "blur": true }
        }));
        // A theme alone fades nothing; an app's own opacity still counts.
        let mut o = ov(json!({ "window-rules": {
            "code": { "glass": "custom", "opacity": 0.9 },
            "foot": { "glass": "native" },
            "zen": { "open-maximized": true },
        }}));
        let v = kwin_looks(&o, &theme);
        assert_eq!(v["global"], Value::Null);
        assert_eq!(v["apps"].as_array().unwrap().len(), 2);
        assert_eq!(v["apps"][0]["appIds"], json!(["^code$"]));
        assert_eq!(v["apps"][0]["unfocused"], 0.9);
        assert_eq!(v["apps"][1]["focused"], 1.0);

        // On: the theme's opacities, the user's over them, the built-in list.
        apply_glass(
            &mut o,
            json!({ "enabled": true, "focused": 0.8, "defaults-off": ["mpv"] })
                .as_object()
                .unwrap(),
        )
        .unwrap();
        let v = kwin_looks(&o, &theme);
        assert_eq!(v["global"], json!({ "focused": 0.8, "unfocused": 0.7 }));
        let ids = v["apps"].to_string();
        assert!(ids.contains("quickshell") && ids.contains("^vlc$") && !ids.contains("^mpv$"));

        // Reduce Transparency wins over all of it, but hides nothing.
        apply_rules(
            &mut o,
            json!({ "zen": { "block-out-from": "screencast" } })
                .as_object()
                .unwrap(),
        )
        .unwrap();
        let reduced = GlassTheme {
            reduced: true,
            ..theme
        };
        let v = kwin_looks(&o, &reduced);
        assert_eq!(v["global"], Value::Null);
        assert_eq!(v["apps"].as_array().unwrap().len(), 1);
        assert_eq!(v["apps"][0]["appIds"], json!(["^zen$"]));
        assert_eq!(v["apps"][0]["noCapture"], true);
        assert_eq!(v["apps"][0]["focused"], Value::Null);
    }

    #[test]
    fn merge_and_opaque_toggles() {
        let mut o = Overrides::default();
        apply_rules(
            &mut o,
            json!({ "foot": { "open-on-workspace": "Desktop 2" } })
                .as_object()
                .unwrap(),
        )
        .unwrap();
        apply_rules(
            &mut o,
            json!({ "foot": { "glass": "opaque", "blur": false } })
                .as_object()
                .unwrap(),
        )
        .unwrap();
        assert_eq!(
            o.0["window-rules"]["foot"],
            json!({ "open-on-workspace": "Desktop 2", "glass": "opaque", "blur": false })
        );
        assert_eq!(opaque_state(&o, "foot"), (true, None));
        apply_rules(
            &mut o,
            json!({ "foot": { "glass": null } }).as_object().unwrap(),
        )
        .unwrap();
        assert_eq!(opaque_state(&o, "foot"), (false, None));
        assert!(
            apply_rules(
                &mut o,
                json!({ "foot": { "glass": "clear" } }).as_object().unwrap()
            )
            .is_err()
        );
        assert!(
            apply_rules(
                &mut o,
                json!({ "foot": { "wobbly": true } }).as_object().unwrap()
            )
            .is_err()
        );

        // A built-in app: through defaults-off.
        assert_eq!(opaque_state(&o, "mpv"), (true, Some("mpv")));
        let b = opaque_batch(&o, "mpv", false);
        assert_eq!(b, json!({ "window_glass": { "defaults-off": ["mpv"] } }));
        apply_glass(&mut o, b["window_glass"].as_object().unwrap()).unwrap();
        assert_eq!(opaque_state(&o, "mpv"), (false, Some("mpv")));
        assert_eq!(
            opaque_state(&o, "steam_app_1091500"),
            (true, Some("steam-games"))
        );
        let b = opaque_batch(&o, "mpv", true);
        apply_glass(&mut o, b["window_glass"].as_object().unwrap()).unwrap();
        assert!(o.0.get("window-glass").is_none(), "{:?}", o.0);
        assert_eq!(
            opaque_batch(&o, "foot", true),
            json!({ "window_rules": { "foot": { "glass": "opaque" } } })
        );
        assert!(
            apply_glass(
                &mut o,
                json!({ "defaults-off": ["nope"] }).as_object().unwrap()
            )
            .is_err()
        );
        assert!(apply_glass(&mut o, json!({ "focused": 2 }).as_object().unwrap()).is_err());
    }

    #[test]
    fn theme_values() {
        let t = GlassTheme::from_theme_json(
            &json!({ "windows": { "translucent": true, "opacity": { "focused": 0.9, "unfocused": 0.8 }, "blur": false } }),
        );
        assert_eq!(
            t,
            GlassTheme {
                enabled: false,
                focused: 0.9,
                unfocused: 0.8,
                blur: false,
                reduced: false
            }
        );
        assert_eq!(
            GlassTheme::from_theme_json(&json!({})),
            GlassTheme::default()
        );
    }

    fn two_displays() -> RoleMap {
        let ds = vec![
            crate::spaces::roles::Display {
                name: "WL-0".into(),
                identity: String::new(),
                x: 0,
                y: 0,
                width: 1920,
                height: 1080,
            },
            crate::spaces::roles::Display {
                name: "WL-1".into(),
                identity: String::new(),
                x: 1920,
                y: 0,
                width: 1920,
                height: 1080,
            },
        ];
        crate::spaces::roles::roles(&ds, Some("WL-0"))
    }

    #[test]
    fn kwin_export() {
        let o = ov(json!({ "window-rules": {
            "org.kde.kwrite": { "open-on-activity": "Coding", "open-on-desktop": 2, "open-on-output": "right",
                                "open-fullscreen": true, "glass": "opaque" },
            "konsole": { "open-size": "1200x800", "open-position": "10,20", "open-on-workspace": "Work" },
            "org.gnome.Nautilus": { "glass": "opaque" }
        }}));
        let r = kwin_rules(&o, &two_displays());
        let r = r.as_array().unwrap();
        assert_eq!(r.len(), 2, "{r:?}");
        let k = r.iter().find(|x| x["name"] == "org.kde.kwrite").unwrap();
        assert_eq!(k["appId"], "^org\\.kde\\.kwrite$");
        assert_eq!(k["activityName"], "Coding");
        assert_eq!(k["desktop"], 2);
        assert_eq!(k["output"], "WL-1");
        assert_eq!(k["outputRole"], "right");
        assert_eq!(k["open"], "fullscreen");
        assert_eq!(k["follow"], false);
        let c = r.iter().find(|x| x["name"] == "konsole").unwrap();
        assert_eq!(
            c["size"],
            json!({ "w": { "px": 1200 }, "h": { "px": 800 } })
        );
        assert_eq!(c["position"], json!([10, 20]));
        assert_eq!(c["desktop"], "Work");
        assert_eq!(c["output"], Value::Null);
    }

    #[test]
    fn seed_under_runtime() {
        let seed = json!({
            "org.kde.kwrite": { "open-on-activity": "Coding", "open-fullscreen": true },
            "bad": { "open-size": "huge", "follow": true }
        });
        let o = ov(
            json!({ "window-rules": { "org.kde.kwrite": { "open-fullscreen": false, "blur": true } } }),
        );
        let m = with_seed(&o, seed.as_object().unwrap());
        assert_eq!(
            m.0[RULES],
            json!({ "org.kde.kwrite": { "open-on-activity": "Coding", "open-fullscreen": false, "blur": true },
                    "bad": { "follow": true } })
        );
        assert_eq!(with_seed(&o, &Map::new()), o);
    }

    #[test]
    fn new_fields_are_checked() {
        let mut o = Overrides::default();
        for bad in [
            json!({ "a": { "open-size": "12x" } }),
            json!({ "a": { "open-size": "0x10" } }),
            json!({ "a": { "open-size": "120%x10" } }),
            json!({ "a": { "open-position": "middle" } }),
            json!({ "a": { "open-on-desktop": 0 } }),
            json!({ "a": { "match-title": "(" } }),
            json!({ "a": { "follow": "yes" } }),
        ] {
            assert!(
                apply_rules(&mut o, bad.as_object().unwrap()).is_err(),
                "{bad}"
            );
        }
        let good = json!({ "a": { "open-size": "50%x100%", "open-position": "right", "open-on-desktop": "Two",
                                  "match-title": "^x$", "keep-above": true } });
        apply_rules(&mut o, good.as_object().unwrap()).unwrap();
        assert_eq!(parse_size("1200×800"), Some((Dim::Px(1200), Dim::Px(800))));
        assert_eq!(
            resolve_output("DP-4", &two_displays()).as_deref(),
            Some("DP-4")
        );
        assert_eq!(
            resolve_output("main", &two_displays()).as_deref(),
            Some("WL-0")
        );
        assert_eq!(resolve_output("*", &two_displays()), None);
    }
}
