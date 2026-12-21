Shader "BladeRift/URP/SF4_ContactShadow"
{
    Properties
    {
        _Color ("Shadow Color", Color) = (0.01, 0.01, 0.018, 0.82)
        _Softness ("Edge Softness", Range(0.1, 1.0)) = 0.72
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
                half penumbra = 1.0h - smoothstep(1.0h - _Softness, 1.0h, r);
                half umbra = 1.0h - smoothstep(.04h, .66h, r);
                half alpha = saturate(penumbra * .39h + umbra * .58h) * _Color.a;
                return half4(_Color.rgb, alpha);
            }
            ENDHLSL
        }
    }
}
