use std::io::Read as _;
use std::path::PathBuf;

use anyhow::{Context, Result, bail};
use clap::{Parser, Subcommand};
use serde_json::{Value, json};

use loft_config::spaces::roles::Display;
use loft_config::state::{self, Overrides, Paths};

/// Loft's desktop settings: keyboard shortcuts, window rules, spaces.
#[derive(Parser)]
#[command(name = "loft-config", version)]
struct Cli {
    /// State dir (default: $LOFT_STATE_DIR, else $XDG_STATE_HOME/loft).
    #[arg(long, global = true)]
    state_dir: Option<PathBuf>,
    /// Machine-readable output.
    #[arg(long, global = true)]
    json: bool,
    #[command(subcommand)]
    cmd: Cmd,
}

#[derive(Subcommand)]
enum Cmd {
    /// Loft's keyboard shortcuts, with your changes.
    Binds,
    /// Apply a JSON batch (the shell's interface); DATA or stdin.
    Apply { data: Option<String> },
    /// Settings → Window Rules: translucent windows, apps kept opaque, per-app rules.
    Windows {
        #[command(subcommand)]
        cmd: WindowsCmd,
    },
    /// Spaces (docs/SPACES.md): the library.
    Space {
        #[command(flatten)]
        opts: SpaceOpts,
        #[command(subcommand)]
        cmd: SpaceCmd,
    },
    /// Nothing to render any more; an older shell still calls it.
    #[command(hide = true)]
    Render,
}

/// Displays as KWin has them: `[{"name", "identity", "geometry": [x, y, w, h]}]`.
#[derive(clap::Args)]
struct DisplaysArg {
    /// The displays, as JSON: `[{"name", "identity", "geometry": [x, y, w, h]}]`.
    #[arg(long, value_name = "JSON")]
    displays: Option<String>,
}

impl DisplaysArg {
    fn get(&self) -> Result<Vec<Display>> {
        self.displays
            .as_deref()
            .map_or(Ok(Vec::new()), displays_from_json)
    }
}

#[derive(clap::Args)]
struct SpaceOpts {
    /// Space documents (default: $LOFT_SPACES_DIR, else $LOFT_LIBRARY/Spaces, ~/Documents/Loft/Spaces;
    /// LOFT_LIBRARY=none: built-ins only).
    #[arg(long, global = true)]
    spaces_dir: Option<PathBuf>,
    /// The main display, connector or identity (default: Settings → Displays,
    /// else the largest).
    #[arg(long, global = true)]
    main: Option<String>,
}

#[derive(Subcommand)]
enum SpaceCmd {
    /// The spaces in order, and with --displays each display's roles.
    List {
        /// Include archived instances.
        #[arg(long)]
        archived: bool,
        #[command(flatten)]
        displays: DisplaysArg,
    },
    /// The space's apps on a layout, each with the display its role
    /// resolves to (docs/KWIN.md §4.15; nothing is started).
    Specs {
        space: String,
        #[command(flatten)]
        displays: DisplaysArg,
    },
    /// Copy the built-in spaces into the library (once: only while it has
    /// no spaces of its own). Writes that touch a built-in do this first.
    Seed,
    /// Create a space from a JSON document (`-`: stdin): a singleton
    /// (`"kind": "space"`) or an instance of a template. Validated first.
    Save {
        doc: String,
        /// Overwrite an existing space with that id.
        #[arg(long)]
        replace: bool,
    },
    /// Change a space with a JSON merge patch (`{"dock": {"visible":
    /// "hidden"}}`; null removes a key). An instance's patch goes into its
    /// `overrides` (`order`, `archived`, `params` are its own).
    Patch { space: String, patch: String },
    /// Delete a space's document (its windows stay where they are).
    Delete { space: String },
    /// Put these spaces first, in this order (the rest follow).
    Reorder { spaces: Vec<String> },
    /// A new space from the current Activity's windows (printed; `--save`
    /// writes it).
    Capture {
        #[arg(long)]
        name: String,
        #[arg(long, default_value = "")]
        icon: String,
        /// Default: from the name.
        #[arg(long)]
        id: Option<String>,
        #[arg(long)]
        save: bool,
        /// The displays, as for `list`.
        #[arg(long, value_name = "JSON")]
        displays: String,
        /// The windows: `[{"app_id", "pid", "output", "geometry": [x, y, w, h],
        /// "maximized"}]`.
        #[arg(long, value_name = "JSON")]
        windows: String,
    },
}

