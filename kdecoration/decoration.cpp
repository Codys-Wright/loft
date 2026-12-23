#include "decoration.h"
#include "shell.h"
#include "tahoe.h"

#include <KDecoration3/DecoratedWindow>
#include <KDecoration3/DecorationSettings>
#include <KDecoration3/DecorationShadow>
#include <KDecoration3/ScaleHelpers>

#include <KPluginFactory>

#include <QFile>
#include <QGuiApplication>
#include <QHash>
#include <QHoverEvent>
#include <QLineF>
#include <QLinearGradient>
#include <QMouseEvent>
#include <QPainter>
#include <QPainterPath>
#include <QPointer>
#include <QRegion>
#include <QStyleHints>

#include <cmath>

K_PLUGIN_FACTORY_WITH_JSON(LoftDecorationFactory, "loft.json", registerPlugin<Loft::Decoration>();)

namespace Loft
{

using KDecoration3::DecorationButtonType;

// ── shadow ──────────────────────────────────────────────────────────────────
//
// One nine-patch image per (appearance, focus, radius): Tahoe's shadow
// (tahoe.h: per side, strength · (1 − d / reach)^1.5, blended elliptically
// round the corners), the window's own area punched out so translucent
// windows don't darken. The 1 px outline over it is KWin's border outline
// (updateShadow), which KWin draws in whole device pixels at any scale.
//
// KWin maps the image's pixels 1:1 to logical pixels (scene/shadowitem.cpp
// takes the element sizes as logical sizes), so it is drawn at scale 1.

namespace
{

QPainterPath roundedRect(const QRectF &r, qreal radius)
{
    QPainterPath p;
    if (radius > 0) {
        p.addRoundedRect(r, radius, radius);
    } else {
        p.addRect(r);
    }
    return p;
}

std::shared_ptr<KDecoration3::DecorationShadow> makeShadow(bool dark, bool active, qreal radius)
{
    static QHash<QString, std::shared_ptr<KDecoration3::DecorationShadow>> cache;
    const QString key = QStringLiteral("%1/%2/%3").arg(dark).arg(active).arg(radius);
    if (auto it = cache.constFind(key); it != cache.constEnd()) {
        return *it;
    }
    const Tahoe::Palette &pal = Tahoe::palette(dark);
    const Tahoe::ShadowShape &shape = Tahoe::shadowShape(active);
    const qreal opacity = active ? pal.shadowOpacity : 0.5;

    // Padding: the reach of each side (at least the outline's pixel).
    const int padTop = std::max(1, int(std::ceil(shape.top.reach)));
    const int padSide = std::max(1, int(std::ceil(shape.sides.reach)));
    const int padBottom = std::max(1, int(std::ceil(shape.bottom.reach)));
    const int r = std::max(1, int(std::ceil(radius)));
    const int box = 2 * r + 1; // the window, shrunk to its corners
    const QRectF window(padSide, padTop, box, box);
    const QPointF centre = window.center();
    const qreal inner = box / 2.0 - radius; // half the straight part of each edge

    QImage img(2 * padSide + box, padTop + box + padBottom, QImage::Format_ARGB32_Premultiplied);
    img.fill(Qt::transparent);
    for (int y = 0; y < img.height(); ++y) {
        auto *line = reinterpret_cast<QRgb *>(img.scanLine(y));
        const qreal py = y + 0.5;
        const Tahoe::ShadowSide &vertical = py < centre.y() ? shape.top : shape.bottom;
        for (int x = 0; x < img.width(); ++x) {
            // Distance outside the rounded window, and its direction.
            const qreal qx = std::abs(x + 0.5 - centre.x()) - inner;
            const qreal qy = std::abs(py - centre.y()) - inner;
            qreal d, ux, uy;
            if (qx > 0 && qy > 0) {
                const qreal len = std::hypot(qx, qy);
                d = len - radius;
                ux = qx / len;
                uy = qy / len;
            } else if (qx > qy) {
                d = qx - radius;
                ux = 1;
                uy = 0;
            } else {
                d = qy - radius;
                ux = 0;
                uy = 1;
            }
            if (d <= 0) {
                continue;
            }
            // Between two sides, the reach is the ellipse through both and
            // the strength their blend.
            const qreal reach = 1 / std::hypot(ux / shape.sides.reach, uy / vertical.reach);
            const qreal strength = shape.sides.strength * ux * ux + vertical.strength * uy * uy;
            const qreal t = 1 - d / reach;
            if (t <= 0) {
                continue;
            }
            const qreal a = std::clamp(opacity * strength * std::pow(t, Tahoe::ShadowFalloff), 0.0, 1.0);
            line[x] = qRgba(0, 0, 0, int(std::round(a * 255)));
        }
    }
    {
        QPainter p(&img);
        p.setRenderHint(QPainter::Antialiasing);
        p.setPen(Qt::NoPen);
        p.setCompositionMode(QPainter::CompositionMode_DestinationOut);
        p.setBrush(Qt::black);
        p.drawPath(roundedRect(window, radius));
    }

    auto shadow = std::make_shared<KDecoration3::DecorationShadow>();
    shadow->setPadding(QMarginsF(padSide, padTop, padSide, padBottom));
    shadow->setInnerShadowRect(QRectF(window.center(), QSizeF(1, 1)));
    shadow->setShadow(img);
    cache.insert(key, shadow);
    return shadow;
}

} // namespace

// ── decoration ──────────────────────────────────────────────────────────────

Decoration::Decoration(QObject *parent, const QVariantList &args)
    : KDecoration3::Decoration(parent, args)
{
}

Decoration::~Decoration() = default;

bool Decoration::maximized() const
{
    return window()->isMaximized();
}

qreal Decoration::radius() const
{
    return maximized() ? 0 : look().cornerRadius;
}

qreal Decoration::border() const
{
    // One device pixel (a crisp line at fractional scales), none when the
    // window fills the screen.
    return maximized() ? 0 : KDecoration3::snapToPixelGrid(Tahoe::Border, window()->scale());
}

bool Decoration::init()
{
    auto *w = window();
    setOpaque(false);

    // KWin blurs behind the bar only if the window's own content is
    // translucent, and doesn't tell a decoration whether it is. Our parent is
    // KWin's Window, though, and its `pid` says what draws the content. No
    // answer: opaque, which is always readable.
    if (const int pid = parent() ? parent()->property("pid").toInt() : 0; pid > 0) {
        QFile maps(QStringLiteral("/proc/%1/maps").arg(pid));
        m_glassClient = maps.open(QIODevice::ReadOnly) && glassClient(maps.readAll());
    }
    updateLook();

    m_buttons = new KDecoration3::DecorationButtonGroup(this);
    for (auto type : {DecorationButtonType::Close, DecorationButtonType::Minimize, DecorationButtonType::Maximize}) {
        m_buttons->addButton(new Button(type, this, m_buttons));
    }

    auto relayout = [this] {
        updateLayout();
        updateShadow();
        update();
    };
    connect(Config::self(), &Config::changed, this, [this, relayout] {
        updateLook();
        relayout();
    });
    connect(settings().get(), &KDecoration3::DecorationSettings::fontChanged, this, relayout);
    connect(settings().get(), &KDecoration3::DecorationSettings::reconfigured, this, relayout);
    connect(w, &KDecoration3::DecoratedWindow::widthChanged, this, relayout);
    connect(w, &KDecoration3::DecoratedWindow::heightChanged, this, [this] {
        updateBlur();
    });
    connect(w, &KDecoration3::DecoratedWindow::maximizedChanged, this, relayout);
    connect(w, &KDecoration3::DecoratedWindow::scaleChanged, this, relayout);
    connect(w, &KDecoration3::DecoratedWindow::activeChanged, this, [this] {
        updateShadow();
        update();
    });
    connect(w, &KDecoration3::DecoratedWindow::captionChanged, this, [this] {
        update(titleBar());
    });

    updateLayout();
    updateShadow();
    return true;
}

void Decoration::updateLook()
{
    const Look &theme = Config::self()->look();
    const bool glass = m_glassClient && !theme.listsOpaque(window()->windowClass());
    m_look = glass || !theme.glass() ? theme : theme.solid();
}

void Decoration::updateLayout()
{
    const Look &l = look();
    auto *w = window();
    const qreal scale = w->scale();
    const qreal h = KDecoration3::snapToPixelGrid(l.titleBarHeight, scale);
    const qreal b = border();

    // Tahoe's 1 px frame on the sides and bottom (MacTahoe's Border* 1); the
    // window resizes through an invisible margin beyond it, as on macOS.
    setBorders(QMarginsF(b, h, b, b));
    const qreal grip = maximized() ? 0 : 4;
    setResizeOnlyBorders(QMarginsF(grip, 0, grip, grip));
    setTitleBar(QRectF(0, 0, w->width() + 2 * b, h));
    // KWin clips the whole window (bar, frame and client) to this.
    setBorderRadius(KDecoration3::BorderRadius(radius()));
    updateBlur();

    // The beads: 14 px, 9 px apart, centred in the bar and inset from the
    // left by as much as from the top (tahoe.h: macOS's 13 px in a 40 px
    // bar), on the pixel grid.
    const qreal inset = KDecoration3::snapToPixelGrid(Tahoe::buttonInset(h), scale);
    m_buttons->setSpacing(Tahoe::ButtonSpacing);
    for (auto *button : m_buttons->buttons()) {
        button->setGeometry(QRectF(0, 0, Tahoe::ButtonCell, Tahoe::ButtonCell));
    }
    m_buttons->setPos(QPointF(inset, inset));
}

// Glass: KWin blurs behind the bar and the frame, inside the round corners (it
// cuts the region to the decoration itself). It does that only when the region
// changes, with the geometry the client had then, and a client commits its new
// size after the decoration has laid out: until then its area may cover the
// bar, which leaves nothing to blur. So paint() asks again, for each size, once
// the window is on screen (`again`: any other region first, to make a change).
void Decoration::updateBlur(bool again)
{
    if (!look().glass()) {
        setBlurRegion(QRegion());
        return;
    }
    const QRect all = rect().toAlignedRect();
    if (again) {
        setBlurRegion(QRegion(all.adjusted(0, 0, 1, 1)));
    }
    setBlurRegion(QRegion(all));
}

void Decoration::updateShadow()
{
    const bool active = window()->isActive();
    const Tahoe::Palette &pal = Tahoe::palette(look().dark);
    setShadow(makeShadow(look().dark, active, radius()));
    // Just outside the frame, following its corners.
    // Around glass Tahoe's solid black line would be the darkest thing in the
    // window: half as strong.
    QColor outline = active ? pal.outline : pal.outlineInactive;
    if (look().glass()) {
        outline.setAlphaF(outline.alphaF() * 0.5);
    }
    setBorderOutline(KDecoration3::BorderOutline(1, outline, KDecoration3::BorderRadius(radius())));
}

void Decoration::setButtonsHovered(bool hovered)
{
    if (hovered != m_buttonsHovered) {
        m_buttonsHovered = hovered;
        for (auto *b : m_buttons->buttons()) {
            b->update();
        }
    }
}

// Over the group, gaps included (macOS lights all three as soon as the
// pointer reaches any of them; the gaps don't flicker them off).
void Decoration::hoverEnterEvent(QHoverEvent *event)
{
    KDecoration3::Decoration::hoverEnterEvent(event);
    setButtonsHovered(m_buttons->geometry().contains(event->position()));
}

void Decoration::hoverMoveEvent(QHoverEvent *event)
{
    KDecoration3::Decoration::hoverMoveEvent(event);
    setButtonsHovered(m_buttons->geometry().contains(event->position()));
}

void Decoration::hoverLeaveEvent(QHoverEvent *event)
{
    KDecoration3::Decoration::hoverLeaveEvent(event);
    setButtonsHovered(false);
}

void Decoration::paint(QPainter *painter, const QRectF &repaintArea)
{
    const Look &l = look();
    if (l.glass() && m_blurredSize != size()) {
        m_blurredSize = size();
        QTimer::singleShot(0, this, [this] {
            updateBlur(true);
        });
    }
    const Tahoe::Palette &pal = Tahoe::palette(l.dark);
    auto *w = window();
    const bool active = w->isActive();
    const QRectF bar = titleBar();
    const qreal b = border();
    const QRectF frame(0, 0, bar.width(), bar.height() + w->height() + b);
    const qreal r = radius();

    painter->save();
    painter->setRenderHint(QPainter::Antialiasing);
    painter->setPen(Qt::NoPen);

    // The bar and the 1 px frame (KWin only asks for the border areas; the
    // client covers the rest). The bottom frame line has its own shade.
    const QPainterPath shape = roundedRect(frame, r);
    painter->setBrush(active ? l.titleBarActive : l.titleBarInactive);
    painter->drawPath(shape);
    if (b > 0 && !l.themed()) {
        painter->setBrush(active ? pal.bottom : pal.bottomInactive);
        painter->drawPath(shape.intersected(roundedRect(QRectF(0, frame.bottom() - b, frame.width(), b), 0)));
    }

    // The highlight: a 1 px white line inside the edge, along the top (light)
    // or all around (dark, and the theme's glass: brightest along the top,
    // where it catches the light, fading round the corners).
    QPainterPath ring = shape.subtracted(roundedRect(frame.adjusted(1, 1, -1, -1), std::max<qreal>(0, r - 1)));
    if ((!pal.highlightAllAround && !l.themed()) || b == 0) {
        ring = ring.intersected(roundedRect(QRectF(0, 0, frame.width(), std::max<qreal>(r, 1)), 0));
    }
    QLinearGradient light(0, 0, 0, std::max<qreal>(r, 1));
    light.setColorAt(0, active ? l.edgeTopActive : l.edgeTopInactive);
    light.setColorAt(1, active ? l.edgeActive : l.edgeInactive);
    painter->setBrush(light);
    painter->drawPath(ring);

    // The title, centred on the whole window (macOS; Aurorae centres it
    // between the buttons) and kept clear of the beads on both sides.
    QFont font = settings()->font();
    font.setPixelSize(int(std::round(l.fontSize)));
    font.setWeight(QFont::DemiBold);
    painter->setFont(font);
    painter->setPen(active ? l.textActive : l.textInactive);
    const qreal clear = m_buttons->geometry().right() + Tahoe::ButtonSpacing;
    const QRectF titleRect = bar.adjusted(clear, 0, -clear, 0);
    if (titleRect.width() > 0) {
        const QString text = painter->fontMetrics().elidedText(w->caption(), Qt::ElideRight, int(titleRect.width()));
        painter->drawText(titleRect, Qt::AlignCenter | Qt::TextSingleLine, text);
    }
    painter->restore();

    m_buttons->paint(painter, repaintArea);
}

void Decoration::mousePressEvent(QMouseEvent *event)
{
    KDecoration3::Decoration::mousePressEvent(event);
    if (event->isAccepted()) {
        return; // a bead's
    }
    const QPointF pos = event->position();
    if (!titleBar().contains(pos)) {
        return;
    }
    if (event->button() == Qt::RightButton) {
        // Loft's window menu (KWin's without the shell), at the pointer;
        // on the beads too (they only take the left button).
        showWindowMenu(QStringLiteral("menu"), pos);
        event->accept();
        return;
    }
    if (m_buttons->geometry().contains(pos)) {
        return;
    }
    if (event->button() != Qt::LeftButton) {
        return;
    }
    // A double-click on the bar zooms (maximizes), as on macOS, whatever
    // KWin's title-bar action is. The first press stays KWin's (a drag
    // moves the window).
    const int interval = QGuiApplication::styleHints()->mouseDoubleClickInterval();
    const qreal slop = QGuiApplication::styleHints()->startDragDistance();
    if (m_lastPress.isValid() && m_lastPress.elapsed() <= interval && (pos - m_lastPressPos).manhattanLength() <= slop) {
        m_lastPress.invalidate();
        requestToggleMaximization(Qt::LeftButton);
        event->accept();
        return;
    }
    m_lastPress.start();
    m_lastPressPos = pos;
}

void Decoration::showWindowMenu(const QString &kind, const QPointF &anchor)
{
    QPointer<Decoration> self(this);
    auto kwinMenu = [self, anchor] {
        if (self) {
            self->requestShowWindowMenu(QRect(anchor.toPoint(), QSize(1, 1)));
        }
    };
    if (!Shell::self()->send(kind, anchor, rect().size(), kwinMenu)) {
        kwinMenu();
    }
}

// ── buttons ─────────────────────────────────────────────────────────────────

namespace
{
// How long green is held before the menu opens (niri-loft's title bar: the
// same ~350 ms).
constexpr int HoldMs = 350;
// How long the pointer rests on green before the menu opens, as macOS 26
// does (Tahoe's menu shows after ~0.6 s; leaving the bead first cancels).
constexpr int RestMs = 600;
} // namespace

Button::Button(DecorationButtonType type, Decoration *decoration, QObject *parent)
    : KDecoration3::DecorationButton(type, decoration, parent)
{
    // The base class wires the click to KWin: close, minimize, toggle
    // maximize. Green is macOS's instead: full screen, zoom with Option, the
    // window menu when held (left button only; a right-click is the bar's).
    if (type != DecorationButtonType::Maximize) {
        return;
    }
    disconnect(this, &KDecoration3::DecorationButton::clicked, decoration, nullptr);
    connect(this, &KDecoration3::DecorationButton::clicked, this, &Button::zoomClicked);
    m_hold = new QTimer(this);
    m_hold->setSingleShot(true);
    m_hold->setInterval(HoldMs);
    connect(m_hold, &QTimer::timeout, this, &Button::held);
    m_rest = new QTimer(this);
    m_rest->setSingleShot(true);
    m_rest->setInterval(RestMs);
    connect(m_rest, &QTimer::timeout, this, &Button::rested);
    // KDecoration's tooltip says "Maximize": say what green does now
    // (connected after the base class's, so this text wins).
    auto tip = [this] {
        if (isHovered() && !isPressed()) {
            this->decoration()->requestShowToolTip(Shell::self()->optionHeld() ? QStringLiteral("Zoom") : QStringLiteral("Enter Full Screen"));
        }
    };
    connect(this, &KDecoration3::DecorationButton::hoveredChanged, this, tip);
    // The glyph (and the tooltip) follow Option while the pointer is on the beads.
    connect(Shell::self(), &Shell::optionHeldChanged, this, [this, tip] {
        auto *deco = static_cast<Decoration *>(this->decoration());
        if (deco && deco->buttonsHovered()) {
            update();
        }
        tip();
    });
}

void Button::mousePressEvent(QMouseEvent *event)
{
    KDecoration3::DecorationButton::mousePressEvent(event);
    if (m_hold && event->isAccepted() && event->button() == Qt::LeftButton) {
        // KWin passes the modifiers with presses (not with hovers).
        m_pressOption = (event->modifiers() & Qt::AltModifier) || Shell::self()->optionHeld();
        m_heldOpened = false;
        m_rest->stop();
        m_hold->start();
    }
}

void Button::mouseReleaseEvent(QMouseEvent *event)
{
    if (m_hold) {
        m_hold->stop();
    }
    KDecoration3::DecorationButton::mouseReleaseEvent(event);
}

void Button::held()
{
    auto *deco = static_cast<Decoration *>(decoration());
    if (!deco || !isPressed()) {
        return;
    }
    m_heldOpened = true;
    m_menuShown = true;
    m_menuAt = m_pointer;
    // Under the bead, like macOS's menu.
    deco->showWindowMenu(QStringLiteral("tileMenu"), QPointF(geometry().left(), geometry().bottom()));
}

// Rest: from entering green (or moving on it after its menu closed);
// leaving it or pressing cancels. Only with the shell: KWin's own menu
// doesn't open on hover.
void Button::restFrom(const QPointF &pos)
{
    m_pointer = pos;
    if (!m_rest || isPressed() || !Shell::self()->online()) {
        return;
    }
    if (m_menuShown && QLineF(pos, m_menuAt).length() <= 3) {
        return; // back from the menu, not moved yet
    }
    m_menuShown = false;
    if (!m_rest->isActive()) {
        m_rest->start();
    }
}

void Button::hoverEnterEvent(QHoverEvent *event)
{
    KDecoration3::DecorationButton::hoverEnterEvent(event);
    restFrom(event->position());
}

void Button::hoverMoveEvent(QHoverEvent *event)
{
    KDecoration3::DecorationButton::hoverMoveEvent(event);
    restFrom(event->position());
}

void Button::hoverLeaveEvent(QHoverEvent *event)
{
    KDecoration3::DecorationButton::hoverLeaveEvent(event);
    if (m_rest) {
        m_rest->stop();
    }
}

void Button::rested()
{
    auto *deco = static_cast<Decoration *>(decoration());
    if (!deco || !isHovered() || isPressed() || !Shell::self()->online()) {
        return;
    }
    m_menuShown = true;
    m_menuAt = m_pointer;
    deco->showWindowMenu(QStringLiteral("tileMenu"), QPointF(geometry().left(), geometry().bottom()));
}

void Button::zoomClicked()
{
    auto *deco = static_cast<Decoration *>(decoration());
    if (!deco || m_heldOpened) {
        m_heldOpened = false;
        return;
    }
    QPointer<Decoration> guard(deco);
    auto maximize = [guard] {
        if (guard) {
            guard->requestToggleMaximization(Qt::LeftButton);
        }
    };
    // Option: zoom (KWin's maximize). Otherwise full screen, which only the
    // shell's bridge can ask for (KDecoration has no request for it); without
    // the shell, green maximizes as before.
    if (m_pressOption || !Shell::self()->send(QStringLiteral("fullscreen"), geometry().center(), deco->rect().size(), maximize)) {
        maximize();
    }
}

void Button::paint(QPainter *painter, const QRectF &)
{
    auto *deco = static_cast<Decoration *>(decoration());
    if (!deco) {
        return;
    }
    const Tahoe::Palette &pal = Tahoe::palette(deco->look().dark);
    // Grey in the background (inactive-center), in color when focused or
    // under the pointer (macOS lights a background window's beads on hover;
    // MacTahoe keeps them grey there).
    const bool lit = (deco->window()->isActive() || deco->buttonsHovered()) && isEnabled();
    Tahoe::Bead bead = pal.idle;
    QPainterPath glyph;
    if (lit) {
        switch (type()) {
        case DecorationButtonType::Close:
            bead = pal.close;
            glyph = Tahoe::closeGlyph();
            break;
        case DecorationButtonType::Minimize:
            bead = pal.minimize;
            glyph = Tahoe::minimizeGlyph();
            break;
        default:
            bead = pal.zoom;
            // Option: zoom ("+"), else full screen (macOS shows the same
            // arrows on a zoomed window).
            glyph = Shell::self()->optionHeld() ? Tahoe::plusGlyph() : Tahoe::fullScreenGlyph();
            break;
        }
    }

    const QPointF c = geometry().center();
    painter->save();
    painter->setRenderHint(QPainter::Antialiasing);
    painter->setPen(Qt::NoPen);
    painter->translate(c);
    const qreal R = Tahoe::BeadRadius;
    const bool pressed = lit && isPressed();
    // The rim (light), then the face.
    painter->setBrush(bead.rim);
    painter->drawEllipse(QPointF(0, 0), R, R);
    if (!pressed || pal.pressedDarkens) {
        if (bead.fill != bead.rim) {
            const qreal f = R - Tahoe::BeadRimWidth;
            painter->setBrush(bead.fill);
            painter->drawEllipse(QPointF(0, 0), f, f);
        }
    }
    if (pressed && pal.pressedDarkens) {
        painter->setBrush(QColor(0, 0, 0, 51)); // pressed-center path3626: black, opacity 0.2
        painter->drawEllipse(QPointF(0, 0), R, R);
    }
    if (deco->buttonsHovered() && lit) {
        painter->setBrush(Tahoe::glyphColor());
        painter->drawPath(glyph);
    }
    painter->restore();
}

} // namespace Loft

#include "decoration.moc"
