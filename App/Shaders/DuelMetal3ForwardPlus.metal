#include <metal_stdlib>
using namespace metal;

/// Native Metal 3 Forward+ Skinned-Mesh PBR & GPU Compute Particle Shader Suite
/// for《裂隙武录》(BladeRift) — Route B Flagship Architecture.
///
/// Implements all four SF4-grade surface BRDF models:
///   1. GGX Anisotropic Brushed-Steel BRDF (forged blades & battle-worn plate armor)
///   2. Estevez-Kulla Charlie Sheen Woven Fabric BRDF (matte silk, wool, capes — zero PVC sheen)
///   3. Pre-Integrated Hemoglobin Subsurface Scattering (SSS) wrap lighting for skin & faces
///   4. Fitted ACES Filmic RRT+ODT Tone Mapping + GPU Compute 4,096-particle physics kernel.

struct DuelM3VertexIn {
    float3 position [[attribute(0)]];
    float3 normal   [[attribute(1)]];
    float4 tangent  [[attribute(2)]];
    float2 uv       [[attribute(3)]];
    ushort4 joints  [[attribute(4)]];
    float4 weights  [[attribute(5)]];
};

struct DuelM3FrameUniforms {
    float4x4 viewProj;
    float4 cameraPos;
    float4 keyLightDirIntensity;   // xyz = normalized dir toward light, w = intensity
    float4 keyLightColor;
    float4 rimLightDirIntensity;
    float4 rimLightColor;
    float4 ambientSkyColor;
    float4 ambientGroundColor;
    float4 timeAndExposure;        // x = time, y = exposure, z = shadowWorldBlend, w = unused
};

struct DuelM3MaterialUniforms {
    float4 baseColorFactor;
    float4 pbrParams;              // x = roughness, y = metalness, z = anisotropy, w = materialClass (0=steel/cloth, 1=skin, 2=stone)
    float4 sheenAndSSS;            // x = clothSheen, y = sssStrength, z = edgeWearBoost, w = normalScale
};

struct DuelM3VertexOut {
    float4 position [[position]];
    float3 worldPos;
    float3 worldNormal;
    float4 worldTangent;
    float2 uv;
};

vertex DuelM3VertexOut duelMetal3SkinnedVertex(
    DuelM3VertexIn in [[stage_in]],
    constant DuelM3FrameUniforms& frame [[buffer(1)]],
    constant float4x4* jointPalette [[buffer(2)]]
) {
    float4 w = in.weights;
    float wSum = w.x + w.y + w.z + w.w;
    float4x4 skinMat;
    if (wSum > 0.0001) {
        w /= wSum;
        skinMat =
            jointPalette[in.joints.x] * w.x +
            jointPalette[in.joints.y] * w.y +
            jointPalette[in.joints.z] * w.z +
            jointPalette[in.joints.w] * w.w;
    } else {
        skinMat = jointPalette[0];
    }

    float4 wp = skinMat * float4(in.position, 1.0);
    float3x3 skinRot = float3x3(skinMat[0].xyz, skinMat[1].xyz, skinMat[2].xyz);
    DuelM3VertexOut out;
    out.position = frame.viewProj * wp;
    out.worldPos = wp.xyz;
    out.worldNormal = normalize(skinRot * in.normal);
    float3 rawTan = skinRot * in.tangent.xyz;
    float tanLenSq = dot(rawTan, rawTan);
    out.worldTangent = float4((tanLenSq > 1e-8) ? (rawTan * rsqrt(tanLenSq)) : float3(0.0), in.tangent.w);
    out.uv = in.uv;
    return out;
}

static inline float3 duelAcesFilmic(float3 x) {
    const float a = 2.51;
    const float b = 0.03;
    const float c = 2.43;
    const float d = 0.59;
    const float e = 0.14;
    return saturate((x * (a * x + b)) / (x * (c * x + d) + e));
}

// Estevez-Kulla Charlie sheen microfacet distribution for matte woven silk & wool cloaks.
static inline float duelDistributionCharlie(float roughness, float ndh) {
    float invR = 1.0 / max(roughness, 0.08);
    float cos2h = ndh * ndh;
    float sin2h = max(1.0 - cos2h, 0.0078125);
    return (2.0 + invR) * pow(sin2h, invR * 0.5) / (2.0 * M_PI_F);
}

