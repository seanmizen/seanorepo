#include "search.h"
#include <KFileSystemType>
#include <KIO/ListJob>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QRegularExpression>
#include <QStandardPaths>

// These hold no files of the user, and some have no end.
static const QStringList System{QStringLiteral("/proc"), QStringLiteral("/sys"), QStringLiteral("/dev"), QStringLiteral("/run")};

Search::Search(QObject *parent)
    : QObject(parent)
{
}
Search::~Search() { stop(); }

bool Search::matches(const QString &name, const QString &text)
{
    if (text.contains(QLatin1Char('*')) || text.contains(QLatin1Char('?')))
        return QRegularExpression::fromWildcard(text.trimmed(), Qt::CaseInsensitive, QRegularExpression::NonPathWildcardConversion).match(name).hasMatch();
    const QStringList words = text.split(QLatin1Char(' '), Qt::SkipEmptyParts);
    return !words.isEmpty() && std::all_of(words.begin(), words.end(), [&](const QString &w) { return name.contains(w, Qt::CaseInsensitive); });
}
static QString ripgrep() { return QStandardPaths::findExecutable(QStringLiteral("rg")); }
bool Search::canSearchText(const QUrl &folder)
{
    if (!folder.isLocalFile() || ripgrep().isEmpty())
        return false;
    const auto fs = KFileSystemType::fileSystemType(folder.toLocalFile()); // a network share can be mounted as a folder
    return fs != KFileSystemType::Nfs && fs != KFileSystemType::Smb;
}

void Search::start(const QUrl &folder, const QString &text, bool hidden)
{
    stop();
    m_folder = folder;
    m_what = text;
    m_hidden = hidden;
    m_full = false;
    m_nameCount = m_matchCount = 0;
    m_todo.enqueue(folder); // stop() emptied it
    m_names = true;
    m_text = canSearchText(folder);
    if (m_text) {
        m_rg = new QProcess(this);
        // Fixed text, not a pattern. "--" ends the options, so the text can
        // start with "-". No shell reads it.
        QStringList args{QStringLiteral("--no-config"), QStringLiteral("--json"), QStringLiteral("--fixed-strings"), QStringLiteral("--smart-case"),
                         QStringLiteral("--no-messages"), QStringLiteral("--no-ignore"), QStringLiteral("--max-filesize=10M"), QStringLiteral("--max-count=100")};
        if (hidden)
            args << QStringLiteral("--hidden");
        if (folder.path() == QLatin1String("/"))
            for (const QString &s : System)
                args << QStringLiteral("--glob=!") + s;
        args << QStringLiteral("--") << text << folder.toLocalFile();
        m_rg->setStandardInputFile(QProcess::nullDevice());
        m_rg->setStandardErrorFile(QProcess::nullDevice());
        connect(m_rg, &QProcess::readyReadStandardOutput, this, &Search::readText);
        connect(m_rg, &QProcess::finished, this, [this] { readText(); endText(); });
        connect(m_rg, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
            if (e == QProcess::FailedToStart)
                endText();
        });
        m_rg->setWorkingDirectory(QStringLiteral("/"));
        m_rg->start(ripgrep(), args, QIODevice::ReadOnly);
    }
    listMore();
    Q_EMIT stateChanged();
}
void Search::stop()
{
    const bool was = isRunning();
    m_names = false;
    m_todo.clear();
    for (KJob *job : std::exchange(m_jobs, {})) {
        job->disconnect(this);
        job->kill(KJob::Quietly);
    }
    endText();
    if (was)
        Q_EMIT stateChanged();
}
void Search::endText()
{
    if (m_rg) {
        QProcess *p = m_rg;
        m_rg = nullptr;
        p->disconnect(this);
        if (p->state() == QProcess::NotRunning) {
            p->deleteLater();
        } else {
            connect(p, &QProcess::finished, p, &QObject::deleteLater);
            p->kill();
        }
    }
    if (std::exchange(m_text, false) && !m_names)
        Q_EMIT stateChanged();
}

