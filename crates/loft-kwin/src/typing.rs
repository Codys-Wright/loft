//! `loft-kwin type TEXT` and `loft-kwin key COMBO`: keys into the focused
//! window through KWin's `org_kde_kwin_fake_input` (KWin has no virtual
//! keyboard protocol, so wtype can't). Snippets type their text, the clipboard
//! panel pastes with Ctrl+V.
//!
//! Keys are sent as keysyms (version 6, KWin 6.7 and later): KWin finds the
//! key on the user's layout, or takes a one-key keymap for a character the
//! layout doesn't have. The older `keyboard_key` would type a US layout's keys.

use anyhow::{Context, Result, bail};
use wayland_client::globals::{GlobalListContents, registry_queue_init};
use wayland_client::protocol::wl_registry::{self, WlRegistry};
use wayland_client::{Connection, Dispatch, QueueHandle, delegate_noop};

use protocol::org_kde_kwin_fake_input::OrgKdeKwinFakeInput;

/// plasma-wayland-protocols 1.21's fake-input.xml: the wayland-protocols-plasma
/// crate still has version 5.
#[allow(non_upper_case_globals, non_camel_case_types, unused, clippy::all)]
mod protocol {
    use wayland_client;
    use wayland_client::protocol::*;

    pub mod __interfaces {
        use wayland_client::protocol::__interfaces::*;
        wayland_scanner::generate_interfaces!("protocols/fake-input.xml");
    }
    use self::__interfaces::*;
    wayland_scanner::generate_client_code!("protocols/fake-input.xml");
}

/// Keysyms, sent together: pressed in order, released in reverse.
type Chord = Vec<u32>;

const RETURN: u32 = 0xff0d;
const TAB: u32 = 0xff09;

struct State;

impl Dispatch<WlRegistry, GlobalListContents> for State {
    fn event(
        _: &mut Self,
        _: &WlRegistry,
        _: wl_registry::Event,
        _: &GlobalListContents,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}
delegate_noop!(State: OrgKdeKwinFakeInput);

/// The keysym that types `c`, or None for a control character with no key.
fn keysym(c: char) -> Option<u32> {
    match c {
        '\n' => Some(RETURN),
        '\t' => Some(TAB),
        // Latin-1 keysyms are the code point; the rest are Unicode keysyms.
        ' '..='~' | '\u{a0}'..='\u{ff}' => Some(c as u32),
        c if c.is_control() => None,
        c => Some(0x0100_0000 | c as u32),
    }
}

/// One chord per character ("\r\n" is one Return).
fn text(s: &str) -> Vec<Chord> {
    s.chars().filter_map(keysym).map(|k| vec![k]).collect()
}

/// `ctrl+shift+v`: modifiers, then one character.
fn combo(s: &str) -> Result<Chord> {
    let mut parts: Vec<&str> = s.split('+').collect();
    let last = parts.pop().unwrap_or_default();
    let mut chord = parts
        .into_iter()
        .map(|m| match m {
            "ctrl" => Ok(0xffe3),
            "shift" => Ok(0xffe1),
            "alt" => Ok(0xffe9),
            "super" => Ok(0xffeb),
            _ => bail!("unknown modifier {m:?} in {s:?} (ctrl, shift, alt, super)"),
        })
        .collect::<Result<Chord>>()?;
    let mut chars = last.chars();
    match (chars.next().and_then(keysym), chars.next()) {
        (Some(key), None) => chord.push(key),
        _ => bail!("{s:?} should end in one character"),
    }
    Ok(chord)
}

/// The chords a command line asks for.
fn parse(verb: &str, args: &[String]) -> Result<Vec<Chord>> {
    match (verb, args) {
        ("type", [t]) => Ok(text(t)),
        ("key", [c]) => Ok(vec![combo(c)?]),
        _ => bail!("usage: loft-kwin type TEXT | loft-kwin key [ctrl+][shift+][alt+][super+]CHARACTER"),
    }
}

pub fn run(verb: &str, args: &[String]) -> Result<()> {
    let chords = parse(verb, args)?;
    // The shortcut that asked for this may still be held.
    crate::held::wait_released(std::time::Duration::from_secs(2));
    let conn = Connection::connect_to_env().context("connecting to Wayland")?;
    let (globals, mut queue) = registry_queue_init::<State>(&conn).context("listing Wayland globals")?;
    let input: OrgKdeKwinFakeInput = globals
        .bind(&queue.handle(), 6..=6, ())
        .context("KWin doesn't offer org_kde_kwin_fake_input version 6 (KWin 6.7 or later)")?;
    input.authenticate("Loft".into(), "Paste and snippets".into());
    // A roundtrip now and then, so a long snippet never outruns KWin.
    for batch in chords.chunks(64) {
        for chord in batch {
            for key in chord {
                input.keyboard_keysym(*key, 1);
            }
            for key in chord.iter().rev() {
                input.keyboard_keysym(*key, 0);
            }
        }
        queue.roundtrip(&mut State).context("KWin closed the connection")?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(a: &[&str]) -> Vec<String> {
        a.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn text_is_one_keysym_a_character() {
        assert_eq!(text("aB é"), [[0x61], [0x42], [0x20], [0xe9]]);
        assert_eq!(text("€😀"), [[0x0100_20ac], [0x0101_f600]]);
        assert_eq!(text("a\r\n\tb\u{7}"), [[0x61], [RETURN], [TAB], [0x62]]);
    }

    #[test]
    fn combos() {
        assert_eq!(combo("ctrl+v").unwrap(), [0xffe3, 0x76]);
        assert_eq!(combo("ctrl+shift+v").unwrap(), [0xffe3, 0xffe1, 0x76]);
        assert_eq!(combo("a").unwrap(), [0x61]);
        for bad in ["", "ctrl+", "ctrl+vv", "hyper+v"] {
            assert!(combo(bad).is_err(), "{bad:?}");
        }
    }

    #[test]
    fn command_lines() {
        assert_eq!(parse("type", &args(&["hi"])).unwrap().len(), 2);
        assert_eq!(parse("type", &args(&["--"])).unwrap(), [[0x2d], [0x2d]]);
        assert!(parse("type", &[]).is_err());
        assert!(parse("key", &args(&["ctrl+v", "x"])).is_err());
    }
}