// Anisotropic GGX NDF for brushed forged steel blades and battle-worn iron pauldrons.
static inline float duelDistributionGGXAniso(float ndh, float tdh, float bdh, float at, float ab) {
    float a2 = at * ab;
    float3 v = float3(ab * tdh, at * bdh, a2 * ndh);
    float v2 = dot(v, v);
    float w2 = a2 / max(v2, 1e-5);
    return a2 * w2 * w2 * (1.0 / M_PI_F);
}

static inline float duelVisibilitySmithGGX(float ndv, float ndl, float alpha) {
    float a2 = alpha * alpha;
    float ggxV = ndl * sqrt(ndv * ndv * (1.0 - a2) + a2);
    float ggxL = ndv * sqrt(ndl * ndl * (1.0 - a2) + a2);
    return 0.5 / max(ggxV + ggxL, 1e-5);
}

static inline float3 duelFresnelSchlick(float cosTheta, float3 f0) {
    float t = saturate(1.0 - cosTheta);
    float t2 = t * t;
    return f0 + (1.0 - f0) * (t2 * t2 * t);
}

fragment half4 duelMetal3ForwardPlusFragment(
    DuelM3VertexOut in [[stage_in]],
    constant DuelM3FrameUniforms& frame [[buffer(1)]],
    constant DuelM3MaterialUniforms& mat [[buffer(2)]],
    texture2d<float> albedoTex [[texture(0)]],
    texture2d<float> normalTex [[texture(1)]],
    texture2d<float> ormTex    [[texture(2)]],
    sampler linearSampler      [[sampler(0)]]
) {
    float3 albedo = albedoTex.sample(linearSampler, in.uv).rgb * mat.baseColorFactor.rgb;
    float3 orm = ormTex.sample(linearSampler, in.uv).rgb;
    float ao = saturate(orm.r);
    float roughness = clamp(orm.g * mat.pbrParams.x, 0.08, 0.98);
    float metalness = saturate(orm.b * mat.pbrParams.y);
    float matClass = mat.pbrParams.w;

    // Construct orthonormal TBN frame from explicit baked TANGENT attribute (zero-tangent safe under Metal fast-math)
    float3 N = normalize(in.worldNormal);
    float3 rawT = in.worldTangent.xyz - N * dot(in.worldTangent.xyz, N);
    float rawTLenSq = dot(rawT, rawT);
    float3 fallbackAxis = (abs(N.y) < 0.92) ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
    float3 T = (rawTLenSq > 1e-5) ? (rawT * rsqrt(rawTLenSq)) : normalize(cross(fallbackAxis, N));
    float3 B = cross(N, T) * (in.worldTangent.w < 0.0 ? -1.0 : 1.0);
    float3 nm = normalTex.sample(linearSampler, in.uv).xyz * 2.0 - 1.0;
    nm.xy *= mat.sheenAndSSS.w;
    nm.z = max(0.05, nm.z);
    N = normalize(T * nm.x + B * nm.y + N * nm.z);

    float3 V = normalize(frame.cameraPos.xyz - in.worldPos);
    // Double-sided front-hemisphere protection (prevents inverted-winding black face blotches!)
    if (dot(N, V) < 0.0) { N = -N; }

    // Enforce anti-plastic dielectric cloth/skin roughness bounds
    if (matClass > 0.5 && matClass < 1.5) {
        metalness = 0.0;
        roughness = clamp(roughness, 0.62, 0.80);
    } else if (matClass >= 1.5) {
        metalness = 0.0;
        roughness = clamp(roughness, 0.74, 0.95);
    }

    float3 L = normalize(frame.keyLightDirIntensity.xyz);
    float3 rawH = V + L;
    float hLenSq = dot(rawH, rawH);
    float3 H = (hLenSq > 1e-6) ? (rawH * rsqrt(hLenSq)) : N;
    float ndv = max(dot(N, V), 1e-4);
    float ndl = saturate(dot(N, L));
    float ndh = saturate(dot(N, H));
    float vdh = saturate(dot(V, H));

    float3 f0 = mix(float3(0.04), albedo, metalness);
    float alpha = roughness * roughness;
    float aniso = mat.pbrParams.z * metalness;
    float at = max(alpha * (1.0 + aniso), 0.04);
    float ab = max(alpha * (1.0 - aniso), 0.04);

    float D = duelDistributionGGXAniso(ndh, dot(T, H), dot(B, H), at, ab);
    float Vis = duelVisibilitySmithGGX(ndv, max(ndl, 1e-4), alpha);
    float3 F = duelFresnelSchlick(vdh, f0);
    float3 spec = D * Vis * F * ndl;

    // Diffuse + Pre-Integrated Hemoglobin SSS Wrap (skin class)
    float3 kd = (1.0 - F) * (1.0 - metalness);
    float3 diffuse;
    if (matClass > 0.5 && matClass < 1.5) {
        float rawNdl = dot(N, L);
        float wrap = saturate((rawNdl + 0.42) / 1.42);
        float sssBand = saturate(1.0 - abs(rawNdl)) * mat.sheenAndSSS.y;
        diffuse = (albedo / M_PI_F) * (float3(wrap) + float3(0.32, 0.11, 0.06) * sssBand);
    } else {
        diffuse = (albedo / M_PI_F) * ndl;
    }

    // Estevez-Kulla Charlie Sheen grazing highlight for woven cloaks & silk (strictly non-metal)
    float sheenLobe = duelDistributionCharlie(max(0.45, roughness), ndh) * (1.0 - metalness) * mat.sheenAndSSS.x;
    float3 sheenCol = (albedo * 0.55 + float3(0.08)) * sheenLobe * ndl;

    float3 direct = (kd * diffuse + spec + sheenCol) * frame.keyLightColor.rgb * frame.keyLightDirIntensity.w;

    // Hemisphere IBL + Rim edge catchlight (forged steel bevel gleam)
    float3 hemi = mix(frame.ambientGroundColor.rgb, frame.ambientSkyColor.rgb, N.y * 0.5 + 0.5);
    float cavity = mix(0.55, 1.0, smoothstep(0.06, 0.88, ao));
    float3 ambient = albedo * hemi * cavity * (1.0 - metalness * 0.55);

    float3 rimL = normalize(frame.rimLightDirIntensity.xyz);
    float rimFres = pow(max(1e-4, saturate(1.0 - ndv)), 3.6);
    float3 rim = frame.rimLightColor.rgb * frame.rimLightDirIntensity.w * rimFres * cavity *
        mix(0.28, 1.0 + mat.sheenAndSSS.z, metalness) * saturate(dot(N, rimL) * 0.5 + 0.5);

    float3 hdr = (direct + ambient + rim) * frame.timeAndExposure.y;
    float3 mapped = duelAcesFilmic(hdr);
    return half4(half3(mapped), half(1.0));
}

