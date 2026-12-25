//! Runs commands against a target: one connection, one keymap, in order.

use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::PathBuf;
use std::process::Command;
use std::thread::sleep;
use std::time::Duration;

use anyhow::{Context, Result, bail};
use serde_json::json;

use crate::backend::{Axis, Backend, Uinput, Wayland};
use crate::cli::{Button, Cmd, Global, ScrollDir, button_args};
use crate::keymap::{Combo, Keymap, Modifier, keysym_name, parse_combo, text_strokes};
use crate::layout::{OutputRect, bounding, find_output};
use crate::session;
use crate::session::Target;

fn ms(n: u64) -> Duration {
    Duration::from_millis(n)
}

/// Time for the compositor/app to see a hover before a press.
const SETTLE_MS: u64 = 30;

pub struct Exec {
    pub target: Target,
    global: Global,
    backend: Option<Box<dyn Backend>>,
    keymap: Keymap,
    outputs: Option<Vec<OutputRect>>,
    mask: u32,
    held_mods: Vec<Modifier>,
    held_keys: Vec<(u32, Combo)>,
    held_buttons: Vec<Button>,
    script: bool,
}

fn needs_pointer(c: &Cmd) -> bool {
    matches!(
        c,
        Cmd::Move { .. }
            | Cmd::Click { .. }
            | Cmd::Down { .. }
            | Cmd::Up { .. }
            | Cmd::Drag { .. }
            | Cmd::Scroll { .. }
    )
}

fn needs_keyboard(c: &Cmd) -> bool {
    matches!(
        c,
        Cmd::Type { .. } | Cmd::Key { .. } | Cmd::Keydown { .. } | Cmd::Keyup { .. }
    )
}

impl Exec {
    pub fn new(target: Target, global: Global, script: bool) -> Exec {
        Exec {
            target,
            global,
            backend: None,
            keymap: Keymap::new(),
            outputs: None,
            mask: 0,
            held_mods: Vec::new(),
            held_keys: Vec::new(),
            held_buttons: Vec::new(),
            script,
        }
    }

    fn outputs(&mut self) -> Result<&[OutputRect]> {
        if self.outputs.is_none() {
            self.outputs = Some(self.target.outputs()?);
        }
        Ok(self.outputs.as_deref().unwrap_or_default())
    }

    /// Open the devices the commands need, with a keymap covering all of
    /// their text and keys.
    pub fn prepare(&mut self, cmds: &[Cmd]) -> Result<()> {
        let pointer = cmds.iter().any(needs_pointer);
        let keyboard = cmds.iter().any(needs_keyboard);
        for c in cmds {
            match c {
                Cmd::Type { text } => {
                    text_strokes(&mut self.keymap, &text.join(" "))?;
                }
                Cmd::Key { combos } => {
                    for c in combos {
                        if let Some(k) = parse_combo(c)?.key {
                            self.keymap.ensure(&k)?;
                        }
                    }
                }
                Cmd::Keydown { combo } | Cmd::Keyup { combo } => {
                    if let Some(k) = parse_combo(combo)?.key {
                        self.keymap.ensure(&k)?;
                    }
                }
                _ => {}
            }
        }
        if !pointer && !keyboard {
            return Ok(());
        }
        if self.global.uinput {
            if !self.target.is_live() || !self.global.yes_live {
                bail!(
                    "--uinput drives the whole live seat; it needs --live --yes-live (nested sessions can't receive it)"
                );
            }
            let b = bounding(self.outputs()?);
            eprintln!("loft-input: uinput devices on the LIVE seat ({b})");
            self.backend = Some(Box::new(Uinput::new(b)?));
        } else {
            let keymap = keyboard.then(|| self.keymap.to_xkb());
            let w = Wayland::connect(&self.target.socket_path(), pointer, keymap.as_deref())?;
            self.backend = Some(Box::new(w));
        }
        if self.target.is_live() && self.global.verbose {
            eprintln!("loft-input: driving {}", self.target.label());
        }
        Ok(())
    }

    fn be(&mut self) -> Result<&mut Box<dyn Backend>> {
        self.backend.as_mut().context("no input devices open")
    }

    fn point(&mut self, x: f64, y: f64, output: Option<&str>) -> Result<(f64, f64)> {
        Ok(match output {
            Some(o) => {
                let r = find_output(self.outputs()?, o)?.rect;
                (r.x + x, r.y + y)
            }
            None => (x, y),
        })
    }

