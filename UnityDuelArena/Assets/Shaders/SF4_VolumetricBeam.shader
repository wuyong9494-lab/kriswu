Shader "BladeRift/URP/SF4_VolumetricBeam"
{
    Properties
    {
        _MainTex ("Feathered God-Ray Texture (A)", 2D) = "white" {}
        [HDR] _BeamColor ("HDR Beam / Mist Color", Color) = (1.35, 1.05, 0.62, 0.24)
        _SoftFade ("Depth Soft Fade Distance (m)", Range(0.05, 3.0)) = 0.85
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
            #pragma multi_compile_instancing

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareDepthTexture.hlsl"

            float _SF4GlobalShadowWorld;

            struct Attributes
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
                float2 uv         : TEXCOORD0;
                UNITY_VERTEX_INPUT_INSTANCE_ID
            };

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float2 uv         : TEXCOORD0;
                half   facing     : TEXCOORD1;
                float4 screenPos  : TEXCOORD2;
                UNITY_VERTEX_INPUT_INSTANCE_ID
            };

            TEXTURE2D(_MainTex); SAMPLER(sampler_MainTex);

            CBUFFER_START(UnityPerMaterial)
                float4 _MainTex_ST;
                float4 _BeamColor;
                float4 _ScrollSpeed;
                float  _SoftFade;
                float  _NoiseScale;
                float  _EdgeSoftness;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                UNITY_SETUP_INSTANCE_ID(IN);
                UNITY_TRANSFER_INSTANCE_ID(IN, OUT);
                VertexPositionInputs posInputs = GetVertexPositionInputs(IN.positionOS.xyz);
                OUT.positionCS = posInputs.positionCS;
                OUT.screenPos = ComputeScreenPos(OUT.positionCS);
                OUT.uv = IN.uv;
                float3 nWS = SafeNormalize(TransformObjectToWorldNormal(IN.normalOS));
                float3 vWS = SafeNormalize(GetWorldSpaceViewDir(posInputs.positionWS));
                OUT.facing = (half)saturate(abs(dot(nWS, vWS)) * 1.45);
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                UNITY_SETUP_INSTANCE_ID(IN);
                half edge = clamp((half)_EdgeSoftness, 0.06h, 0.24h);
                half edgeFade = smoothstep(0.0h, edge, (half)IN.uv.x) * smoothstep(1.0h, 1.0h - edge, (half)IN.uv.x)
                              * smoothstep(0.0h, 0.12h, (half)IN.uv.y) * smoothstep(1.0h, 0.16h, (half)IN.uv.y);
                float2 driftUV = float2(
                    saturate(IN.uv.x + sin(_Time.y * 0.35 + IN.uv.y * 2.2) * _ScrollSpeed.x * 0.45),
                    saturate(IN.uv.y)
                );
                half baseMask = pow(max(1e-4h, SAMPLE_TEXTURE2D(_MainTex, sampler_MainTex, driftUV).a), 0.72h);
                half shaftRipple = 0.78h + 0.22h * sin(_Time.y * (half)(abs(_ScrollSpeed.y) * 8.0 + 0.55) + (half)(IN.uv.x * _NoiseScale * 3.4));

                // True URP scene-depth fade so volumetric god-rays & floor mist blend smoothly into geometry!
                float2 screenUV = IN.screenPos.xy / max(1e-5, IN.screenPos.w);
                float rawDepth = SampleSceneDepth(screenUV);
                half depthFade = 1.0h;
                if (rawDepth > 1e-5 && rawDepth < 0.99999)
                {
                    float sceneEyeZ = LinearEyeDepth(rawDepth, _ZBufferParams);
                    float beamEyeZ = IN.screenPos.w;
                    float softDist = max(0.08, _SoftFade);
                    depthFade = (half)saturate((sceneEyeZ - beamEyeZ) / softDist);
                }

                half mask = saturate(baseMask * edgeFade * shaftRipple * depthFade * 1.45h);
                half shadowWorld = (half)saturate(_SF4GlobalShadowWorld);
                half3 shadowTint = half3(0.24h, 0.68h, 1.35h);
                half3 col = clamp(lerp((half3)_BeamColor.rgb, shadowTint, shadowWorld * 0.85h), half3(0.0h, 0.0h, 0.0h), half3(4.0h, 4.0h, 4.0h));
                half alpha = (half)_BeamColor.a * mask * IN.facing * lerp(1.0h, 0.55h, shadowWorld);
                return half4(col, saturate(alpha));
            }
            ENDHLSL
        }
    }
}