// MARK: - GPU Compute Particle System (4,096 zero-CPU embers, maple petals, clash sparks)

struct DuelM3GpuParticle {
    float4 posLife;     // xyz = world position, w = remaining life [0..1]
    float4 velSize;     // xyz = world velocity, w = point size
    float4 color;       // rgba
};

struct DuelM3ParticleSimParams {
    float dt;
    float time;
    float gravity;
    float windStrength;
    float4 emitterOriginAndSpread; // xyz = origin, w = spread radius
    uint count;
};

kernel void duelMetal3ComputeParticles(
    device DuelM3GpuParticle* particles [[buffer(0)]],
    constant DuelM3ParticleSimParams& params [[buffer(1)]],
    uint gid [[thread_position_in_grid]]
) {
    if (gid >= params.count) { return; }
    DuelM3GpuParticle p = particles[gid];
    p.posLife.w -= params.dt * 0.65;

    if (p.posLife.w <= 0.0) {
        // Deterministic GPU hash respawn inside emitter volume (zero CPU sync!)
        float h1 = fract(sin(float(gid) * 12.9898 + params.time * 4.13) * 43758.5453);
        float h2 = fract(sin(float(gid) * 78.2330 + params.time * 2.71) * 28461.1234);
        float h3 = fract(sin(float(gid) * 39.4250 + params.time * 6.37) * 19384.7219);
        float r = params.emitterOriginAndSpread.w;
        p.posLife.xyz = params.emitterOriginAndSpread.xyz + float3((h1 - 0.5) * r * 2.0, h2 * 0.25, (h3 - 0.5) * r * 1.4);
        p.posLife.w = 0.55 + h2 * 0.45;
        p.velSize.xyz = float3((h1 - 0.5) * 0.55 + params.windStrength, 0.75 + h3 * 0.95, (h2 - 0.5) * 0.35);
    } else {
        float gust = sin(params.time * 2.4 + p.posLife.x * 1.3 + float(gid) * 0.17) * params.windStrength;
        p.velSize.x += gust * params.dt * 0.45;
        p.velSize.y += params.gravity * params.dt;
        p.posLife.xyz += p.velSize.xyz * params.dt;
        if (p.posLife.y < 0.02) {
            p.posLife.y = 0.02;
            p.velSize.y = abs(p.velSize.y) * 0.35;
            p.velSize.xz *= 0.72;
        }
    }
    particles[gid] = p;
}
