//! Is the ⌘ of ⌘Tab still held? (docs/KWIN.md §4.13)
//!
//! kglobalaccel's `globalShortcutReleased` fires for the first key of the
//! chord to go up, usually Tab, and the switcher's surface only sees keys
//! released after KWin gave it the keyboard. So a quick tap's ⌘ release
//! reaches nobody. The kernel knows: EVIOCGKEY is the state of a device's
//! keys now, also for a keyboard xremap has grabbed. After a switcher
//! shortcut this polls it until no modifier is down and prints
//! `{"Modifiers": {"held": true}}` once, then `false`. It reads modifiers only, and only then.
//!
//! Any modifier counts, because the key held may not be the one KWin saw:
//! in REAPER ⌘ is Ctrl to xremap, which sends Super just for the Tab.

use std::fs::File;
use std::os::fd::AsRawFd;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

use serde_json::{Value, json};

/// Ctrl, Alt and Super, left and right, Caps Lock (Loft's hold-for-Mod key)
/// and F24 (what xremap turns it into). Shift alone doesn't hold ⌘Tab.
const MODIFIERS: [usize; 8] = [29, 97, 56, 100, 125, 126, 58, 194];
const KEY_BYTES: usize = 96; // KEY_MAX (0x2ff) / 8 + 1
const POLL: Duration = Duration::from_millis(12);
/// EVIOCGKEY(KEY_BYTES): _IOC(_IOC_READ, 'E', 0x18, len).
const EVIOCGKEY: u32 = (2 << 30) | ((KEY_BYTES as u32) << 16) | (0x45 << 8) | 0x18;

static WATCH: AtomicU64 = AtomicU64::new(0);

fn any_modifier(keys: &[u8]) -> bool {
    MODIFIERS.iter().any(|k| keys.get(k / 8).is_some_and(|b| b & (1 << (k % 8)) != 0))
}

/// The input devices this user may read (the `input` group, which xremap needs too).
fn devices() -> Vec<File> {
    let Ok(dir) = std::fs::read_dir("/dev/input") else { return Vec::new() };
    dir.flatten()
        .filter(|e| e.file_name().to_string_lossy().starts_with("event"))
        .filter_map(|e| File::open(e.path()).ok())
        .collect()
}

/// None: no device answered, so nothing is known.
fn held(devices: &[File]) -> Option<bool> {
    let mut known = None;
    for d in devices {
        let mut keys = [0u8; KEY_BYTES];
        // SAFETY: EVIOCGKEY writes at most KEY_BYTES bytes, the buffer's size.
        if unsafe { libc::ioctl(d.as_raw_fd(), EVIOCGKEY as _, keys.as_mut_ptr()) } >= 0 {
            known = Some(known == Some(true) || any_modifier(&keys));
        }
    }
    known
}

/// A test session's stand-in for the kernel: LOFT_DEV_HELD_KEYS names a file
/// with the key codes that are down (tests/e2e writes it). None: unreadable.
fn held_in_file(path: &std::path::Path) -> Option<bool> {
    let text = std::fs::read_to_string(path).ok()?;
    Some(text.split_whitespace().filter_map(|c| c.parse().ok()).any(|c: usize| MODIFIERS.contains(&c)))
}

/// Wait for the release after a switcher shortcut. A newer press takes over.
/// Never the kernel's keys in a loft-dev session: its keys are virtual, the
/// kernel's are the host's. There, LOFT_DEV_HELD_KEYS or nothing.
pub(crate) fn watch(emit: fn(&Value)) {
    let session = std::env::var_os("LOFT_DEV_HOST_RUNTIME").is_some() || std::env::var_os("LOFT_SESSION").is_some();
    let file = std::env::var_os("LOFT_DEV_HELD_KEYS").filter(|_| session).map(std::path::PathBuf::from);
    if session && file.is_none() {
        return;
    }
    let mine = WATCH.fetch_add(1, Ordering::Relaxed) + 1;
    // A thread: opening and closing evdev nodes can block for milliseconds.
    std::thread::spawn(move || {
        let devices = if file.is_some() { Vec::new() } else { devices() };
        let mut told = false;
        while WATCH.load(Ordering::Relaxed) == mine {
            match file.as_deref().map_or_else(|| held(&devices), held_in_file) {
                None => return,
                Some(false) => return emit(&json!({ "Modifiers": { "held": false } })),
                Some(true) => {
                    if !told {
                        emit(&json!({ "Modifiers": { "held": true } }));
                        told = true;
                    }
                    std::thread::sleep(POLL);
                }
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn modifiers_only() {
        let mut keys = [0u8; KEY_BYTES];
        assert!(!any_modifier(&keys));
        keys[15 / 8] |= 1 << (15 % 8); // Tab
        keys[42 / 8] |= 1 << (42 % 8); // Shift
        assert!(!any_modifier(&keys));
        for k in MODIFIERS {
            let mut one = keys;
            one[k / 8] |= 1 << (k % 8);
            assert!(any_modifier(&one), "key {k}");
        }
    }

    #[test]
    fn no_device_is_unknown_not_released() {
        assert_eq!(held(&[]), None);
        assert_eq!(held(&[File::open("/dev/null").unwrap()]), None);
    }

    #[test]
    fn a_test_sessions_file_stands_in_for_the_kernel() {
        let path = std::env::temp_dir().join(format!("loft-held-{}", std::process::id()));
        for (text, want) in [("125\n", true), ("15 42", false), ("15 125", true), ("", false)] {
            std::fs::write(&path, text).unwrap();
            assert_eq!(held_in_file(&path), Some(want), "{text:?}");
        }
        std::fs::remove_file(&path).unwrap();
        assert_eq!(held_in_file(&path), None);
    }
}
