//! A stop in a recording's first moments (while the encoder is probed and
//! KWin sets the stream up) is kept until the file has frames, so by the time
//! `loft-kwin record` talks to KWin it must handle SIGINT. Here KWin is a
//! socket that accepts and never answers.

use std::os::unix::net::UnixListener;
use std::os::unix::process::ExitStatusExt;
use std::process::{Command, Stdio};
use std::time::Duration;

#[test]
fn an_early_stop_is_not_fatal() {
    let dir = std::env::temp_dir().join(format!("loft-early-stop-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let socket = dir.join("wayland");
    let _ = std::fs::remove_file(&socket);
    let kwin = UnixListener::bind(&socket).unwrap();

    let mut rec = Command::new(env!("CARGO_BIN_EXE_loft-kwin"))
        .args(["record", "screen", "WL-0"])
        .arg(dir.join("out.mp4"))
        // An encoder by name: nothing to probe.
        .args(["--encoder", "x264"])
        .env("WAYLAND_DISPLAY", &socket)
        .env("XDG_RUNTIME_DIR", &dir)
        .env_remove("WAYLAND_SOCKET")
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    let conn = kwin.accept().unwrap();

    // SAFETY: kill(2) on our own child; no memory involved.
    unsafe { libc::kill(rec.id() as libc::pid_t, libc::SIGINT) };
    std::thread::sleep(Duration::from_millis(500));
    let early = rec.try_wait().unwrap();

    drop(conn);
    let _ = rec.kill();
    let _ = rec.wait();
    let _ = std::fs::remove_dir_all(&dir);
    assert!(early.is_none(), "the stop ended it: {early:?} (signal {:?})", early.and_then(|s| s.signal()));
}
