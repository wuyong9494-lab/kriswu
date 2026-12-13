Shader "BladeRift/URP/SF4_ContactShadow"
{
    Properties
    {
        _Color ("Shadow Color", Color) = (0.015, 0.015, 0.025, 0.66)
        _Softness ("Edge Softness", Range(0.1, 1.0)) = 0.78
    }

    SubShader
    {
        Tags { "RenderType"="Transparent" "Queue"="Transparent-20" "RenderPipeline"="UniversalPipeline" }
        Blend SrcAlpha OneMinusSrcAlpha
        ZWrite Off
        Cull Off
        Offset -2, -2

        Pass
        {
            Name "ContactShadowForward"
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
            };

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float2 uv         : TEXCOORD0;
            };

            CBUFFER_START(UnityPerMaterial)
                half4 _Color;
                half  _Softness;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                OUT.positionCS = TransformObjectToHClip(IN.positionOS.xyz);
                OUT.uv = IN.uv;
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                half2 d = IN.uv * 2.0h - 1.0h;
                half r = length(d);
                half penumbra = smoothstep(1.0h, 1.0h - _Softness, r);
                half umbra = smoothstep(0.58h, 0.05h, r);
                half alpha = saturate(penumbra * penumbra * 0.58h + umbra * 0.48h) * _Color.a;
                return half4(_Color.rgb, alpha);
            }
            ENDHLSL
        }
    }
}
