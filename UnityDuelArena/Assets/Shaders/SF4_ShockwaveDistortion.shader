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
        // Depth-free & CopyColor-free 3D world-space razor pressure-wave ring (ZERO soap bubble, ZERO DRAM flush!)
        Blend One OneMinusSrcAlpha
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
                half4  _RingTint;
                half   _RingOpacity;
                half   _Progress;
                half   _DistortionStrength;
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
                // U wraps around ring [0..1], V runs inner edge (0) -> razor outer air-pressure crest (1)
                float2 nUV = float2(IN.uv.x * 5.0 + _Progress * 0.45, IN.uv.y * 1.6 - _Progress * 1.4);
                half4 n = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, nUV);
                half4 n2 = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, float2(IN.uv.x * 9.0 - _Progress * 0.6, IN.uv.y * 2.2));

                half env = smoothstep(0.0h, 0.08h, _Progress) * pow(max(1e-4h, saturate(1.0h - _Progress)), 1.65h);
                // Razor-thin air-pressure hairline (NEVER a thick plastic neon hula-hoop!)
                half outerCrest = smoothstep(0.84h, 0.93h, IN.uv.y) * smoothstep(1.0h, 0.95h, IN.uv.y);
                half innerMist = smoothstep(0.32h, 0.78h, IN.uv.y) * smoothstep(0.96h, 0.72h, IN.uv.y) * n.g * n2.r;

                // Break ring organically into fractured directional pressure streaks (Metal fast-math NaN-safe!)
                half windBreakup = pow(max(1e-4h, saturate(n.r * 1.15h - 0.14h)), 1.35h) * (0.55h + 0.55h * n2.g);
                half darkDustAlpha = saturate(innerMist * 0.28h * env * IN.color.a);
                half crestGlow = saturate(outerCrest * windBreakup * env * _RingOpacity * 0.56h * IN.color.a);

                half3 dustCol = half3(0.08h, 0.08h, 0.09h);
                half3 rawCol = _RingTint.rgb * IN.color.rgb;
                half3 airCol = lerp(rawCol, half3(0.96h, 0.94h, 0.90h), 0.36h) * 0.85h;
                half alpha = saturate(max(darkDustAlpha, crestGlow * 0.72h));
                half3 premul = min(dustCol * darkDustAlpha + airCol * crestGlow, half3(4.0h, 4.0h, 4.0h));
                return half4(premul, alpha);
            }
            ENDHLSL
        }
    }
}
