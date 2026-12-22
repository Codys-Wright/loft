//! One loft-kwin at a time (src/owner.rs), with the real binary against a
//! fake KWin on a bus of the test's own: a `dbus-daemon` with no service
//! files, so nothing of the desktop is reached or started.

use std::collections::BTreeSet;
use std::io::{BufRead, BufReader, Read};
use std::path::PathBuf;
use std::process::{Child, Command, ExitStatus, Stdio};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use zbus::Connection;
use zbus::fdo::{DBusProxy, RequestNameFlags};

const BRIDGE: &str = "dev.loft.KWinBridge";
const LAUNCHER: &str = "dev.loft.Launcher";
const SCRIPT: &str = "loft-bridge";
const EFFECT: &str = "loft_instant";

/// What the fake KWin has loaded, and every load and unload asked of it.
#[derive(Default)]
struct KWin {
    scripts: BTreeSet<String>,
    effects: BTreeSet<String>,
    calls: Vec<String>,
}

type Shared = Arc<Mutex<KWin>>;
struct Scripting(Shared);
struct Effects(Shared);

#[zbus::interface(name = "org.kde.kwin.Scripting")]
impl Scripting {
    #[zbus(name = "loadScript")]
    fn load_script(&self, _file: String, name: String) -> i32 {
        let mut k = self.0.lock().unwrap();
        k.calls.push(format!("load {name}"));
        if k.scripts.insert(name) { 1 } else { -1 }
    }
    #[zbus(name = "unloadScript")]
    fn unload_script(&self, name: String) -> bool {
        let mut k = self.0.lock().unwrap();
        k.calls.push(format!("unload {name}"));
        k.scripts.remove(&name)
    }
    #[zbus(name = "isScriptLoaded")]
    fn is_script_loaded(&self, name: String) -> bool {
        self.0.lock().unwrap().scripts.contains(&name)
    }
    #[zbus(name = "start")]
    fn start(&self) {}
}

#[zbus::interface(name = "org.kde.kwin.Effects")]
impl Effects {
    #[zbus(name = "loadEffect")]
    fn load_effect(&self, name: String) -> bool {
        let mut k = self.0.lock().unwrap();
        k.calls.push(format!("load {name}"));
        k.effects.insert(name);
        true
    }
    #[zbus(name = "unloadEffect")]
    fn unload_effect(&self, name: String) {
        let mut k = self.0.lock().unwrap();
        k.calls.push(format!("unload {name}"));
        k.effects.remove(&name);
    }
    #[zbus(name = "isEffectLoaded")]
    fn is_effect_loaded(&self, name: String) -> bool {
        self.0.lock().unwrap().effects.contains(&name)
    }
}

/// A bus, a fake KWin on it, and a home and runtime dir of their own.
struct Session {
    dir: PathBuf,
    bus: Child,
    address: String,
    kwin: Shared,
    conn: Connection,
}

impl Drop for Session {
    fn drop(&mut self) {
        let _ = self.bus.kill();
        let _ = self.bus.wait();
        let _ = std::fs::remove_dir_all(&self.dir);
    }
}

/// A loft-kwin run as the shell runs it: killed with the test.
struct Daemon(Child);

impl Drop for Daemon {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

impl Daemon {
    fn signal(&self, signal: i32) {
        // SAFETY: our own child, not reaped yet, so the pid is still its.
        assert_eq!(unsafe { libc::kill(self.0.id() as i32, signal) }, 0);
    }

    /// The shell went away: stdin closes.
    fn hang_up(&mut self) {
        drop(self.0.stdin.take());
    }

