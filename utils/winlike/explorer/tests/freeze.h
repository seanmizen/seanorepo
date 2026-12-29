// Finds work that stops the window.
//
// The main thread draws the window and gets each key and click. When it works
// or waits for longer than 100 ms, the user sees that. ANSWERS does an action,
// waits for its end, and fails if the event loop had a longer stop:
//
//   ANSWERS("sort by date", list->sortByColumn(1, Qt::AscendingOrder), true);
//
// - The time in which the computer gave the processor to other programs does
//   not count (the second number of schedstat), so a busy computer is no error.
// - The sanitizers make a program two to four times slower. Thus the limit is
//   five times higher there. The normal build has the true limit.
#pragma once
#include <QElapsedTimer>
#include <QFile>
#include <QTest>
#include <QTimer>
#include <functional>

class Freeze
{
public:
#ifdef __SANITIZE_ADDRESS__
    static constexpr int Factor = 5;
#else
    static constexpr int Factor = 1;
#endif
    // A slow virtual machine can say so: WINLIKE_SLOW=4 makes the limit four times higher.
    static int limit() { return 100 * Factor * qMax(1, qEnvironmentVariableIntValue("WINLIKE_SLOW")); } // ms

    // The longest stop in ms, or -1 if the action did not end.
    static qint64 longest(const std::function<void()> &act, const std::function<bool()> &done, int patience = 20000)
    {
        QElapsedTimer all, turn;
        qint64 most = 0, waited = away();
        const auto tick = [&] {
            const qint64 now = away();
            most = qMax(most, turn.restart() - (now - waited) / 1000000);
            waited = now;
        };
        QTimer timer; // keeps the loop awake
        timer.start(2);
        all.start();
        turn.start();
        act();
        tick();
        // Two turns after the end, for the paint.
        for (int after = 0; after < 2; after += done()) {
            if (all.elapsed() > patience)
                return -1;
            QCoreApplication::processEvents(QEventLoop::WaitForMoreEvents);
            tick();
        }
        return most;
    }
    static QString check(const char *action, const std::function<void()> &act, const std::function<bool()> &done)
    {
        const qint64 ms = longest(act, done);
        qInfo("%s: %lld ms", action, ms);
        if (ms < 0)
            return QStringLiteral("%1: it did not end").arg(QLatin1String(action));
        return ms <= limit() ? QString() : QStringLiteral("%1: the window did not answer for %2 ms. The limit is %3 ms").arg(QLatin1String(action)).arg(ms).arg(limit());
    }

private:
    static qint64 away() // ns that this thread was ready, but did not run
    {
        QFile f(QStringLiteral("/proc/thread-self/schedstat"));
        return f.open(QIODevice::ReadOnly) ? f.readAll().split(' ').value(1).toLongLong() : 0;
    }
};

#define ANSWERS(action, act, done) \
    do { \
        const QString why = Freeze::check(action, [&] { act; }, [&]() -> bool { return done; }); \
        QVERIFY2(why.isEmpty(), qPrintable(why)); \
    } while (false)
