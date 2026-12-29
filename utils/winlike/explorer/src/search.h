// One search: names in a folder and its subfolders, and at the same time the
// text in the files. It knows nothing about widgets.
//
// Names come from KIO, one folder at a time, so network folders work too, and
// near files come first. Text comes from ripgrep, for local folders only.
#pragma once
#include <KFileItem>
#include <QObject>
#include <QPointer>
#include <QQueue>
#include <QUrl>

class KJob;
class QProcess;

struct TextMatch {
    QUrl file;
    int line = 0;
    QString text;                  // one line, not more than MaxText characters
    QList<std::pair<int, int>> at; // start and length of each match in text
};

class Search : public QObject
{
    Q_OBJECT
public:
    static constexpr int MaxNames = 10000, MaxMatches = 2000, MaxText = 300;

    explicit Search(QObject *parent = nullptr);
    ~Search() override;
    void start(const QUrl &folder, const QString &text, bool hidden);
    void stop(); // No signal of the old search comes after this.
    bool isRunning() const { return m_names || m_text; }
    bool isFull() const { return m_full; } // it stopped at a limit

    // All the words must be in the name. With * or ?, the pattern must match
    // the full name, as in Windows.
    static bool matches(const QString &name, const QString &text);
    static bool canSearchText(const QUrl &folder);

Q_SIGNALS:
    void namesFound(const KFileItemList &items);
    void textFound(const QList<TextMatch> &matches);
    void failed(const QString &message);
    void stateChanged(); // running or not

private:
    void listMore();
    void readText();
    void endText();
    QUrl m_folder;
    QString m_what;
    bool m_hidden = false, m_names = false, m_text = false, m_full = false;
    int m_nameCount = 0, m_matchCount = 0;
    QQueue<QUrl> m_todo;
    QList<KJob *> m_jobs;
    QPointer<QProcess> m_rg;
};
