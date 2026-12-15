Shader "BladeRift/URP/SF4_FlipbookVFX"
{
    Properties
    {
        _MainTex ("Sprite or Flipbook Atlas (RGBA)", 2D) = "white" {}
        _Grid ("Grid Columns/Rows (1,1 = Single Sprite Fast Path)", Vector) = (8, 8, 0, 0)
        _Progress ("Playback Progress [0..1]", Range(0, 1)) = 0.0
        [HDR] _Tint ("HDR Tint Color", Color) = (1.35, 1.30, 1.25, 1)
        _SoftFade ("Depth Soft Particle Fade Distance (m)", Range(0.05, 1.5)) = 0.32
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
            #pragma multi_compile_instancing

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareDepthTexture.hlsl"

            struct Attributes
            {
                float4 positionOS : POSITION;
                float2 uv         : TEXCOORD0;
                half4  color      : COLOR;
                UNITY_VERTEX_INPUT_INSTANCE_ID
            };

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float2 uv0        : TEXCOORD0;
                float2 uv1        : TEXCOORD1;
                half   frameBlend : TEXCOORD2;
                float4 screenPos  : TEXCOORD3;
                half4  color      : COLOR;
                UNITY_VERTEX_INPUT_INSTANCE_ID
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
                UNITY_SETUP_INSTANCE_ID(IN);
                UNITY_TRANSFER_INSTANCE_ID(IN, OUT);
                OUT.positionCS = TransformObjectToHClip(IN.positionOS.xyz);
                OUT.screenPos = ComputeScreenPos(OUT.positionCS);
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
                UNITY_SETUP_INSTANCE_ID(IN);
                half4 col = SAMPLE_TEXTURE2D(_MainTex, sampler_MainTex, IN.uv0);
                if (IN.frameBlend > 0.01h)
                {
                    half4 c1 = SAMPLE_TEXTURE2D(_MainTex, sampler_MainTex, IN.uv1);
                    col = lerp(col, c1, IN.frameBlend);
                }

                // True URP depth-soft particle fade so smoke/dust/sparks never hard-clip stone floors!
                float2 screenUV = IN.screenPos.xy / max(1e-5, IN.screenPos.w);
                float rawDepth = SampleSceneDepth(screenUV);
                half depthFade = 1.0h;
                if (rawDepth > 1e-5 && rawDepth < 0.99999)
                {
                    float sceneEyeZ = LinearEyeDepth(rawDepth, _ZBufferParams);
                    float partEyeZ = IN.screenPos.w;
                    float softDist = max(0.05, (float)_SoftFade);
                    depthFade = (half)saturate((sceneEyeZ - partEyeZ) / softDist);
                }

                col.rgb = clamp(col.rgb * _Tint.rgb * IN.color.rgb, half3(0.0h, 0.0h, 0.0h), half3(5.5h, 5.5h, 5.5h));
                col.a = saturate(col.a * _Tint.a * IN.color.a * depthFade);
                return col;
            }
            ENDHLSL
        }
    }
}
