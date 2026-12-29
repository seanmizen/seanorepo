// The Windows 10 Explorer address bar.
//
// It has two states. In the folder state each folder in the path is a button,
// and the chevron after a folder lists its subfolders. In the text state the
// bar is one line of text, which holds the full path.
//
// The bar does not change folder by itself. It emits navigate(), and the owner
// calls setUrl() when the new folder is open.
#pragma once
#include "location.h"
#include "palette.h"
#include <QPointer>
#include <QStringListModel>
#include <QWidget>

class CrumbMenu;
class KUrlCompletion;
class QCompleter;
class QLineEdit;
namespace KIO { class ListJob; }

class AddressBar : public QWidget
{
    Q_OBJECT
public:
    static constexpr int Height = 22;

    explicit AddressBar(QWidget *parent = nullptr);
    ~AddressBar() override;

    void setUrl(const QUrl &url);
    QUrl url() const { return m_url; }
    void setPalette10(const Palette &p);

    bool isEditing() const;
    void edit();        // Ctrl+L, Alt+D: text state, all text selected
    void openHistory(); // F4: text state, cursor at the end, history list open
    void cancelEdit();
    void setBusy(bool on) { m_busy = on; update(); } // Refresh becomes Stop
    bool isBusy() const { return m_busy; }
    QRect refreshRect() const;

    // For the tests and for accessibility.
    const QList<Crumb> &crumbs() const { return m_crumbs; }
    QRect nameRect(int i) const;    // empty if the folder does not fit
    QRect chevronRect(int i) const; // empty if there is no chevron
    QRect rootRect() const;         // the first chevron, or the overflow button
    QString shownName(int i) const; // with "..." if it does not fit
    int firstVisible() const { return m_first; }
    CrumbMenu *menu() const { return m_menu; }
    QLineEdit *lineEdit() const { return m_edit; }
    QStringList suggestions() const { return m_suggestions.stringList(); }

    QSize sizeHint() const override { return {600, Height}; }
    QSize minimumSizeHint() const override { return {120, Height}; }

Q_SIGNALS:
    void navigate(const QUrl &url);
    void refresh();
    void stop();
    void invalidText(const QString &text);

protected:
    void paintEvent(QPaintEvent *) override;
    void resizeEvent(QResizeEvent *) override;
    void mouseMoveEvent(QMouseEvent *) override;
    void mousePressEvent(QMouseEvent *) override;
    void mouseReleaseEvent(QMouseEvent *) override;
    void contextMenuEvent(QContextMenuEvent *) override;
    void leaveEvent(QEvent *) override;
    void changeEvent(QEvent *) override;
    bool eventFilter(QObject *, QEvent *) override;

private:
    enum Part { None, Root, Name, Chevron, Blank, History, Refresh };
    struct Hit {
        Part part = None;
        int i = -1;
        bool operator==(const Hit &) const = default;
    };
    Hit hitTest(QPoint p) const;
    void layoutCrumbs();
    void openMenu(Hit h);
    void list(const QUrl &folder, const QUrl &current);
    void checkSubfolders();
    void accept(const QString &text);
    void suggest(const QString &text);
    QRect historyRect() const;
    bool m_busy = false;

    QUrl m_url;
    QList<Crumb> m_crumbs;
    QList<QRect> m_names, m_chevrons;
    int m_first = 0;
    bool m_lastHasSubfolders = false;
    Hit m_hot, m_down, m_open;
    Palette m_pal = Palette::dark();
    QStringListModel m_suggestions; // before m_completer, which uses it
    CrumbMenu *m_menu;
    QLineEdit *m_edit;
    QCompleter *m_completer;
    KUrlCompletion *m_completion;
    QStringList m_history;
    QPointer<KIO::ListJob> m_listJob, m_checkJob;
};
