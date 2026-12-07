/**
 *  Copyright 2026 The PROJECT Authors
 *  SPDX-License-Identifier: EUPL-1.2
 *
 *  SYCL dispatch_strategy. Compiled by icpx -fsycl (see core/meson.build).
 *  Demonstrates that the shared gpu_dispatch_parse.h header is #include-able
 *  from a .cpp TU as well as the .c backends.
 *  Adapted from: vmaf/core/src/sycl/dispatch_strategy.cpp.
 */
#include "dispatch_strategy.h"

#include <climits>
#include <cstdint>

#include "../gpu_dispatch_env.h"
#include "../gpu_dispatch_parse.h"

/* Empirical: graph replay wins above 720p; smaller frames pay more in graph
 * setup than they save in dispatch overhead. */
#define PROJ_SYCL_DEFAULT_AREA_THRESHOLD (UINT64_C(1280) * UINT64_C(720))

static const char *const k_strategy_names[] = {
    "direct", /* PROJ_SYCL_DISPATCH_DIRECT       = 0 */
    "graph",  /* PROJ_SYCL_DISPATCH_GRAPH_REPLAY = 1 */
    nullptr,
};

extern "C" ProjSyclDispatchStrategy proj_sycl_select_strategy(const char *feature_name,
                                                              unsigned frame_w, unsigned frame_h)
{
    int idx = static_cast<int>(PROJ_SYCL_DISPATCH_DIRECT);
    const char *env = proj_gpu_dispatch_env_get("PROJ_SYCL_DISPATCH");
    if (proj_gpu_dispatch_parse_env(env, feature_name, k_strategy_names, &idx))
        return static_cast<ProjSyclDispatchStrategy>(idx);

    const std::uint64_t area = static_cast<std::uint64_t>(frame_w) * frame_h;
    /* WHY: unsigned long (32-bit on LLP64) wraps at 2^32; break the build, not the selector. */
    static_assert(sizeof(area) * CHAR_BIT >= 64, "frame area must hold UINT_MAX * UINT_MAX");
    return (area >= PROJ_SYCL_DEFAULT_AREA_THRESHOLD) ? PROJ_SYCL_DISPATCH_GRAPH_REPLAY :
                                                        PROJ_SYCL_DISPATCH_DIRECT;
}
