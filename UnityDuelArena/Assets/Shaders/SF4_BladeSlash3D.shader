Shader "BladeRift/URP/SF4_BladeSlash3D"
{
    Properties
    {
        _NoiseTex ("Slash Flow Noise (R=Streak G=Cloud B=Filament)", 2D) = "white" {}
        [HDR] _CoreColor ("HDR Core Blade Color", Color) = (2.4, 2.7, 3.2, 1)
        [HDR] _EdgeColor ("HDR Outer Energy Color", Color) = (0.32, 1.45, 2.6, 1)
        _Progress ("Sweep Progress [0..1]", Range(0, 1)) = 0.35
        _ArcLength ("Arc Trail Span", Range(0.15, 1.0)) = 0.62
        _DissolveSoftness ("Noise Dissolve Softness", Range(0.02, 0.4)) = 0.14
        _ScrollSpeed ("UV Scroll Speed", Vector) = (-2.4, 0.35, 0, 0)
        _SoftFade ("Depth Soft Particle Distance", Range(0.05, 1.0)) = 0.25
    }

    SubShader
    {
        Tags { "RenderType"="Transparent" "Queue"="Transparent+10" "RenderPipeline"="UniversalPipeline" }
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
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareDepthTexture.hlsl"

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
                float4 screenPos  : TEXCOORD1;
                half4  color      : COLOR;
            };

            TEXTURE2D(_NoiseTex); SAMPLER(sampler_NoiseTex);

            CBUFFER_START(UnityPerMaterial)
                float4 _NoiseTex_ST;
                half4  _CoreColor;
                half4  _EdgeColor;
                half   _Progress;
                half   _ArcLength;
                half   _DissolveSoftness;
                float4 _ScrollSpeed;
                half   _SoftFade;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                VertexPositionInputs posInputs = GetVertexPositionInputs(IN.positionOS.xyz);
                OUT.positionCS = posInputs.positionCS;
                OUT.uv = IN.uv;
                OUT.screenPos = ComputeScreenPos(posInputs.positionCS);
                OUT.color = IN.color;
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                // U runs along the curved 3D blade sweep [0..1]; V runs inner edge (0) -> sharp outer blade tip (1).
                float2 scrollUV1 = IN.uv * float2(1.8, 1.0) + _ScrollSpeed.xy * _Progress;
                float2 scrollUV2 = IN.uv * float2(3.2, 1.6) - _ScrollSpeed.xy * (_Progress * 0.7);
                half3 n1 = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, scrollUV1).rgb;
                half3 n2 = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, scrollUV2).rgb;

                // Travelling arc window that slices forward then erodes from the tail via turbulent FBM noise!
                half head = saturate(_Progress * 1.45h);
                half tail = saturate((_Progress - 0.16h) * 1.25h);
                half headMask = smoothstep(head + 0.04h, head - 0.12h, IN.uv.x);
                half tailErode = smoothstep(tail - _DissolveSoftness, tail + _DissolveSoftness, IN.uv.x + (n1.g - 0.5h) * 0.28h);
                half arcMask = headMask * tailErode;

                // Razor-bright outer blade edge + streaky inner wake
                half bladeEdge = smoothstep(0.68h, 0.96h, IN.uv.y) * (0.75h + 0.45h * n1.r);
                half bodyWake = smoothstep(0.05h, 0.52h, IN.uv.y) * smoothstep(1.0h, 0.92h, IN.uv.y) * (n1.r * 0.65h + n2.g * 0.55h);

                // Dissolve fade near end of lifetime
                half lifeFade = smoothstep(1.0h, 0.72h, _Progress);
                half alpha = saturate((bladeEdge * 1.15h + bodyWake * 0.85h) * arcMask * lifeFade * IN.color.a);

                // Depth soft fade softens floor intersections without erasing the slash arc across fighters
                float2 screenUV = IN.screenPos.xy / max(IN.screenPos.w, 1e-5);
                float rawDepth = SampleSceneDepth(screenUV);
                float sceneEyeZ = LinearEyeDepth(rawDepth, _ZBufferParams);
                float fragEyeZ = IN.screenPos.w;
                half depthFade = lerp(0.55h, 1.0h, saturate((sceneEyeZ - fragEyeZ) / max(_SoftFade, 0.01h)));
                alpha *= depthFade;

                // Premultiplied HDR output triggers genuine URP Dual-Kawase Bloom on hot core!
                half coreMask = saturate(bladeEdge * 1.25h + pow(bodyWake, 2.2h) * 0.55h);
                half3 hdrCol = lerp(_EdgeColor.rgb, _CoreColor.rgb, coreMask) * IN.color.rgb;
                return half4(hdrCol * alpha, alpha);
            }
            ENDHLSL
        }
    }
}
