// One piece of work that ends later.
//
// The task is a child of its owner, the object that asked. These rules hold for
// each implementation:
// - No signal comes before the call that made the task returns.
// - done() comes one time, as the last signal. Then the task deletes itself.
// - After cancel(), or after the end of the owner, no signal comes.
// - The end of the owner stops work that only reads. It does not stop a change
//   to files, because half a copy is worse than a full one. cancel() stops
//   each of the two.
#pragma once
#include "fileinfo.h"
#include <QImage>
#include <QObject>

class Task : public QObject
{
    Q_OBJECT
public:
    enum class End { Good, Failed, Cancelled }; // Cancelled: by the user, in a dialog of the system
    Q_ENUM(End)
    using QObject::QObject;
    void cancel();

Q_SIGNALS:
    void found(const QList<FileInfo> &files); // in parts
    void lines(const QList<TextMatch> &lines);
    void picture(const QUrl &file, const QImage &picture); // a thumbnail
    void done(Task::End end, const QString &error); // the error is for the user

protected:
    virtual void stop() = 0; // ends the work
    void finish(End end, const QString &error = {});

private:
    bool m_ended = false;
};
