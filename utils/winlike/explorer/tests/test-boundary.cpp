// The rule in .claude/rules/winlike.md: src/ui and src/files know no KDE, no
// files and no paths. Never weaken this test to make a change pass.
#include <QDirIterator>
#include <QFile>
#include <QRegularExpression>
#include <QTest>

namespace {
struct Text {
    QString code;        // without comments, and with "" for each string
    QStringList strings; // the contents, as they are in the source
};
// Comments can name anything, because they explain. Strings cannot.
Text split(const QString &s)
{
    static const QRegularExpression include(QStringLiteral("^\\s*#\\s*include\\s*$"));
    Text out;
    const qsizetype n = s.size();
    for (qsizetype i = 0; i < n;) {
        const QChar c = s[i];
        if (s.mid(i, 2) == u"//") {
            i = s.indexOf(u'\n', i);
            if (i < 0)
                break;
        } else if (s.mid(i, 2) == u"/*") {
            const qsizetype end = s.indexOf(QStringLiteral("*/"), i + 2);
            out.code += u' ';
            i = end < 0 ? n : end + 2;
        } else if (c == u'"' && i > 0 && s[i - 1] == u'R') { // R"mark( ... )mark"
            const qsizetype open = s.indexOf(u'(', i);
            const QString close = u')' + s.mid(i + 1, open - i - 1) + u'"';
            const qsizetype end = s.indexOf(close, open);
            out.strings += s.mid(open + 1, end - open - 1);
            out.code += QStringLiteral("\"\"");
            i = end < 0 ? n : end + close.size();
        } else if (c == u'"' || (c == u'\'' && !(i > 0 && s[i - 1].isDigit()))) { // not 10'000
            qsizetype end = i + 1;
            while (end < n && s[end] != c)
                end += s[end] == u'\\' ? 2 : 1;
            if (include.match(out.code.section(u'\n', -1)).hasMatch()) {
                out.code += s.mid(i, end + 1 - i); // the name of a header is no string
            } else {
                out.strings += s.mid(i + 1, end - i - 1);
                out.code += QStringLiteral("\"\"");
            }
            i = end + 1;
        } else {
            out.code += c;
            ++i;
        }
    }
    return out;
}

QStringList faults(const QString &source, const QStringList &ownHeaders)
{
    static const QString FileClasses = QStringLiteral(
        "QFile|QFileDevice|QSaveFile|QDir|QDirIterator|QDirListing|QFileInfo|QFileInfoList|QStorageInfo|QStandardPaths|QProcess|QTemporaryFile|QTemporaryDir|"
        "QLockFile|QFileSystemWatcher|QFileSystemModel|QFileDialog|QFileIconProvider|QAbstractFileIconProvider|QDesktopServices|QMimeDatabase|QMimeData|"
        "QMimeType|QLibrary|QPluginLoader|QDBus\\w*");
    static const QString Standard = QStringLiteral("algorithm|array|cmath|cstdint|functional|limits|map|memory|numeric|optional|set|string|tuple|utility|variant|vector");
    struct Rule { const char *name; QRegularExpression pattern; };
    static const QList<Rule> code{
        {"KDE class", QRegularExpression(QStringLiteral("\\b(K[A-Z]\\w+|Kde\\w*|Solid|Plasma\\w*)\\b"))},
        {"file class", QRegularExpression(QStringLiteral("\\b(%1)\\b").arg(FileClasses))},
        {"file function", QRegularExpression(QStringLiteral("\\b(f?open(?=\\s*\\(\\s*\"\")|fopen|popen|(?<!QLocale::)system|getenv|qgetenv|qputenv|qEnvironmentVariable\\w*|[io]?fstream|std::filesystem|statx?(?=\\s*\\())\\b"))},
        {"path of a URL", QRegularExpression(QStringLiteral("\\b(fromLocalFile|toLocalFile|isLocalFile|fromUserInput|setPath|setUrls|hasUrls)\\b|(\\.|->)path\\s*\\(\\s*\\)"))},
        {"platform", QRegularExpression(QStringLiteral("\\b(Q_OS_\\w+|_WIN32|WIN32|__linux__|__unix__|__APPLE__)\\b"))},
    };
    static const QRegularExpression path(QStringLiteral(
        "^/|^~($|/)|^[A-Za-z]:($|/|\\\\)|^\\\\\\\\($|\\\\)|^%[A-Za-z]+%|/(home|mnt|media|run|proc|etc|usr)\\b|\\b(smb|nfs|sftp|file):|://"));
    static const QRegularExpression include(QStringLiteral("^\\s*#\\s*include\\s*([<\"])([^>\"]+)[>\"]"), QRegularExpression::MultilineOption);
    static const QRegularExpression goodSystem(QStringLiteral("^(Q[A-Z]\\w*|%1)$").arg(Standard));
    static const QRegularExpression badSystem(QStringLiteral("^(%1)$").arg(FileClasses));

    const Text t = split(source);
    QStringList out;
    for (auto it = include.globalMatch(t.code); it.hasNext();) {
        const auto m = it.next();
        const QString name = m.captured(2);
        const bool good = m.captured(1) == u"<" ? goodSystem.match(name).hasMatch() && !badSystem.match(name).hasMatch() : ownHeaders.contains(name) || name.endsWith(QStringLiteral(".moc"));
        if (!good)
            out << QStringLiteral("include: ") + name;
    }
    QString rest = t.code;
    rest.remove(include);
    for (const Rule &r : code)
        for (auto it = r.pattern.globalMatch(rest); it.hasNext();)
            out << QString::fromLatin1(r.name) + QStringLiteral(": ") + it.next().captured();
    for (const QString &s : t.strings)
        if (path.match(s).hasMatch())
            out << QStringLiteral("path: ") + s;
    return out;
}
QString read(const QString &path)
{
    QFile f(path);
    return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString();
}
}

