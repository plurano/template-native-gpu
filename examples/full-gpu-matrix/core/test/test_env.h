/**
 *  Copyright 2026 The PROJECT Authors
 *  SPDX-License-Identifier: EUPL-1.2
 *
 *  Portable environment setters for the example tests. setenv/unsetenv are
 *  POSIX only; the Windows C runtime offers _putenv_s instead. Semgrep rule
 *  posix-env-unportable keeps every other file on these helpers.
 *  Include after defining _POSIX_C_SOURCE and before other system headers.
 */
#ifndef PROJ_TEST_ENV_H_
#define PROJ_TEST_ENV_H_

#if !defined(_WIN32) && !defined(_POSIX_C_SOURCE)
#error "define _POSIX_C_SOURCE 200809L before including test_env.h"
#endif

#include <stdlib.h>

/* Returns 0 on success, -1 on failure; always overwrites an existing value. */
static inline int proj_test_setenv(const char *name, const char *value)
{
#ifdef _WIN32
    return (_putenv_s(name, value) == 0) ? 0 : -1;
#else
    // NOLINTNEXTLINE(concurrency-mt-unsafe) /* WHY: single-threaded unit test setup */
    return (setenv(name, value, 1) == 0) ? 0 : -1;
#endif
}

/* Returns 0 on success, -1 on failure. */
static inline int proj_test_unsetenv(const char *name)
{
#ifdef _WIN32
    /* WHY: the Windows C runtime has no unsetenv; an empty value removes the variable. */
    return (_putenv_s(name, "") == 0) ? 0 : -1;
#else
    // NOLINTNEXTLINE(concurrency-mt-unsafe) /* WHY: single-threaded unit test setup */
    return (unsetenv(name) == 0) ? 0 : -1;
#endif
}

#endif /* PROJ_TEST_ENV_H_ */
