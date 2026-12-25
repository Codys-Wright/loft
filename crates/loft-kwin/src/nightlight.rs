//! Night Light is KWin's own (kwinrc `[NightColor]`, `org.kde.KWin.NightLight`):
//! warm colors in every output's color pipeline, kept across logins.
//!
//! - stdout `{"NightLight": {"on": bool, "temperature": K}}` at start and on
//!   every change, whoever made it.
//! - stdin `{"cmd": "nightLight", "on": bool}` writes `[NightColor] Active`
//!   with KConfig's notification, which KWin takes at once.
//!
//! KWin's default mode is the sunset schedule, so a plain `Active` would do
//! nothing by day. Turned on here it is warm now (`Mode=Constant`), unless a
//! mode is set already: a schedule from KDE's settings stays one.

use std::collections::HashMap;

use anyhow::Result;
use futures_util::StreamExt;
use serde_json::{Value, json};
use zbus::zvariant::OwnedValue;
use zbus::{Connection, MatchRule, MessageStream};

use crate::motion::{read_key, write_key};

const PATH: &str = "/org/kde/KWin/NightLight";
const IFACE: &str = "org.kde.KWin.NightLight";
/// KWin's `mode` property, by number → its name in kwinrc.
const MODES: [&str; 2] = ["Constant", "DarkLight"];

/// The keys to write for `on`. `set`: kwinrc's Mode; `current`: the mode KWin
/// runs (an unset key may still be a schedule someone turned on in KDE).
fn plan(on: bool, was_on: bool, set: Option<&str>, current: Option<u32>) -> Vec<(&'static str, &'static str)> {
    let mode = match (on, set) {
        (_, Some(_)) => None,
        (true, None) => (!was_on).then_some(MODES[0]),
        // KDE doesn't write a default: spell it out, or the next `on` here
        // would take the schedule for "never set".
        (false, None) => was_on.then(|| current.and_then(|m| MODES.get(m as usize)).copied()).flatten(),
    };
    let active = ("Active", if on { "true" } else { "false" });
    mode.map(|m| ("Mode", m)).into_iter().chain([active]).collect()
}

async fn properties(conn: &Connection) -> Result<HashMap<String, OwnedValue>> {
    let p = crate::kwin_proxy(conn, PATH, "org.freedesktop.DBus.Properties").await?;
    Ok(p.call("GetAll", &(IFACE,)).await?)
}

fn number(p: &HashMap<String, OwnedValue>, key: &str) -> Option<u32> {
    p.get(key).and_then(|v| u32::try_from(v).ok())
}

fn is_on(p: &HashMap<String, OwnedValue>) -> bool {
    p.get("enabled").and_then(|v| bool::try_from(v).ok()).unwrap_or(false)
}

pub async fn set(conn: &Connection, on: bool) -> Result<()> {
    let p = properties(conn).await?;
    let mode = read_key("kwinrc", "NightColor", "Mode");
    for (key, value) in plan(on, is_on(&p), mode.as_deref(), number(&p, "mode")) {
        write_key("kwinrc", "NightColor", key, Some(value))?;
    }
    Ok(())
}

/// Reports the state to `emit`, now and whenever it changes.
pub async fn watch(conn: Connection, emit: impl Fn(&Value)) {
    let rule = MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .interface("org.freedesktop.DBus.Properties")
        .and_then(|b| b.member("PropertiesChanged"))
        .and_then(|b| b.path(PATH))
        .map(|b| b.build());
    let Ok(rule) = rule else { return };
    let mut changes = match MessageStream::for_match_rule(rule, &conn, Some(8)).await {
        Ok(s) => s,
        Err(e) => {
            eprintln!("loft-kwin: can't watch Night Light: {e}");
            return;
        }
    };
    let mut last = Value::Null;
    loop {
        match properties(&conn).await {
            Ok(p) => {
                // A fade changes other properties many times: say it once.
                let r = json!({ "NightLight": { "on": is_on(&p), "temperature": number(&p, "targetTemperature") } });
                if r != last {
                    emit(&r);
                    last = r;
                }
            }
            Err(e) => eprintln!("loft-kwin: Night Light: {e:#}"),
        }
        if changes.next().await.is_none() {
            return;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn first_time_on_is_warm_now() {
        assert_eq!(plan(true, false, None, Some(1)), [("Mode", "Constant"), ("Active", "true")]);
    }

    #[test]
    fn a_schedule_from_kde_survives_off_and_on() {
        // On in KDE's settings with the default mode: no Mode key.
        assert_eq!(plan(false, true, None, Some(1)), [("Mode", "DarkLight"), ("Active", "false")]);
        assert_eq!(plan(true, false, Some("DarkLight"), Some(1)), [("Active", "true")]);
        // Already on: nothing about the mode is changed.
        assert_eq!(plan(true, true, None, Some(1)), [("Active", "true")]);
    }

    #[test]
    fn off_leaves_an_unknown_mode_alone() {
        assert_eq!(plan(false, true, None, Some(7)), [("Active", "false")]);
        assert_eq!(plan(false, false, None, Some(1)), [("Active", "false")]);
        assert_eq!(plan(false, true, Some("Constant"), Some(0)), [("Active", "false")]);
    }
}
