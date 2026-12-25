# Spaces: functional desktops across every display

A Space is one of your **KDE Activities**, plus the settings Loft attaches to it: its dock,
menu bar, Focus, wallpapers, and the apps it opens on each display. This page is about
those settings: the documents, what each field does, and where they are kept. How Loft
reads, orders, switches and edits the Activities themselves is
[KWIN.md §4.2](KWIN.md#42-spaces--your-kde-activities); how it starts, places and closes a
Space's apps is [KWIN.md §4.15](KWIN.md#415-a-spaces-apps-under-kwin-spin-up-display-roles-capture).

The brief: *spaces for what I do: **Main** (anything non-specific), **Music** (full music
production), **Video** (editing), **Communication**, **Task**, **Gaming**, and
**Programming**, or rather one per coding project. With two projects at once, each has the
center monitor for the editor and debugger, the right one for the app preview, and the left
one for documentation. A dock configurable per space. Optionally a theme per space that
everything adjusts to, or one theme with different wallpapers per space and monitor.*

Not built yet: a theme per Space (P5, §5.1), the Spotlight provider, and making an instance
of a template from Settings (§2.2).

## 1. Concepts

| Term | Meaning |
|---|---|
| **Space** | A KDE Activity: a set of windows that switches as one across **all displays**. "Music" is a Space. KDE's virtual desktops live inside it. |
| **Document** | Loft's settings for a Space: a JSON file in the library (§7) that names its Activity in `activity`. An Activity no document names is a plain Space: it switches and holds windows, with no extras. |
| **Role** | Which display, by layout, not by connector: `main`, `left` / `right` / `top` / `bottom` (`left-2` … further out), `portrait` / `landscape` / `ultrawide`, `display-N`, `*`. The same roles as wallpaper sets (`cli/loft/wallsets.py` `roles()`). `main` is the display named in Settings → Displays, else the largest. |
| **Binding** | What a document puts on one role: the apps to open there, or `keep` (nothing). |
| **Template** | A document with **parameters** ("Project": name, dir, preview, docs). |
| **Instance** | A template filled in: "Project: loft", "Project: inferno". |
| **Singleton** | A document that is its own only instance: Main, Music, Video, Communication, Gaming, Task. |

## 2. Space documents

The schema is `schemas/space-1.json`. Every write is checked against the whole library
first and refused if it adds a problem (an unknown role, a bad id, a missing template
parameter, a workspace name another document has).

### 2.1 A singleton: Music

```json
{
  "$schema": "https://loft.dev/schema/space-1.json",
  "kind": "space",
  "id": "music",
  "activity": "Music",
  "name": "Music",
  "icon": "󰝚",
  "order": 3,
  "displays": {
    "main":  { "workspace": "music",
               "apps": [ { "id": "reaper", "exec": ["reaper"], "match": { "appId": "^REAPER$", "title": "REAPER v" },
                           "open": "maximized" } ] },
    "right": { "apps": [ { "id": "patchbay", "exec": ["qpwgraph"], "match": { "appId": "^org\\.rncbc\\.qpwgraph$" } } ] },
    "left":  "keep",
    "*":     "keep"
  },
  "dock": { "pinned": ["REAPER", "org.rncbc.qpwgraph", "kitty"], "mode": "replace" },
  "focus": { "dnd": true, "allow": ["Slack"] },
  "menubar": { "extras": ["clock", "sound", "readout.cpu", "readout.cpuTemp"] },
  "theme": null,
  "facets": { "motion": "motion:minimal" },
  "wallpapers": { "main": "~/Documents/Loft/Wallpapers/Topics/Studio/console.jpg" },
  "startup": "first-activate"
}
```

- `activity` is the Activity's id or its name, in any case. Settings writes the id, so a
  rename in KDE keeps the link.
- `displays` keys are roles. Each display takes the **first of its roles** that the
  document binds. An unbound display is `keep`.
- `apps[]` is what opens on that display (§4).
- `workspace` names what a role shows. KWin has no named workspaces, so it only keys the
  wallpaper choices made per workspace (§5). It defaults to the document's id for `main`
  and `<id>/<role>` otherwise.
- `dock`, `menubar`, `bar`, `focus`, `wallpapers`, `startup`: §5.

**Fields nothing reads.** Documents from Loft's niri days still load, and keep these when
edited: `layout` on a binding, `target`, an app's `width` (and `open: "floating"`),
`facets` and `dock.displays`. `"niri": false` marks a document made for an Activity only,
so it needs no workspace to be valid; the name stays because saved documents have it.

### 2.2 A template: Project

```json
{
  "kind": "space-template",
  "id": "project",
  "name": "Project",
  "icon": "󰅩",
  "params": {
    "name":    { "type": "string", "required": true, "label": "Name" },
    "dir":     { "type": "dir",    "required": true, "label": "Folder" },
    "preview": { "type": "string", "default": "", "label": "Preview", "hint": "URL (http…) or a command (dx serve, cargo run …)" },
    "previewMatch": { "type": "match", "default": null, "hint": "app-id / title of a native preview window" },
    "docs":    { "type": "url",    "default": "", "label": "Documentation" },
    "editor":  { "type": "enum",   "values": ["zed", "code", "nvim"], "default": "zed" }
  },
  "instance": { "id": "proj-${slug(name)}", "name": "Project: ${name}", "workspace": "${slug(name)}" },
  "cwd": "${dir}",
  "displays": {
    "main": { "apps": [
      { "id": "editor", "when": "${editor == 'zed'}", "exec": ["zeditor", "${dir}"],
        "match": { "appId": "^dev\\.zed\\.Zed$", "title": "^${basename(dir)}\\b" }, "width": 0.67 },
      { "id": "editor", "when": "${editor == 'code'}", "exec": ["code", "--new-window", "${dir}"],
        "match": { "appId": "^(code|Code)$", "title": "${basename(dir)}" }, "width": 0.67 },
      { "id": "debug", "exec": ["kitty", "--class", "loft.${id}.debug", "--directory", "${dir}"],
        "match": { "appId": "^loft\\.${id}\\.debug$" }, "width": 0.33 }
    ] },
    "right": { "apps": [
      { "id": "preview", "when": "${isUrl(preview)}",
        "exec": ["chromium", "--app=${preview}", "--class=loft.${id}.preview", "--user-data-dir=${profiles}/${id}/preview"],
        "match": { "appId": "^chrome-${re(chromeApp(preview))}-Default$" }, "open": "maximized" },
      { "id": "preview-cmd", "when": "${preview && !isUrl(preview)}",
        "exec": ["kitty", "--class", "loft.${id}.run", "--directory", "${dir}", "--hold", "sh", "-c", "${preview}"],
        "match": { "appId": "^loft\\.${id}\\.run$" }, "width": 0.33 },
      { "id": "preview-app", "when": "${previewMatch}", "launch": false, "match": "${previewMatch}", "width": 0.67 }
    ] },
    "left": { "apps": [
      { "id": "docs", "when": "${docs}",
        "exec": ["chromium", "--app=${docs}", "--class=loft.${id}.docs", "--user-data-dir=${profiles}/${id}/docs"],
        "match": { "appId": "^chrome-${re(chromeApp(docs))}-Default$" }, "open": "maximized" }
    ] }
  },
  "dock": { "pinned": ["dev.zed.Zed", "kitty", "chromium"], "mode": "prepend" },
  "theme": null
}
```

- Interpolation `${…}` sees the params, plus `id`, `state` (`~/.local/state/loft`),
  `home`, `profiles` (browser profiles: `$LOFT_SPACES_PROFILES`, else
  `${state}/browser`), and the helpers `slug`, `basename`, `isUrl`, `re` (a regex
  literal) and `chromeApp` (below). `when` drops an app whose condition is empty or
  false.
- `cwd` (on the document or on one app) is where apps are started; `~` is expanded there
  and at the start of `exec` arguments.
- `launch: false` places an existing window and never starts one. That's for a native
  preview window that `preview-cmd` (e.g. `dx serve`, `cargo run`) opens.
- Apps whose command can set its app id (`kitty --class`) are matched exactly. Editors that
  reuse one process (Zed, VS Code) are matched by app id + title.
- **Chromium `--app` ignores `--class` on Wayland** (measured with Chromium 155): an app
  window's app id is `chrome-<host>_<path, / → _>-Default`, without the port
  (`http://127.0.0.1:9/` → `chrome-127.0.0.1__-Default`). `chromeApp(url)` computes the
  middle part. That app id isn't unique (two projects on `localhost` share it), so the
  preview and the docs each get their **own** profile (`${profiles}/${id}/preview`,
  `…/docs`): with one between them, the docs window would hand off to the preview's
  browser process and could not be told apart by its process.

Settings has no form for a template's parameters: write the instance with `loft-config
space save` (§9), then link it to an Activity.

### 2.3 An instance

```json
// ~/Documents/Loft/Spaces/instances/proj-loft.json
{
  "kind": "space-instance",
  "template": "project",
  "id": "proj-loft",
  "params": { "name": "loft", "dir": "~/Development/loft", "preview": "http://localhost:8080",
              "docs": "https://quickshell.org/docs/", "editor": "zed" },
  "order": 2,
  "created": "2026-10-14T10:02:00Z",
  "archived": false,
  "overrides": { "wallpapers": { "main": "~/Documents/Loft/Wallpapers/Topics/Code/loft.jpg" } }
}
```

`overrides` can patch any field of the instance (RFC 7386 merge patch, the same semantics
as theme patches) without forking the template. Editing an instance in Settings writes
there.

## 3. Displays

### 3.1 Switching

The active Space is the current Activity, on every display at once. KWin switches them
together, so there is no per-display step and no order to it
([KWIN.md §4.2](KWIN.md#42-spaces--your-kde-activities)).

### 3.2 Roles

`crates/loft-config/src/spaces/roles.rs` resolves roles on the displays KWin reports; the
wallpaper code has the same rules in Python and JavaScript, and all three are checked
against `tests/fixtures/wallsets/layouts.json`. Roles move with the desk, connectors don't.

### 3.3 Fewer displays than roles

When a bound role has no display (a laptop, a monitor that is off), `fold` decides:

| `fold` | What happens to the role's apps |
|---|---|
| `"stack"` (default), `"columns"` | They open on `main`'s display. |
| `"skip"` | They aren't started while the display is missing; the card in Settings says so. |

(The two names for one behaviour are from the niri days, when they arranged the windows
differently.)

## 4. A Space's apps

`loft-config space specs <id> --displays JSON` works out which app goes on which display
(`crates/loft-config/src/spaces/{apps,kwin}.rs`; it starts nothing), and loft-kwin finds,
places and starts them (`crates/loft-kwin/src/spinup.rs`). In short:

1. **Find** the app's window among the windows of the Space's Activity: `match`'s `appId`
   and `title` regexes and `cwd`, all that are given. Without a `match`, an app id equal to
   the command's name or ending in `.name`. A window of another Space is never taken.
2. **Place** a found window on its role's display.
3. **Start** what is missing, unless `launch` is false, in the app's `cwd`. Its window gets
   the Space's Activity and display as it opens, and `"open": "maximized"` or
   `"fullscreen"` is applied.

`startup` says when that happens by itself: on the Space's first activation in a login
session (`first-activate`, the default), at `login` (without switching to it), or `never`
(only on **Open**). Which Spaces were opened is kept per login session, so a restarted
shell starts nothing twice.

**Close Apps…** closes the windows that Open would take for the Space's apps, after naming
them. **Save This Activity's Apps** goes the other way: the current Activity's windows
become a document's apps, by display role.

## 5. Per-space settings

Applied when the Space becomes active, undone when you leave it.

| Field | Values | Applied by |
|---|---|---|
| `dock` | `{pinned: [...], mode: "replace" \| "prepend" \| "append", visible: "show" \| "autohide" \| "hidden"}` | `DockData.profileFor`, over Settings' own dock |
| `bar` | `{hidden: true}` | `Bar.qml`: no menu bar on any display |
| `menubar` | `{extras: [ids]}`, a subset of the enabled extras (status item ids, readouts as `readout.<key>`; a bare `cpu` also matches `readout.cpu`) | `Controls.barShown`. Control Center always stays |
| `focus` | `{dnd: bool, allow: [app names]}` | Do Not Disturb with an allow list. Leaving restores what it was, unless you changed it by hand |
| `wallpapers` | `{role: path}` | `Vibes.qml`: the display's most specific role, else the choice made for the workspace the role names. Changing it doesn't run the renderer |
| `startup` | `"first-activate" \| "login" \| "never"` | §4 |
| `fold` | `"stack" \| "columns" \| "skip"` | §3.3 |
| `theme` | `null`, or `{theme: "loft@light", scope: "desktop" \| "all"}` | **not yet** (P5, §5.1) |

### 5.1 P5: a theme per Space (not built)

The resolver has a `space` layer (THEME-ARCHITECTURE.md §3.4), but nothing feeds it, and
`Spaces.applyTheme()` only logs that a document asks for a theme. What is missing:

- a `space` selection in `appearance.json`, set on activation **after** the switch, so the
  animation never waits for it;
- a consumer scope in the renderer. `desktop` (the default) is the shell, the window
  decoration, wallpapers, lock screen and launcher. `all` adds what is global to the
  session: terminals recolor in every Space, and GTK apps follow light / dark. Desktop is
  the default because a half-recolored app looks broken. Icon themes never change per
  Space (the shell would have to restart);
- rendering each Space's theme when it is saved, so a switch is a resolve, a symlink swap
  and the hooks.

A Space never changes the theme you selected: leaving it goes back. That is why calling
`loft theme apply` on activation isn't the answer.

## 6. Switching

### 6.1 Menu bar

`src/bar/Workspaces.qml` is the space indicator on each display:

```
 [ 󰝚 Music · 2 ]  ● ● ◉ ● ○   │  ● ◉
   ▲ active Space            ▲ KDE's virtual desktops, when there is more than one
               ▲ one dot per Space, in order: filled = has windows, ring = active, ghost = empty
```

Hovering a dot shows the Space's name; clicking it activates the Space. The pill has the
icon and name on the main display (the icon only on the others) and opens the switcher.

### 6.2 Keyboard

| Keys | Action |
|---|---|
| ⌘1 … ⌘9, ⌘0 | KDE's own "Switch to activity" shortcuts. Their digits are the Spaces' order; Loft binds none of them |
| ⌘⇧1 … ⌘⇧0 | move the focused window to that Space, where KDE binds nothing to the key |
| ⌃← / ⌃→ | KDE's virtual desktops inside the Space (KWin's own shortcut) |
| ⌃⌘S | the space switcher (`src/switcher/SpaceSwitcher.qml`): type to filter, ↑↓ and Enter, ⌘N |

### 6.3 Island

On every switch, a banner with the Space's icon and name for 1.2 s (the on-screen pill when
the island is off). What Open couldn't do ("Couldn't find the … window") shows there too.

### 6.4 Settings → Spaces & Windows → Spaces

One card per Activity, in their order. **New Activity**, a click on the name, **Icon**, the
arrows and **Remove…** change the Activity in KDE itself. **Add Loft Settings…** links a
document (a new one, or one from the library no Activity has yet); a linked card lists
which app goes to which display and has **Edit**, **Open** and **Close Apps…**. The editor
(`src/settings/SpaceEditor.qml`) has the icon, each display role (Keep, or Apps), the dock
(its pinned apps and how it shows), the menu bar (hidden, or only some of its items), Focus
and when the apps start, plus **Unlink** and **Remove Settings…**.

Not in the editor: the list of apps per display (use Save This Activity's Apps, or edit the
JSON), and wallpapers.

## 7. Storage

```
~/Documents/Loft/Spaces/                 the library
  main.json  music.json  …               singletons
  templates/project.json                 your templates (one with a built-in's id replaces it)
  instances/proj-loft.json  …
~/.local/state/loft/
  kwin-spaces.json                       which Spaces were opened this login session
  browser/<instance>/{preview,docs}      Chromium profiles ($LOFT_SPACES_PROFILES overrides)
repo: spaces/templates/*.json            the built-ins, compiled into loft-config
```

The library is `$LOFT_SPACES_DIR`, else `$LOFT_LIBRARY/Spaces`, else
`~/Documents/Loft/Spaces`; `LOFT_LIBRARY=none` uses the built-ins only. As soon as it has
any singleton, the library's singletons replace the built-in set, so the first write that
touches a built-in copies them all there first.

## 8. Nix

```nix
programs.loft.spaces.enable = true;      # the `spaces` feature on by default
programs.loft.spaces.documents.music = lib.importJSON ./spaces/music.json;
```

`documents` needs `programs.loft.library`. It seeds the library and never overwrites a file that is there, so edits made in
Settings stay. A choice in Settings → General → Features wins over `enable`.

## 9. Commands

```sh
loft spaces activities                   # the Activities in Loft's order
loft spaces new|rename|icon|move|order|remove …    # change them in KDE
loft spaces prune [--dry-run]            # undo what older Loft builds did to Activities

qs ipc … call spaces focus <id|n|name>   # also next, prev, list, active, switcher, reload,
                                         # moveWindow, open, close, capture

loft-config space list [--displays JSON] [--archived]       # the documents
loft-config space specs <id> [--displays JSON]              # its apps, each with its display
loft-config space seed                                      # copy the built-ins into the library
loft-config space save <JSON|-> [--replace]                 # create a document
loft-config space patch <id> <JSON merge patch>             # edit (an instance: its overrides)
loft-config space delete <id> | reorder <id>…
loft-config space capture --name N --displays JSON --windows JSON [--save]
```

## 10. Tests

`cargo test -p loft-config` covers the model, interpolation, roles on the shared fixtures,
folds, specs and every write; `cargo test -p loft-kwin` covers finding, placing and closing
windows; `tests/test_spaces_schema.py` checks the built-ins against the schema. In a test
session ([TESTING.md](TESTING.md)), point `LOFT_SPACES_DIR` at a scratch library.

## 11. Known limits

- **Title matching is fragile** for editors that reuse a process. An exact app id is
  better wherever an app can set one.
- **Close Apps…** closes what matches, not what Loft started: Loft keeps no record of a
  window across a restart of the shell.

## 12. Decisions (2026-10-14, and 2026-11-16 for KDE)

1. The Spaces are the user's KDE Activities; KDE's virtual desktops live inside them.
   KDE stays the source of truth, and Loft takes none of its keys.
2. **Communication** is the left monitor's: Music and Gaming `keep` the left display.
3. **Projects**: center = editor + debugger terminal, right = preview, left = docs.
4. Apps start **lazily**, on a Space's first activation.
5. **Preview / docs browser**: Chromium `--app` with a profile for each window.
6. The switcher is ⌃⌘S.
7. A theme per Space reaches the **desktop** by default; terminals don't follow.
8. **Video** = DaVinci Resolve on the center, OBS on the right; **Task** starts blank.
9. **Storage**: documents live in the library, seeded once (from Nix, or from the
   built-ins) and never overwritten.
