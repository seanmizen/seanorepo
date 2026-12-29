// The navigation pane: Quick access, This PC and Network, as a tree.
#pragma once
#include "files.h"
#include "palette.h"
#include <QAbstractScrollArea>
#include <QUrl>
#include <memory>
#include <vector>

struct NavNode {
    QString name;
    QUrl url; // empty for Quick access
    NavNode *parent = nullptr;
    int depth = 0;
    bool expanded = false, loaded = false, leaf = false;
    std::vector<std::unique_ptr<NavNode>> children;
};

class NavPane : public QAbstractScrollArea
{
    Q_OBJECT
public:
    NavPane(Files *files, QWidget *parent);
    ~NavPane() override;
    void setCurrent(const QUrl &url);
    void setPinned(const QList<QUrl> &urls);
    void setPalette10(const WindowPalette &p);
    // For the tests.
    QStringList shownNames() const;
    QRect rowRect(int i) const;
    QRect arrowRect(int i) const;

Q_SIGNALS:
    void navigate(const QUrl &url);

protected:
    void paintEvent(QPaintEvent *) override;
    void resizeEvent(QResizeEvent *) override;
    void mouseMoveEvent(QMouseEvent *e) override;
    void mousePressEvent(QMouseEvent *e) override;
    void mouseDoubleClickEvent(QMouseEvent *e) override;
    bool viewportEvent(QEvent *e) override;

private:
    struct Row { NavNode *node; int y; };
    NavNode *addChild(NavNode *parent, const QString &name, const QUrl &url);
    void toggle(NavNode *n);
    void load(NavNode *n);
    void layoutRows();
    int rowAt(QPoint p) const;
    Files *m_files;
    NavNode m_root;
    NavNode *m_quick, *m_pc;
    QList<Row> m_rows;
    int m_hot = -1;
    bool m_inside = false;
    QUrl m_current;
    const WindowPalette *m_pal = &WindowPalette::dark();
};