    async fn exited(&mut self) -> ExitStatus {
        let end = Instant::now() + Duration::from_secs(15);
        while Instant::now() < end {
            if let Some(s) = self.0.try_wait().unwrap() {
                return s;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        panic!("loft-kwin didn't exit");
    }
}

impl Session {
    async fn new(name: &str) -> Session {
        let dir = std::env::temp_dir().join(format!("loft-kwin-owner-{name}-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("run")).unwrap();
        let conf = dir.join("bus.conf");
        std::fs::write(
            &conf,
            format!(
                "<busconfig><type>session</type><listen>unix:dir={}</listen><auth>EXTERNAL</auth>\
                 <policy context=\"default\"><allow send_destination=\"*\" eavesdrop=\"true\"/>\
                 <allow eavesdrop=\"true\"/><allow own=\"*\"/></policy></busconfig>",
                dir.display()
            ),
        )
        .unwrap();
        let mut bus = Command::new("dbus-daemon")
            .arg(format!("--config-file={}", conf.display()))
            .args(["--nofork", "--print-address"])
            .stdout(Stdio::piped())
            .spawn()
            .expect("dbus-daemon on PATH");
        let mut address = String::new();
        BufReader::new(bus.stdout.take().unwrap()).read_line(&mut address).unwrap();
        let address = address.trim().to_string();
        let kwin = Shared::default();
        kwin.lock().unwrap().effects.insert("fadingpopups".into());
        let conn = zbus::connection::Builder::address(address.as_str())
            .unwrap()
            .serve_at("/Scripting", Scripting(kwin.clone()))
            .unwrap()
            .serve_at("/Effects", Effects(kwin.clone()))
            .unwrap()
            .name("org.kde.KWin")
            .unwrap()
            .build()
            .await
            .unwrap();
        Session { dir, bus, address, kwin, conn }
    }

    fn command(&self, args: &[&str]) -> Command {
        let mut c = Command::new(env!("CARGO_BIN_EXE_loft-kwin"));
        c.args(args)
            .env_clear()
            .env("DBUS_SESSION_BUS_ADDRESS", &self.address)
            .env("HOME", &self.dir)
            .env("XDG_DATA_HOME", self.dir.join("data"))
            .env("XDG_STATE_HOME", self.dir.join("state"))
            .env("XDG_RUNTIME_DIR", self.dir.join("run"))
            .env("PATH", "/nonexistent");
        c
    }

    fn daemon(&self) -> Daemon {
        let c = self.command(&[]).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn();
        Daemon(c.unwrap())
    }

    /// Runs to its end (none of these may stay as a daemon).
    async fn cli(&self, args: &[&str]) -> (ExitStatus, String) {
        let c = self.command(args).stdin(Stdio::piped()).stdout(Stdio::null()).stderr(Stdio::piped()).spawn();
        let mut d = Daemon(c.unwrap());
        let status = d.exited().await;
        let mut err = String::new();
        d.0.stderr.take().unwrap().read_to_string(&mut err).unwrap();
        (status, err)
    }

    /// The pid owning a name.
    async fn owner(&self, name: &str) -> Option<u32> {
        let bus = DBusProxy::new(&self.conn).await.unwrap();
        bus.get_connection_unix_process_id(name.try_into().unwrap()).await.ok()
    }

    fn calls(&self) -> usize {
        self.kwin.lock().unwrap().calls.len()
    }

    fn whole(&self) -> bool {
        let k = self.kwin.lock().unwrap();
        k.scripts.contains(SCRIPT) && k.effects.contains(EFFECT) && !k.effects.contains("fadingpopups")
    }

    /// `d` owns both names, and the script and the effect are loaded.
    async fn runs(&self, d: &Daemon, within: u64) {
        let end = Instant::now() + Duration::from_secs(within);
        let pid = Some(d.0.id());
        while Instant::now() < end {
            if self.owner(BRIDGE).await == pid && self.owner(LAUNCHER).await == pid && self.whole() {
                return;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        let k = self.kwin.lock().unwrap();
        panic!("not running in {within} s: scripts {:?}, effects {:?}, calls {:?}", k.scripts, k.effects, k.calls);
    }
}

#[tokio::test]
async fn commands_never_become_a_bridge() {
    let s = Session::new("cli").await;
    let bad: &[&[&str]] = &[
        &["activities"],
        &["--bogus"],
        &["state", "extra"],
        &["displays", "list", "extra"],
        &["motion", "get"],
        &["spaces", "list", "extra"],
        &["spaces", "prune", "--dryrun"],
        &["spaces", "new", "--nmae", "x"],
    ];
    for args in bad {
        let (status, err) = s.cli(args).await;
        assert!(!status.success() && err.contains("loft-kwin"), "{args:?}: {status} {err}");
        assert_eq!(s.owner(BRIDGE).await, None, "{args:?}");
    }
    assert_eq!(s.calls(), 0, "KWin was touched: {:?}", s.kwin.lock().unwrap().calls);

    let d = s.daemon();
    s.runs(&d, 10).await;
    let before = s.calls();
    for args in bad.iter().copied().chain([&["spaces", "list"][..], &["state"], &["--help"]]) {
        s.cli(args).await;
        s.runs(&d, 1).await;
    }
    assert_eq!(s.calls(), before);
}

#[tokio::test]
async fn a_second_one_is_refused_and_the_owner_cleans_up() {
    let s = Session::new("second").await;
    let mut first = s.daemon();
    s.runs(&first, 10).await;
    let before = s.calls();
    let mut second = s.daemon();
    assert!(!second.exited().await.success());
    let mut out = String::new();
    second.0.stdout.take().unwrap().read_to_string(&mut out).unwrap();
    assert!(out.contains(&format!("another loft-kwin is running (pid {})", first.0.id())), "{out}");
    assert_eq!(s.calls(), before, "the refused one touched KWin");
    s.runs(&first, 1).await;

    first.hang_up();
    assert!(first.exited().await.success());
    let k = s.kwin.lock().unwrap();
    assert!(k.scripts.is_empty() && !k.effects.contains(EFFECT) && k.effects.contains("fadingpopups"));
}

#[tokio::test]
async fn a_restart_hands_over_and_a_crash_leaves_the_name_free() {
    let s = Session::new("handover").await;
    let mut old = s.daemon();
    s.runs(&old, 10).await;
    let mut new = s.daemon();
    // The new one is already waiting when the old one goes.
    tokio::time::sleep(Duration::from_millis(700)).await;
    old.hang_up();
    old.exited().await;
    s.runs(&new, 5).await;

    new.signal(libc::SIGKILL);
    new.exited().await;
    let after = s.daemon();
    s.runs(&after, 5).await;
}

#[tokio::test]
async fn a_hung_owner_is_replaced_and_doesnt_unload_when_it_wakes() {
    let s = Session::new("hung").await;
    let mut hung = s.daemon();
    s.runs(&hung, 10).await;
    hung.signal(libc::SIGSTOP);
    let new = s.daemon();
    s.runs(&new, 12).await;
    hung.signal(libc::SIGCONT);
    // Long enough for its healer to look.
    tokio::time::sleep(Duration::from_secs(6)).await;
    let before = s.calls();
    hung.signal(libc::SIGTERM);
    hung.exited().await;
    assert_eq!(s.calls(), before, "a loft-kwin without the name touched KWin");
    s.runs(&new, 1).await;
}

/// The bug: a second bridge (an older loft-kwin) took the names, and on
/// exit unloaded the script and the effect.
#[tokio::test]
async fn stolen_names_the_script_and_the_effect_come_back() {
    let s = Session::new("stolen").await;
    let d = s.daemon();
    s.runs(&d, 10).await;
    // It serves something, so it answers pings: a live owner, not a hung one.
    let thief = zbus::connection::Builder::address(s.address.as_str())
        .unwrap()
        .serve_at("/Bridge", Effects(Shared::default()))
        .unwrap()
        .build()
        .await
        .unwrap();
    let bus = DBusProxy::new(&thief).await.unwrap();
    let flags = RequestNameFlags::ReplaceExisting | RequestNameFlags::AllowReplacement | RequestNameFlags::DoNotQueue;
    for name in [BRIDGE, LAUNCHER] {
        bus.request_name(name.try_into().unwrap(), flags).await.unwrap();
    }
    // Past a check: nothing is healed over a live owner.
    let before = s.calls();
    tokio::time::sleep(Duration::from_secs(6)).await;
    assert_eq!(s.calls(), before);
    let owner = bus.get_name_owner(BRIDGE.try_into().unwrap()).await.unwrap();
    assert_eq!(Some(&owner), thief.unique_name(), "taken from a live owner");
    {
        let mut k = s.kwin.lock().unwrap();
        k.scripts.clear();
        k.effects = BTreeSet::from(["fadingpopups".to_string()]);
    }
    drop(bus);
    thief.close().await.unwrap();
    // At once, not after the healer's 30 s gap.
    s.runs(&d, 4).await;
}

#[tokio::test]
async fn a_lost_effect_is_loaded_again() {
    let s = Session::new("effect").await;
    let d = s.daemon();
    s.runs(&d, 10).await;
    s.kwin.lock().unwrap().effects.remove(EFFECT);
    s.runs(&d, 14).await;
}