    fn move_to(&mut self, x: f64, y: f64, output: Option<&str>) -> Result<()> {
        let (x, y) = self.point(x, y, output)?;
        let outs = self.outputs()?;
        let b = bounding(outs);
        if !outs.iter().any(|o| o.rect.contains(x, y)) {
            eprintln!("loft-input: warning: {x},{y} is outside every output (clamped)");
        }
        if self.global.verbose {
            eprintln!("  move {x},{y}");
        }
        self.be()?.motion_abs(x, y, b)
    }

    fn key_delay(&self) {
        sleep(ms(self.global.key_delay));
    }

    fn set_mask(&mut self, mask: u32) -> Result<()> {
        if mask != self.mask {
            self.mask = mask;
            self.be()?.modifiers(mask)?;
        }
        Ok(())
    }

    fn uinput(&self) -> bool {
        self.global.uinput
    }

    fn press_mods(&mut self, mods: &[Modifier]) -> Result<()> {
        for &m in mods {
            if self.held_mods.contains(&m) {
                continue;
            }
            self.be()?.key(m.code(), true)?;
            self.held_mods.push(m);
            let mask = self.mask | m.mask();
            self.set_mask(mask)?;
            self.key_delay();
        }
        Ok(())
    }

    fn release_mods(&mut self, mods: &[Modifier]) -> Result<()> {
        for &m in mods.iter().rev() {
            // Still needed by another held key?
            if self.held_keys.iter().any(|(_, c)| c.mods.contains(&m)) {
                continue;
            }
            if let Some(i) = self.held_mods.iter().position(|h| *h == m) {
                self.held_mods.remove(i);
                self.be()?.key(m.code(), false)?;
                let mask = self.mask & !m.mask();
                self.set_mask(mask)?;
                self.key_delay();
            }
        }
        Ok(())
    }

    /// Press (and maybe release) the key of a combo, with Shift added when
    /// its keysym sits on the shifted level (`question`, `A`).
    fn combo(&mut self, combo: &Combo, press: bool, release: bool) -> Result<()> {
        let mut mods = combo.mods.clone();
        let stroke = match &combo.key {
            Some(k) => {
                let s = self
                    .keymap
                    .stroke(k)
                    .with_context(|| format!("`{k}` is not in the keymap"))?;
                if self.uinput() && self.keymap.is_spare(k) {
                    bail!("--uinput can only press keys of a US keyboard, not `{k}`");
                }
                if s.shift && !mods.contains(&Modifier::Shift) {
                    mods.push(Modifier::Shift);
                }
                Some(s)
            }
            None => None,
        };
        if press {
            self.press_mods(&mods)?;
            if let Some(s) = stroke {
                self.be()?.key(s.evdev(), true)?;
                self.key_delay();
                if !release {
                    self.held_keys.push((
                        s.evdev(),
                        Combo {
                            mods: mods.clone(),
                            key: combo.key.clone(),
                        },
                    ));
                }
            }
        }
        if release {
            if let Some(s) = stroke {
                self.held_keys.retain(|(c, _)| *c != s.evdev());
                self.be()?.key(s.evdev(), false)?;
                self.key_delay();
            }
            self.release_mods(&mods)?;
        }
        Ok(())
    }

    fn type_text(&mut self, text: &str) -> Result<()> {
        let strokes = text_strokes(&mut self.keymap, text)?;
        for (c, s) in strokes {
            let sym = if c == '\n' {
                "Return".into()
            } else {
                keysym_name(&c.to_string()).unwrap_or_default()
            };
            if self.uinput() && self.keymap.is_spare(&sym) {
                bail!("--uinput can only type characters of a US keyboard, not `{c}`");
            }
            let shift = s.shift && !self.held_mods.contains(&Modifier::Shift);
            if shift {
                self.press_mods(&[Modifier::Shift])?;
            }
            self.be()?.key(s.evdev(), true)?;
            self.key_delay();
            self.be()?.key(s.evdev(), false)?;
            self.key_delay();
            if shift {
                self.release_mods(&[Modifier::Shift])?;
            }
        }
        Ok(())
    }

