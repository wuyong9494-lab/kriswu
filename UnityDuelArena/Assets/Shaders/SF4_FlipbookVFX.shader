Shader "BladeRift/URP/SF4_FlipbookVFX"
{
    Properties
    {
        _MainTex ("Flipbook Atlas (RGBA)", 2D) = "white" {}
        _Grid ("Grid Columns/Rows", Vector) = (8, 8, 0, 0)
        _Progress ("Playback Progress [0..1]", Range(0, 1)) = 0.0
        [HDR] _Tint ("HDR Tint Color", Color) = (1.6, 1.5, 1.4, 1)
        _SoftFade ("Soft Particle Depth Fade", Range(0.05, 1.0)) = 0.30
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
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareDepthTexture.hlsl"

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
                float4 screenPos  : TEXCOORD3;
                half4  color      : COLOR;
            };

            TEXTURE2D(_MainTex); SAMPLER(sampler_MainTex);

            CBUFFER_START(UnityPerMaterial)
                float4 _Grid;
                half   _Progress;
                half4  _Tint;
                half   _SoftFade;
            CBUFFER_END

            float2 FrameUV(float2 uv, float frameIdx, float2 grid)
            {
                float col = fmod(frameIdx, grid.x);
                float row = floor(frameIdx / grid.x);
                // Top-to-bottom atlas layout matching PIL PNG coordinates
                float flippedRow = (grid.y - 1.0) - row;
                return (uv + float2(col, flippedRow)) / grid;
            }

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                VertexPositionInputs posInputs = GetVertexPositionInputs(IN.positionOS.xyz);
                OUT.positionCS = posInputs.positionCS;
                float totalFrames = max(1.0, _Grid.x * _Grid.y);
                float f = saturate(_Progress) * max(0.0, totalFrames - 1.001);
                float idx0 = floor(f);
                float idx1 = min(totalFrames - 1.0, idx0 + 1.0);
                OUT.uv0 = FrameUV(IN.uv, idx0, _Grid.xy);
                OUT.uv1 = FrameUV(IN.uv, idx1, _Grid.xy);
                OUT.frameBlend = (half)(f - idx0);
                OUT.screenPos = ComputeScreenPos(posInputs.positionCS);
                OUT.color = IN.color;
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                half4 c0 = SAMPLE_TEXTURE2D(_MainTex, sampler_MainTex, IN.uv0);
                half4 c1 = SAMPLE_TEXTURE2D(_MainTex, sampler_MainTex, IN.uv1);
                half4 col = lerp(c0, c1, IN.frameBlend);

                float2 screenUV = IN.screenPos.xy / max(IN.screenPos.w, 1e-5);
                float sceneEyeZ = LinearEyeDepth(SampleSceneDepth(screenUV), _ZBufferParams);
                half depthFade = lerp(0.50h, 1.0h, saturate((sceneEyeZ - IN.screenPos.w) / max(_SoftFade, 0.01h)));

                col.rgb *= _Tint.rgb * IN.color.rgb;
                col.a *= _Tint.a * IN.color.a * depthFade;
                return col;
            }
            ENDHLSL
        }
    }
}
