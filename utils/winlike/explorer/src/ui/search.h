// One search: names in a folder and its subfolders, and at the same time the
// text in the files. It knows nothing about widgets.
//
// Names come one folder at a time, so network folders work too, and near files
// come first. Text comes from Files, if it can search this folder.
#pragma once
#include "files.h"
#include <QPointer>
#include <QBasicTimer>
#include <QElapsedTimer>
#include <QQueue>

class Search : public QObject
{
    Q_OBJECT
public:
    static constexpr int MaxNames = 10000, MaxMatches = 2000, MaxText = 300;
    static inline int maxWaiting = 200000; // folders that the search did not enter yet. A test makes it small
    static constexpr int Together = 100; // ms. Lines come at most this often, all together

    explicit Search(Files *files, QObject *parent = nullptr);
    ~Search() override;
    void start(const QUrl &folder, const QString &text, bool hidden);
    void stop(); // No signal of the old search comes after this.
    bool isRunning() const { return m_names || m_text; }
    bool isReadingText() const { return m_text; }
    bool isFull() const { return m_full; } // it stopped at a limit

    // The parts of the name that match. None for a text with "*" or "?".
    static QList<std::pair<int, int>> marks(const QString &name, const QString &text);
    // All the words must be in the name. With * or ?, the pattern must match
    // the full name, as in Windows.
    static bool matches(const QString &name, const QString &text);

Q_SIGNALS:
    void namesFound(const QList<FileInfo> &files);
    void textFound(const QList<TextMatch> &matches);
    void failed(const QString &message);
    void stateChanged(); // it runs, or the text is done, or all is done

protected:
    void timerEvent(QTimerEvent *e) override;

private:
    void giveLines();
    void listMore();
    void endText();
    Files *m_files;
    QUrl m_folder;
    QString m_what;
    bool m_hidden = false, m_names = false, m_text = false, m_full = false;
    int m_nameCount = 0, m_matchCount = 0;
    QQueue<QUrl> m_todo;
    QList<Task *> m_lists;
    QPointer<Task> m_textTask;
    QList<TextMatch> m_lines; // not given yet
    QBasicTimer m_timer;
    QElapsedTimer m_given;
};
