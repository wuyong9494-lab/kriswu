Shader "BladeRift/URP/SF4_ShockwaveDistortion"
{
    Properties
    {
        _DistortNormal ("Shockwave Radial Normal (RG=Dir A=Mask)", 2D) = "bump" {}
        _DistortionStrength ("Screen Refraction Strength", Range(0, 0.12)) = 0.045
        _ChromaticSplit ("Shockwave RGB Split", Range(0, 0.03)) = 0.008
        [HDR] _RingTint ("HDR Shockwave Edge Tint", Color) = (1.8, 1.9, 2.2, 1)
        _RingOpacity ("Rim Glow Intensity", Range(0, 1.5)) = 0.20
        _Progress ("Expand Progress [0..1]", Range(0, 1)) = 0.25
    }

    SubShader
    {
        Tags { "RenderType"="Transparent" "Queue"="Transparent+40" "RenderPipeline"="UniversalPipeline" }
        Blend SrcAlpha OneMinusSrcAlpha
        ZWrite Off
        Cull Off

        Pass
        {
            Name "ShockwaveGrabDistort"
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

            TEXTURE2D(_DistortNormal); SAMPLER(sampler_DistortNormal);

            CBUFFER_START(UnityPerMaterial)
                half  _DistortionStrength;
                half  _ChromaticSplit;
                half4 _RingTint;
                half  _RingOpacity;
                half  _Progress;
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
                half4 sampleN = SAMPLE_TEXTURE2D(_DistortNormal, sampler_DistortNormal, IN.uv);
                half2 dir = (sampleN.rg * 2.0h - 1.0h);
                half ringMask = pow(saturate(sampleN.a), 2.2h) * IN.color.a * (1.0h - _Progress);
                half envelope = sin(saturate(_Progress) * 3.14159h) * (1.0h - _Progress * 0.45h);

                float2 screenUV = IN.screenPos.xy / max(IN.screenPos.w, 1e-5);
                float2 offset = (float2)dir * (_DistortionStrength * envelope);

                // Chromatic RGB refraction split across the shockwave crest — signature SF4 heavy-hit spatial punch!
                float2 uvR = clamp(screenUV + offset * (1.0 + _ChromaticSplit * 18.0), 0.002, 0.998);
                float2 uvG = clamp(screenUV + offset, 0.002, 0.998);
                float2 uvB = clamp(screenUV + offset * (1.0 - _ChromaticSplit * 18.0), 0.002, 0.998);

                half3 refracted;
                refracted.r = SampleSceneColor(uvR).r;
                refracted.g = SampleSceneColor(uvG).g;
                refracted.b = SampleSceneColor(uvB).b;

                // Subtle luminous shockwave compression edge without swallowing the blade slash & sparks
                half3 finalCol = refracted + _RingTint.rgb * IN.color.rgb * (ringMask * _RingOpacity * envelope);
                half alpha = saturate(ringMask * 0.90h * envelope);
                return half4(finalCol, alpha);
            }
            ENDHLSL
        }
    }
}
