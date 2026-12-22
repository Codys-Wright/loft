//! One loft-kwin at a time (docs/KWIN.md §4.18).
//!
//! Whoever owns `dev.loft.KWinBridge` is the bridge: it alone loads, heals and
//! unloads `loft-bridge` and `loft_instant`. A second one is refused while the
//! owner answers. It waits HANDOVER first, for the old one of a shell restart
//! to finish leaving, and takes the name only from an owner that doesn't
//! answer. One that lost the name stands by, touches nothing, and takes the
//! name back once it is free.
//!
//! Names are asked for with the bus's own `RequestName`: zbus's
//! `Connection::request_name` keeps a table and may say "already owner"
//! without asking the bus.

use std::time::Duration;

use anyhow::{Context, Result, bail};
use zbus::fdo::{DBusProxy, RequestNameFlags, RequestNameReply};
use zbus::names::{BusName, OwnedUniqueName, WellKnownName};
use zbus::{Connection, MatchRule, MessageStream};

use crate::{BUS_NAME, launcher};

/// How long a starting loft-kwin waits for a live one to leave.
pub const HANDOVER: Duration = Duration::from_secs(5);
const POLL: Duration = Duration::from_millis(200);
/// An owner that leaves two pings unanswered this long is hung.
const PING: Duration = Duration::from_secs(2);

/// Who owns the bridge's name.
#[derive(Debug, Clone, PartialEq)]
pub enum Holder {
    Us,
    Nobody,
    Other(OwnedUniqueName),
}

/// What `Names::check` found.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Check {
    /// Ours, as before.
    Ours,
    /// It was lost and is ours again: whoever had it may have unloaded things.
    Regained,
    /// Another loft-kwin has it, or the bus didn't say: hands off.
    NotOurs,
}

#[derive(Clone)]
pub struct Names {
    conn: Connection,
}

impl Names {
    pub fn new(conn: Connection) -> Self {
        Names { conn }
    }

    pub async fn holder(&self) -> Result<Holder> {
        let bus = DBusProxy::new(&self.conn).await?;
        match bus.get_name_owner(BusName::try_from(BUS_NAME)?).await {
            Ok(o) if self.conn.unique_name() == Some(&o) => Ok(Holder::Us),
            Ok(o) => Ok(Holder::Other(o)),
            Err(zbus::fdo::Error::NameHasNoOwner(_)) => Ok(Holder::Nobody),
            Err(e) => Err(e.into()),
        }
    }

    /// Whether we are the bridge now. Unknown counts as no.
    pub async fn ours(&self) -> bool {
        matches!(self.holder().await, Ok(Holder::Us))
    }

    /// `replace`: also from a present owner, if it allows that (all do).
    async fn request(&self, name: &str, replace: bool) -> Result<bool> {
        let mut flags = RequestNameFlags::DoNotQueue | RequestNameFlags::AllowReplacement;
        if replace {
            flags |= RequestNameFlags::ReplaceExisting;
        }
        let bus = DBusProxy::new(&self.conn).await?;
        let reply = bus.request_name(WellKnownName::try_from(name)?, flags).await?;
        Ok(matches!(reply, RequestNameReply::PrimaryOwner | RequestNameReply::AlreadyOwner))
    }

    async fn answers(&self, owner: &OwnedUniqueName) -> bool {
        for _ in 0..2 {
            let ping = self.conn.call_method(Some(owner), "/Bridge", Some("org.freedesktop.DBus.Peer"), "Ping", &());
            match tokio::time::timeout(PING, ping).await {
                Ok(Ok(_)) => return true,
                // Gone since we asked for the owner.
                Ok(Err(_)) => return false,
                Err(_) => {}
            }
        }
        false
    }

    async fn pid(&self, owner: OwnedUniqueName) -> String {
        let pid = async { DBusProxy::new(&self.conn).await.ok()?.get_connection_unix_process_id(owner.into()).await.ok() };
        pid.await.map_or_else(|| "pid unknown".into(), |p| format!("pid {p}"))
    }

    /// Become the bridge, or say who is. Nothing of KWin's is touched here.
    pub async fn acquire(&self) -> Result<()> {
        let deadline = tokio::time::Instant::now() + HANDOVER;
        loop {
            let taken = match self.holder().await.context("asking the session bus who the bridge is")? {
                Holder::Us => true,
                Holder::Nobody => self.request(BUS_NAME, false).await?,
                Holder::Other(o) if self.answers(&o).await => {
                    if tokio::time::Instant::now() >= deadline {
                        bail!("another loft-kwin is running ({}); not starting a second one", self.pid(o).await);
                    }
                    false
                }
                Holder::Other(o) => {
                    eprintln!("loft-kwin: the running loft-kwin ({}) doesn't answer: taking over", self.pid(o).await);
                    self.request(BUS_NAME, true).await?
                }
            };
            if taken {
                return Ok(());
            }
            tokio::time::sleep(POLL).await;
        }
    }

    /// Spotlight's name goes with the bridge's: only call this as its owner.
    pub async fn take_launcher(&self) -> Result<()> {
        if !self.request(launcher::BUS_NAME, true).await? {
            bail!("another process has it");
        }
        Ok(())
    }

    /// For the healer: take the name back if it is free or its owner hangs.
    pub async fn check(&self) -> Check {
        let got = match self.holder().await {
            Ok(Holder::Us) => {
                // No-op while we have it.
                if let Err(e) = self.take_launcher().await {
                    eprintln!("loft-kwin: can't serve {}: {e:#}", launcher::BUS_NAME);
                }
                return Check::Ours;
            }
            Ok(Holder::Nobody) => self.request(BUS_NAME, false).await,
            Ok(Holder::Other(o)) if !self.answers(&o).await => self.request(BUS_NAME, true).await,
            Ok(Holder::Other(_)) | Err(_) => return Check::NotOurs,
        };
        if !got.unwrap_or(false) {
            return Check::NotOurs;
        }
        if let Err(e) = self.take_launcher().await {
            eprintln!("loft-kwin: can't serve {}: {e:#}", launcher::BUS_NAME);
        }
        Check::Regained
    }

    /// Signals whenever one of the names changes hands.
    pub async fn changes(&self) -> zbus::Result<impl futures_util::Stream<Item = zbus::Result<zbus::Message>> + Unpin + use<>> {
        let mut streams = Vec::new();
        for name in [BUS_NAME, launcher::BUS_NAME] {
            let rule = MatchRule::builder()
                .msg_type(zbus::message::Type::Signal)
                .sender("org.freedesktop.DBus")?
                .interface("org.freedesktop.DBus")?
                .member("NameOwnerChanged")?
                .add_arg(name)?
                .build();
            streams.push(MessageStream::for_match_rule(rule, &self.conn, Some(8)).await?);
        }
        Ok(futures_util::stream::select_all(streams))
    }
}