#[derive(Subcommand)]
enum WindowsCmd {
    /// Everything the Window Rules page shows: the glass values (theme,
    /// yours, effective), the built-in opaque list, your per-app rules.
    List,
    /// Translucent windows: `on`, `off`, `status` (default), or `reset` (off,
    /// with the theme's opacities). --focused / --unfocused set values.
    Glass {
        #[arg(value_parser = ["on", "off", "status", "reset"], default_value = "status")]
        state: String,
        /// Opacity of the focused window, 0.05–1.
        #[arg(long)]
        focused: Option<f64>,
        /// Opacity of the other windows, 0.05–1.
        #[arg(long)]
        unfocused: Option<f64>,
        /// Kept, without effect: KWin blurs only where an app asks.
        #[arg(long, value_parser = ["on", "off"])]
        blur: Option<String>,
    },
    /// Apps kept opaque: `list` (default), `add APP-ID`, `remove APP-ID`.
    Opaque {
        #[arg(value_parser = ["list", "add", "remove"], default_value = "list")]
        action: String,
        /// The app's id (its desktop file name), e.g. org.gnome.Nautilus.
        app_id: Option<String>,
    },
    /// Show or change one app's rule: `rule APP [FIELD=VALUE…]`, e.g.
    /// `rule org.kde.kate open-on-output=right open-maximized=on`; `FIELD=`
    /// drops a field. An unknown field's error lists them all.
    Rule { app_id: String, fields: Vec<String> },
    /// Drop one app's rule, or (no app) every window rule and glass value.
    Reset { app_id: Option<String> },
    /// The rules that place windows, as loft-bridge.js applies them
    /// (docs/KWIN.md §4.17), and how windows look (§4.23): `{rules, looks,
    /// roles, sources}`, with display roles resolved on `--displays`.
    KwinRules {
        #[command(flatten)]
        displays: DisplaysArg,
    },
}

/// `FIELD=VALUE` from the command line: bools (on/off/true/false), numbers,
/// else a string; empty = null (drop).
fn rule_value(field: &str, v: &str) -> Value {
    let v = v.trim();
    if v.is_empty() || v == "null" {
        return Value::Null;
    }
    match v {
        "on" | "true" | "yes" => return Value::Bool(true),
        "off" | "false" | "no" => return Value::Bool(false),
        _ => {}
    }
    if !matches!(
        field,
        "open-on-workspace"
            | "open-on-output"
            | "open-on-activity"
            | "open-size"
            | "open-position"
            | "match-app-id"
            | "match-title"
            | "exclude-app-id"
            | "exclude-title"
    ) && let Ok(i) = v.parse::<i64>()
    {
        return json!(i);
    }
    if !matches!(
        field,
        "open-on-workspace"
            | "open-on-output"
            | "open-on-activity"
            | "open-size"
            | "open-position"
            | "match-app-id"
            | "match-title"
            | "exclude-app-id"
            | "exclude-title"
            | "open-on-desktop"
    ) && let Ok(f) = v.parse::<f64>()
    {
        return json!(f);
    }
    Value::String(v.to_string())
}

fn describe_glass(l: &Value) -> String {
    let e = &l["glass"]["effective"];
    let user = l["glass"]["user"].as_object().map(|m| m.len()).unwrap_or(0);
    let mut s = format!(
        "translucent windows: {}\n  focused {}  unfocused {}  blur {}\n  {}",
        if e["enabled"] == true { "on" } else { "off" },
        e["focused"],
        e["unfocused"],
        if e["blur"] == true { "on" } else { "off" },
        if user > 0 {
            "(your values over the theme's)"
        } else {
            "(the theme's values)"
        },
    );
    let opaque = describe_opaque(l);
    if !opaque.is_empty() {
        s.push_str("\nkept opaque:\n");
        s.push_str(&opaque);
    }
    s
}