void Search::listMore()
{
    const int most = m_folder.isLocalFile() ? 4 : 2; // be easy on a network
    while (m_names && m_jobs.size() < most && !m_todo.isEmpty()) {
        const QUrl dir = m_todo.dequeue();
        auto *job = KIO::listDir(dir, KIO::HideProgressInfo, m_hidden ? KIO::ListJob::ListFlag::IncludeHidden : KIO::ListJob::ListFlags{});
        job->setUiDelegate(nullptr);
        m_jobs.append(job);
        connect(job, &KIO::ListJob::entries, this, [this, dir](KIO::Job *, const KIO::UDSEntryList &list) {
            KFileItemList found;
            for (const KIO::UDSEntry &e : list) {
                const QString name = e.stringValue(KIO::UDSEntry::UDS_NAME);
                if (name == QLatin1String(".") || name == QLatin1String(".."))
                    continue;
                const KFileItem item(e, dir, true, true);
                // A link to a folder can make a loop, so we do not go in.
                if (item.isDir() && !item.isLink() && !(dir.isLocalFile() && System.contains(item.url().path())))
                    m_todo.enqueue(item.url());
                if (m_nameCount < MaxNames && matches(name, m_what)) {
                    found.append(item);
                    ++m_nameCount;
                }
            }
            if (!found.isEmpty())
                Q_EMIT namesFound(found);
        });
        connect(job, &KJob::result, this, [this, dir](KJob *j) {
            m_jobs.removeOne(j);
            // A subfolder that the user cannot read is normal. The first is not.
            if (j->error() && dir == m_folder)
                Q_EMIT failed(j->errorString());
            if (m_nameCount >= MaxNames) {
                m_full = true;
                m_todo.clear();
            }
            listMore();
        });
    }
    if (m_names && m_jobs.isEmpty() && m_todo.isEmpty()) {
        m_names = false;
        if (!m_text)
            Q_EMIT stateChanged();
    }
}

// ripgrep gives text that is not UTF-8 as base64.
static QByteArray bytes(const QJsonValue &v)
{
    const QJsonObject o = v.toObject();
    return o.contains(QLatin1String("text")) ? o[QLatin1String("text")].toString().toUtf8() : QByteArray::fromBase64(o[QLatin1String("bytes")].toString().toLatin1());
}
void Search::readText()
{
    QList<TextMatch> out;
    while (m_rg && m_rg->canReadLine() && m_matchCount < MaxMatches) {
        const QJsonObject o = QJsonDocument::fromJson(m_rg->readLine()).object();
        if (o[QLatin1String("type")].toString() != QLatin1String("match"))
            continue;
        const QJsonObject d = o[QLatin1String("data")].toObject();
        const QByteArray line = bytes(d[QLatin1String("lines")]);
        const QJsonArray subs = d[QLatin1String("submatches")].toArray();
        TextMatch m;
        m.file = QUrl::fromLocalFile(QFile::decodeName(bytes(d[QLatin1String("path")])));
        m.line = d[QLatin1String("line_number")].toInt();
        // Remove the indent. If the match is far to the right, start near it.
        const int first = subs.isEmpty() ? 0 : int(QString::fromUtf8(line.first(subs[0].toObject()[QLatin1String("start")].toInt())).size());
        const QString all = QString::fromUtf8(line);
        int from = 0;
        while (from < first && all[from].isSpace())
            ++from;
        const bool cut = first - from > MaxText / 2;
        if (cut)
            from = first - MaxText / 4;
        m.text = all.mid(from, MaxText).trimmed().replace(QLatin1Char('\t'), QLatin1Char(' '));
        for (const QJsonValue &s : subs) {
            const int a = int(QString::fromUtf8(line.first(s.toObject()[QLatin1String("start")].toInt())).size()) - from;
            const int b = int(QString::fromUtf8(line.first(s.toObject()[QLatin1String("end")].toInt())).size()) - from;
            if (a >= 0 && b <= m.text.size())
                m.at.append({a, b - a});
        }
        out.append(m);
        ++m_matchCount;
    }
    if (!out.isEmpty())
        Q_EMIT textFound(out);
    if (m_matchCount >= MaxMatches && m_rg) {
        m_full = true;
        endText();
    }
}
