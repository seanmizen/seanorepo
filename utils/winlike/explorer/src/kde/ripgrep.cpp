#include "ripgrep.h"
#include "guard.h"
#include "kdefiles.h"
#include <KFileItem>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPointer>
#include <QProcess>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QThread>
#include <atomic>
#include <cerrno>
#include <condition_variable>
#include <cstring>
#include <fcntl.h>
#include <functional>
#include <mutex>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <thread>
#include <unistd.h>

QString Ripgrep::program() { return QStandardPaths::findExecutable(QStringLiteral("rg")); }
const QStringList &Ripgrep::systemFolders()
{
    // These hold no files of the user, and some have no end.
    static const QStringList all{QStringLiteral("/proc"), QStringLiteral("/sys"), QStringLiteral("/dev"), QStringLiteral("/run")};
    return all;
}

// What the thread and the task share. The thread can wait for a disk that never
// answers, so nobody waits for the thread. It keeps this until it ends.
struct Ripgrep::Link {
    std::atomic<bool> stop = false;
    std::mutex lock; // for all below
    std::condition_variable room;
    Ripgrep *task; // null: nobody wants the lines
    QList<TextMatch> ready;
    bool told = false, ended = false;

    // These two run in the thread. A wait here fills the pipe, and then ripgrep waits too.
    void give(QList<TextMatch> &part)
    {
        std::unique_lock l(lock);
        room.wait(l, [&] { return stop || ready.size() + part.size() <= MostReady; });
        if (stop || part.isEmpty())
            return;
        ready += std::exchange(part, {});
        tell();
    }
    void end()
    {
        const std::lock_guard l(lock);
        ended = true;
        if (!stop)
            tell();
    }

private:
    void tell()
    {
        if (!std::exchange(told, true))
            QMetaObject::invokeMethod(task, &Ripgrep::take, Qt::QueuedConnection);
    }
};

namespace {
// Reads the output of ripgrep, and makes the lines. It runs in its own thread.
class Reader
{
public:
    Reader(const TextQuery &query, int pipe)
        : m_query(query)
        , m_pipe(pipe)
    {
    }
    void run(const std::atomic<bool> &stop, const std::function<void(QList<TextMatch> &)> &give);

private:
    void take(const QByteArray &json);
    bool isHidden(const QString &path);
    const TextQuery m_query;
    const int m_pipe;
    int m_count = 0;
    QList<TextMatch> m_out;
    FileInfo m_file;
    bool m_fileIsHidden = false;
    QByteArray m_part; // of a line that did not end yet
    bool m_skip = false; // until the end of that line
    QHash<QString, QSet<QString>> m_hidden; // by folder
};
}

