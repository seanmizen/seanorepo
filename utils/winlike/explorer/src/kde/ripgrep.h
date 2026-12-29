// The text in the files of a folder, from the program ripgrep.
#pragma once
#include "files.h"
class QProcess;

class Ripgrep : public Task
{
    Q_OBJECT
public:
    Ripgrep(const TextQuery &query, QObject *owner);
    ~Ripgrep() override;
    static QString program(); // empty: not installed
    static const QStringList &systemFolders();

protected:
    void stop() override;

private:
    void read();
    TextQuery m_query;
    int m_count = 0;
    FileInfo m_file;
    QProcess *m_rg;
};
