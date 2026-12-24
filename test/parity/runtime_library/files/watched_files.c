/*
 * Loaded into a program before the C library, this watches the calls that decide what stands after a power cut or on a full
 * drive. It writes a line for each to the file that WATCHED_FILES names:
 *
 *     made                      a new file was asked for
 *     written                   bytes were given to a stream
 *     allowed PATH              the file at PATH got permissions
 *     kept PATH SIZE            the drive has the contents of the file, or the names in the directory, at PATH
 *     closed                    a stream was closed
 *     named EARLIER PATH        the file at EARLIER got the name PATH, by a rename or a link
 *
 * The call that WATCHED_FAILURE counts, from 1 on, fails instead and is written as `failed`.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* macOS puts a library's functions in the place of others that a table names, and leaves the library's own calls alone.
 * Elsewhere the first library that has a function wins, and the next one has the original. */
#ifdef __APPLE__
#define OURS(name) watched_##name
#define THEIRS(name) name
#define WATCHED(name) \
    __attribute__((used, section("__DATA,__interpose"))) static const struct { const void *ours, *theirs; } \
        name##_pair = {(const void *)watched_##name, (const void *)name};
#else
#define OURS(name) name
#define THEIRS(name) ((__typeof__(&name))dlsym(RTLD_NEXT, #name))
#define WATCHED(name)
#endif

enum { LINE = 2 * PATH_MAX + 64 };

/* Writes the line of a call, or says that this is the one to fail. */
static int fails(const char *line) {
    static int calls = 0;
    const char *failure = getenv("WATCHED_FAILURE"), *path = getenv("WATCHED_FILES");
    int failed = failure && ++calls == atoi(failure);
    int descriptor = path ? open(path, O_WRONLY | O_CREAT | O_APPEND, 0600) : -1;
    if (descriptor >= 0) {
        char text[LINE];
        int length = snprintf(text, sizeof text, "%s\n", failed ? "failed" : line);
        if (write(descriptor, text, (size_t)length) != length) abort();
        close(descriptor);
    }
    if (failed) errno = EIO;
    return failed;
}

static int keeping_fails(int descriptor) {
    char path[PATH_MAX] = "", line[LINE];
    struct stat status = {0};
#ifdef __APPLE__
    if (fcntl(descriptor, F_GETPATH, path) < 0) abort();
#else
    char link[64];
    snprintf(link, sizeof link, "/proc/self/fd/%d", descriptor);
    if (readlink(link, path, sizeof path - 1) < 0) abort();
#endif
    if (fstat(descriptor, &status) != 0) abort();
    snprintf(line, sizeof line, "kept\t%s\t%lld", path, S_ISDIR(status.st_mode) ? 0LL : (long long)status.st_size);
    return fails(line);
}

static int naming_fails(const char *earlier, const char *path) {
    char line[LINE];
    snprintf(line, sizeof line, "named\t%s\t%s", earlier, path);
    return fails(line);
}

int OURS(mkstemp)(char *name) {
    return fails("made") ? -1 : THEIRS(mkstemp)(name);
}
WATCHED(mkstemp)

size_t OURS(fwrite)(const void *bytes, size_t size, size_t count, FILE *stream) {
    return fails("written") ? 0 : THEIRS(fwrite)(bytes, size, count, stream);
}
WATCHED(fwrite)

int OURS(chmod)(const char *path, mode_t mode) {
    char line[LINE];
    snprintf(line, sizeof line, "allowed\t%s", path);
    return fails(line) ? -1 : THEIRS(chmod)(path, mode);
}
WATCHED(chmod)

int OURS(fsync)(int descriptor) {
    return keeping_fails(descriptor) ? -1 : THEIRS(fsync)(descriptor);
}
WATCHED(fsync)

/* A stream is closed even where that fails. */
int OURS(fclose)(FILE *stream) {
    int failed = fails("closed"), status = THEIRS(fclose)(stream);
    return failed ? EOF : status;
}
WATCHED(fclose)

int OURS(rename)(const char *earlier, const char *path) {
    return naming_fails(earlier, path) ? -1 : THEIRS(rename)(earlier, path);
}
WATCHED(rename)

int OURS(link)(const char *earlier, const char *path) {
    return naming_fails(earlier, path) ? -1 : THEIRS(link)(earlier, path);
}
WATCHED(link)

#ifdef __APPLE__
/* Darwin flushes the drive's own cache with this command, and with fsync only where a file system refuses it. */
int OURS(fcntl)(int descriptor, int command, ...) {
    va_list arguments;
    va_start(arguments, command);
    void *argument = va_arg(arguments, void *);
    va_end(arguments);
    if (command == F_FULLFSYNC && keeping_fails(descriptor)) return -1;
    return fcntl(descriptor, command, argument);
}
WATCHED(fcntl)
#endif
