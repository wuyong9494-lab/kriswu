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
                half4 _RingTint;
                half  _RingOpacity;
                half  _Progress;
                half  _DistortionStrength;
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
                // U wraps around ring [0..1], V runs inner edge (0) -> outer sharp blast crest (1)
                float2 nUV = float2(IN.uv.x * 4.0 + _Progress * 0.35, IN.uv.y * 1.4 - _Progress * 1.2);
                half4 n = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, nUV);

                half env = smoothstep(0.0h, 0.08h, _Progress) * pow(saturate(1.0h - _Progress), 1.45h);
                half outerCrest = smoothstep(0.56h, 0.86h, IN.uv.y) * smoothstep(1.0h, 0.88h, IN.uv.y);
                half innerDust = smoothstep(0.05h, 0.55h, IN.uv.y) * smoothstep(0.95h, 0.50h, IN.uv.y) * n.g;

                half windStreak = 0.55h + 0.65h * n.r;
                half darkDustAlpha = saturate(innerDust * 0.42h * env * IN.color.a);
                half crestGlow = saturate(outerCrest * windStreak * env * _RingOpacity * IN.color.a);

                half3 dustCol = half3(0.06h, 0.06h, 0.08h);
                half3 crestCol = _RingTint.rgb * IN.color.rgb * (0.85h + 0.55h * outerCrest);
                half alpha = saturate(max(darkDustAlpha, crestGlow * 0.85h));
                half3 premul = dustCol * darkDustAlpha + crestCol * crestGlow;
                return half4(premul, alpha);
            }
            ENDHLSL
        }
    }
}
