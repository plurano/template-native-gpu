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

#pragma shader_stage(compute)

#extension GL_EXT_shader_image_load_formatted : require
#extension GL_EXT_nonuniform_qualifier : require

layout(local_size_x_id = 253, local_size_y_id = 254, local_size_z_id = 255) in;
layout(set = 0, binding = 0) uniform readonly image2D src_img[];
layout(set = 0, binding = 1) uniform writeonly image2D dst_img[];
layout(push_constant, std430) uniform ProjectOptions {
    float scale;
    float bias;
} p;

void main()
{
    ivec2 pos = ivec2(gl_GlobalInvocationID.xy);
    uint plane = gl_LocalInvocationID.z;
    ivec2 size = imageSize(dst_img[nonuniformEXT(plane)]);
    if (any(greaterThanEqual(pos, size)))
        return;

    vec4 c = imageLoad(src_img[nonuniformEXT(plane)], pos);
    imageStore(dst_img[nonuniformEXT(plane)], pos, clamp(c * p.scale + p.bias, 0.0, 1.0));
}
