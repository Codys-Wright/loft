// Theme icons must load on the GUI thread only: Qt's icon loader isn't
// thread-safe, and TemplateIcon loading one on the pixmap reader thread
// crashed the shell when tray items came and went.
//
// Usage: icon-threads TemplateIcon.qml
// Shows the real component with an "icon" image provider that records the
// thread of every request, and checks that the icon analysis still works.
#include <QGuiApplication>
#include <QPainter>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickImageProvider>
#include <QQuickItem>
#include <QQuickWindow>
#include <QTest>
#include <QThread>
#include <atomic>
#include <memory>

static std::atomic<int> requests = 0;
static std::atomic<int> offThread = 0;

class IconProvider : public QQuickImageProvider {
public:
    IconProvider() : QQuickImageProvider(QQuickImageProvider::Image) {}

    QImage requestImage(const QString &id, QSize *size, const QSize &requested) override
    {
        ++requests;
        if (QThread::currentThread() != qApp->thread())
            ++offThread;
        // The sizes Quickshell's provider picks: 100x100 when none is asked for.
        const QSize wanted = !requested.isValid() ? QSize(100, 100) : requested.isEmpty() ? QSize(2, 2) : requested;
        QImage image(wanted, QImage::Format_ARGB32_Premultiplied);
        image.fill(Qt::transparent);
        QPainter painter(&image);
        // A badge fills its box; a glyph covers a quarter of it.
        const QRect box = image.rect();
        painter.fillRect(id.startsWith("badge") ? box : QRect(box.topLeft(), box.size() / 2), Qt::red);
        if (size)
            *size = image.size();
        return image;
    }
};

int main(int argc, char **argv)
{
    QGuiApplication app(argc, argv);
    if (argc != 2)
        qFatal("usage: icon-threads TemplateIcon.qml");

    QQmlEngine engine;
    engine.addImageProvider("icon", new IconProvider);
    QQuickWindow window;
    window.resize(200, 50);
    window.show();

    QQmlComponent component(&engine, QUrl::fromLocalFile(QString::fromLocal8Bit(argv[1])));
    int failures = 0;
    const auto check = [&](QObject *icon, const char *what, const QString &mode, double coverage) {
        const bool ok = QTest::qWaitFor([&] {
            return icon->property("mode").toString() == mode && qAbs(icon->property("coverage").toDouble() - coverage) < 0.1;
        }, 5000);
        if (!ok) {
            ++failures;
            qWarning() << "FAIL" << what << "mode" << icon->property("mode") << "coverage" << icon->property("coverage");
        }
    };
    const auto create = [&](const QString &source) {
        std::unique_ptr<QObject> icon(component.createWithInitialProperties({ { "source", source } }));
        if (!icon)
            qFatal("%s", qPrintable(component.errorString()));
        qobject_cast<QQuickItem *>(icon.get())->setParentItem(window.contentItem());
        return icon;
    };

    const auto badge = create("image://icon/badge");
    const auto glyph = create("image://icon/glyph");
    check(badge.get(), "opaque icon", "luma", 1.0);
    check(glyph.get(), "symbolic icon", "mask", 0.25);

    // The same icon again (another screen's bar), and an icon that changes.
    const auto again = create("image://icon/badge");
    check(again.get(), "cached icon", "luma", 1.0);
    glyph->setProperty("source", "image://icon/badge-2");
    check(glyph.get(), "changed icon", "luma", 1.0);
    glyph->setProperty("source", "image://icon/glyph");
    check(glyph.get(), "icon changed back", "mask", 0.25);

    // An icon that changes all day doesn't pile up in the canvas that reads it.
    QObject *canvas = nullptr;
    for (QObject *child : glyph->children())
        if (child->inherits("QQuickCanvasItem"))
            canvas = child;
    if (!canvas)
        qFatal("no canvas in TemplateIcon");
    for (const char *old : { "image://icon/glyph", "image://icon/badge-2" }) {
        bool held = true;
        if (!QMetaObject::invokeMethod(canvas, "isImageLoaded", Q_RETURN_ARG(bool, held), Q_ARG(QUrl, QUrl(old))) || held) {
            ++failures;
            qWarning() << "FAIL the canvas still holds" << old;
        }
    }

    if (requests == 0 || offThread != 0) {
        ++failures;
        qWarning() << "FAIL" << offThread.load() << "of" << requests.load() << "icon loads ran off the GUI thread";
    }
    if (failures == 0)
        qInfo() << "ok:" << requests.load() << "icon loads, all on the GUI thread";
    return failures == 0 ? 0 : 1;
}
