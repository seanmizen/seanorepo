#include "taskbarmenu.h"
#include "binlink.h"
#include <KApplicationTrader>
#include <KConfigGroup>
#include <KIO/ApplicationLauncherJob>
#include <KPluginFactory>
#include <KService>
#include <KWindowSystem>
#include <Plasma/PluginLoader>
#include <QAction>
#include <QMessageBox>
#include <QStandardPaths>

K_PLUGIN_CLASS_WITH_JSON(TaskbarMenu, "metadata.json")

static KService::Ptr monitor() { return KService::serviceByDesktopName(QStringLiteral("org.kde.plasma-systemmonitor")); }
static QString desktopFolder() { return QStandardPaths::writableLocation(QStandardPaths::DesktopLocation); }

TaskbarMenu::TaskbarMenu(QObject *parent, const QVariantList &args)
    : ContainmentActions(parent, args)
    , m_kde(Plasma::PluginLoader::self()->loadContainmentActions(nullptr, QStringLiteral("org.kde.contextmenu")))
    , m_line(new QAction(this))
    , m_monitor(new QAction(this))
    , m_desktop(new QAction(QIcon::fromTheme(QStringLiteral("user-desktop")), QStringLiteral("Show Desktop"), this))
    , m_bin(new QAction(QStringLiteral("Recycle Bin on Desktop"), this))
{
    if (m_kde)
        m_kde->setParent(this);
    m_line->setSeparator(true);
    connect(m_monitor, &QAction::triggered, this, [] {
        if (const KService::Ptr s = monitor())
            (new KIO::ApplicationLauncherJob(s))->start();
    });
    connect(m_desktop, &QAction::triggered, this, [] { KWindowSystem::setShowingDesktop(!KWindowSystem::showingDesktop()); });
    m_bin->setCheckable(true);
    connect(m_bin, &QAction::triggered, this, [](bool on) {
        if (on ? BinLink::make(desktopFolder()) : BinLink::remove(desktopFolder()))
            return;
        auto *box = new QMessageBox(QMessageBox::Warning, QStringLiteral("Recycle Bin on Desktop"),
            (on ? QStringLiteral("Cannot make the link in %1.") : QStringLiteral("Cannot remove the link from %1.")).arg(desktopFolder()), QMessageBox::Ok);
        box->setAttribute(Qt::WA_DeleteOnClose);
        box->show(); // not exec(), which would stop the taskbar
    });
}
Plasma::ContainmentActions *TaskbarMenu::kde()
{
    // Plasma can tell us our panel after the constructor.
    if (m_kde && m_kde->containment() != containment())
        m_kde->setContainment(containment());
    return m_kde;
}
void TaskbarMenu::restore(const KConfigGroup &config)
{
    if (kde())
        m_kde->restore(config);
}
void TaskbarMenu::save(KConfigGroup &config)
{
    if (kde())
        m_kde->save(config);
}
QWidget *TaskbarMenu::createConfigurationInterface(QWidget *parent) { return kde() ? m_kde->createConfigurationInterface(parent) : nullptr; }
void TaskbarMenu::configurationAccepted()
{
    if (kde())
        m_kde->configurationAccepted();
}
void TaskbarMenu::performNextAction()
{
    if (kde())
        m_kde->performNextAction();
}
void TaskbarMenu::performPreviousAction()
{
    if (kde())
        m_kde->performPreviousAction();
}
QList<QAction *> TaskbarMenu::contextualActions()
{
    QList<QAction *> out = kde() ? m_kde->contextualActions() : QList<QAction *>();
    out.append(m_line);
    if (const KService::Ptr s = monitor()) {
        m_monitor->setText(s->name());
        m_monitor->setIcon(QIcon::fromTheme(s->icon()));
        out.append(m_monitor);
    }
    out.append(m_desktop);
    // The link opens in sean's explorer.
    if (KApplicationTrader::preferredService(QStringLiteral("x-scheme-handler/winlike"))) {
        m_bin->setChecked(!BinLink::find(desktopFolder()).isEmpty());
        out.append(m_bin);
    }
    return out;
}

#include "taskbarmenu.moc"
