// Loft's decoration look: macOS Tahoe's title bar (tahoe.h) in the theme's
// appearance, light or dark, from <state>/current/kdecoration.ini
// (cli/loft/render/kdecoration.py), which is watched so a theme change
// repaints open windows.
#pragma once

#include <QColor>
#include <QFileSystemWatcher>
#include <QObject>
#include <QString>
#include <QStringList>

namespace Loft
{

struct Look {
    // [General] Appearance=light|dark. Picks Tahoe's light or dark bar,
    // text, grey beads, outline and shadow; the traffic lights' colors are
    // fixed per appearance (tahoe.h), as on macOS.
    bool dark = true;
    // Tahoe's values for the appearance, unless the INI overrides them
    // ([Colors], [Metrics]).
    QColor titleBarActive;
    QColor titleBarInactive;
    // Instead of glass, over a window whose own content is opaque (KWin
    // doesn't blur behind such a window's bar). Invalid: always glass.
    QColor titleBarOpaque;
    // [Windows] Opaque: window classes that are opaque although they look
    // like glass clients (glassClient()).
    QStringList opaqueWindows;
    QColor textActive;
    QColor textInactive;
    qreal cornerRadius = 0;
    // The 1 px highlight inside the frame: along the top, fading to the rest.
    QColor edgeTopActive, edgeTopInactive;
    QColor edgeActive, edgeInactive;
    qreal titleBarHeight = 0;
    qreal fontSize = 0; // px

    // Translucent: the compositor blurs behind the bar.
    bool glass() const
    {
        return titleBarActive.alpha() < 255 || titleBarInactive.alpha() < 255;
    }
    // The bar isn't Tahoe's own (the theme's glass or its opaque color).
    bool themed() const;

    // This look with the opaque bar.
    Look solid() const;
    bool listsOpaque(const QString &windowClass) const;

    bool operator==(const Look &) const = default;
};

// Tahoe's look for an appearance, nothing overridden.
Look tahoeLook(bool dark);

// #rrggbb or #rrggbbaa (CSS / Loft order, not Qt's #aarrggbb); anything else → an invalid QColor.
QColor parseColor(const QString &text);

// An INI document → a look: [General] Appearance (light | dark, default
// dark), then [Colors] TitleBarActive / TitleBarInactive (and GlassActive /
// GlassInactive, which win) / TextActive /
// TextInactive and [Metrics] CornerRadius / TitleBarHeight / FontSize over
// that appearance's Tahoe values. (Also Edge[Top]Active / Edge[Top]Inactive.) Unknown keys and bad values are ignored.
Look parseLook(const QString &ini);

// Whether a process draws glass windows, from its /proc/PID/maps: Kvantum is
// loaded (Loft's Qt style; without it a client's windows are opaque), and not
// by Chromium, which can load a Qt style only to read its colors.
bool glassClient(const QByteArray &maps);

// $LOFT_STATE_DIR, else $XDG_STATE_HOME/loft, else ~/.local/state/loft; + current/kdecoration.ini.
QString lookPath();

class Config : public QObject
{
    Q_OBJECT
public:
    static Config *self();
    const Look &look() const
    {
        return m_look;
    }

Q_SIGNALS:
    void changed();

private:
    Config();
    void reload();
    void rewatch();

    QString m_path;
    Look m_look = tahoeLook(true);
    QFileSystemWatcher m_watcher;
};

} // namespace Loft
