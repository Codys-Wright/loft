//! Whether the session is locked (docs/KWIN.md §4.3). KWin's screen locker says
//! so on `org.freedesktop.ScreenSaver`; the shell gets `{"Locked": true|false}`
//! lines, once at the start and at every change, and does what waits for a lock
//! (clearing the clipboard, pausing video wallpapers).

use futures_util::StreamExt;
use serde_json::{Value, json};
use zbus::{Connection, Proxy};

fn event(locked: bool) -> Value {
    json!({ "Locked": locked })
}

/// Relay until the bus goes away. A KWin started without its locker has no
/// such service: nothing locks, and nothing is said.
pub(crate) async fn watch(conn: Connection, emit: fn(&Value)) {
    let Ok(p) = Proxy::new(&conn, "org.freedesktop.ScreenSaver", "/ScreenSaver", "org.freedesktop.ScreenSaver").await else {
        return;
    };
    // Subscribed first, so a lock between the question and the answer isn't lost.
    let Ok(mut changed) = p.receive_signal("ActiveChanged").await else { return };
    if let Ok(locked) = p.call::<_, _, bool>("GetActive", &()).await {
        emit(&event(locked));
    }
    while let Some(msg) = changed.next().await {
        if let Ok(locked) = msg.body().deserialize::<bool>() {
            emit(&event(locked));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_shells_line() {
        assert_eq!(event(true).to_string(), r#"{"Locked":true}"#);
        assert_eq!(event(false)["Locked"], false);
    }
}
