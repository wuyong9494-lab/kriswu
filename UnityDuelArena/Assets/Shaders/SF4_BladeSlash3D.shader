Shader "BladeRift/URP/SF4_BladeSlash3D"
{
    Properties
    {
        _NoiseTex ("Slash Flow Noise (R=Brush G=Erode B=Spatter A=Ink)", 2D) = "white" {}
        [HDR] _CoreColor ("HDR Core Blade Color", Color) = (2.1, 1.95, 1.65, 1)
        [HDR] _EdgeColor ("HDR Outer Energy Color", Color) = (0.35, 1.25, 2.05, 1)
        _InkColor ("Dark Sumi-e Ink Backing", Color) = (0.04, 0.05, 0.08, 1)
        _Progress ("Sweep Progress [0..1]", Range(0, 1)) = 0.35
        _ArcLength ("Arc Trail Span", Range(0.15, 1.0)) = 0.62
        _DissolveSoftness ("Noise Dissolve Softness", Range(0.02, 0.4)) = 0.14
        _ScrollSpeed ("UV Scroll Speed", Vector) = (-2.4, 0.25, 0, 0)
        _IsRibbonTrail ("1 = Live Weapon Ribbon Trail (No Window Slice)", Float) = 0.0
    }

    SubShader
    {
        Tags { "RenderType"="Transparent" "Queue"="Transparent+10" "RenderPipeline"="UniversalPipeline" }
        // Standard premultiplied alpha allows BOTH dark sumi-e ink darkening AND bright HDR bloom cores in a SINGLE draw call!
        Blend One OneMinusSrcAlpha
        ZWrite Off
        Cull Off

        Pass
        {
            Name "Slash3DForward"
            Tags { "LightMode"="UniversalForward" }
            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex vert
            #pragma fragment frag

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

            struct Attributes
            {
                float4 positionOS : POSITION;
                float2 uv         : TEXCOORD0;
                half4  color      : COLOR;
            };

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float2 uv         : TEXCOORD0;
                half4  color      : COLOR;
            };

            TEXTURE2D(_NoiseTex); SAMPLER(sampler_NoiseTex);

            CBUFFER_START(UnityPerMaterial)
                float4 _NoiseTex_ST;
                half4  _CoreColor;
                half4  _EdgeColor;
                half4  _InkColor;
                half   _Progress;
                half   _ArcLength;
                half   _DissolveSoftness;
                float4 _ScrollSpeed;
                half   _IsRibbonTrail;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                OUT.positionCS = TransformObjectToHClip(IN.positionOS.xyz);
                OUT.uv = IN.uv;
                OUT.color = IN.color;
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                // U runs along the curved 3D blade sweep [0..1]; V runs inner wake (0) -> razor outer blade edge (1).
                float flowT = (_IsRibbonTrail > 0.5h) ? _Time.y * 0.95 : (float)_Progress;
                float2 scrollUV1 = IN.uv * float2(1.85, 1.05) + _ScrollSpeed.xy * flowT;
                float2 scrollUV2 = IN.uv * float2(3.40, 1.65) - _ScrollSpeed.xy * (flowT * 0.65);
                half4 n1 = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, scrollUV1);
                half4 n2 = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, scrollUV2);

                half brush = saturate(n1.r * 0.68h + n2.r * 0.42h);
                half erode = saturate(n1.g * 0.65h + n2.g * 0.45h);
                half spatter = n2.b;

                half arcMask;
                half lifeFade;
                if (_IsRibbonTrail > 0.5h)
                {
                    // Live blade ribbon: U=1 is live blade head, U=0 is fading tail
                    half headTaper = smoothstep(1.0h, 0.92h, IN.uv.x);
                    half tailErode = smoothstep(0.02h, 0.42h, IN.uv.x + (erode - 0.5h) * 0.36h);
                    arcMask = headTaper * tailErode;
                    lifeFade = 1.0h;
                }
                else
                {
                    half head = saturate(_Progress * 1.48h + 0.16h);
                    half tail = saturate((_Progress - 0.12h) * 1.32h);
                    half headMask = smoothstep(head + 0.05h, head - 0.12h, IN.uv.x);
                    half tailErode = smoothstep(tail - _DissolveSoftness, tail + _DissolveSoftness, IN.uv.x + (erode - 0.5h) * 0.38h);
                    half endTaper = smoothstep(0.05h, 0.26h, IN.uv.x) * smoothstep(0.96h, 0.72h, IN.uv.x);
                    arcMask = headMask * tailErode * endTaper;
                    lifeFade = smoothstep(1.0h, 0.64h, _Progress);
                }

                // 1. Subtle dark sumi-e ink brush wake strictly behind the luminous edge (carves contrast WITHOUT plastic cutout!)
                half inkBand = smoothstep(0.08h, 0.44h, IN.uv.y) * smoothstep(0.84h, 0.62h, IN.uv.y);
                half inkTailMask = (_IsRibbonTrail > 0.5h) ? smoothstep(0.95h, 0.55h, IN.uv.x) : 1.0h;
                half inkShape = smoothstep(0.26h, 0.72h, inkBand * (0.45h + 0.75h * erode));
                half inkAlpha = saturate(inkShape * 0.36h * inkTailMask * arcMask * lifeFade * IN.color.a);

                // 2. Razor-sharp hot forged-steel leading filament + silky brushed energy streaks (100% ADDITIVE SrcA = 0!)
                half bladeEdge = smoothstep(0.76h, 0.94h, IN.uv.y) * smoothstep(1.0h, 0.955h, IN.uv.y) * (0.90h + 0.38h * brush);
                half innerSheen = smoothstep(0.20h, 0.82h, IN.uv.y) * smoothstep(0.99h, 0.84h, IN.uv.y)
                                * smoothstep(0.28h, 0.82h, brush * (0.58h + 0.62h * erode)) * 0.72h;
                half flecks = smoothstep(0.74h, 0.94h, spatter) * smoothstep(0.16h, 0.88h, IN.uv.y) * 0.48h;
                half glowMask = saturate((bladeEdge * 1.35h + innerSheen + flecks) * arcMask * lifeFade * IN.color.a);

                // True dual-mode premultiplied blend (Blend One OneMinusSrcAlpha):
                // - alpha = inkAlpha ONLY -> background is darkened subtly by charcoal wake, NEVER occluded by luminous core!
                // - luminous core + energy streaks add cleanly over fighters & arena with crisp ACES HDR bloom!
                half coreWeight = saturate(bladeEdge * 1.25h + flecks * 0.42h);
                half3 accent = _EdgeColor.rgb * IN.color.rgb;
                half3 hotCore = _CoreColor.rgb * IN.color.rgb;
                half3 glowCol = lerp(accent, hotCore, coreWeight);

                half3 premulRgb = clamp(_InkColor.rgb * inkAlpha + glowCol * glowMask, half3(0.0h, 0.0h, 0.0h), half3(5.5h, 5.5h, 5.5h));
                return half4(premulRgb, inkAlpha);
            }
            ENDHLSL
        }
    }
}
