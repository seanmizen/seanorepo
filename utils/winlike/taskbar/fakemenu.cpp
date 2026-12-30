// Stands in for the menu of KDE in the test.
#include <KConfigGroup>
#include <KPluginFactory>
#include <Plasma/ContainmentActions>
#include <QAction>

class FakeMenu : public Plasma::ContainmentActions
{
    Q_OBJECT
public:
    FakeMenu(QObject *parent, const QVariantList &args)
        : ContainmentActions(parent, args)
    {
    }
    void restore(const KConfigGroup &config) override { m_first = config.readEntry("first", "Add or Manage Widgets..."); }
    void save(KConfigGroup &config) override { config.writeEntry("first", m_first); }
    QList<QAction *> contextualActions() override { return {new QAction(m_first, this), new QAction(QStringLiteral("Show Panel Configuration"), this)}; }

private:
    QString m_first;
};
K_PLUGIN_CLASS_WITH_JSON(FakeMenu, "metadata.json")
#include "fakemenu.moc"
