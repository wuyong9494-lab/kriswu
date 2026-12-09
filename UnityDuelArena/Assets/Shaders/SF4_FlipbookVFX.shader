Shader "BladeRift/URP/SF4_FlipbookVFX"
{
    Properties
    {
        _MainTex ("Sprite or Flipbook Atlas (RGBA)", 2D) = "white" {}
        _Grid ("Grid Columns/Rows (1,1 = Single Sprite Fast Path)", Vector) = (8, 8, 0, 0)
        _Progress ("Playback Progress [0..1]", Range(0, 1)) = 0.0
        [HDR] _Tint ("HDR Tint Color", Color) = (1.35, 1.30, 1.25, 1)
        _SoftFade ("Legacy Soft Fade", Range(0.05, 1.0)) = 0.30
        [Enum(UnityEngine.Rendering.BlendMode)] _SrcBlend ("Src Blend", Float) = 5
        [Enum(UnityEngine.Rendering.BlendMode)] _DstBlend ("Dst Blend", Float) = 1
    }

    SubShader
    {
        Tags { "RenderType"="Transparent" "Queue"="Transparent+20" "RenderPipeline"="UniversalPipeline" }
        Blend [_SrcBlend] [_DstBlend]
        ZWrite Off
        Cull Off

        Pass
        {
            Name "FlipbookForward"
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
                float2 uv0        : TEXCOORD0;
                float2 uv1        : TEXCOORD1;
                half   frameBlend : TEXCOORD2;
                half4  color      : COLOR;
            };

            TEXTURE2D(_MainTex); SAMPLER(sampler_MainTex);

            CBUFFER_START(UnityPerMaterial)
                float4 _MainTex_ST;
                float4 _Grid;
                half   _Progress;
                half4  _Tint;
                half   _SoftFade;
            CBUFFER_END

            float2 FrameUV(float2 uv, float frameIdx, float2 grid)
            {
                float col = fmod(frameIdx, grid.x);
                float row = floor(frameIdx / grid.x);
                float flippedRow = (grid.y - 1.0) - row;
                return (uv + float2(col, flippedRow)) / grid;
            }

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                OUT.positionCS = TransformObjectToHClip(IN.positionOS.xyz);
                float totalFrames = max(1.0, _Grid.x * _Grid.y);
                if (totalFrames <= 1.5)
                {
                    OUT.uv0 = IN.uv;
                    OUT.uv1 = IN.uv;
                    OUT.frameBlend = 0.0h;
                }
                else
                {
                    float f = saturate((float)_Progress) * max(0.0, totalFrames - 1.001);
                    float idx0 = floor(f);
                    float idx1 = min(totalFrames - 1.0, idx0 + 1.0);
                    OUT.uv0 = FrameUV(IN.uv, idx0, _Grid.xy);
                    OUT.uv1 = FrameUV(IN.uv, idx1, _Grid.xy);
                    OUT.frameBlend = (half)(f - idx0);
                }
                OUT.color = IN.color;
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                // Single texture fetch fast path for all GPU sparks, wispy smoke, wisps, rings & lightning!
                half4 col = SAMPLE_TEXTURE2D(_MainTex, sampler_MainTex, IN.uv0);
                if (IN.frameBlend > 0.01h)
                {
                    half4 c1 = SAMPLE_TEXTURE2D(_MainTex, sampler_MainTex, IN.uv1);
                    col = lerp(col, c1, IN.frameBlend);
                }
                col.rgb = clamp(col.rgb * _Tint.rgb * IN.color.rgb, half3(0.0h, 0.0h, 0.0h), half3(5.5h, 5.5h, 5.5h));
                col.a = saturate(col.a * _Tint.a * IN.color.a);
                return col;
            }
            ENDHLSL
        }
    }
}
