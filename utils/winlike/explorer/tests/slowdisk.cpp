#include "slowdisk.h"
#include <QMutex>
#include <QList>
#include <cstdarg>
#include <dlfcn.h>
#include <pthread.h>
#include <utility>
#include <unistd.h>

namespace {
struct State {
    QMutex lock;
    QList<std::pair<QByteArray, int>> folders;
    QList<std::pair<QByteArray, QByteArray>> files;
    QByteArrayList calls;
    int turn = 0; // fast() starts a new one
};
State &state()
{
    static State *s = new State; // a thread can wait here when the program ends
    return *s;
}
thread_local bool inside = false;

const char *visit(const char *call, const char *path, QByteArray &other)
{
    if (!path || path[0] != '/' || inside)
        return path;
    inside = true;
    int ms = 0, turn = 0;
    {
        QMutexLocker l(&state().lock);
        for (const auto &[from, to] : std::as_const(state().files))
            if (from == path)
                other = to;
        for (const auto &[folder, wait] : std::as_const(state().folders))
            if (const QByteArray p(path); p == folder || p.startsWith(folder + '/'))
                ms = wait;
        turn = state().turn;
        if (ms && getpid() == gettid())
            state().calls.append(QByteArray(call) + ' ' + path);
    }
    for (int waited = 0; ms == SlowDisk::Never || waited < ms; waited += 5) {
        usleep(5000);
        QMutexLocker l(&state().lock);
        if (state().turn != turn)
            break;
    }
    inside = false;
    return other.isEmpty() ? path : other.constData();
}
template<typename F> F real(const char *name) { return reinterpret_cast<F>(dlsym(RTLD_NEXT, name)); }
}

void SlowDisk::slow(const QByteArray &folder, int ms)
{
    QMutexLocker l(&state().lock);
    state().folders.append({folder, ms});
}
void SlowDisk::fast()
{
    QMutexLocker l(&state().lock);
    state().folders.clear();
    ++state().turn;
}
QByteArrayList SlowDisk::mainCalls()
{
    QMutexLocker l(&state().lock);
    return state().calls;
}
void SlowDisk::forgetCalls()
{
    QMutexLocker l(&state().lock);
    state().calls.clear();
}
void SlowDisk::replace(const QByteArray &file, const QByteArray &with)
{
    QMutexLocker l(&state().lock);
    state().files.append({file, with});
}

// Our names, and the names of the C library as asm labels. Thus its headers,
// which differ between the systems, are not necessary.
#define PATH2(name, R, B) \
    extern "C" R slow_##name(const char *path, B b) __asm__(#name); \
    extern "C" __attribute__((visibility("default"))) R slow_##name(const char *path, B b) \
    { \
        static const auto next = real<R (*)(const char *, B)>(#name); \
        QByteArray other; \
        return next(visit(#name, path, other), b); \
    }
#define PATH1(name, R) \
    extern "C" R slow_##name(const char *path) __asm__(#name); \
    extern "C" __attribute__((visibility("default"))) R slow_##name(const char *path) \
    { \
        static const auto next = real<R (*)(const char *)>(#name); \
        QByteArray other; \
        return next(visit(#name, path, other)); \
    }
#define AT3(name, C, D) \
    extern "C" int slow_##name(int dir, const char *path, C c, D d) __asm__(#name); \
    extern "C" __attribute__((visibility("default"))) int slow_##name(int dir, const char *path, C c, D d) \
    { \
        static const auto next = real<int (*)(int, const char *, C, D)>(#name); \
        QByteArray other; \
        return next(dir, visit(#name, path, other), c, d); \
    }
#define OPEN(name) \
    extern "C" int slow_##name(const char *path, int flags, ...) __asm__(#name); \
    extern "C" __attribute__((visibility("default"))) int slow_##name(const char *path, int flags, ...) \
    { \
        static const auto next = real<int (*)(const char *, int, ...)>(#name); \
        va_list a; \
        va_start(a, flags); \
        const int mode = va_arg(a, int); \
        va_end(a); \
        QByteArray other; \
        return next(visit(#name, path, other), flags, mode); \
    }
#define OPENAT(name) \
    extern "C" int slow_##name(int dir, const char *path, int flags, ...) __asm__(#name); \
    extern "C" __attribute__((visibility("default"))) int slow_##name(int dir, const char *path, int flags, ...) \
    { \
        static const auto next = real<int (*)(int, const char *, int, ...)>(#name); \
        va_list a; \
        va_start(a, flags); \
        const int mode = va_arg(a, int); \
        va_end(a); \
        QByteArray other; \
        return next(dir, visit(#name, path, other), flags, mode); \
    }
PATH2(stat, int, void *)
PATH2(stat64, int, void *)
PATH2(lstat, int, void *)
PATH2(lstat64, int, void *)
PATH2(statfs, int, void *)
PATH2(statfs64, int, void *)
PATH2(statvfs, int, void *)
PATH2(statvfs64, int, void *)
PATH2(access, int, int)
PATH2(euidaccess, int, int)
PATH2(eaccess, int, int)
PATH2(realpath, char *, char *)
PATH2(fopen, void *, const char *)
PATH2(fopen64, void *, const char *)
PATH2(__open_2, int, int)
PATH2(__open64_2, int, int)
PATH1(opendir, void *)
AT3(fstatat, void *, int)
AT3(fstatat64, void *, int)
AT3(faccessat, int, int)
OPEN(open)
OPEN(open64)
OPENAT(openat)
OPENAT(openat64)

extern "C" int slow_statx(int dir, const char *path, int flags, unsigned mask, void *b) __asm__("statx");
extern "C" __attribute__((visibility("default"))) int slow_statx(int dir, const char *path, int flags, unsigned mask, void *b)
{
    static const auto next = real<int (*)(int, const char *, int, unsigned, void *)>("statx");
    QByteArray other;
    return next(dir, visit("statx", path, other), flags, mask, b);
}
extern "C" long slow_readlink(const char *path, char *b, unsigned long n) __asm__("readlink");
extern "C" __attribute__((visibility("default"))) long slow_readlink(const char *path, char *b, unsigned long n)
{
    static const auto next = real<long (*)(const char *, char *, unsigned long)>("readlink");
    QByteArray other;
    return next(visit("readlink", path, other), b, n);
}