Ripgrep::Ripgrep(const TextQuery &query, QObject *owner)
    : Task(owner)
    , m_rg(new QProcess)
    , m_link(std::make_shared<Link>())
{
    m_link->task = this;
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
    // Never into a network share, except if the search starts there.
    const QString top = query.folder.toLocalFile(), below = top.endsWith(QLatin1Char('/')) ? top : top + QLatin1Char('/');
    static const QRegularExpression special(QStringLiteral("([\\\\*?\\[\\]{}!])"));
    for (const QString &share : Guard::networkMounts())
        if (share.startsWith(below) && share != top)
            args << QStringLiteral("--glob=!") + QString(share).replace(special, QStringLiteral("\\\\1"));
    args << QStringLiteral("--") << query.text << query.folder.toLocalFile();
    m_rg->setStandardInputFile(QProcess::nullDevice());
    m_rg->setStandardErrorFile(QProcess::nullDevice());
    connect(m_rg, &QProcess::started, this, &Ripgrep::endIfDone);
    // It can fail during start(), which is before the owner has the task.
    connect(m_rg, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart)
            finish(End::Failed, m_rg->errorString());
    }, Qt::QueuedConnection);
    m_rg->setWorkingDirectory(QStringLiteral("/"));
    // Our own pipe, because QProcess would read it on this thread, and without a limit.
    int pipe[2];
    if (pipe2(pipe, O_CLOEXEC) != 0) {
        const QString why = QString::fromLocal8Bit(std::strerror(errno));
        QMetaObject::invokeMethod(this, [this, why] { finish(End::Failed, why); }, Qt::QueuedConnection);
        return;
    }
    m_rg->setStandardOutputFile(QProcess::nullDevice());
    m_rg->setChildProcessModifier([out = pipe[1]] {
        dup2(out, STDOUT_FILENO);
        setpriority(PRIO_PROCESS, 0, 19);
        syscall(SYS_ioprio_set, 1, 0, (2 << 13) | 7); // this process, best effort, the last level
    });
    m_rg->start(program(), args, QIODevice::ReadOnly);
    close(pipe[1]); // now the pipe ends when ripgrep ends
    std::thread([link = m_link, query, in = pipe[0]] {
        Reader(query, in).run(link->stop, [&](QList<TextMatch> &part) { link->give(part); });
        close(in);
        link->end();
    }).detach();
}
Ripgrep::~Ripgrep() { stop(); }
void Ripgrep::stop()
{
    {
        const std::lock_guard l(m_link->lock);
        m_link->stop = true;
        m_link->task = nullptr;
        m_link->ready.clear();
    }
    m_link->room.notify_all();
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
void Ripgrep::take()
{
    QList<TextMatch> now;
    {
        const std::lock_guard l(m_link->lock);
        if (m_link->stop)
            return;
        now = std::exchange(m_link->ready, {});
        m_link->told = false;
        m_allRead = m_link->ended;
    }
    m_link->room.notify_all();
    const QPointer<Ripgrep> here(this); // a slot can delete this
    if (!now.isEmpty())
        Q_EMIT lines(now);
    if (here)
        endIfDone();
}
void Ripgrep::endIfDone()
{
    // The pipe also ends if ripgrep does not start. Then errorOccurred() gives the reason.
    if (!m_allRead || !m_rg || m_rg->state() == QProcess::Starting || m_rg->error() == QProcess::FailedToStart)
        return;
    stop();
    finish(End::Good);
}

// ripgrep gives text that is not UTF-8 as base64.
static QByteArray bytes(const QJsonValue &v)
{
    const QJsonObject o = v.toObject();
    return o.contains(QLatin1String("text")) ? o[QLatin1String("text")].toString().toUtf8() : QByteArray::fromBase64(o[QLatin1String("bytes")].toString().toLatin1());
}
// The matches of one line come at its end, one object for each. A long line can
// have millions of them. This keeps the first ones and ends the JSON after them.
// In JSON, a quote in a text has a "\" before it, so these keys are never text.
static QByteArray firstMatches(const QByteArray &json)
{
    static constexpr int Most = 1000;
    qsizetype at = json.indexOf("\"submatches\":[");
    for (int i = 0; i < Most && at >= 0; ++i)
        at = json.indexOf("\"end\":", at + 1);
    const qsizetype end = at < 0 ? -1 : json.indexOf('}', at);
    return end < 0 ? json : json.first(end + 1) + "]}}";
}
void Reader::run(const std::atomic<bool> &stop, const std::function<void(QList<TextMatch> &)> &give)
{
    static constexpr qsizetype Longest = 32 * 1024 * 1024;
    QByteArray block(64 * 1024, Qt::Uninitialized); // as much as a pipe holds
    while (!stop && m_count < m_query.lines) {
        const ssize_t n = read(m_pipe, block.data(), size_t(block.size()));
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            break;
        for (qsizetype at = 0; at < n && !stop && m_count < m_query.lines;) {
            // We look for the end only in the new part. A line can come in many parts.
            const void *end = std::memchr(block.constData() + at, '\n', size_t(n - at));
            const qsizetype next = end ? static_cast<const char *>(end) - block.constData() + 1 : n;
            if (!m_skip)
                m_part.append(block.constData() + at, next - at);
            at = next;
            if (!m_skip && (end || m_part.size() > Longest)) {
                take(firstMatches(std::exchange(m_part, {})));
                m_skip = true;
                if (m_out.size() >= Ripgrep::MostReady)
                    give(m_out);
            }
            if (end)
                m_skip = false;
        }
        if (!m_out.isEmpty())
            give(m_out);
    }
}
// The file ".hidden" of a folder hides names, and ripgrep does not know it. The
// folder view and the search for names obey it.
bool Reader::isHidden(const QString &path)
{
    const QString top = m_query.folder.toLocalFile();
    for (QString p = path; p.size() > top.size();) {
        const qsizetype cut = p.lastIndexOf(QLatin1Char('/'));
        const QString folder = p.left(cut);
        auto it = m_hidden.constFind(folder);
        if (it == m_hidden.constEnd())
            it = m_hidden.insert(folder, Guard::hiddenNames(folder));
        if (it->contains(p.mid(cut + 1)))
            return true;
        p = folder;
    }
    return false;
}
void Reader::take(const QByteArray &json)
{
    const QJsonObject o = QJsonDocument::fromJson(json).object();
    if (o[QLatin1String("type")].toString() != QLatin1String("match"))
        return;
    const QJsonObject d = o[QLatin1String("data")].toObject();
    const QString path = QFile::decodeName(bytes(d[QLatin1String("path")]));
    const QUrl url = QUrl::fromLocalFile(path);
    if (m_file.url != url) { // ripgrep gives all lines of a file together
        m_file = infoOf(KFileItem(url));
        m_fileIsHidden = !m_query.hidden && isHidden(path);
    }
    if (m_fileIsHidden)
        return;
    const QByteArray line = bytes(d[QLatin1String("lines")]);
    const QJsonArray subs = d[QLatin1String("submatches")].toArray();
    // ripgrep counts bytes, and we count characters. Each step starts at the last one.
    int byte = 0, character = 0;
    auto charAt = [&](const QJsonValue &v) {
        const int to = qBound(byte, v.toInt(), int(line.size()));
        character += int(QString::fromUtf8(line.constData() + byte, to - byte).size());
        byte = to;
        return character;
    };
    TextMatch m;
    m.file = m_file;
    m.line = d[QLatin1String("line_number")].toInt();
    // Remove the indent. If the match is far to the right, start near it.
    const int first = subs.isEmpty() ? 0 : charAt(subs[0].toObject()[QLatin1String("start")]);
    const QString all = QString::fromUtf8(line);
    int from = 0;
    while (from < first && all[from].isSpace())
        ++from;
    if (first - from > m_query.width / 2)
        from = first - m_query.width / 4;
    m.text = all.mid(from, m_query.width).trimmed().replace(QLatin1Char('\t'), QLatin1Char(' '));
    for (const QJsonValue &s : subs) {
        const int a = charAt(s.toObject()[QLatin1String("start")]) - from, b = charAt(s.toObject()[QLatin1String("end")]) - from;
        if (a >= m.text.size())
            break; // the others are not in the text that shows
        if (a >= 0 && b <= m.text.size())
            m.at.append({a, b - a});
    }
    m_out.append(m);
    ++m_count;
}
