#pragma once

// Linux Foundation currently reports metadata changes as creation dates.
// statx provides a stable birth time when the filesystem supports one.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <fcntl.h>
#include <stdint.h>
#include <sys/stat.h>

static inline int shaker_directory_birth(const char *path, int64_t *seconds, uint32_t *nanoseconds) {
#ifdef STATX_BTIME
    struct statx info;
    if (statx(AT_FDCWD, path, AT_SYMLINK_NOFOLLOW, STATX_BTIME, &info) == 0 &&
        (info.stx_mask & STATX_BTIME) != 0 &&
        (info.stx_btime.tv_sec != 0 || info.stx_btime.tv_nsec != 0)) {
        *seconds = info.stx_btime.tv_sec;
        *nanoseconds = info.stx_btime.tv_nsec;
        return 1;
    }
#endif
    return 0;
}
