/**
 *  Copyright 2026 The PROJECT Authors
 *  SPDX-License-Identifier: EUPL-1.2
 *
 *  Metal backend host glue (HAVE_METAL path). Objective-C; compiled only on a
 *  darwin host (see core/meson.build add_languages('objc')). The bodies return
 *  -ENOSYS until the real MTLDevice / MTLComputePipelineState calls land:
 *  state init = MTLCreateSystemDefaultDevice, an MTLLibrary from the
 *  metallib in the embedded __TEXT,__metallib section, its proj_scale_kernel
 *  function and the compute pipeline for it.
 *  Adapted from: vmaf/core/src/metal/common.mm.
 */
#ifdef HAVE_METAL

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include "common.h"

#include <errno.h>

struct ProjMetalState {
    id<MTLDevice> dev;
    id<MTLCommandQueue> queue;
    id<MTLComputePipelineState> pso;
};

int proj_metal_available(void)
{
    id<MTLDevice> d = MTLCreateSystemDefaultDevice();
    return d != nil ? 1 : 0;
}

int proj_metal_state_init(ProjMetalState **out)
{
    if (out) {
        *out = NULL;
    }
    return -ENOSYS;
}

void proj_metal_state_free(ProjMetalState **state)
{
    if (state) {
        *state = NULL;
    }
}

int proj_metal_scale(ProjMetalState *st, float *data, size_t n, float scale)
{
    (void)st;
    (void)data;
    (void)n;
    (void)scale;
    return -ENOSYS;
}

#endif /* HAVE_METAL */