fn describe_opaque(l: &Value) -> String {
    let mut lines = Vec::new();
    for d in l["defaults"].as_array().into_iter().flatten() {
        let ids: Vec<_> = d["app_ids"]
            .as_array()
            .into_iter()
            .flatten()
            .chain(d["titles"].as_array().into_iter().flatten())
            .filter_map(Value::as_str)
            .collect();
        lines.push(format!(
            "  [{}] {:28} built-in  {}",
            if d["on"] == true { "x" } else { " " },
            d["label"].as_str().unwrap_or(""),
            ids.join(" ")
        ));
    }
    if let Some(r) = l["rules"].as_object() {
        for (app, rec) in r {
            if rec["glass"] == "opaque" {
                lines.push(format!("  [x] {app:28} yours"));
            }
        }
    }
    lines.join("\n")
}

fn main() {
    let cli = Cli::parse();
    let json_out = cli.json;
    if let Err(e) = run(cli) {
        if json_out {
            println!("{}", json!({ "ok": false, "error": format!("{e:#}") }));
        } else {
            eprintln!("loft-config: {e:#}");
        }
        std::process::exit(1);
    }
}

fn print(json_out: bool, v: &Value, text: impl FnOnce() -> String) {
    if json_out {
        println!("{v}");
    } else {
        let t = text();
        if !t.is_empty() {
            println!("{t}");
        }
    }
}