    pub fn run(&mut self, cmd: &Cmd) -> Result<()> {
        if self.global.verbose {
            eprintln!("> {cmd:?}");
        }
        match cmd {
            Cmd::Move { x, y, output, rel } => {
                if *rel {
                    self.be()?.motion_rel(*x, *y)?;
                } else {
                    self.move_to(*x, *y, output.as_deref())?;
                }
            }
            Cmd::Click {
                args,
                double,
                output,
                hold,
            } => {
                let (b, at) = button_args(args)?;
                if let Some((x, y)) = at {
                    self.move_to(x, y, output.as_deref())?;
                    sleep(ms(SETTLE_MS));
                }
                for i in 0..if *double { 2 } else { 1 } {
                    if i > 0 {
                        sleep(ms(60));
                    }
                    self.be()?.button(b.code(), true)?;
                    sleep(ms(*hold));
                    self.be()?.button(b.code(), false)?;
                }
            }
            Cmd::Down { args, output } | Cmd::Up { args, output } => {
                let down = matches!(cmd, Cmd::Down { .. });
                let (b, at) = button_args(args)?;
                if let Some((x, y)) = at {
                    self.move_to(x, y, output.as_deref())?;
                    sleep(ms(SETTLE_MS));
                }
                self.be()?.button(b.code(), down)?;
                if down {
                    self.held_buttons.push(b);
                } else {
                    self.held_buttons.retain(|h| *h != b);
                }
            }
            Cmd::Drag {
                x1,
                y1,
                x2,
                y2,
                steps,
                duration,
                button,
                hold,
                output,
            } => {
                let (ax, ay) = self.point(*x1, *y1, output.as_deref())?;
                let (bx, by) = self.point(*x2, *y2, output.as_deref())?;
                self.move_to(ax, ay, None)?;
                sleep(ms(SETTLE_MS));
                self.be()?.button(button.code(), true)?;
                sleep(ms(*hold));
                let steps = (*steps).max(1);
                let dt = Duration::from_micros(duration * 1000 / steps as u64);
                for i in 1..=steps {
                    let t = i as f64 / steps as f64;
                    // Ease in-out, like a hand.
                    let e = t * t * (3.0 - 2.0 * t);
                    self.move_to(ax + (bx - ax) * e, ay + (by - ay) * e, None)?;
                    sleep(dt);
                }
                sleep(ms(*hold));
                self.be()?.button(button.code(), false)?;
            }
            Cmd::Scroll {
                dir,
                amount,
                smooth,
                at,
                output,
            } => {
                if let Some(at) = at {
                    self.move_to(at[0], at[1], output.as_deref())?;
                    sleep(ms(SETTLE_MS));
                }
                let (axis, sign) = match dir {
                    ScrollDir::Up => (Axis::Vertical, -1.0),
                    ScrollDir::Down => (Axis::Vertical, 1.0),
                    ScrollDir::Left => (Axis::Horizontal, -1.0),
                    ScrollDir::Right => (Axis::Horizontal, 1.0),
                };
                if *smooth {
                    let total = amount.abs();
                    let n = (total / 10.0).ceil().max(1.0) as u32;
                    for i in 0..n {
                        let step = (total / n as f64) * sign;
                        self.be()?.smooth_scroll(axis, step, i + 1 == n)?;
                        sleep(ms(10));
                    }
                } else {
                    for _ in 0..(amount.abs().round() as u32).max(1) {
                        self.be()?.wheel(axis, sign as i32)?;
                        sleep(ms(20));
                    }
                }
            }
            Cmd::Type { text } => self.type_text(&text.join(" "))?,
            Cmd::Key { combos } => {
                for c in combos {
                    let combo = parse_combo(c)?;
                    self.combo(&combo, true, true)?;
                }
            }
            Cmd::Keydown { combo } => {
                let c = parse_combo(combo)?;
                self.combo(&c, true, false)?;
            }
            Cmd::Keyup { combo } => {
                let c = parse_combo(combo)?;
                self.combo(&c, false, true)?;
            }
            Cmd::Wait { ms: n } => {
                if let Some(b) = self.backend.as_mut() {
                    b.sync()?;
                }
                sleep(ms(*n));
            }
            Cmd::Bind {
                name,
                list,
                dry_run,
            } => self.bind(name.as_deref(), *list, *dry_run)?,
            Cmd::Info { json } => self.info(*json)?,
            Cmd::Spawn { command } => {
                if self.target.is_live() {
                    bail!("`spawn` starts apps in a test session only (--session NAME)");
                }
                self.spawn(command)?;
            }
            Cmd::Shot { args } => {
                if let Some(b) = self.backend.as_mut() {
                    b.sync()?;
                }
                self.shot(args)?;
            }
            Cmd::Script { .. } => bail!("scripts can't nest"),
        }
        Ok(())
    }

