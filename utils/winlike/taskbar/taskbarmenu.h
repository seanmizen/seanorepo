// The right-click menu of the taskbar: all that KDE has, and one section of ours.
//
// Plasma takes one plugin for a mouse button. So this one loads the plugin of KDE
// and gives it each call. Its entries, its order and its settings stay.
#pragma once
#include <Plasma/ContainmentActions>

class TaskbarMenu : public Plasma::ContainmentActions
{
    Q_OBJECT
public:
    TaskbarMenu(QObject *parent, const QVariantList &args);
    void restore(const KConfigGroup &config) override;
    void save(KConfigGroup &config) override;
    QWidget *createConfigurationInterface(QWidget *parent) override;
    void configurationAccepted() override;
    void performNextAction() override;
    void performPreviousAction() override;
    QList<QAction *> contextualActions() override;

private:
    Plasma::ContainmentActions *kde(); // null if it does not load
    Plasma::ContainmentActions *m_kde;
    QAction *m_line, *m_monitor, *m_desktop, *m_bin;
};
