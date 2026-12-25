# Title bars and window buttons

Every window that asks for server-side decorations (Qt / KDE apps, foot, kitty, Alacritty,
mpv, SDL games, Chromium and Electron with the system title bar) gets Loft's title bar: a
strip above the window with the macOS buttons at its left and the title centered. It is a
KWin decoration plugin (`kdecoration/`); its look, metrics, colors and how it is selected are
in [KWIN.md §4.4](KWIN.md#44-lofts-kwin-decoration). GTK apps draw their own header bars,
which Loft's `gtk.css` themes to match ([DESIGN-GOLDEN-GATE.md](DESIGN-GOLDEN-GATE.md)).

A full-screen window has no bar, and a maximized one keeps it. To take the bar off one app,
use KDE's own window rule **No titlebar and frame** (System Settings → Window Management →
Window Rules).

## Under KWin

| Input | Does |
|---|---|
| click red | close (KWin) |
| click yellow | minimize (KWin's, = Hide) |
| click green | toggle full screen (through loft-kwin's bridge) |
| Option (Alt) + click green | zoom: KWin's maximize, both ways |
| hover green | the full-screen arrows; with Option held, "+" (follows the key live) |
| rest the pointer on green (600 ms) | the shell's window menu under the bead, as macOS 26; leaving first cancels, and once closed it waits for the pointer to move |
| press and hold green (350 ms) | the shell's window menu under the bead |
| right-click the bar (beads included) | the shell's window menu at the pointer |
| double-click the bar | zoom |

The menu (`MenuState.trafficLightItems`)
opens down and right from the point, as macOS's, and is laid out like Tahoe's:
two rows of tile icons first (**Move & Resize**: left / right / top / bottom
half, the four quarters; **Fill & Arrange**: fill, center, and this window with
the most recently focused others on its workspace left & right, top & bottom or
in quarters — dimmed without enough windows), the hovered or arrow-keyed tile
named on its row's header; then Enter Full Screen, Zoom, Move to
Display ▸, Move to Workspace ▸ and Move to Space ▸. Without Loft's shell (no
`dev.loft.KWinBridge` on the bus), green maximizes and the menus are KWin's.