fn run(cli: Cli) -> Result<()> {
    let paths = Paths::new(state::state_dir(cli.state_dir.as_deref()));
    let j = cli.json;
    match cli.cmd {
        Cmd::Render => print(j, &json!({ "ok": true, "written": false }), String::new),
        Cmd::Windows { cmd } => {
            use loft_config::window_rules as wr;
            let listing = || -> Result<Value> {
                let (merged, ov, seed) = loft_config::seeded_rules(&paths)?;
                let mut l = wr::list(&merged, &wr::GlassTheme::load(&paths.state));
                // The Nix seed's records (programs.loft.windowRules), and
                // what is yours on top of them.
                l["seed"] = json!({ "path": wr::seed_path(), "rules": seed });
                l["runtime_rules"] = ov.0.get(wr::RULES).cloned().unwrap_or_else(|| json!({}));
                Ok(l)
            };
            let apply = |batch: Value| loft_config::apply(&paths, &batch);
            match cmd {
                WindowsCmd::List => {
                    let l = listing()?;
                    print(j, &l, || describe_glass(&l));
                }
                WindowsCmd::Glass {
                    state,
                    focused,
                    unfocused,
                    blur,
                } => {
                    let mut g = serde_json::Map::new();
                    match state.as_str() {
                        "on" => drop(g.insert("enabled".into(), json!(true))),
                        "off" => drop(g.insert("enabled".into(), json!(false))),
                        "reset" => {
                            for k in ["enabled", "focused", "unfocused", "blur"] {
                                g.insert(k.into(), Value::Null);
                            }
                        }
                        _ => {}
                    }
                    if let Some(f) = focused {
                        g.insert("focused".into(), json!(f));
                    }
                    if let Some(f) = unfocused {
                        g.insert("unfocused".into(), json!(f));
                    }
                    if let Some(b) = blur {
                        g.insert("blur".into(), json!(b == "on"));
                    }
                    if !g.is_empty() {
                        apply(json!({ "window_glass": g }))?;
                    }
                    let l = listing()?;
                    print(j, &l["glass"], || describe_glass(&l));
                }
                WindowsCmd::Opaque { action, app_id } => {
                    if action != "list" {
                        let app = app_id.context("which app? (`opaque add APP-ID`)")?;
                        let ov = Overrides::open(&paths)?;
                        let batch = wr::opaque_batch(&ov, &app, action == "add");
                        apply(batch)?;
                        let ov = Overrides::open(&paths)?;
                        let (on, via) = wr::opaque_state(&ov, &app);
                        let v = json!({ "ok": true, "app_id": app, "opaque": on, "builtin": via });
                        print(j, &v, || {
                            format!(
                                "{app}: {}",
                                if on {
                                    "kept opaque"
                                } else {
                                    "translucent (follows the global look)"
                                }
                            )
                        });
                    } else {
                        let l = listing()?;
                        print(
                            j,
                            &json!({ "defaults": l["defaults"], "rules": l["rules"] }),
                            || describe_opaque(&l),
                        );
                    }
                }
                WindowsCmd::Rule { app_id, fields } => {
                    if !fields.is_empty() {
                        let mut rec = serde_json::Map::new();
                        for f in &fields {
                            let (k, v) = f
                                .split_once('=')
                                .with_context(|| format!("`{f}`: expected FIELD=VALUE"))?;
                            rec.insert(k.trim().to_string(), rule_value(k.trim(), v));
                        }
                        apply(json!({ "window_rules": { &app_id: rec } }))?;
                    }
                    let ov = Overrides::open(&paths)?;
                    let rec =
                        ov.0.get(wr::RULES)
                            .and_then(|r| r.get(&app_id))
                            .cloned()
                            .unwrap_or(json!({}));
                    let (opaque, via) = wr::opaque_state(&ov, &app_id);
                    let v =
                        json!({ "app_id": app_id, "rule": rec, "opaque": opaque, "builtin": via });
                    print(j, &v, || {
                        let mut s = format!(
                            "{app_id}: {}",
                            serde_json::to_string(&rec).unwrap_or_default()
                        );
                        if let Some(b) = via {
                            s.push_str(&format!(
                                "\n  built-in opaque entry `{b}`: {}",
                                if opaque { "on" } else { "off" }
                            ));
                        }
                        s
                    });
                }
                WindowsCmd::KwinRules { displays } => {
                    let (merged, ..) = loft_config::seeded_rules(&paths)?;
                    let main = loft_config::main_from_settings(&paths.state);
                    let rs = loft_config::spaces::roles::roles(&displays.get()?, main.as_deref());
                    let v = json!({
                        "rules": wr::kwin_rules(&merged, &rs),
                        "looks": wr::kwin_looks(&merged, &wr::GlassTheme::load(&paths.state)),
                        "roles": rs,
                        "sources": [paths.json, wr::seed_path(), paths.state.join("current/theme.json")],
                    });
                    print(j, &v, || {
                        serde_json::to_string_pretty(&v).unwrap_or_default()
                    });
                }
                WindowsCmd::Reset { app_id } => {
                    let batch = match &app_id {
                        Some(a) => json!({ "window_rules": { a: null } }),
                        None => json!({ "reset_window_rules": true }),
                    };
                    let r = apply(batch)?;
                    print(j, &r, || match &app_id {
                        Some(a) => format!("{a}: rule dropped"),
                        None => "window rules and glass values back to the defaults".into(),
                    });
                }
            }
        }
        Cmd::Binds => {
            let v = loft_config::list_binds(&paths)?;
            print(j, &v, || {
                let rows = v["shortcuts"].as_array().into_iter().flatten();
                rows.map(|r| {
                    let text = |k: &str| r[k].as_str().unwrap_or("").to_string();
                    format!(
                        "{:28} {:12} {}",
                        r["combo"].as_str().unwrap_or("—"),
                        text("state"),
                        text("label")
                    )
                })
                .collect::<Vec<_>>()
                .join("\n")
            });
        }
        Cmd::Space { opts, cmd } => space_cmd(&paths, j, opts, cmd)?,
        Cmd::Apply { data } => {
            let text = match data {
                Some(d) => d,
                None => {
                    let mut s = String::new();
                    std::io::stdin().read_to_string(&mut s)?;
                    s
                }
            };
            let data: Value = serde_json::from_str(&text).context("parsing the apply batch")?;
            let r = loft_config::apply(&paths, &data)?;
            print(j, &r, || r.to_string());
        }
    }
    Ok(())
}

