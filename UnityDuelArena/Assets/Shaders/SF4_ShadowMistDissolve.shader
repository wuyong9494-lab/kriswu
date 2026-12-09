Shader "BladeRift/URP/SF4_ShadowMistDissolve"
{
    Properties
    {
        _BaseMap ("Base Texture", 2D) = "white" {}
        _NoiseTex ("Dissolve Noise", 2D) = "white" {}
        _BaseColor ("Obsidian Base Tint", Color) = (0.09, 0.13, 0.20, 1)
        [HDR] _RimColor ("Spectral Edge HDR Color", Color) = (0.35, 1.85, 2.6, 1)
        _Dissolve ("Dissolve Amount [0..1]", Range(0, 1)) = 0.0
        _EdgeWidth ("Burning Edge Width", Range(0.02, 0.25)) = 0.10
        _RimPower ("Fresnel Power", Range(1.2, 5.0)) = 2.4
    }

    SubShader
    {
        Tags { "RenderType"="TransparentCutout" "Queue"="AlphaTest" "RenderPipeline"="UniversalPipeline" }
        Cull Back

        Pass
        {
            Name "ShadowMistForward"
            Tags { "LightMode"="UniversalForward" }
            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex vert
            #pragma fragment frag

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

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
                float3 positionWS : TEXCOORD1;
                float3 normalWS   : TEXCOORD2;
            };

            TEXTURE2D(_BaseMap);  SAMPLER(sampler_BaseMap);
            TEXTURE2D(_NoiseTex); SAMPLER(sampler_NoiseTex);

            CBUFFER_START(UnityPerMaterial)
                half4 _BaseColor;
                half4 _RimColor;
                half  _Dissolve;
                half  _EdgeWidth;
                half  _RimPower;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                VertexPositionInputs posInputs = GetVertexPositionInputs(IN.positionOS.xyz);
                OUT.positionCS = posInputs.positionCS;
                OUT.positionWS = posInputs.positionWS;
                OUT.normalWS = TransformObjectToWorldNormal(IN.normalOS);
                OUT.uv = IN.uv;
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                float2 scrollUV = IN.uv * 2.2 + float2(0.0, -_Time.y * 0.45);
                half noise = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, scrollUV).g;
                half cut = noise - _Dissolve;
                clip(cut);

                half3 N = (half3)SafeNormalize(IN.normalWS);
                half3 V = (half3)SafeNormalize(GetWorldSpaceViewDir(IN.positionWS));
                Light mainLight = GetMainLight();
                half ndl = saturate(dot(N, (half3)mainLight.direction)) * 0.55h + 0.45h;

                half3 tex = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv).rgb * _BaseColor.rgb * ndl;
                half fresnel = pow(max(1e-4h, 1.0h - saturate(dot(N, V))), _RimPower);
                half edgeBurn = 1.0h - smoothstep(0.0h, _EdgeWidth, cut);
                half3 hdrCol = min(tex + _RimColor.rgb * (fresnel * 1.15h + edgeBurn * 2.1h), half3(4.5h, 4.5h, 4.5h));
                return half4(hdrCol, 1.0h);
            }
            ENDHLSL
        }
    }
}
