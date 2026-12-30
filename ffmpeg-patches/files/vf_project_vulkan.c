/*
 * Copyright 2026 The PROJECT Authors
 *
 * This file is part of FFmpeg.
 *
 * FFmpeg is free software; you can redistribute it and/or modify it under
 * the terms of the GNU Lesser General Public License as published by the
 * Free Software Foundation; either version 2.1 of the License, or (at
 * your option) any later version.
 *
 * FFmpeg is distributed in the hope that it will be useful, but WITHOUT
 * ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
 * FITNESS FOR A PARTICULAR PURPOSE. See the GNU Lesser General Public
 * License for more details.
 */

/**
 * @file
 * PROJECT illustrative Vulkan compute filter (zero-copy, pre-encode).
 *
 * TEMPLATE: a trivial per-pixel scale+bias compute pass over every plane, run
 * entirely in VRAM.
 * Replace the GLSL in project.comp.glsl and the push-constant block with your real kernel.
 * The structure here — FFVulkanContext-first priv struct, shader setup in
 * init(), per-frame dispatch in filter_frame(), and the optional libproject
 * side-data attach gated on `meta` — is the part you keep.
 *
 * Interop: when `meta=1` the filter links libproject and attaches a PROJECT
 * side-data blob (AV_FRAME_DATA_SEI_UNREGISTERED, UUID-keyed) so a downstream
 * consumer can read per-frame metadata. See <project/interop.h>.
 */

#include "libavutil/buffer.h"
#include "libavutil/frame.h"
#include "libavutil/log.h"
#include "libavutil/mem.h"
#include "libavutil/opt.h"
#include "libavutil/pixdesc.h"
#include "libavutil/pixfmt.h"
#include "libavfilter/vulkan_filter.h"

#include "libavfilter/filters.h"
#include "libavfilter/video.h"

#include <string.h>

#include <project/interop.h>

typedef struct ProjectVulkanContext {
    FFVulkanContext vkctx; /* MUST be first — generic init casts priv to this */

    int initialized;
    int init_err; /* first init_filter failure; replayed so a failed init never reruns */
    FFVkExecPool e;
    AVVulkanDeviceQueueFamily *qf;
    FFVulkanShader shd;

    /* push constants — mirror the GLSL std430 block in project.comp.glsl, byte-for-byte */
    struct {
        float scale;
        float bias;
    } opts;

    float scale;
    float bias;
    int meta; /* 1 => attach a libproject interop blob to each output frame */
} ProjectVulkanContext;

/* The shader writes the entire UNORM storage unit, including any padding bits. */
static int config_input(AVFilterLink *inlink)
{
    AVFilterContext *ctx = inlink->dst;
    const FFVulkanContext *vkctx = ctx->priv;
    const AVPixFmtDescriptor *desc;
    int err = ff_vk_filter_config_input(inlink);

    if (err < 0)
        return err;
    desc = av_pix_fmt_desc_get(vkctx->input_format);
    if (!desc) {
        av_log(ctx, AV_LOG_ERROR, "Unknown input format %d\n", vkctx->input_format);
        return AVERROR(ENOSYS);
    }
    for (int i = 0; i < desc->nb_components; i++) {
        const AVComponentDescriptor *comp = &desc->comp[i];

        if (comp->shift != 0 || (comp->depth != 8 && comp->depth != 16)) {
            av_log(ctx, AV_LOG_ERROR, "Unsupported input format %s: samples must fill 8 or 16 bits\n",
                   desc->name);
            return AVERROR(ENOSYS);
        }
    }
    return 0;
}

extern const unsigned char ff_project_comp_spv_data[];
extern const unsigned int ff_project_comp_spv_len;

