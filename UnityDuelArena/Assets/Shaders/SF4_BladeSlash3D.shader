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
        _IsRibbonTrail ("0 = Arc, 1 = Ribbon, 2 = Tapered steel", Float) = 0.0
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
                // Wu's court trail. The mesh carries the measured point path,
                // with u=1 at the live blade and v=1 along the outer edge.
                // No wall-clock scroll: the brush must hold still during stop.
                if (_IsRibbonTrail > 1.5h)
                {
                    float u = saturate(IN.uv.x);
                    float v = saturate(IN.uv.y);
                    float aa = clamp(fwidth(v) * .65, .002, .028);
                    half2 grain = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex,
                        IN.uv * float2(1.8, 1.1)).rg;
                    float reach = smoothstep(.03, .85, u);
                    float radius = lerp(.004, .018, reach);
                    float dist = abs(v - (.988 - radius));
                    float filament = 1.0 - smoothstep(max(0.0, radius - aa), radius + aa, dist);
                    float fringe = 1.0 - smoothstep(0.0, .020 + .085 * reach, dist);
                    half bristles = smoothstep(.28h, .80h, grain.x * .7h + grain.y * .3h);
                    half envelope = (half)(smoothstep(.015, .54, u) *
                        (1.0 - smoothstep(.93, 1.0, u))) * IN.color.a;
                    half core = (half)filament * (.31h + .18h * bristles);
                    half haze = (half)fringe * (.035h + .095h * bristles);
                    half ink = (half)fringe * .12h * envelope;
                    half3 reflection = _CoreColor.rgb * core + _EdgeColor.rgb * haze;
                    return half4(_InkColor.rgb * ink + reflection * IN.color.rgb * envelope, ink);
                }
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

                // 1. Deep Kurosawa sumi-e dry-brush charcoal ink wake trailing behind the razor edge!
                half inkBand = smoothstep(0.06h, 0.42h, IN.uv.y) * smoothstep(0.88h, 0.68h, IN.uv.y);
                half inkTailMask = (_IsRibbonTrail > 0.5h) ? smoothstep(0.98h, 0.48h, IN.uv.x) : 1.0h;
                half inkShape = smoothstep(0.20h, 0.66h, inkBand * (0.48h + 0.82h * erode));
                half inkAlpha = saturate(inkShape * 0.76h * inkTailMask * arcMask * lifeFade * IN.color.a);

                // 2. Razor-thin cold forged-steel leading filament (~8% width) + subtle brushed wind-shear streaks (zero thick white toothpaste!)
                half bladeEdge = smoothstep(0.85h, 0.955h, IN.uv.y) * smoothstep(1.0h, 0.972h, IN.uv.y) * (0.95h + 0.42h * brush);
                half innerSheen = smoothstep(0.32h, 0.86h, IN.uv.y) * smoothstep(0.99h, 0.88h, IN.uv.y)
                                * smoothstep(0.38h, 0.86h, brush * (0.55h + 0.65h * erode)) * 0.42h;
                half flecks = smoothstep(0.72h, 0.93h, spatter) * smoothstep(0.14h, 0.90h, IN.uv.y) * 0.58h;
                half glowMask = saturate((bladeEdge * 1.45h + innerSheen + flecks) * arcMask * lifeFade * IN.color.a);

                // True dual-mode premultiplied blend (Blend One OneMinusSrcAlpha):
                // - alpha = inkAlpha ONLY -> deep sumi-e charcoal wake carves cinematic contrast over sunlit stone!
                // - thin razor-steel filament + energy flecks blaze cleanly via ACES HDR bloom!
                half coreWeight = saturate(bladeEdge * 1.35h + flecks * 0.45h);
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
