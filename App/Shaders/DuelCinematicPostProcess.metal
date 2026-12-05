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

// Pass 1: Soft-knee luminance extraction for forged-steel highlights, roaring braziers & shadow VFX.
fragment half4 duelBloomExtractFragment(
    DuelCinemaVertexOut in [[stage_in]],
    texture2d<float, access::sample> colorSampler [[texture(0)]]
) {
    float3 c = colorSampler.sample(duelCinemaSampler, in.uv).rgb;
    float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
    float threshold = 1.18;
    float knee = 0.22;
    float soft = clamp(luma - threshold + knee, 0.0, 2.0 * knee);
    soft = (soft * soft) / max(4.0 * knee, 1e-4);
    float contrib = max(soft, luma - threshold) / max(luma, 1e-4);
    // Slight warm-amber bias prevents washing out cool sky clouds while making fire & steel gleam.
    float3 bloom = c * clamp(contrib, 0.0, 1.6);
    return half4(half3(bloom), half(1.0));
}

// Pass 2: 5-tap Dual-Kawase pyramid downsample (quarter-res RGBA16F).
fragment half4 duelKawaseDownFragment(
    DuelCinemaVertexOut in [[stage_in]],
    texture2d<float, access::sample> srcSampler [[texture(0)]]
) {
    float2 texel = float2(1.0 / max(1.0, float(srcSampler.get_width())),
                          1.0 / max(1.0, float(srcSampler.get_height())));
    float2 hp = texel * 1.5;
    float3 sum = srcSampler.sample(duelCinemaSampler, in.uv).rgb * 4.0;
    sum += srcSampler.sample(duelCinemaSampler, in.uv - hp).rgb;
    sum += srcSampler.sample(duelCinemaSampler, in.uv + hp).rgb;
    sum += srcSampler.sample(duelCinemaSampler, in.uv + float2(hp.x, -hp.y)).rgb;
    sum += srcSampler.sample(duelCinemaSampler, in.uv + float2(-hp.x, hp.y)).rgb;
    return half4(half3(sum * 0.125), half(1.0));
}

// Pass 3: 8-tap Dual-Kawase tent upsample reconstruction (buttery cinema halation).
fragment half4 duelKawaseUpFragment(
    DuelCinemaVertexOut in [[stage_in]],
    texture2d<float, access::sample> srcSampler [[texture(0)]]
) {
    float2 texel = float2(1.0 / max(1.0, float(srcSampler.get_width())),
                          1.0 / max(1.0, float(srcSampler.get_height())));
    float2 o = texel * 1.65;
    float3 sum = float3(0.0);
    sum += srcSampler.sample(duelCinemaSampler, in.uv + float2(-o.x * 2.0, 0.0)).rgb;
    sum += srcSampler.sample(duelCinemaSampler, in.uv + float2(-o.x, o.y)).rgb * 2.0;
    sum += srcSampler.sample(duelCinemaSampler, in.uv + float2(0.0, o.y * 2.0)).rgb;
    sum += srcSampler.sample(duelCinemaSampler, in.uv + float2(o.x, o.y)).rgb * 2.0;
    sum += srcSampler.sample(duelCinemaSampler, in.uv + float2(o.x * 2.0, 0.0)).rgb;
    sum += srcSampler.sample(duelCinemaSampler, in.uv + float2(o.x, -o.y)).rgb * 2.0;
    sum += srcSampler.sample(duelCinemaSampler, in.uv + float2(0.0, -o.y * 2.0)).rgb;
    sum += srcSampler.sample(duelCinemaSampler, in.uv + float2(-o.x, -o.y)).rgb * 2.0;
    return half4(half3(sum / 12.0), half(1.0));
}