class TestBoundary : public QObject
{
    Q_OBJECT
    const QString m_src = QStringLiteral(SOURCES);

private Q_SLOTS:
    // First, that the test itself finds each kind.
    void finds_data()
    {
        QTest::addColumn<QString>("source");
        QTest::addColumn<QString>("fault"); // empty: the source is good
        auto row = [](const char *name, const char *source, const char *fault) { QTest::newRow(name) << QString::fromUtf8(source) << QString::fromLatin1(fault); };
        row("KDE header", "#include <KDirModel>", "include: KDirModel");
        row("KDE header with a directory", "#include <KIO/ListJob>", "include: KIO/ListJob");
        row("KDE header, full path", "#include <KF6/KIOCore/kfileitem.h>", "include: KF6/KIOCore/kfileitem.h");
        row("KDE header in quotes", "#include \"kfileitem.h\"", "include: kfileitem.h");
        row("header of the implementation", "#include \"kdefiles.h\"", "include: kdefiles.h");
        row("header, relative", "#include \"../kde/kdefiles.h\"", "include: ../kde/kdefiles.h");
        row("header with spaces", "  #  include   <QDir>", "include: QDir");
        row("file header", "#include <QStandardPaths>", "include: QStandardPaths");
        row("module header", "#include <QtCore/QFile>", "include: QtCore/QFile");
        row("system header", "#include <unistd.h>", "include: unistd.h");
        row("standard files", "#include <filesystem>", "include: filesystem");
        row("KDE class", "void f(const KFileItem &i);", "KDE class: KFileItem");
        row("KDE namespace", "auto *j = KIO::listDir(u);", "KDE class: KIO");
        row("implementation", "KdeFiles f;", "KDE class: KdeFiles");
        row("file class", "QFile f(name);", "file class: QFile");
        row("file class, static", "return QDir::homePath();", "file class: QDir");
        row("process", "auto *p = new QProcess(this);", "file class: QProcess");
        row("dialog", "QFileDialog::getOpenFileName();", "file class: QFileDialog");
        row("environment", "qEnvironmentVariable(\"HOME\")", "file function: qEnvironmentVariable");
        row("C function", "fopen(name, mode);", "file function: fopen");
        row("shell", "std::system(command);", "file function: system");
        row("local file", "if (url.isLocalFile())", "path of a URL: isLocalFile");
        row("path of a URL", "x = url.path() + name;", "path of a URL: .path()");
        row("new path", "url.setPath(p);", "path of a URL: setPath");
        row("clipboard", "d->hasUrls()", "path of a URL: hasUrls");
        row("platform", "#ifdef Q_OS_WIN", "platform: Q_OS_WIN");
        row("path", "x = \"/home/ann\";", "path: /home/ann");
        row("path in a macro", "x = QStringLiteral(\"/mnt/\");", "path: /mnt/");
        row("path in a raw string", "x = R\"(/media/x)\"; y = R\"m(~/)m\";", "path: ~/");
        row("path in the middle", "x = \"see /mnt/d\";", "path: see /mnt/d");
        row("leading slash", "t.startsWith('/')", "path: /");
        row("leading slash, wide", "t.startsWith(u'/')", "path: /");
        row("leading slash, string", "t.startsWith(\"/\")", "path: /");
        row("home", "t.startsWith(\"~/\")", "path: ~/");
        row("drive", "x = \"C:\\\\Users\";", "path: C:\\\\Users");
        row("backslash", "p.split('\\\\')", "path: \\\\");
        row("share", "t.startsWith(\"smb://\")", "path: smb://");
        row("scheme", "t.contains(\"://\")", "path: ://");
        row("after a comment", "/* x */ QDir d; // y", "file class: QDir");
        row("after a string with //", "f(\"a // b\"); QDir d;", "file class: QDir");
        row("after a quote in a string", "f(\"a\\\"\"); QDir d;", "file class: QDir");
        row("after a digit separator", "int i = 10'000; QDir d; char c = 'x';", "file class: QDir");
        // Good sources.
        row("comment", "// KIO and QDir read /home, as \"/mnt\" does", "");
        row("long comment", "/* KFileItem\n * \"/home\" */ int i;", "");
        row("Qt and our headers", "#include \"files.h\"\n#include <QUrl>\n#include <algorithm>", "");
        row("dates and sizes", "f(\"dd/MM/yyyy\", \"%L1 KB\", \"a and/or b\");", "");
        row("key names", "case Qt::Key_K: Qt::Key_Return;", "");
        row("language of the system", "QLocale::system().name()", "");
        row("our names", "FileInfo f; Files *files; files->open(f, this); QPainterPath path; p.drawPath(path);", "");
    }
    void finds()
    {
        QFETCH(QString, source);
        QFETCH(QString, fault);
        const QStringList all = faults(source, {QStringLiteral("files.h")});
        if (fault.isEmpty())
            QCOMPARE(all, QStringList());
        else
            QVERIFY2(all.join(u'\n').contains(fault), qPrintable(QStringLiteral("found: ") + all.join(u'|')));
    }

