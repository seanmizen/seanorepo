// One open folder: its location, its history, its files and its selection.
//
// This class knows nothing about the window. The window holds a list of folder
// views and shows one of them. A tab, when we add tabs, is one FolderView.
#pragma once
#include "palette.h"
#include <KFileItem>
#include <QUrl>
#include <QWidget>

class FileList;
class KDirModel;
class KDirSortFilterProxyModel;
class QListWidget;
class QModelIndex;
class QStackedWidget;

class FolderView : public QWidget
{
    Q_OBJECT
public:
    explicit FolderView(QWidget *parent = nullptr);
    ~FolderView() override;

    QUrl url() const { return m_url; }
    QString title() const;
    const QList<QUrl> &steps() const { return m_steps; }
    int stepIndex() const { return m_at; }
    bool canGoUp() const;

    void open(const QUrl &url); // checks the folder, then adds a history step
    void goToStep(int index);
    void up();
    void reload();

    int count() const;
    KFileItemList selectedItems() const;
    void selectAll();
    void selectNone();
    void invertSelection();
    void selectName(const QString &name); // now, or when the file appears

    // File actions. KIO does the work, shows the progress and allows Undo.
    void openSelected();
    void rename();
    void newFolder();
    void copy(bool cut);
    void paste();
    void remove(bool permanently);
    void properties();
    static bool clipboardHasFiles();

    bool showsHidden() const;
    void setShowsHidden(bool on);
    bool showsExtensions() const { return m_extensions; }
    void setShowsExtensions(bool on);
    void setPalette10(const WindowPalette &p);
    FileList *list() const { return m_list; }

Q_SIGNALS:
    void locationChanged();
    void selectionChanged();
    void countChanged();
    void failed(const QString &message);
    void menuRequested(QPoint global, bool onFile);

private:
    void arriveAt(const QUrl &url, const QString &select);
    void show(const QUrl &url);
    void activate(const QModelIndex &index);
    QList<QUrl> selectedUrls() const;
    QUrl m_url;
    QList<QUrl> m_steps;
    int m_at = -1, m_request = 0;
    bool m_extensions = true;
    QString m_pendingName;
    bool m_pendingEdit = false;
    KDirModel *m_model;
    KDirSortFilterProxyModel *m_proxy;
    QStackedWidget *m_stack;
    FileList *m_list;
    QListWidget *m_places; // This PC
};