    /// KWin sees loft-input's keys (they come from the host like a real
    /// keyboard's), so `key COMBO` already fires global shortcuts. `bind`
    /// runs one by name through kglobalaccel on the session's bus:
    /// `bind "kwin/Window Close"`, `bind --list`.
    fn bind(&mut self, name: Option<&str>, list: bool, dry_run: bool) -> Result<()> {
        if self.target.is_live() {
            bail!("`bind` runs shortcuts of a test session only (--session NAME)");
        }
        let qdbus = |args: &[&str]| -> Result<String> {
            let out = Command::new("qdbus")
                .envs(&self.target.env)
                .args(args)
                .output()
                .context("running qdbus (KDE's, on PATH)")?;
            if !out.status.success() {
                bail!(
                    "qdbus {}: {}",
                    args.join(" "),
                    String::from_utf8_lossy(&out.stderr).trim()
                );
            }
            Ok(String::from_utf8_lossy(&out.stdout).into_owned())
        };
        let Some(name) = name.filter(|_| !list) else {
            // Components are object paths /component/NAME.
            let comps = qdbus(&[
                "--literal",
                "org.kde.kglobalaccel",
                "/kglobalaccel",
                "org.kde.KGlobalAccel.allComponents",
            ])?;
            for comp in comps.split("/component/").skip(1) {
                let comp: String = comp
                    .chars()
                    .take_while(|c| c.is_alphanumeric() || *c == '_')
                    .collect();
                let names = qdbus(&[
                    "org.kde.kglobalaccel",
                    &format!("/component/{comp}"),
                    "org.kde.kglobalaccel.Component.shortcutNames",
                ])?;
                for n in names.lines().filter(|l| !l.is_empty()) {
                    println!("{comp}/{n}");
                }
            }
            println!("(KWin sees `key` combos directly; `bind COMPONENT/NAME` runs one by name)");
            return Ok(());
        };
        let (comp, action) = name.split_once('/').with_context(|| {
            format!(
                "`{name}`: expected a shortcut's name, COMPONENT/NAME (e.g. `kwin/Window Close`, see `bind --list`); for a key combo use `key {name}`"
            )
        })?;
        // kglobalaccel's object paths mangle names like this (component names
        // are plain identifiers in practice).
        let path = format!("/component/{}", comp.replace(['-', '.', ' '], "_"));
        if dry_run || self.global.verbose {
            println!("{name} → kglobalaccel {path} invokeShortcut \"{action}\"");
        }
        if !dry_run {
            if let Some(be) = self.backend.as_mut() {
                be.sync()?;
            }
            qdbus(&[
                "org.kde.kglobalaccel",
                &path,
                "org.kde.kglobalaccel.Component.invokeShortcut",
                action,
            ])?;
        }
        Ok(())
    }

    fn info(&mut self, as_json: bool) -> Result<()> {
        let outputs = self.target.outputs()?;
        let b = bounding(&outputs);
        if as_json {
            let v = json!({
                "target": self.target.name.clone().unwrap_or_else(|| "live".into()),
                "wayland_display": self.target.wayland_display,
                "bounds": b,
                "outputs": outputs,
            });
            println!("{}", serde_json::to_string_pretty(&v)?);
        } else {
            println!(
                "{}  (all coordinates: global logical px; bounds {b})",
                self.target.label()
            );
            for o in &outputs {
                println!("  {:<8} {}  scale {}", o.name, o.rect, o.scale);
            }
        }
        Ok(())
    }

    /// Handed to the session (`loft-dev`'s kde-session.sh reads its `spawn`
    /// FIFO), so it runs among the session's processes, with its environment,
    /// and `loft-dev --stop` takes it down too.
    fn spawn(&self, command: &[String]) -> Result<()> {
        let dir = self
            .target
            .env
            .get("LOFT_STATE_DIR")
            .map(PathBuf::from)
            .context("session.env has no LOFT_STATE_DIR")?;
        let line = spawn_line(std::env::var("PATH").ok().as_deref(), command)?;
        let mut fifo = std::fs::OpenOptions::new()
            .write(true)
            // Without a reader (a session that is gone) this fails, not waits.
            .custom_flags(libc::O_NONBLOCK)
            .open(dir.join("spawn"))
            .context("the session doesn't take commands (is it running?)")?;
        fifo.write_all(line.as_bytes())
            .context("handing the command to the session")
    }

