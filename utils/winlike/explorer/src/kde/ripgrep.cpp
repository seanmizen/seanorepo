#include "ripgrep.h"
#include "kdefiles.h"
#include <KFileItem>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPointer>
#include <QProcess>
#include <QStandardPaths>
#include <QThread>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <unistd.h>

QString Ripgrep::program() { return QStandardPaths::findExecutable(QStringLiteral("rg")); }
const QStringList &Ripgrep::systemFolders()
{
    // These hold no files of the user, and some have no end.
    static const QStringList all{QStringLiteral("/proc"), QStringLiteral("/sys"), QStringLiteral("/dev"), QStringLiteral("/run")};
    return all;
}

Ripgrep::Ripgrep(const TextQuery &query, QObject *owner)
    : Task(owner)
    , m_query(query)
    , m_rg(new QProcess)
{
    // Fixed text, not a pattern. "--" ends the options, so the text can start
    // with "-". No shell reads it.
    QStringList args{QStringLiteral("--no-config"), QStringLiteral("--json"), QStringLiteral("--fixed-strings"), QStringLiteral("--smart-case"),
                     QStringLiteral("--no-messages"), QStringLiteral("--no-ignore"), QStringLiteral("--max-filesize=%1").arg(query.fileSize),
                     QStringLiteral("--max-count=%1").arg(query.linesPerFile)};
    // A search of a whole disk takes minutes. It must leave the computer usable, so
    // it gets half of the processors, and the lowest priority for them and the disk.
    args << QStringLiteral("--threads=%1").arg(qMax(1, QThread::idealThreadCount() / 2));
    if (query.hidden)
        args << QStringLiteral("--hidden");
    if (query.folder.path() == QLatin1String("/"))
        for (const QString &s : systemFolders())
            args << QStringLiteral("--glob=!") + s;
    args << QStringLiteral("--") << query.text << query.folder.toLocalFile();
    m_rg->setStandardInputFile(QProcess::nullDevice());
    m_rg->setStandardErrorFile(QProcess::nullDevice());
    connect(m_rg, &QProcess::readyReadStandardOutput, this, &Ripgrep::read);
    connect(m_rg, &QProcess::finished, this, [this] {
        const QPointer<Ripgrep> here(this); // a slot can delete this
        read();
        if (here)
            finish(End::Good);
    });
    // It can fail during start(), which is before the owner has the task.
    connect(m_rg, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart)
            finish(End::Failed, m_rg->errorString());
    }, Qt::QueuedConnection);
    m_rg->setWorkingDirectory(QStringLiteral("/"));
    m_rg->setChildProcessModifier([] {
        setpriority(PRIO_PROCESS, 0, 19);
        syscall(SYS_ioprio_set, 1, 0, (2 << 13) | 7); // this process, best effort, the last level
    });
    m_rg->start(program(), args, QIODevice::ReadOnly);
}
Ripgrep::~Ripgrep() { stop(); }
void Ripgrep::stop()
{
    QProcess *p = std::exchange(m_rg, nullptr);
    if (!p)
        return;
    p->disconnect(this);
    if (p->state() == QProcess::NotRunning) {
        p->deleteLater();
    } else {
        connect(p, &QProcess::finished, p, &QObject::deleteLater);
        p->kill();
    }
}

// ripgrep gives text that is not UTF-8 as base64.
static QByteArray bytes(const QJsonValue &v)
{
    const QJsonObject o = v.toObject();
    return o.contains(QLatin1String("text")) ? o[QLatin1String("text")].toString().toUtf8() : QByteArray::fromBase64(o[QLatin1String("bytes")].toString().toLatin1());
}
void Ripgrep::read()
{
    QList<TextMatch> out;
    while (m_rg && m_rg->canReadLine() && m_count < m_query.lines) {
        const QJsonObject o = QJsonDocument::fromJson(m_rg->readLine()).object();
        if (o[QLatin1String("type")].toString() != QLatin1String("match"))
            continue;
        const QJsonObject d = o[QLatin1String("data")].toObject();
        const QByteArray line = bytes(d[QLatin1String("lines")]);
        const QJsonArray subs = d[QLatin1String("submatches")].toArray();
        TextMatch m;
        const QUrl url = QUrl::fromLocalFile(QFile::decodeName(bytes(d[QLatin1String("path")])));
        if (m_file.url != url) // ripgrep gives all lines of a file together
            m_file = infoOf(KFileItem(url));
        m.file = m_file;
        m.line = d[QLatin1String("line_number")].toInt();
        // Remove the indent. If the match is far to the right, start near it.
        const int first = subs.isEmpty() ? 0 : int(QString::fromUtf8(line.first(subs[0].toObject()[QLatin1String("start")].toInt())).size());
        const QString all = QString::fromUtf8(line);
        int from = 0;
        while (from < first && all[from].isSpace())
            ++from;
        const bool cut = first - from > m_query.width / 2;
        if (cut)
            from = first - m_query.width / 4;
        m.text = all.mid(from, m_query.width).trimmed().replace(QLatin1Char('\t'), QLatin1Char(' '));
        for (const QJsonValue &s : subs) {
            const int a = int(QString::fromUtf8(line.first(s.toObject()[QLatin1String("start")].toInt())).size()) - from;
            const int b = int(QString::fromUtf8(line.first(s.toObject()[QLatin1String("end")].toInt())).size()) - from;
            if (a >= 0 && b <= m.text.size())
                m.at.append({a, b - a});
        }
        out.append(m);
        ++m_count;
    }
    const QPointer<Ripgrep> here(this);
    if (!out.isEmpty())
        Q_EMIT lines(out);
    if (here && m_count >= m_query.lines && m_rg) {
        stop();
        finish(End::Good);
    }
}
