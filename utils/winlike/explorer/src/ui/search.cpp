#include "search.h"
#include <QRegularExpression>
#include <QTimerEvent>
#include <algorithm>

Search::Search(Files *files, QObject *parent)
    : QObject(parent)
    , m_files(files)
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

QList<std::pair<int, int>> Search::marks(const QString &name, const QString &text)
{
    QList<std::pair<int, int>> all, out;
    if (text.contains(QLatin1Char('*')) || text.contains(QLatin1Char('?')))
        return out;
    for (const QString &w : text.split(QLatin1Char(' '), Qt::SkipEmptyParts))
        for (qsizetype at = 0; (at = name.indexOf(w, at, Qt::CaseInsensitive)) >= 0; at += w.size())
            all.append({int(at), int(w.size())});
    std::sort(all.begin(), all.end());
    for (const auto &[at, n] : all) { // two words can cover each other
        if (!out.isEmpty() && at <= out.last().first + out.last().second)
            out.last().second = qMax(out.last().second, at + n - out.last().first);
        else
            out.append({at, n});
    }
    return out;
}

void Search::start(const QUrl &folder, const QString &text, bool hidden)
{
    stop();
    m_folder = folder;
    m_what = text;
    m_hidden = hidden;
    m_full = false;
    m_nameCount = m_matchCount = 0;
    m_given.invalidate();
    m_todo.enqueue(folder); // stop() emptied it
    m_names = true;
    m_text = m_files->canSearchText(folder);
    if (m_text) {
        TextQuery q{.folder = folder, .text = text, .hidden = hidden, .lines = MaxMatches, .width = MaxText};
        m_textTask = m_files->searchText(q, this);
        connect(m_textTask, &Task::lines, this, [this](const QList<TextMatch> &lines) {
            m_matchCount += int(lines.size());
            m_full = m_full || m_matchCount >= MaxMatches;
            m_lines.append(lines);
            if (!m_given.isValid() || m_given.elapsed() >= Together)
                giveLines();
            else if (!m_timer.isActive())
                m_timer.start(Together - int(m_given.elapsed()), this);
        });
        connect(m_textTask, &Task::done, this, [this] {
            giveLines();
            endText();
        });
    }
    listMore();
    Q_EMIT stateChanged();
}
void Search::stop()
{
    const bool was = isRunning();
    m_names = false;
    m_todo.clear();
    for (Task *t : std::exchange(m_lists, {}))
        t->cancel();
    endText();
    if (was)
        Q_EMIT stateChanged();
}
void Search::timerEvent(QTimerEvent *e)
{
    if (e->timerId() == m_timer.timerId())
        giveLines();
}
void Search::giveLines()
{
    m_timer.stop();
    if (m_lines.isEmpty())
        return;
    Q_EMIT textFound(std::exchange(m_lines, {}));
    m_given.start();
}
void Search::endText()
{
    m_timer.stop();
    m_lines.clear();
    if (m_textTask)
        m_textTask->cancel();
    m_textTask = nullptr;
    if (std::exchange(m_text, false))
        Q_EMIT stateChanged();
}

void Search::listMore()
{
    const int most = m_files->isRemote(m_folder) ? 2 : 4; // be easy on a network
    while (m_names && m_lists.size() < most && !m_todo.isEmpty()) {
        const QUrl dir = m_todo.dequeue();
        Task *task = m_files->list(dir, m_hidden, this);
        m_lists.append(task);
        connect(task, &Task::found, this, [this](const QList<FileInfo> &files) {
            QList<FileInfo> out;
            for (const FileInfo &f : files) {
                // A link to a folder can make a loop, so we do not go in.
                if (f.folder && !f.link && m_files->canSearchIn(f)) {
                    if (m_todo.size() < maxWaiting)
                        m_todo.enqueue(f.url);
                    else
                        m_full = true;
                }
                if (m_nameCount < MaxNames && matches(f.name, m_what)) {
                    out.append(f);
                    ++m_nameCount;
                }
            }
            if (!out.isEmpty())
                Q_EMIT namesFound(out);
        });
        connect(task, &Task::done, this, [this, dir, task](Task::End end, const QString &error) {
            m_lists.removeOne(task);
            // A subfolder that the user cannot read is normal. The first is not.
            if (end == Task::End::Failed && dir == m_folder)
                Q_EMIT failed(error);
            if (m_nameCount >= MaxNames) {
                m_full = true;
                m_todo.clear();
            }
            listMore();
        });
    }
    if (m_names && m_lists.isEmpty() && m_todo.isEmpty()) {
        m_names = false;
        if (!m_text)
            Q_EMIT stateChanged();
    }
}