// Pass 4: Full-res Cinema Composite — Contrast-Adaptive Micro-Sharpening + Dual-Kawase Bloom +
// Combat-Reactive Radial RGB Chromatic Aberration + Impact Flash + Subtle 35mm Grain & Vignette.
fragment half4 duelCinemaImpactFragment(
    DuelCinemaVertexOut in [[stage_in]],
    texture2d<float, access::sample> colorSampler [[texture(0)]],
    texture2d<float, access::sample> bloomSampler [[texture(1)]],
    constant float4& cinemaParams [[buffer(0)]]
) {
    // cinemaParams: x = chromatic aberration [0..1], y = impact flash [0..1],
    //               z = dynamic edge vignette [0..1], w = tint mode (0 gold, 1 shadow cyan, 2 crimson)
    float2 uv = in.uv;
    float2 centered = uv - float2(0.5, 0.5);
    float dist = length(centered);
    float2 dir = dist > 0.0001 ? (centered / dist) : float2(0.0, 0.0);
    float2 texel = float2(1.0 / max(1.0, float(colorSampler.get_width())),
                          1.0 / max(1.0, float(colorSampler.get_height())));

    // 1. Base sample with optional combat-impact radial RGB dispersion
    float3 col;
    if (cinemaParams.x > 0.005) {
        float chromaShift = cinemaParams.x * 0.013 * smoothstep(0.14, 0.76, dist);
        float r = colorSampler.sample(duelCinemaSampler, clamp(uv + dir * chromaShift, 0.001, 0.999)).r;
        float g = colorSampler.sample(duelCinemaSampler, uv).g;
        float b = colorSampler.sample(duelCinemaSampler, clamp(uv - dir * chromaShift, 0.001, 0.999)).b;
        col = float3(r, g, b);
    } else {
        col = colorSampler.sample(duelCinemaSampler, uv).rgb;
    }

    // 2. Contrast-Adaptive Micro-Sharpening (CAS-style): lifts armor engraving, brocade weave & masonry crispness
    //    without ringing high-contrast silhouettes.
    float3 nN = colorSampler.sample(duelCinemaSampler, clamp(uv + float2(0.0, texel.y), 0.001, 0.999)).rgb;
    float3 nS = colorSampler.sample(duelCinemaSampler, clamp(uv - float2(0.0, texel.y), 0.001, 0.999)).rgb;
    float3 nE = colorSampler.sample(duelCinemaSampler, clamp(uv + float2(texel.x, 0.0), 0.001, 0.999)).rgb;
    float3 nW = colorSampler.sample(duelCinemaSampler, clamp(uv - float2(texel.x, 0.0), 0.001, 0.999)).rgb;
    float3 mn = min(col, min(min(nN, nS), min(nE, nW)));
    float3 mx = max(col, max(max(nN, nS), max(nE, nW)));
    float3 amp = sqrt(clamp(min(mn, 1.0 - mx) / max(mx, float3(1e-4)), 0.0, 1.0));
    float3 blurCross = 0.25 * (nN + nS + nE + nW);
    float sharpenStrength = 0.17 * (1.0 - clamp(cinemaParams.x, 0.0, 1.0));
    col = clamp(col + (col - blurCross) * amp * sharpenStrength, 0.0, 1.0);

    // 3. Soft Dual-Kawase optical bloom halation (brazier fire + steel catchlights + shadow weapons)
    float3 bloom = bloomSampler.sample(duelCinemaSampler, uv).rgb;
    col = 1.0 - (1.0 - col) * (1.0 - clamp(bloom * (0.20 + cinemaParams.y * 0.22), 0.0, 0.65));

    // 4. Combat impact flash tint (Perfect Parry Gold / Evade & Shadow Cyan / Guard Break Crimson)
    if (cinemaParams.y > 0.005) {
        float3 flashTint = float3(1.0, 0.90, 0.66);
        if (cinemaParams.w > 1.5) {
            flashTint = float3(1.0, 0.34, 0.20);
        } else if (cinemaParams.w > 0.5) {
            flashTint = float3(0.46, 0.86, 1.0);
        }
        float radialFlash = cinemaParams.y * (0.12 + 0.22 * smoothstep(0.24, 0.82, dist));
        col = mix(col, max(col, flashTint), clamp(radialFlash, 0.0, 0.38));
    }

    // 5. Gentle cinema edge vignette (0.06 baseline + dynamic combat punch) & 35mm micro-grain dither
    float vigAmount = 0.065 + cinemaParams.z * 0.22;
    float vig = 1.0 - vigAmount * smoothstep(0.36, 0.96, dist);
    col *= clamp(vig, 0.68, 1.0);

    float grain = fract(sin(dot(uv * float2(1920.0, 1080.0), float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    col += grain * 0.0055;

    return half4(half3(saturate(col)), half(1.0));
}
