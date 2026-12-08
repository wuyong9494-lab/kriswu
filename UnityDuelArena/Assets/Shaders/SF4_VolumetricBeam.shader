Shader "BladeRift/URP/SF4_VolumetricBeam"
{
    Properties
    {
        [HDR] _BeamColor ("HDR Beam / Mist Color", Color) = (1.35, 1.05, 0.62, 0.24)
        _SoftFade ("Depth Soft Fade", Range(0.05, 3.0)) = 0.85
        _NoiseScale ("Wisp Frequency", Range(0.5, 8.0)) = 2.6
        _ScrollSpeed ("Drift Speed (XY)", Vector) = (0.06, -0.09, 0, 0)
        _EdgeSoftness ("Edge Feathering", Range(0.1, 1.0)) = 0.45
    }

    SubShader
    {
        Tags { "RenderType"="Transparent" "Queue"="Transparent+5" "RenderPipeline"="UniversalPipeline" }
        Blend SrcAlpha One
        ZWrite Off
        Cull Off

        Pass
        {
            Name "VolumetricBeamForward"
            Tags { "LightMode"="UniversalForward" }
            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex vert
            #pragma fragment frag

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareDepthTexture.hlsl"

            float _SF4GlobalShadowWorld;

            struct Attributes
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
                float2 uv         : TEXCOORD0;
            };

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float2 uv         : TEXCOORD0;
                float3 normalWS   : TEXCOORD1;
                float3 positionWS : TEXCOORD2;
                float4 screenPos  : TEXCOORD3;
            };

            CBUFFER_START(UnityPerMaterial)
                float4 _BeamColor;
                float4 _ScrollSpeed;
                float  _SoftFade;
                float  _NoiseScale;
                float  _EdgeSoftness;
            CBUFFER_END

            float Hash21(float2 p)
            {
                p = frac(p * float2(123.34, 456.21));
                p += dot(p, p + 45.32);
                return frac(p.x * p.y);
            }

            float SmoothNoise(float2 p)
            {
                float2 i = floor(p);
                float2 f = frac(p);
                f = f * f * (3.0 - 2.0 * f);
                float a = Hash21(i);
                float b = Hash21(i + float2(1.0, 0.0));
                float c = Hash21(i + float2(0.0, 1.0));
                float d = Hash21(i + float2(1.0, 1.0));
                return lerp(lerp(a, b, f.x), lerp(c, d, f.x), f.y);
            }

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                VertexPositionInputs posInputs = GetVertexPositionInputs(IN.positionOS.xyz);
                OUT.positionCS = posInputs.positionCS;
                OUT.positionWS = posInputs.positionWS;
                OUT.normalWS = SafeNormalize(TransformObjectToWorldNormal(IN.normalOS));
                OUT.uv = IN.uv;
                OUT.screenPos = ComputeScreenPos(posInputs.positionCS);
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                // Smooth feathered beam profile on all 4 edges (never a hard quad!)
                float edgeX = smoothstep(0.0, _EdgeSoftness, IN.uv.x) * smoothstep(1.0, 1.0 - _EdgeSoftness, IN.uv.x);
                float edgeY = smoothstep(0.0, 0.30, IN.uv.y) * smoothstep(1.0, 0.55, IN.uv.y);
                float mask = pow(saturate(edgeX), 1.45) * edgeY;

                // Soft drifting atmospheric dust streaks
                float2 p1 = IN.uv * float2(_NoiseScale * 1.4, _NoiseScale * 0.7) + _ScrollSpeed.xy * _Time.y;
                float2 p2 = IN.uv * float2(_NoiseScale * 2.6, _NoiseScale * 1.3) - _ScrollSpeed.xy * (_Time.y * 0.65);
                float wisp = 0.62 + 0.38 * (SmoothNoise(p1) * 0.65 + SmoothNoise(p2) * 0.35);

                // Camera-angle fade so grazing cards never pop
                float3 V = SafeNormalize(GetWorldSpaceViewDir(IN.positionWS));
                float facing = saturate(abs(dot(SafeNormalize(IN.normalWS), V)) * 1.45);

                // Soft depth intersection with arena geometry
                float2 screenUV = IN.screenPos.xy / max(IN.screenPos.w, 1e-5);
                float sceneEyeZ = LinearEyeDepth(SampleSceneDepth(screenUV), _ZBufferParams);
                float depthFade = saturate((sceneEyeZ - IN.screenPos.w) / max(_SoftFade, 0.05));

                float shadowWorld = saturate(_SF4GlobalShadowWorld);
                half3 shadowTint = half3(0.24h, 0.68h, 1.35h);
                half3 col = lerp((half3)_BeamColor.rgb, shadowTint, (half)(shadowWorld * 0.85));
                half alpha = (half)(_BeamColor.a * mask * wisp * facing * depthFade * lerp(1.0, 0.72, shadowWorld));
                return half4(col, saturate(alpha));
            }
            ENDHLSL
        }
    }
}
