Shader "BladeRift/URP/SF4_ShockwaveDistortion"
{
    Properties
    {
        _NoiseTex ("Radial Wind-Shear Noise", 2D) = "white" {}
        [HDR] _RingTint ("HDR Shockwave Crest Color", Color) = (1.6, 1.45, 1.25, 1)
        _RingOpacity ("Ring Intensity", Range(0, 2.0)) = 0.95
        _Progress ("Expand Progress [0..1]", Range(0, 1)) = 0.25
        // Retained for backward-compatible MaterialPropertyBlock calls (unused without CopyColor!)
        _DistortionStrength ("Legacy Strength", Range(0, 0.12)) = 0.045
    }

    SubShader
    {
        Tags { "RenderType"="Transparent" "Queue"="Transparent+30" "RenderPipeline"="UniversalPipeline" }
        // True Ghost of Tsushima screen-space air-pressure refraction distortion + razor wind-shear rim!
        Blend SrcAlpha OneMinusSrcAlpha
        ZWrite Off
        Cull Off

        Pass
        {
            Name "ShockwaveRingForward"
            Tags { "LightMode"="UniversalForward" }
            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex vert
            #pragma fragment frag

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareOpaqueTexture.hlsl"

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
                half4  _RingTint;
                half   _RingOpacity;
                half   _Progress;
                half   _DistortionStrength;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                OUT.positionCS = TransformObjectToHClip(IN.positionOS.xyz);
                OUT.screenPos = ComputeScreenPos(OUT.positionCS);
                OUT.uv = IN.uv;
                OUT.color = IN.color;
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                float2 screenUV = IN.screenPos.xy / max(1e-5, IN.screenPos.w);
                float2 nUV = float2(IN.uv.x * 5.0 + _Progress * 0.50, IN.uv.y * 1.6 - _Progress * 1.6);
                half4 n = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, nUV);
                half4 n2 = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, float2(IN.uv.x * 9.0 - _Progress * 0.7, IN.uv.y * 2.2));

                half env = smoothstep(0.0h, 0.07h, _Progress) * pow(max(1e-4h, saturate(1.0h - _Progress)), 1.35h);
                half band = smoothstep(0.45h, 0.80h, IN.uv.y) * smoothstep(1.0h, 0.88h, IN.uv.y);
                half outerCrest = smoothstep(0.74h, 0.90h, IN.uv.y) * smoothstep(1.0h, 0.93h, IN.uv.y);
                half windBreakup = pow(max(1e-4h, saturate(n.r * 1.15h - 0.10h)), 1.2h) * (0.60h + 0.50h * n2.g);

                // Radial screen-space air-pressure warp with subtle chromatic dispersion
                float angle = IN.uv.x * 6.2831853;
                float2 radialDir = float2(cos(angle), sin(angle));
                float warpAmt = (float)(band * env * _DistortionStrength * (0.70h + 0.55h * n.g));
                float2 uvR = saturate(screenUV + radialDir * (warpAmt * 1.15));
                float2 uvG = saturate(screenUV + radialDir * warpAmt);
                float2 uvB = saturate(screenUV + radialDir * (warpAmt * 0.85));
                half3 refracted = half3(
                    SampleSceneColor(uvR).r,
                    SampleSceneColor(uvG).g,
                    SampleSceneColor(uvB).b
                );

                // Subtle silver-gold wind-shear catchlight along the refracted crest (never a solid cartoon donut!)
                half crestGlow = saturate(outerCrest * windBreakup * env * _RingOpacity * 0.65h * IN.color.a);
                half3 finalRgb = clamp(refracted + _RingTint.rgb * IN.color.rgb * crestGlow, half3(0.0h, 0.0h, 0.0h), half3(5.0h, 5.0h, 5.0h));
                half finalAlpha = saturate(band * env * IN.color.a * 0.92h);
                return half4(finalRgb, finalAlpha);
            }
            ENDHLSL
        }
    }
}
