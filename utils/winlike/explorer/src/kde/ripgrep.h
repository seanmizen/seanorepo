// The text in the files of a folder, from the program ripgrep.
#pragma once
#include "files.h"
#include <QHash>
#include <QSet>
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
    void take(const QByteArray &json, QList<TextMatch> *out);
    bool isHidden(const QString &path);
    TextQuery m_query;
    int m_count = 0;
    FileInfo m_file;
    bool m_fileIsHidden = false;
    QProcess *m_rg;
    QByteArray m_part; // of a line that did not end yet
    bool m_skip = false; // until the end of that line
    QHash<QString, QSet<QString>> m_hidden; // by folder
};
