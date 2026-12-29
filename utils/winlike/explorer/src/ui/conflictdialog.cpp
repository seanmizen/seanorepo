#include "conflictdialog.h"
#include "filetable.h"
#include <QCheckBox>
#include <QCommandLinkButton>
#include <QLabel>
#include <QLocale>
#include <QVBoxLayout>

static QString about(const QString &which, quint64 size, const QDateTime &time)
{
    const QString date = time.isValid() ? QLocale().toString(time.toLocalTime(), QStringLiteral("dd/MM/yyyy HH:mm")) : QString();
    return date.isEmpty() ? QStringLiteral("%1: %2").arg(which, sizeText(size)) : QStringLiteral("%1: %2, %3").arg(which, date, sizeText(size));
}
ConflictDialog::ConflictDialog(const NameConflict &c, QWidget *parent, std::function<void(ConflictAnswer)> answer)
    : QDialog(parent)
    , m_answer(std::move(answer))
    , m_all(new QCheckBox(QStringLiteral("&Do this for all conflicts"), this))
{
    setWindowTitle(QStringLiteral("Replace or Skip Files"));
    setAttribute(Qt::WA_DeleteOnClose);
    auto *box = new QVBoxLayout(this);
    box->setContentsMargins(26, 18, 26, 18);
    auto text = [&](const QString &t, int bigger = 0) {
        auto *l = new QLabel(t, this);
        l->setTextFormat(Qt::PlainText); // a name can look like HTML
        l->setWordWrap(true);
        QFont f = l->font();
        f.setPixelSize(QFontInfo(f).pixelSize() + bigger);
        l->setFont(f);
        box->addWidget(l);
    };
    text(QStringLiteral("From %1 to %2").arg(c.from, c.to));
    text(QStringLiteral("The destination already has a file named \"%1\"").arg(c.name), 3);
    const bool newer = c.newTime.isValid() && c.oldTime.isValid() && c.newTime > c.oldTime, older = c.newTime.isValid() && c.oldTime.isValid() && c.newTime < c.oldTime;
    auto add = [&](ConflictAnswer::What what, const char *title, const QString &more) {
        auto *b = new QCommandLinkButton(QString::fromLatin1(title), more, this);
        b->setIcon({});
        b->setAutoDefault(true);
        connect(b, &QAbstractButton::clicked, this, [this, what] { give(what); });
        box->addWidget(b);
        m_buttons.append(b);
    };
    add(ConflictAnswer::Replace, "&Replace the file in the destination", about(newer ? QStringLiteral("New file (newer)") : older ? QStringLiteral("New file (older)") : QStringLiteral("New file"), c.newSize, c.newTime));
    add(ConflictAnswer::Skip, "&Skip this file", about(QStringLiteral("File in the destination"), c.oldSize, c.oldTime));
    add(ConflictAnswer::KeepBoth, "&Keep both files", QStringLiteral("The new file gets a number in its name"));
    m_all->setVisible(c.more);
    box->addWidget(m_all);
    m_buttons.first()->setFocus(); // as in Windows
    setMinimumWidth(463);
}
ConflictDialog::~ConflictDialog() { give(ConflictAnswer::Cancel); }
QAbstractButton *ConflictDialog::button(ConflictAnswer::What what) const { return m_buttons.value(what - 1); }
void ConflictDialog::give(ConflictAnswer::What what)
{
    if (const auto answer = std::exchange(m_answer, nullptr)) {
        answer({what, m_all->isChecked()});
        if (what != ConflictAnswer::Cancel)
            close();
    }
}
