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
        // Mobile Metal TBDR zero-CopyColor wind-shear shockwave crest (no _CameraOpaqueTexture VRAM resolve!)
        Blend SrcAlpha One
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
                float2 nUV = float2(IN.uv.x * 5.0 + _Progress * 0.55, IN.uv.y * 1.6 - _Progress * 1.6);
                half4 n = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, nUV);
                half4 n2 = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, float2(IN.uv.x * 9.0 - _Progress * 0.7, IN.uv.y * 2.2));

                half env = smoothstep(0.0h, 0.07h, _Progress) * pow(max(1e-4h, saturate(1.0h - _Progress)), 1.35h);
                half innerHalo = smoothstep(0.42h, 0.78h, IN.uv.y) * smoothstep(1.0h, 0.85h, IN.uv.y);
                half outerCrest = smoothstep(0.76h, 0.91h, IN.uv.y) * smoothstep(1.0h, 0.94h, IN.uv.y);
                half windBreakup = pow(max(1e-4h, saturate(n.r * 1.15h - 0.12h)), 1.25h) * (0.55h + 0.55h * n2.g);

                // Crisp silver-gold wind-shear catchlight + delicate pressure wave halo (zero CopyColor cost!)
                half crestIntensity = (outerCrest * 1.15h + innerHalo * 0.32h) * windBreakup * env * _RingOpacity;
                half3 finalRgb = clamp(_RingTint.rgb * IN.color.rgb * (0.65h + outerCrest * 0.85h), half3(0.0h, 0.0h, 0.0h), half3(4.5h, 4.5h, 4.5h));
                half finalAlpha = saturate(crestIntensity * IN.color.a * 0.78h);
                return half4(finalRgb, finalAlpha);
            }
            ENDHLSL
        }
    }
}
