// The text in the files of a folder, from the program ripgrep. A thread reads its
// output and looks up the files. This object only gives the complete lines.
#pragma once
#include "files.h"
#include <memory>
class QProcess;

class Ripgrep : public Task
{
    Q_OBJECT
public:
    Ripgrep(const TextQuery &query, QObject *owner);
    ~Ripgrep() override;
    static QString program(); // empty: not installed
    static const QStringList &systemFolders();
    static constexpr int MostReady = 500; // lines that wait for the main thread. With more, the search waits

protected:
    void stop() override;

private:
    struct Link;
    void take(); // the lines that are ready
    void endIfDone();
    bool m_allRead = false; // the thread gave all
    QProcess *m_rg;
    std::shared_ptr<Link> m_link;
};