fn space_cmd(paths: &Paths, j: bool, opts: SpaceOpts, cmd: SpaceCmd) -> Result<()> {
    use loft_config::spaces::model::{Binding, Catalog, Env, library_dir};
    use loft_config::spaces::{edit, roles};

    let dir = opts.spaces_dir.or_else(library_dir);
    let cat = Catalog::load(dir.as_deref(), &Env::from_process(&paths.state));
    for p in &cat.problems {
        eprintln!("loft-config: spaces: {p}");
    }
    let main = opts
        .main
        .or_else(|| loft_config::main_from_settings(&paths.state));
    let find = |key: &str| {
        cat.find(key).with_context(|| {
            let ids: Vec<_> = cat.active().iter().map(|s| s.id.clone()).collect();
            format!("no space `{key}` (spaces: {})", ids.join(", "))
        })
    };
    match cmd {
        SpaceCmd::List { archived, displays } => {
            let spaces: Vec<_> = cat
                .spaces
                .iter()
                .filter(|s| archived || !s.archived)
                .collect();
            let active = cat.active();
            let rows: Vec<Value> = spaces
                .iter()
                .map(|s| {
                    let pos = active.iter().position(|a| a.id == s.id).map(|i| i + 1);
                    let displays: serde_json::Map<String, Value> = s
                        .displays
                        .iter()
                        .map(|(r, b)| {
                            let v = match b {
                                Binding::Keep => json!("keep"),
                                Binding::Bound(b) => json!(b.workspace),
                            };
                            (r.clone(), v)
                        })
                        .collect();
                    json!({
                        "id": s.id, "name": s.name, "icon": s.icon, "order": s.order,
                        "position": pos, "template": s.template, "archived": s.archived,
                        "startup": s.startup,
                        "displays": displays, "doc": s.doc,
                    })
                })
                .collect();
            // The live layout: each display's roles (Settings → Spaces).
            let ds = displays.get()?;
            let rs = roles::roles(&ds, main.as_deref());
            let layout: Vec<Value> = ds
                .iter()
                .map(|d| {
                    json!({ "name": d.name, "identity": d.identity,
                            "roles": rs.get(&d.name).cloned().unwrap_or_default() })
                })
                .collect();
            print(
                j,
                &json!({ "spaces": rows, "problems": cat.problems, "layout": layout,
                         "templates": cat.templates.iter().map(|(id, t)| json!({
                             "id": id, "name": t.get("name"), "icon": t.get("icon"),
                             "params": t.get("params") })).collect::<Vec<_>>(),
                         "library": dir }),
                || {
                    rows.iter()
                        .map(|r| {
                            let pos = r["position"].as_u64().map_or(" ".into(), |p| p.to_string());
                            let ws: Vec<String> = r["displays"]
                                .as_object()
                                .unwrap()
                                .iter()
                                .map(|(k, v)| format!("{k}={}", v.as_str().unwrap_or("")))
                                .collect();
                            format!(
                                "{pos} {} {:24} {:16} {}",
                                r["icon"].as_str().unwrap_or(" "),
                                r["name"].as_str().unwrap_or(""),
                                r["id"].as_str().unwrap_or(""),
                                ws.join("  ")
                            )
                        })
                        .collect::<Vec<_>>()
                        .join("\n")
                },
            );
        }
        SpaceCmd::Specs { space, displays } => {
            let s = find(&space)?;
            let ds = displays.get()?;
            let home = std::env::var("HOME").unwrap_or_default();
            let v = loft_config::spaces::kwin::specs(s, &ds, main.as_deref(), &home);
            print(j, &v, || {
                v["apps"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|a| {
                        format!(
                            "{:12} {:10} → {}",
                            a["app"].as_str().unwrap_or(""),
                            a["role"].as_str().unwrap_or(""),
                            a["display"].as_str().unwrap_or("—")
                        )
                    })
                    .collect::<Vec<_>>()
                    .join("\n")
            });
        }
        SpaceCmd::Seed
        | SpaceCmd::Save { .. }
        | SpaceCmd::Patch { .. }
        | SpaceCmd::Delete { .. }
        | SpaceCmd::Reorder { .. }
        | SpaceCmd::Capture { save: true, .. } => {
            let dir = dir.context(
                "spaces have no library (LOFT_LIBRARY=none): set $LOFT_SPACES_DIR or --spaces-dir",
            )?;
            let env = Env::from_process(&paths.state);
            let parse = |text: &str| -> Result<Value> {
                let text = if text == "-" {
                    std::io::read_to_string(std::io::stdin())?
                } else {
                    text.to_string()
                };
                serde_json::from_str(&text).context("parsing the JSON argument")
            };
            let w = match cmd {
                SpaceCmd::Seed => {
                    let o = edit::seed_overlay(&dir);
                    let mut w = edit::Written {
                        ok: true,
                        id: None,
                        written: Vec::new(),
                        removed: Vec::new(),
                    };
                    for (p, v) in o {
                        let text = serde_json::to_string_pretty(&v)? + "\n";
                        loft_config::state::write_atomic(&p, &text)?;
                        w.written.push(p);
                    }
                    w
                }
                SpaceCmd::Save { doc, replace } => edit::save(&dir, &env, parse(&doc)?, replace)?,
                SpaceCmd::Patch { space, patch } => {
                    let id = find(&space)?.id.clone();
                    edit::patch(&dir, &env, &id, &parse(&patch)?)?
                }
                SpaceCmd::Delete { space } => {
                    let id = find(&space)?.id.clone();
                    edit::delete(&dir, &env, &id)?
                }
                SpaceCmd::Reorder { spaces } => {
                    let ids = spaces
                        .iter()
                        .map(|k| find(k).map(|s| s.id.clone()))
                        .collect::<Result<Vec<_>>>()?;
                    edit::reorder(&dir, &env, &ids)?
                }
                SpaceCmd::Capture {
                    name,
                    icon,
                    id,
                    displays,
                    windows,
                    ..
                } => {
                    let doc =
                        capture_doc(&cat, main.as_deref(), &name, &icon, id, &displays, &windows)?;
                    edit::save(&dir, &env, doc, false)?
                }
                _ => unreachable!(),
            };
            print(j, &serde_json::to_value(&w)?, || {
                w.written
                    .iter()
                    .map(|p| format!("wrote {}", p.display()))
                    .chain(w.removed.iter().map(|p| format!("removed {}", p.display())))
                    .collect::<Vec<_>>()
                    .join("\n")
            });
        }
        SpaceCmd::Capture {
            name,
            icon,
            id,
            save: false,
            displays,
            windows,
        } => {
            let doc = capture_doc(&cat, main.as_deref(), &name, &icon, id, &displays, &windows)?;
            println!("{}", serde_json::to_string_pretty(&doc)?);
        }
    }
    Ok(())
}

