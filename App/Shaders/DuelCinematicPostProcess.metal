#include <metal_stdlib>
using namespace metal;
#include <SceneKit/scn_metal>

struct DuelCinemaVertexIn {
    float4 position [[attribute(SCNVertexSemanticPosition)]];
};

struct DuelCinemaVertexOut {
    float4 position [[position]];
    float2 uv;
};

constexpr sampler duelCinemaSampler(coord::normalized, address::clamp_to_edge, filter::linear);

vertex DuelCinemaVertexOut duelCinemaQuadVertex(DuelCinemaVertexIn in [[stage_in]]) {
    DuelCinemaVertexOut out;
    out.position = in.position;
    out.uv = float2((in.position.x + 1.0) * 0.5, 1.0 - (in.position.y + 1.0) * 0.5);
    return out;
}

fragment half4 duelCinemaImpactFragment(
    DuelCinemaVertexOut in [[stage_in]],
    texture2d<float, access::sample> colorSampler [[texture(0)]],
    constant float4& cinemaParams [[buffer(0)]]
) {
    // cinemaParams: x = chromatic aberration [0..1], y = impact flash [0..1],
    //               z = dynamic edge vignette [0..1], w = tint mode (0 gold, 1 shadow cyan, 2 crimson)
    float2 uv = in.uv;
    float2 centered = uv - float2(0.5, 0.5);
    float dist = length(centered);
    float2 dir = dist > 0.0001 ? (centered / dist) : float2(0.0, 0.0);

    float chromaShift = cinemaParams.x * 0.013 * smoothstep(0.14, 0.76, dist);
    float r = colorSampler.sample(duelCinemaSampler, clamp(uv + dir * chromaShift, 0.001, 0.999)).r;
    float g = colorSampler.sample(duelCinemaSampler, uv).g;
    float b = colorSampler.sample(duelCinemaSampler, clamp(uv - dir * chromaShift, 0.001, 0.999)).b;
    float3 col = float3(r, g, b);

    float3 flashTint = float3(1.0, 0.90, 0.66);
    if (cinemaParams.w > 1.5) {
        flashTint = float3(1.0, 0.34, 0.20);
    } else if (cinemaParams.w > 0.5) {
        flashTint = float3(0.46, 0.86, 1.0);
    }
    float radialFlash = cinemaParams.y * (0.12 + 0.22 * smoothstep(0.24, 0.82, dist));
    col = mix(col, max(col, flashTint), clamp(radialFlash, 0.0, 0.38));

    float vig = 1.0 - cinemaParams.z * 0.24 * smoothstep(0.38, 0.94, dist);
    col *= clamp(vig, 0.68, 1.0);
    return half4(half3(saturate(col)), half(1.0));
}
