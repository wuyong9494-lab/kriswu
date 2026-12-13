Shader "BladeRift/URP/SF4_SkyBeam"
{
    Properties
    {
        _NoiseTex ("Vertical Plasma & Ink Noise", 2D) = "white" {}
        [HDR] _CoreColor ("Inner Plasma Core", Color) = (2.1, 2.0, 1.9, 1)
        [HDR] _EdgeColor ("Hero Shadow Pillar Tint", Color) = (0.35, 1.35, 2.15, 1)
        _Progress ("Beam Lifecycle [0..1]", Range(0, 1)) = 0.25
    }

    SubShader
    {
        Tags { "RenderType"="Transparent" "Queue"="Transparent+15" "RenderPipeline"="UniversalPipeline" }
        Blend One OneMinusSrcAlpha
        ZWrite Off
        Cull Back

        Pass
        {
            Name "SkyBeamForward"
            Tags { "LightMode"="UniversalForward" }
            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex vert
            #pragma fragment frag

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

            struct Attributes
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
                float2 uv         : TEXCOORD0;
                half4  color      : COLOR;
            };

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float2 uv         : TEXCOORD0;
                float3 positionWS : TEXCOORD1;
                float3 normalWS   : TEXCOORD2;
                half4  color      : COLOR;
            };

            TEXTURE2D(_NoiseTex); SAMPLER(sampler_NoiseTex);

            CBUFFER_START(UnityPerMaterial)
                float4 _NoiseTex_ST;
                half4  _CoreColor;
                half4  _EdgeColor;
                half   _Progress;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                VertexPositionInputs posInputs = GetVertexPositionInputs(IN.positionOS.xyz);
                OUT.positionCS = posInputs.positionCS;
                OUT.positionWS = posInputs.positionWS;
                OUT.normalWS = TransformObjectToWorldNormal(IN.normalOS);
                OUT.uv = IN.uv;
                OUT.color = IN.color;
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                // Smooth per-pixel cylindrical falloff (eliminates 24-segment vertical faceting during close-up Ultimate orbit!)
                half3 nWS = (half3)SafeNormalize(IN.normalWS);
                half3 vWS = (half3)SafeNormalize(GetWorldSpaceViewDir(IN.positionWS));
                half cylFresnel = pow(max(1e-4h, saturate(abs(dot(nWS, vWS)))), 1.85h);

                // U wraps around cylinder seamlessly, V rises 0 (floor) -> 1 (sky)
                float2 uv1 = float2(IN.uv.x * 2.0, IN.uv.y * 2.5 - _Progress * 2.4);
                float2 uv2 = float2(IN.uv.x * 3.0 + 0.35, IN.uv.y * 4.0 - _Progress * 3.8);
                half4 n1 = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, uv1);
                half4 n2 = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, uv2);

                half vFade = smoothstep(0.0h, 0.08h, IN.uv.y) * smoothstep(1.0h, 0.25h, IN.uv.y);
                half life = smoothstep(0.0h, 0.12h, _Progress) * smoothstep(1.0h, 0.42h, _Progress);

                half streaks = saturate(n1.r * 0.65h + n2.r * 0.45h);
                half inkVeil = smoothstep(0.44h, 0.84h, n1.g) * cylFresnel * vFade * life * 0.46h;
                half energy = pow(max(1e-4h, saturate(streaks * cylFresnel)), 1.55h) * vFade * life * IN.color.a * 1.15h;
                half core = pow(max(1e-4h, saturate(cylFresnel * (0.62h + 0.58h * n2.r))), 2.6h) * vFade * life;

                half3 col = lerp(_EdgeColor.rgb, _CoreColor.rgb, saturate(core * 1.5h)) * IN.color.rgb;
                // Alpha = dark sumi-e ink ribbons ONLY -> glowing energy is 100% additive (zero milky opaque tube!)
                half alpha = saturate(inkVeil);
                half3 premul = clamp(half3(0.02h, 0.025h, 0.04h) * inkVeil + col * energy, half3(0.0h, 0.0h, 0.0h), half3(4.8h, 4.8h, 4.8h));
                return half4(premul, alpha);
            }
            ENDHLSL
        }
    }
}
