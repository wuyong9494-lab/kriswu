Shader "BladeRift/URP/SF4_Unlit"
{
    Properties
    {
        _BaseMap ("Base Texture (sRGB)", 2D) = "white" {}
        _BaseColor ("Base Color", Color) = (1,1,1,1)
        [HideInInspector] _SkyBackdrop ("Arena cyclorama", Float) = 0
        _AlphaClip ("Alpha Clip", Float) = 0.0
        _Cutoff ("Alpha Cutoff", Range(0, 1)) = 0.5
        [Enum(UnityEngine.Rendering.CullMode)] _Cull ("Cull Mode", Float) = 0
    }

    SubShader
    {
        Tags { "RenderType"="Opaque" "RenderPipeline"="UniversalPipeline" "Queue"="Geometry" }
        LOD 100

        Pass
        {
            Name "UnlitForward"
            Tags { "LightMode"="UniversalForward" }
            Cull [_Cull]
            ZWrite On

            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex vert
            #pragma fragment frag
            #pragma multi_compile_local_fragment _ _ALPHATEST_ON

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

            struct Attributes
            {
                float4 positionOS : POSITION;
                float2 uv         : TEXCOORD0;
            };

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float2 uv         : TEXCOORD0;
                float3 positionWS : TEXCOORD1;
            };

            TEXTURE2D(_BaseMap); SAMPLER(sampler_BaseMap);
            float _SF4GlobalShadowWorld;
            float4 _SF4GlobalWeatherTint;

            CBUFFER_START(UnityPerMaterial)
                float4 _BaseMap_ST;
                half4  _BaseColor;
                half   _AlphaClip;
                half   _SkyBackdrop;
                half   _Cutoff;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                // The four arena skies are open cylinders. Preserve the horizon and
                // extend only the upper two rings for overhead attacks and tall guards.
                float3 p = IN.positionOS.xyz;
                p.y += _SkyBackdrop * (max(0.0, p.y - 7.27) * 1.75 - max(0.0, -p.y - 3.0));
                VertexPositionInputs posInputs = GetVertexPositionInputs(p);
                OUT.positionCS = posInputs.positionCS;
                OUT.positionWS = posInputs.positionWS;
                OUT.uv = TRANSFORM_TEX(IN.uv, _BaseMap);
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                half4 col = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv) * _BaseColor;
                #ifdef _ALPHATEST_ON
                    clip(col.a - _Cutoff);
                #endif
                // Tsushima HDR Sky: lift bright sun/moon/cloud highlights into >1.0 HDR so 6-mip Bloom wraps silhouettes!
                half sw = saturate((half)_SF4GlobalShadowWorld);
                half luma = dot(col.rgb, half3(0.2126h, 0.7152h, 0.0722h));
                half hdrSunLift = smoothstep(0.62h, 0.98h, luma);
                half3 skyTint = lerp(col.rgb, luma.xxx, .14h * _SkyBackdrop);
                half3 normalSky = skyTint * (1.0h + hdrSunLift * 0.72h) * (1.0h - .14h * _SkyBackdrop);
                // Seamless lower-horizon mist fusion with arena fog color (eliminates cardboard backdrop seam!)
                half horizonMist = (1.0h - smoothstep(-0.8h, 5.5h, (half)IN.positionWS.y)) * 0.36h;
                half3 weatherFog = lerp((half3)unity_FogColor.rgb * 1.45h, (half3)_SF4GlobalWeatherTint.rgb, saturate((half)_SF4GlobalWeatherTint.w) * 0.55h);
                normalSky = lerp(normalSky, weatherFog, horizonMist);
                half3 shadowSky = lerp(half3(0.012h, 0.026h, 0.058h), half3(0.06h, 0.14h, 0.26h), saturate(luma * 1.15h));
                half3 finalRgb = lerp(min(normalSky, half3(2.20h, 2.20h, 2.20h)), shadowSky, sw * 0.90h);
                return half4(finalRgb, 1.0h);
            }
            ENDHLSL
        }
    }
}
