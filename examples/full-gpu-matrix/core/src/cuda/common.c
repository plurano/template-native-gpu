/**
 *  Copyright 2026 The PROJECT Authors
 *  SPDX-License-Identifier: EUPL-1.2
 *
 *  CUDA backend host glue (HAVE_CUDA path). TEMPLATE: the bodies here are
 *  illustrative stubs that return -ENOSYS even when HAVE_CUDA is set, because
 *  the real cuModuleLoadFatBinary / cuLaunchKernel calls depend on a runtime
 *  this template does not vendor. Replace with real CUDA Driver API calls:
 *  state init = cuInit, cuDeviceGet, cuCtxCreate, cuStreamCreate,
 *  cuModuleLoadFatBinary(scale_kernel_ptx) and cuModuleGetFunction for
 *  proj_scale_kernel; scale = cuLaunchKernel.
 *  The non-CUDA build uses stubs.c instead.
 */
#ifdef HAVE_CUDA

#include "common.h"

#include <errno.h>
#include <stddef.h>

/* bin2c emits this from scale_kernel.cu when enable_nvcc=true. */
extern const unsigned char scale_kernel_ptx[];

struct ProjCudaState {
    void *ctx; /* CUcontext */
    void *str; /* CUstream  */
};

int proj_cuda_available(void)
{
    return 1; /* compiled with HAVE_CUDA; a real probe would cuInit + count devices */
}

int proj_cuda_state_init(ProjCudaState **out)
{
    if (out) {
        *out = NULL;
    }
    return -ENOSYS;
}

void proj_cuda_state_free(ProjCudaState **state)
{
    if (state) {
        *state = NULL;
    }
}

// NOLINTNEXTLINE(readability-non-const-parameter) /* WHY: signature must match common.h (data modified in-place by the real kernel) */
int proj_cuda_scale(ProjCudaState *st, float *data, size_t n, float scale)
{
    (void)st;
    (void)data;
    (void)n;
    (void)scale;
    return -ENOSYS;
}

#endif /* HAVE_CUDA */
