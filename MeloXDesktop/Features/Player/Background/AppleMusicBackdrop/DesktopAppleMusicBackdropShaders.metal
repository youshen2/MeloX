#include <metal_stdlib>
using namespace metal;

static float2 appleMusicWarpSlice(
    texture2d<half> warpField,
    sampler fieldSampler,
    float dimension,
    float totalHeight,
    uint phase,
    float2 destination
) {
    float u = (destination.x * (dimension - 1.0f) + 0.5f) / dimension;
    float v = (float(phase) * dimension + destination.y * (dimension - 1.0f) + 0.5f)
        / totalHeight;
    return float2(warpField.sample(fieldSampler, float2(u, v)).rg);
}

static float2 appleMusicWarpCoordinates(
    float2 destination,
    float weight,
    float dimension,
    float phaseCount,
    texture2d<half> warpField
) {
    constexpr sampler fieldSampler(
        coord::normalized,
        address::clamp_to_edge,
        filter::linear
    );
    float2 clamped = clamp(destination, 0.0f, 1.0f);
    float totalHeight = dimension * phaseCount;
    float phase = clamp(weight, 0.0f, 1.0f) * max(phaseCount - 1.0f, 0.0f);
    uint lower = uint(floor(phase));
    uint upper = min(lower + 1u, uint(max(phaseCount - 1.0f, 0.0f)));
    float2 lowerUV = appleMusicWarpSlice(
        warpField,
        fieldSampler,
        dimension,
        totalHeight,
        lower,
        clamped
    );
    if (lower == upper) {
        return lowerUV;
    }
    float2 upperUV = appleMusicWarpSlice(
        warpField,
        fieldSampler,
        dimension,
        totalHeight,
        upper,
        clamped
    );
    return mix(lowerUV, upperUV, fract(phase));
}

static float2 inverseRotation(float2 point, float2 rotation) {
    return float2(
        point.x * rotation.x + point.y * rotation.y,
        point.y * rotation.x - point.x * rotation.y
    );
}

static half3 appleMusicArtworkColor(
    float2 destination,
    float2 size,
    texture2d<half> artwork,
    float4 doubleRotations01,
    float4 doubleRotation2AndOffset1,
    float2 offset2
) {
    constexpr sampler textureSampler(
        coord::normalized,
        address::clamp_to_edge,
        filter::linear
    );
    float2 position = (destination - 0.5f) * size;
    float side = max(size.x, size.y);
    float halfWidth = size.x * 0.5f;

    // A diagonal-sized base covers every rotation and every window aspect
    // ratio. The upper layers feather into it instead of exposing rectangle
    // edges, skipping texture fetches outside each layer's bounds.
    float2 baseUV = inverseRotation(position, doubleRotations01.xy)
        / length(size) + 0.5f;
    half3 color = artwork.sample(textureSampler, baseUV).rgb;

    float2 uv1 = (
        inverseRotation(position, doubleRotations01.zw)
            - doubleRotation2AndOffset1.zw * halfWidth
    ) / side + 0.5f;
    float edge1 = min(min(uv1.x, uv1.y), min(1.0f - uv1.x, 1.0f - uv1.y));
    if (edge1 > 0.0f) {
        half alpha1 = half(smoothstep(0.0f, 0.12f, edge1));
        color = mix(color, artwork.sample(textureSampler, uv1).rgb, alpha1);
    }

    float2 uv2 = (
        inverseRotation(position, doubleRotation2AndOffset1.xy)
            - offset2 * halfWidth
    ) / side + 0.5f;
    float edge2 = min(min(uv2.x, uv2.y), min(1.0f - uv2.x, 1.0f - uv2.y));
    if (edge2 > 0.0f) {
        half alpha2 = half(smoothstep(0.0f, 0.12f, edge2));
        color = mix(color, artwork.sample(textureSampler, uv2).rgb, alpha2);
    }

    return color;
}

[[ stitchable ]]
half4 desktopAppleMusicBackdrop(
    float2 position,
    half4 sourceColor,
    float2 size,
    texture2d<half> artwork,
    texture2d<half> warpField,
    float4 doubleRotations01,
    float4 doubleRotation2AndOffset1,
    float4 offset2AndScrim,
    float4 fieldMeta
) {
    float2 uv = appleMusicWarpCoordinates(
        position / max(size, float2(1.0f)),
        offset2AndScrim.z,
        fieldMeta.x,
        fieldMeta.y,
        warpField
    );
    uv = (uv - 0.5f) * 0.8f + 0.5f;
    half3 color = appleMusicArtworkColor(
        uv,
        size,
        artwork,
        doubleRotations01,
        doubleRotation2AndOffset1,
        offset2AndScrim.xy
    );
    half luminance = dot(color, half3(0.3000488h, 0.5898438h, 0.1100464h));
    // Preserve the two original saturation stages (1.3 × 2) in this pass.
    color = half3(luminance) + (color - half3(luminance)) * 2.6h;
    color = min(color, half3(0.9951172h));
    if (fieldMeta.z > 0.5f) {
        color *= half(1.0f - clamp(offset2AndScrim.w, 0.0f, 1.0f));
        color -= half3(0.02h);
        color = max(color, half3(0.0h));
        half brightness = dot(color * color, half3(0.2126h, 0.7152h, 0.0722h));
        half excess = max(brightness - 0.11h, 0.0h);
        half mappedBrightness = 0.11h + excess / (1.0h + excess / 0.04h);
        color *= sqrt(min(mappedBrightness / max(brightness, 0.0001h), 1.0h));
    } else {
        color = mix(color, half3(1.0h), 0.25h) + half3(0.004h);
    }
    return half4(clamp(color, half3(0.07h), half3(0.97h)), 1.0h) * sourceColor.a;
}
