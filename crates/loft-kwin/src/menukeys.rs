//! Keys for the shell's context menus (docs/KWIN.md §4.24).
//!
//! The dock's and the tray's right-click menus leave the keyboard with the
//! app, so its window stays active behind them. While one is open, the few
//! keys a menu needs are global shortcuts instead: kglobalaccel takes them
//! before the app sees them and tells us, and nothing's focus moves. They go
//! to the shell as `{"MenuKey": {"key": "Down"}}`, repeats included.
//!
//! These are plain keys (Enter, Space, Esc), so they must never outlive the
//! menu: they go when the shell says so, when loft-kwin exits (which it does
//! when the shell does), [`LIMIT`] after the menu opened, and at start, for
//! a loft-kwin that was killed. Nothing stays in kglobalshortcutsrc.

use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

use futures_util::StreamExt;
use serde_json::{Value, json};
use zbus::{Connection, Proxy};

const COMPONENT: &str = "loft-menu";
/// kglobalaccel's object for it: anything but letters and digits is `_`.
const COMPONENT_PATH: &str = "/component/loft_menu";
/// A menu nobody closed.
const LIMIT: Duration = Duration::from_secs(120);
/// KGlobalAccel's SetPresent | NoAutoloading: active now, and these keys
/// rather than ones saved earlier.
const FLAGS: u32 = 2 | 4;
const KEYPAD: i32 = 0x2000_0000;

/// Name → Qt key codes. The shell knows them by name (MenuState.qml).
const KEYS: &[(&str, &[i32])] = &[
    ("Escape", &[0x0100_0000]),
    ("Return", &[0x0100_0004, 0x0100_0005 | KEYPAD]),
    ("Space", &[0x20]),
    ("Left", &[0x0100_0012]),
    ("Up", &[0x0100_0013]),
    ("Right", &[0x0100_0014]),
    ("Down", &[0x0100_0015]),
];

/// The shell's line for a kglobalaccel signal of our component.
fn event(component: &str, action: &str) -> Option<Value> {
    (component == COMPONENT && KEYS.iter().any(|(n, _)| *n == action)).then(|| json!({ "MenuKey": { "key": action } }))
}

async fn kga(conn: &Connection) -> zbus::Result<Proxy<'static>> {
    Proxy::new(conn, "org.kde.kglobalaccel", "/kglobalaccel", "org.kde.KGlobalAccel").await
}

/// Give every key back.
pub(crate) async fn release(conn: &Connection) {
    if let Ok(p) = kga(conn).await {
        for (name, _) in KEYS {
            let _: zbus::Result<bool> = p.call("unregister", &(COMPONENT, *name)).await;
        }
    }
}

async fn grab(conn: &Connection) -> zbus::Result<()> {
    let p = kga(conn).await?;
    for (name, keys) in KEYS {
        let id = [COMPONENT, *name, "Loft menus", *name];
        let () = p.call("doRegister", &(&id[..],)).await?;
        let seqs: Vec<(Vec<i32>,)> = keys.iter().map(|k| (vec![*k, 0, 0, 0],)).collect();
        let _: Vec<(Vec<i32>,)> = p.call("setShortcutKeys", &(&id[..], seqs, FLAGS)).await?;
    }
    Ok(())
}

#[derive(Default)]
pub(crate) struct MenuKeys {
    /// Counts opened and closed menus: a limit or a relay of an older one stops.
    turn: Arc<AtomicU64>,
}

impl MenuKeys {
    pub(crate) async fn set(&self, conn: &Connection, on: bool, emit: fn(&Value)) -> Result<(), String> {
        let turn = self.turn.fetch_add(1, Ordering::SeqCst) + 1;
        if !on {
            release(conn).await;
            return Ok(());
        }
        if let Err(e) = grab(conn).await {
            release(conn).await;
            return Err(format!("menu keys: {e}"));
        }
        let (conn, now) = (conn.clone(), self.turn.clone());
        tokio::spawn(async move {
            let relayed = tokio::time::timeout(LIMIT, relay(&conn, &now, turn, emit)).await;
            // Still this menu, and its time is up (or the bus failed).
            if now.load(Ordering::SeqCst) == turn && !matches!(relayed, Ok(Ok(()))) {
                release(&conn).await;
            }
        });
        Ok(())
    }
}

/// Pass the keys on until the menu closes.
async fn relay(conn: &Connection, now: &AtomicU64, turn: u64, emit: fn(&Value)) -> zbus::Result<()> {
    let p = Proxy::new(conn, "org.kde.kglobalaccel", COMPONENT_PATH, "org.kde.kglobalaccel.Component").await?;
    let pressed = p.receive_signal("globalShortcutPressed").await?;
    let repeated = p.receive_signal("globalShortcutRepeated").await?;
    let mut all = futures_util::stream::select(pressed, repeated);
    while let Some(msg) = all.next().await {
        if now.load(Ordering::SeqCst) != turn {
            return Ok(());
        }
        let Ok((component, action, _ts)) = msg.body().deserialize::<(String, String, i64)>() else { continue };
        if let Some(v) = event(&component, &action) {
            emit(&v);
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_our_menu_keys_are_passed_on() {
        assert_eq!(event("loft-menu", "Down").unwrap(), json!({ "MenuKey": { "key": "Down" } }));
        assert!(event("kwin", "Down").is_none());
        assert!(event("loft-menu", "F1").is_none());
    }

    #[test]
    fn no_modifier_and_no_key_twice() {
        let all: Vec<i32> = KEYS.iter().flat_map(|(_, k)| k.iter().copied()).collect();
        let mut once = all.clone();
        once.sort_unstable();
        once.dedup();
        assert_eq!(all.len(), once.len());
        assert!(all.iter().all(|k| k & 0x1e00_0000 == 0), "Shift, Ctrl, Alt or Meta");
    }
}