/* Bind the input and output planes and link the shader compiled by FFmpeg. */
static int load_shader(ProjectVulkanContext *s)
{
    FFVulkanContext *vkctx = &s->vkctx;
    FFVulkanShader *shd = &s->shd;
    const int planes = av_pix_fmt_count_planes(vkctx->output_format);
    if (planes <= 0 || planes > AV_VIDEO_MAX_PLANES)
        return AVERROR(EINVAL);

    /* Each local z index selects a plane. Fit even the Vulkan 1.0 minimum. */
    enum { TILE_X = 8, TILE_Y = 4 };
    _Static_assert(TILE_X * TILE_Y * AV_VIDEO_MAX_PLANES <= 128,
                   "Workgroup exceeds the portable invocation limit");
    uint32_t size[] = { TILE_X, TILE_Y, (uint32_t)planes };
    int err = ff_vk_shader_load(shd, VK_SHADER_STAGE_COMPUTE_BIT, NULL, size, 0);
    if (err < 0)
        return err;
    ff_vk_shader_add_push_const(shd, 0, sizeof(s->opts), VK_SHADER_STAGE_COMPUTE_BIT);
    const FFVulkanDescriptorSetBinding image = {
        .type   = VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,
        .elems  = planes,
        .stages = VK_SHADER_STAGE_COMPUTE_BIT,
    };
    const FFVulkanDescriptorSetBinding bindings[] = { image, image };
    ff_vk_shader_add_descriptor_set(vkctx, shd, bindings, 2, 0);
    return ff_vk_shader_link(vkctx, shd, (const char *)ff_project_comp_spv_data,
                             ff_project_comp_spv_len, "main");
}

/* Error checks chain on err instead of FFmpeg's RET macro, which jumps with goto. */
static av_cold int init_filter(AVFilterContext *ctx)
{
    ProjectVulkanContext *s = ctx->priv;
    FFVulkanContext *vkctx = &s->vkctx;
    int err;

    s->qf = ff_vk_qf_find(vkctx, VK_QUEUE_COMPUTE_BIT, 0);
    if (!s->qf)
        return AVERROR(ENOTSUP);
    err = ff_vk_exec_pool_init(vkctx, s->qf, &s->e, 1, 0, 0, 0, NULL);
    if (err < 0 && s->e.pool_size > 0) {
        /* CreateSemaphore can poison its output on failure. FFmpeg sets parent only on success. */
        for (int i = 0; i < s->e.pool_size; i++) {
            if (!s->e.contexts[i].parent)
                s->e.contexts[i].sem = VK_NULL_HANDLE;
        }
        ff_vk_exec_pool_free(vkctx, &s->e);
    }
    if (err < 0)
        memset(&s->e, 0, sizeof(s->e)); /* the freed pool keeps dangling pointers; keep uninit off them */
    if (err >= 0)
        err = load_shader(s);
    if (err >= 0)
        err = ff_vk_shader_register_exec(vkctx, &s->e, &s->shd);
    if (err >= 0)
        s->initialized = 1;
    return err;
}

/* Free a libproject blob with libproject's own allocator. */
static void free_blob(void *opaque, uint8_t *data)
{
    (void)opaque;
    proj_blob_free(data);
}

/* Attach a libproject side-data blob announcing this filter ran. */
static int attach_interop(AVFrame *out)
{
    ProjSideData meta;
    ProjSummarySection sum;
    ProjPackSection sec;
    uint8_t *blob = NULL;
    size_t len = 0;
    AVBufferRef *buf;

    memset(&meta, 0, sizeof(meta));
    meta.frame_pts = (uint64_t)out->pts;
    meta.producer_id = PROJ_FOURCC('P', 'R', 'O', 'J');

    memset(&sum, 0, sizeof(sum));
    sum.flags = 1u;

    sec.id = PROJ_SEC_SUMMARY;
    sec.data = &sum;
    sec.size = (uint32_t)sizeof(sum);

    if (proj_blob_pack(&meta, &sec, 1, &blob, &len) != PROJ_OK)
        return AVERROR(ENOMEM);

    buf = av_buffer_create(blob, len, free_blob, NULL, 0);
    if (!buf) {
        proj_blob_free(blob);
        return AVERROR(ENOMEM);
    }
    if (!av_frame_new_side_data_from_buf(out, AV_FRAME_DATA_SEI_UNREGISTERED, buf)) {
        av_buffer_unref(&buf);
        return AVERROR(ENOMEM);
    }
    return 0;
}

/* Run the compute pass into out; the caller frees both frames. */
static int process_frame(ProjectVulkanContext *s, AVFrame *out, AVFrame *in)
{
    int err;

    s->opts.scale = s->scale;
    s->opts.bias = s->bias;

    err = ff_vk_filter_process_simple(&s->vkctx, &s->e, &s->shd, out, in,
                                      VK_NULL_HANDLE, 1, &s->opts, sizeof(s->opts));
    if (err >= 0)
        err = av_frame_copy_props(out, in);
    if (err >= 0 && s->meta)
        err = attach_interop(out);
    return err;
}

