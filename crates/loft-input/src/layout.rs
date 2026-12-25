//! The displays' layout, in global logical coordinates (absolute pointer
//! motion, screenshots).

use std::process::Command;

use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};

/// A rectangle in global logical coordinates.
#[derive(Debug, Clone, Copy, PartialEq, Serialize)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Rect {
    pub fn new(x: f64, y: f64, w: f64, h: f64) -> Rect {
        Rect { x, y, w, h }
    }

    /// `X,Y,W,H` (also `X,Y WxH`, grim/slurp style).
    pub fn parse(s: &str) -> Result<Rect> {
        let nums: Vec<f64> = s
            .split([',', ' ', 'x'])
            .filter(|p| !p.is_empty())
            .map(|p| p.trim().parse::<f64>())
            .collect::<std::result::Result<_, _>>()
            .with_context(|| format!("bad rectangle `{s}` (want X,Y,W,H)"))?;
        match nums[..] {
            [x, y, w, h] if w > 0.0 && h > 0.0 => Ok(Rect { x, y, w, h }),
            _ => bail!("bad rectangle `{s}` (want X,Y,W,H with positive W,H)"),
        }
    }

    pub fn union(self, o: Rect) -> Rect {
        let x = self.x.min(o.x);
        let y = self.y.min(o.y);
        let r = (self.x + self.w).max(o.x + o.w);
        let b = (self.y + self.h).max(o.y + o.h);
        Rect::new(x, y, r - x, b - y)
    }

    pub fn intersect(self, o: Rect) -> Option<Rect> {
        let x = self.x.max(o.x);
        let y = self.y.max(o.y);
        let r = (self.x + self.w).min(o.x + o.w);
        let b = (self.y + self.h).min(o.y + o.h);
        (r > x && b > y).then(|| Rect::new(x, y, r - x, b - y))
    }

    pub fn contains(self, x: f64, y: f64) -> bool {
        x >= self.x && y >= self.y && x < self.x + self.w && y < self.y + self.h
    }

    pub fn center(self) -> (f64, f64) {
        (self.x + self.w / 2.0, self.y + self.h / 2.0)
    }

    /// grim's `-g` syntax.
    pub fn grim(self) -> String {
        format!(
            "{},{} {}x{}",
            self.x.round() as i64,
            self.y.round() as i64,
            self.w.round().max(1.0) as i64,
            self.h.round().max(1.0) as i64
        )
    }
}

impl std::fmt::Display for Rect {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{},{} {}x{}", self.x, self.y, self.w, self.h)
    }
}

#[derive(Debug, Clone, Serialize)]
pub struct OutputRect {
    pub name: String,
    pub rect: Rect,
    pub scale: f64,
}

/// Left to right, then top to bottom.
pub fn sort(outputs: &mut [OutputRect]) {
    outputs.sort_by(|a, b| {
        a.rect
            .x
            .total_cmp(&b.rect.x)
            .then(a.rect.y.total_cmp(&b.rect.y))
    });
}