/// KWin.qml's `displays` → roles' displays, left to right.
fn displays_from_json(text: &str) -> Result<Vec<Display>> {
    #[derive(serde::Deserialize)]
    struct D {
        name: String,
        #[serde(default)]
        identity: String,
        #[serde(default)]
        geometry: [f64; 4],
    }
    let ds: Vec<D> = serde_json::from_str(text)
        .context("--displays: expected [{name, identity, geometry: [x, y, w, h]}]")?;
    let mut v: Vec<_> = ds
        .into_iter()
        .filter(|d| d.geometry[2] > 0.0 && d.geometry[3] > 0.0)
        .map(|d| Display {
            identity: if d.identity.is_empty() {
                d.name.clone()
            } else {
                d.identity
            },
            name: d.name,
            x: d.geometry[0].round() as i32,
            y: d.geometry[1].round() as i32,
            width: d.geometry[2].round() as i32,
            height: d.geometry[3].round() as i32,
        })
        .collect();
    v.sort_by(|a, b| (a.x, a.y, &a.name).cmp(&(b.x, b.y, &b.name)));
    Ok(v)
}

/// `space capture`: the windows on the displays → a new space document.
fn capture_doc(
    cat: &loft_config::spaces::model::Catalog,
    main: Option<&str>,
    name: &str,
    icon: &str,
    id: Option<String>,
    displays: &str,
    windows: &str,
) -> Result<Value> {
    use loft_config::spaces::{edit, kwin::KWinWindow};
    let name = name.trim();
    if name.is_empty() {
        bail!("the new space needs a name");
    }
    let id = id.unwrap_or_else(|| edit::fresh_id(cat, name));
    edit::validate_id(&id)?;
    let ws: Vec<KWinWindow> = serde_json::from_str(windows).context(
        "--windows: expected [{app_id, pid, output, geometry: [x, y, w, h], maximized}]",
    )?;
    let cmds = |pid: i32| edit::command_of(std::path::Path::new("/proc"), pid);
    Ok(edit::capture(
        &displays_from_json(displays)?,
        main,
        &ws,
        &cmds,
        &id,
        name,
        icon,
    ))
}