/* Run init_filter once; a failure is kept and returned to every later frame. */
static int ensure_init(AVFilterContext *ctx)
{
    ProjectVulkanContext *s = ctx->priv;

    if (s->init_err < 0)
        return s->init_err;
    if (!s->initialized) {
        s->init_err = init_filter(ctx);
        return s->init_err;
    }
    return 0;
}

/* Filter one frame; consumes in and passes a new frame to the output link. */
static int filter_frame(AVFilterLink *link, AVFrame *in)
{
    AVFilterContext *ctx = link->dst;
    ProjectVulkanContext *s = ctx->priv;
    AVFilterLink *outlink = ctx->outputs[0];
    AVFrame *out = NULL;
    int err = ensure_init(ctx);

    if (err >= 0) {
        out = ff_get_video_buffer(outlink, outlink->w, outlink->h);
        if (!out)
            err = AVERROR(ENOMEM);
    }
    if (err >= 0)
        err = process_frame(s, out, in);

    av_frame_free(&in);
    if (err < 0) {
        av_frame_free(&out);
        return err;
    }
    return ff_filter_frame(outlink, out);
}

static void uninit(AVFilterContext *ctx)
{
    ProjectVulkanContext *s = ctx->priv;
    ff_vk_exec_pool_free(&s->vkctx, &s->e);
    ff_vk_shader_free(&s->vkctx, &s->shd);
    ff_vk_uninit(&s->vkctx);
    s->initialized = 0;
}

#define OFFSET(x) offsetof(ProjectVulkanContext, x)
#define FLAGS (AV_OPT_FLAG_FILTERING_PARAM | AV_OPT_FLAG_VIDEO_PARAM)
static const AVOption project_vulkan_options[] = {
    // NOLINTNEXTLINE(bugprone-signed-bitwise): FFmpeg option flags use signed shifts.
    { "scale", "per-pixel multiply",       OFFSET(scale), AV_OPT_TYPE_FLOAT, {.dbl = 1.0}, 0.0, 4.0, FLAGS },
    // NOLINTNEXTLINE(bugprone-signed-bitwise): FFmpeg option flags use signed shifts.
    { "bias",  "per-pixel add (0..1)",     OFFSET(bias),  AV_OPT_TYPE_FLOAT, {.dbl = 0.0}, 0.0, 1.0, FLAGS },
    // NOLINTNEXTLINE(bugprone-signed-bitwise): FFmpeg option flags use signed shifts.
    { "meta",  "attach libproject blob",   OFFSET(meta),  AV_OPT_TYPE_BOOL,  {.i64 = 0},   0,   1,   FLAGS },
    // NOLINTNEXTLINE(bugprone-invalid-enum-default-initialization): FFmpeg requires a zeroed option sentinel.
    { NULL }
};

// NOLINTNEXTLINE(bugprone-signed-bitwise): FFmpeg class version macro uses signed shifts.
AVFILTER_DEFINE_CLASS(project_vulkan);

static const AVFilterPad project_vulkan_inputs[] = {
    { .name = "default", .type = AVMEDIA_TYPE_VIDEO, .filter_frame = filter_frame,
      .config_props = &config_input },
};

static const AVFilterPad project_vulkan_outputs[] = {
    { .name = "default", .type = AVMEDIA_TYPE_VIDEO, .config_props = &ff_vk_filter_config_output },
};

// NOLINTNEXTLINE(misc-use-internal-linkage): FFmpeg registers this symbol from another translation unit.
const FFFilter ff_vf_project_vulkan = {
    .p.name        = "project_vulkan",
    .p.description  = NULL_IF_CONFIG_SMALL("PROJECT illustrative Vulkan compute pass."),
    .p.priv_class  = &project_vulkan_class,
    // NOLINTNEXTLINE(bugprone-signed-bitwise): FFmpeg filter flags use signed shifts.
    .p.flags       = AVFILTER_FLAG_HWDEVICE,
    .priv_size     = sizeof(ProjectVulkanContext),
    .init          = &ff_vk_filter_init,
    .uninit        = &uninit,
    FILTER_INPUTS(project_vulkan_inputs),
    FILTER_OUTPUTS(project_vulkan_outputs),
    FILTER_SINGLE_PIXFMT(AV_PIX_FMT_VULKAN),
    // NOLINTNEXTLINE(bugprone-signed-bitwise): FFmpeg filter flags use signed shifts.
    .flags_internal = FF_FILTER_FLAG_HWFRAME_AWARE,
};