/// The desktop's enabled displays, from KScreen.
pub fn kscreen() -> Result<Vec<OutputRect>> {
    let out = Command::new("kscreen-doctor")
        .arg("-j")
        .output()
        .context("running kscreen-doctor (is this a Plasma session?)")?;
    if !out.status.success() {
        bail!(
            "kscreen-doctor: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        );
    }
    from_kscreen(&String::from_utf8_lossy(&out.stdout))
}

fn from_kscreen(json: &str) -> Result<Vec<OutputRect>> {
    #[derive(Deserialize)]
    struct Config {
        outputs: Vec<Output>,
    }
    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct Output {
        name: String,
        /// Left out for a display that can't be turned off (a nested KWin's).
        enabled: Option<bool>,
        #[serde(default)]
        pos: Option<Pos>,
        #[serde(default = "one")]
        scale: f64,
        /// KScreen's rotation flags: 2 and 8 (and their flips) are sideways.
        #[serde(default)]
        rotation: u32,
        #[serde(default)]
        current_mode_id: String,
        #[serde(default)]
        modes: Vec<Mode>,
    }
    #[derive(Deserialize)]
    struct Pos {
        x: f64,
        y: f64,
    }
    #[derive(Deserialize)]
    struct Mode {
        id: String,
        size: Size,
    }
    #[derive(Deserialize)]
    struct Size {
        width: f64,
        height: f64,
    }
    fn one() -> f64 {
        1.0
    }
    let c: Config = serde_json::from_str(json).context("reading kscreen-doctor's JSON")?;
    let mut out: Vec<OutputRect> = c
        .outputs
        .into_iter()
        .filter(|o| o.enabled.unwrap_or(true))
        .filter_map(|o| {
            let size = &o.modes.iter().find(|m| m.id == o.current_mode_id)?.size;
            let sideways = matches!(o.rotation, 2 | 8 | 32 | 128);
            let (w, h) = if sideways {
                (size.height, size.width)
            } else {
                (size.width, size.height)
            };
            let pos = o.pos?;
            Some(OutputRect {
                name: o.name,
                rect: Rect::new(pos.x, pos.y, (w / o.scale).round(), (h / o.scale).round()),
                scale: o.scale,
            })
        })
        .collect();
    if out.is_empty() {
        bail!("KScreen reports no enabled displays");
    }
    sort(&mut out);
    Ok(out)
}

/// The bounding box of all outputs: what an absolute virtual-pointer motion
/// without an output maps onto.
pub fn bounding(outputs: &[OutputRect]) -> Rect {
    outputs
        .iter()
        .map(|o| o.rect)
        .reduce(Rect::union)
        .unwrap_or(Rect::new(0.0, 0.0, 1.0, 1.0))
}

pub fn find_output<'a>(outputs: &'a [OutputRect], name: &str) -> Result<&'a OutputRect> {
    outputs
        .iter()
        .find(|o| o.name.eq_ignore_ascii_case(name))
        .with_context(|| {
            format!(
                "no output `{name}` (have: {})",
                outputs
                    .iter()
                    .map(|o| o.name.as_str())
                    .collect::<Vec<_>>()
                    .join(", ")
            )
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rects() {
        let r = Rect::parse("10,20,300,400").unwrap();
        assert_eq!(r, Rect::new(10.0, 20.0, 300.0, 400.0));
        assert_eq!(Rect::parse("10,20 300x400").unwrap(), r);
        assert!(Rect::parse("1,2,3").is_err());
        assert!(Rect::parse("1,2,0,4").is_err());
        assert_eq!(r.grim(), "10,20 300x400");
        let u = r.union(Rect::new(0.0, 0.0, 20.0, 20.0));
        assert_eq!(u, Rect::new(0.0, 0.0, 310.0, 420.0));
        assert_eq!(
            r.intersect(Rect::new(0.0, 0.0, 50.0, 50.0)),
            Some(Rect::new(10.0, 20.0, 40.0, 30.0))
        );
        assert_eq!(r.intersect(Rect::new(0.0, 0.0, 5.0, 5.0)), None);
    }

    #[test]
    fn bounding_box_spans_outputs() {
        let o = |name: &str, x, y, w, h| OutputRect {
            name: name.into(),
            rect: Rect::new(x, y, w, h),
            scale: 1.0,
        };
        let outs = vec![
            o("DP-5", 0.0, 0.0, 1440.0, 2560.0),
            o("DP-4", 1440.0, 0.0, 5120.0, 1440.0),
            o("DP-3", 6560.0, 0.0, 2560.0, 1440.0),
        ];
        assert_eq!(bounding(&outs), Rect::new(0.0, 0.0, 9120.0, 2560.0));
        assert_eq!(find_output(&outs, "dp-3").unwrap().rect.x, 6560.0);
        assert!(find_output(&outs, "HDMI-1").is_err());
    }

    #[test]
    fn kscreen_layout_is_logical_and_sorted() {
        let o = from_kscreen(
            r#"{"outputs": [
                {"name": "DP-2", "enabled": true, "pos": {"x": 1440, "y": 0}, "scale": 1.5, "rotation": 1,
                 "currentModeId": "b", "modes": [{"id": "a", "size": {"width": 1, "height": 1}}, {"id": "b", "size": {"width": 3840, "height": 2160}}]},
                {"name": "DP-1", "enabled": true, "pos": {"x": 0, "y": 0}, "scale": 1, "rotation": 2,
                 "currentModeId": "1", "modes": [{"id": "1", "size": {"width": 2560, "height": 1440}}]},
                {"name": "HDMI-A-1", "enabled": false, "modes": []}
            ]}"#,
        )
        .unwrap();
        let got: Vec<_> = o.iter().map(|o| (o.name.as_str(), o.rect)).collect();
        assert_eq!(
            got,
            [
                ("DP-1", Rect::new(0.0, 0.0, 1440.0, 2560.0)),
                ("DP-2", Rect::new(1440.0, 0.0, 2560.0, 1440.0)),
            ]
        );
        assert!(from_kscreen(r#"{"outputs": []}"#).is_err());
    }

    #[test]
    fn a_display_that_cannot_be_disabled_counts() {
        let o = from_kscreen(
            r#"{"outputs": [{"name": "WL-0", "pos": {"x": 0, "y": 0}, "scale": 1, "rotation": 1,
                "currentModeId": "1", "modes": [{"id": "1", "size": {"width": 1600, "height": 1000}}]}]}"#,
        )
        .unwrap();
        assert_eq!(o[0].rect, Rect::new(0.0, 0.0, 1600.0, 1000.0));
    }
}
