"""The rendered Kvantum theme drawn by Qt and Kvantum themselves: no gaps
around the corners (nix check `kvantum-corners`; needs PySide6 and Kvantum, so
it isn't one of the unittest files).

    QT_QPA_PLATFORM=offscreen QT_STYLE_OVERRIDE=kvantum QT_SCALE_FACTOR=1.5 \\
        python3 tests/qt_corners.py THEME_DIR      # e.g. tests/golden/tokyonight

  bounds   every element's box, as QtSvg measures it, is the size it was drawn
           for (Kvantum scales that box onto the widget)
  pixels   buttons in every state, combo boxes, fields and group boxes: along
           each edge, between the corners, every pixel is the same
"""

from __future__ import annotations

import os
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

theme = Path(sys.argv[1]).resolve()
home = Path(tempfile.mkdtemp())
(home / "Kvantum" / "Loft").mkdir(parents=True)
for ext in ("svg", "kvconfig"):
    (home / "Kvantum" / "Loft" / f"Loft.{ext}").write_bytes((theme / f"kvantum.{ext}").read_bytes())
(home / "Kvantum" / "kvantum.kvconfig").write_text("[General]\ntheme=Loft\n")
os.environ["XDG_CONFIG_HOME"] = str(home)

from PySide6.QtCore import Qt  # noqa: E402
from PySide6.QtSvg import QSvgRenderer  # noqa: E402
from PySide6.QtWidgets import QApplication, QComboBox, QGroupBox, QLineEdit, QPushButton, QWidget  # noqa: E402

app = QApplication(sys.argv[:1])
if "Kvantum" not in app.style().metaObject().className():
    sys.exit(f"not Kvantum: {app.style().metaObject().className()}")
fails: list[str] = []

svg = theme / "kvantum.svg"
renderer = QSvgRenderer(str(svg))
n = 0
for el in ET.parse(svg).getroot():
    if not el.get("id"):
        continue
    box = el if el.tag.endswith("rect") else el[0]
    want = float(box.get("width")), float(box.get("height"))
    b = renderer.boundsOnElement(el.get("id"))
    n += 1
    if abs(b.width() - want[0]) > 0.01 or abs(b.height() - want[1]) > 0.01:
        fails.append(f"{el.get('id')}: {b.width():g}x{b.height():g}, drawn for {want[0]:g}x{want[1]:g}")

window = QWidget()
window.resize(600, 700)


def button(**props) -> QPushButton:
    b = QPushButton(window)
    b.setAutoDefault(False)
    for k, v in props.items():
        getattr(b, k)(v)
    return b


hover = button()
hover.setAttribute(Qt.WidgetAttribute.WA_UnderMouse, True)
disabled_field = QLineEdit(window)
disabled_field.setEnabled(False)
focused = QLineEdit(window)
widgets = {
    "button": button(),
    "button (default)": button(setDefault=True),
    "button (pressed)": button(setDown=True),
    "button (checked)": button(setCheckable=True, setChecked=True),
    "button (disabled)": button(setEnabled=False),
    "button (hovered)": hover,
    "combo box": QComboBox(window),
    "field": QLineEdit(window),
    "field (disabled)": disabled_field,
    "field (focused)": focused,
}
# Wide: a gap beside a corner grows with the edge it belongs to.
for i, w in enumerate(widgets.values()):
    w.setGeometry(20, 20 + i * 60, 400, 40)
group = QGroupBox(window)
group.setGeometry(20, 620, 400, 60)
widgets["group box"] = group
window.show()
focused.setFocus()
app.processEvents()

shot = window.grab().toImage()
dpr = shot.devicePixelRatio()
FRAME = 8  # the largest control radius (render/qt.py _ctl)


def line(points) -> int:
    """The largest difference of any channel along these device pixels."""
    cols = [shot.pixelColor(x, y).getRgb() for x, y in points]
    return max(max(c[k] for c in cols) - min(c[k] for c in cols) for k in range(3))


for name, w in widgets.items():
    g = w.geometry()
    if name == "group box":  # its frame starts under the title's row
        g.setTop(g.bottom() - 30)
    x0, y0, x1, y1 = (round(v * dpr) for v in (g.left(), g.top(), g.left() + g.width(), g.top() + g.height()))
    f = round(FRAME * dpr) + 1
    mid = (x0 + x1) // 2 if name == "combo box" else x1 - f  # its arrow is on the right
    rows = {"bottom edge": range(y1 - f + 2, y1)}
    if name != "group box":
        rows["top edge"] = range(y0, y0 + f - 2)
    for edge, ys in rows.items():
        worst = max(line([(x, y) for x in range(x0 + f, mid)]) for y in ys)
        if worst > 3:
            fails.append(f"{name}: {edge} is broken (differs by {worst})")
    for edge, xs in {"left edge": range(x0, x0 + f - 2), "right edge": range(x1 - f + 2, x1)}.items():
        worst = max(line([(x, y) for y in range(y0 + f, y1 - f)]) for x in xs)
        if worst > 3 and not (name == "combo box" and edge == "right edge"):
            fails.append(f"{name}: {edge} is broken (differs by {worst})")

if out := os.environ.get("CORNERS_OUT"):
    shot.save(out)
print(f"{theme.name} at {dpr:g}: {n} elements, {len(widgets)} widgets, {len(fails)} problems")
for f in fails:
    print("  " + f)
sys.exit(1 if fails else 0)
