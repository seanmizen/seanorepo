// Thumbnails, from KIO::PreviewJob, as in Dolphin. KIO starts a program for the
// work, and keeps the pictures in ~/.cache/thumbnails, which all programs share.
//
// PreviewJob itself looks at each file and reads the kept pictures. On the main
// thread, a slow disk stopped the window for 7 s. Thus it has its own thread, as
// Solid has in disks.h.
#pragma once
#include <QImage>
#include <QObject>
#include <QUrl>
#include <functional>
#include <memory>
class QThread;

class Thumbnails : public QObject
{
    Q_OBJECT
public:
    explicit Thumbnails(QObject *parent);
    ~Thumbnails() override;
    int ask(const QList<QUrl> &files, int pixels, bool network); // the number of the answer
    void cancel(int number);

Q_SIGNALS:
    void picture(int number, const QUrl &file, const QImage &picture);
    void ended(int number);

private:
    class Worker;
    struct Link; // what the thread and this object share
    void run(std::function<void(Worker *)> work);
    int m_next = 0;
    std::shared_ptr<Link> m_link;
    static constexpr int LastWait = 2000; // ms, only for a disk that does not answer
    QThread *m_thread = nullptr;
};
