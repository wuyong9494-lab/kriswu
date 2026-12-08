Shader "BladeRift/URP/SF4_Unlit"
{
    Properties
    {
        _BaseMap ("Base Texture (sRGB)", 2D) = "white" {}
        _BaseColor ("Base Color", Color) = (1,1,1,1)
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
            };

            TEXTURE2D(_BaseMap); SAMPLER(sampler_BaseMap);
            float _SF4GlobalShadowWorld;

            CBUFFER_START(UnityPerMaterial)
                float4 _BaseMap_ST;
                half4  _BaseColor;
                half   _AlphaClip;
                half   _Cutoff;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                VertexPositionInputs posInputs = GetVertexPositionInputs(IN.positionOS.xyz);
                OUT.positionCS = posInputs.positionCS;
                OUT.uv = TRANSFORM_TEX(IN.uv, _BaseMap);
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                half4 col = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv) * _BaseColor;
                if (_AlphaClip > 0.5h)
                {
                    clip(col.a - _Cutoff);
                }
                // Plunge sky backdrop into dramatic SF4 Shadow-World midnight indigo when Shadow Form activates
                half sw = saturate((half)_SF4GlobalShadowWorld);
                half luma = dot(col.rgb, half3(0.2126h, 0.7152h, 0.0722h));
                half3 shadowSky = lerp(half3(0.015h, 0.030h, 0.065h), half3(0.06h, 0.14h, 0.26h), saturate(luma * 1.15h));
                half3 finalRgb = lerp(min(col.rgb, half3(0.96h, 0.96h, 0.96h)), shadowSky, sw * 0.90h);
                return half4(finalRgb, 1.0h);
            }
            ENDHLSL
        }
    }
}