    void sourcesObeyTheRule()
    {
        QStringList files, headers, bad;
        for (const char *d : {"/ui", "/files"})
            for (QDirIterator it(m_src + QLatin1String(d), QDir::Files, QDirIterator::Subdirectories); it.hasNext();) {
                files << it.next();
                headers << it.fileName();
            }
        QVERIFY2(files.size() >= 25, "The test did not find the sources.");
        for (const QString &f : files) {
            const QString text = read(f);
            QVERIFY2(!text.isEmpty(), qPrintable(f));
            for (const QString &x : faults(text, headers))
                bad << f.mid(m_src.size() + 1) + QStringLiteral(": ") + x;
            // src/files does not use src/ui.
            if (f.startsWith(m_src + QStringLiteral("/files")))
                for (const QString &h : headers)
                    if (QFile::exists(m_src + QStringLiteral("/ui/") + h) && text.contains(QStringLiteral("#include \"%1\"").arg(h)))
                        bad << f + QStringLiteral(" uses the user interface: ") + h;
        }
        QVERIFY2(bad.isEmpty(), qPrintable(u'\n' + bad.join(u'\n')));
    }
    // A file in another place would escape the rule.
    void noOtherPlaces()
    {
        QStringList all = QDir(m_src).entryList(QDir::AllEntries | QDir::NoDotAndDotDot, QDir::Name);
        QCOMPARE(all, QStringList({QStringLiteral("files"), QStringLiteral("kde"), QStringLiteral("main.cpp"), QStringLiteral("ui")}));
    }
    void targetsLinkQtOnly()
    {
        const QString cmake = read(m_src + QStringLiteral("/../CMakeLists.txt"));
        static const QRegularExpression link(QStringLiteral("target_link_libraries\\(\\s*(explorer-ui|explorer-files|test-memory)\\s([^)]*)\\)"));
        int n = 0;
        for (auto it = link.globalMatch(cmake); it.hasNext(); ++n) {
            const QStringList words = it.next().captured(2).split(QRegularExpression(QStringLiteral("\\s+")), Qt::SkipEmptyParts);
            for (const QString &w : words)
                QVERIFY2(w == u"PUBLIC" || w == u"PRIVATE" || w == u"explorer-files" || w == u"explorer-ui" || w.startsWith(QStringLiteral("Qt6::")), qPrintable(w));
        }
        QCOMPARE(n, 3);
    }
};
QTEST_APPLESS_MAIN(TestBoundary)
#include "test-boundary.moc"