    fn shot(&self, args: &[String]) -> Result<()> {
        let exe = std::env::current_exe()
            .ok()
            .and_then(|p| p.parent().map(|d| d.join("loft-shot")))
            .filter(|p| p.exists())
            .unwrap_or_else(|| PathBuf::from("loft-shot"));
        let mut cmd = Command::new(exe);
        match &self.target.name {
            Some(n) => cmd.args(["--session", n]),
            None => cmd.arg("--live"),
        };
        let st = cmd.args(args).status().context("running loft-shot")?;
        if !st.success() {
            bail!("loft-shot failed");
        }
        Ok(())
    }

    /// Release keys still held (virtual keys can't outlive the connection
    /// cleanly), and flush.
    pub fn finish(&mut self) -> Result<()> {
        if self.backend.is_none() {
            return Ok(());
        }
        let held: Vec<(u32, Combo)> = std::mem::take(&mut self.held_keys);
        if !held.is_empty() {
            eprintln!("loft-input: releasing keys still held at the end of the run");
        }
        for (code, c) in held {
            self.be()?.key(code, false)?;
            self.release_mods(&c.mods)?;
        }
        let mods = self.held_mods.clone();
        self.release_mods(&mods)?;
        if self.script && !self.held_buttons.is_empty() {
            eprintln!(
                "loft-input: note: {:?} still pressed (send `up`)",
                self.held_buttons
            );
        }
        self.be()?.sync()
    }
}

/// One line of shell for the session's `spawn` FIFO: `command`, with the
/// caller's PATH. A line is a request, and must be written in one piece.
fn spawn_line(path: Option<&str>, command: &[String]) -> Result<String> {
    let quote = |s: &str| format!("'{}'", s.replace('\'', r"'\''"));
    let mut line = path.map_or(String::new(), |p| format!("PATH={} ", quote(p)));
    line += "exec";
    for c in command {
        line += " ";
        line += &quote(c);
    }
    if line.contains('\n') {
        bail!("`spawn` can't pass on a line break");
    }
    line += "\n";
    if line.len() > libc::PIPE_BUF {
        bail!("`spawn`: the command and PATH are too long");
    }
    Ok(line)
}

/// Run one CLI invocation (a single command or a script).
pub fn main_with(cli: crate::cli::Cli) -> Result<()> {
    let g = cli.global.clone();
    let (cmds, script): (Vec<Cmd>, bool) = match &cli.cmd {
        Cmd::Script { file } => {
            let text = match file {
                Some(p) if p.as_os_str() != "-" => std::fs::read_to_string(p)
                    .with_context(|| format!("reading {}", p.display()))?,
                _ => std::io::read_to_string(std::io::stdin())?,
            };
            (
                crate::cli::parse_script(&text)?
                    .into_iter()
                    .map(|(_, c)| c)
                    .collect(),
                true,
            )
        }
        c => (vec![c.clone()], false),
    };
    let target = session::resolve(g.session.as_deref(), g.live, session::Fallback::RefuseLive)?;
    let mut ex = Exec::new(target, g, script);
    ex.prepare(&cmds)?;
    for c in &cmds {
        ex.run(c)?;
    }
    ex.finish()
}

#[cfg(test)]
mod tests {
    use super::spawn_line;

    #[test]
    fn a_spawned_command_is_one_quoted_line() {
        let cmd = |a: &[&str]| a.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        assert_eq!(
            spawn_line(Some("/a b:/c"), &cmd(&["foot", "it's $HOME; x"])).unwrap(),
            "PATH='/a b:/c' exec 'foot' 'it'\\''s $HOME; x'\n"
        );
        assert_eq!(spawn_line(None, &cmd(&["foot"])).unwrap(), "exec 'foot'\n");
        assert!(spawn_line(None, &cmd(&["sh", "-c", "a\nb"])).is_err());
        assert!(spawn_line(None, &cmd(&[&"x".repeat(5000)])).is_err());
    }
}
