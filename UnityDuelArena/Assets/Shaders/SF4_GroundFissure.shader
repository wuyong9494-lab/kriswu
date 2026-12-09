Shader "BladeRift/URP/SF4_GroundFissure"
{
    Properties
    {
        _NoiseTex ("Fissure Crack & Crust Noise", 2D) = "white" {}
        [HDR] _CoreColor ("Molten / Shadow Crack Core", Color) = (2.4, 1.35, 0.45, 1)
        [HDR] _EdgeColor ("Smoldering Fissure Rim", Color) = (1.35, 0.35, 0.12, 1)
        _CrustColor ("Scorched Basalt Crust", Color) = (0.04, 0.04, 0.05, 1)
        _Progress ("Eruption & Cooling Progress [0..1]", Range(0, 1)) = 0.25
    }

    SubShader
    {
        Tags { "RenderType"="Transparent" "Queue"="Transparent+8" "RenderPipeline"="UniversalPipeline" }
        Blend One OneMinusSrcAlpha
        ZWrite Off
        Cull Off
        Offset -1, -1

        Pass
        {
            Name "GroundFissureForward"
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
                float2 uv         : TEXCOORD0;
                half4  color      : COLOR;
            };

            TEXTURE2D(_NoiseTex); SAMPLER(sampler_NoiseTex);

            CBUFFER_START(UnityPerMaterial)
                float4 _NoiseTex_ST;
                half4  _CoreColor;
                half4  _EdgeColor;
                half4  _CrustColor;
                half   _Progress;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                OUT.positionCS = TransformObjectToHClip(IN.positionOS.xyz);
                OUT.uv = IN.uv;
                OUT.color = IN.color;
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                // U = fissure length 0..1 from impact origin; V = 0.5 is the jagged center magma/shadow crack!
                half4 n = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, IN.uv * float2(3.2, 2.0));
                half4 nFine = SAMPLE_TEXTURE2D(_NoiseTex, sampler_NoiseTex, IN.uv * float2(7.0, 4.5));

                // Erupt rapidly from impact point (0..0.16s), hold smoldering, then cool & fade cleanly
                half erupt = smoothstep(saturate(_Progress * 6.5h) + 0.08h, saturate(_Progress * 6.5h) - 0.14h, IN.uv.x);
                half tipFade = smoothstep(0.0h, 0.06h, IN.uv.x) * smoothstep(1.0h, 0.80h, IN.uv.x);
                half coolFade = smoothstep(1.0h, 0.58h, _Progress);

                // Jagged center fissure displaced organically by noise around V = 0.5
                half distCenter = abs(IN.uv.y - 0.5h + (n.g - 0.5h) * 0.18h + (nFine.b - 0.5h) * 0.06h);

                // Dark scorched basalt/ash border flanking the crack
                half crust = smoothstep(0.46h, 0.22h, distCenter) * (0.65h + 0.45h * n.g) * erupt * tipFade * coolFade;
                // Glowing incandescent fracture strictly in the central trough (distCenter < 0.14)
                half crackRim = smoothstep(0.20h, 0.06h, distCenter) * (0.65h + 0.55h * nFine.r);
                half crackCore = smoothstep(0.085h, 0.015h, distCenter);
                half heat = smoothstep(0.95h, 0.18h, _Progress); // Cools from hot core to dark ash!

                half glowMask = saturate((crackRim * 0.85h + crackCore * 1.15h) * erupt * tipFade * heat * IN.color.a);
                half crustAlpha = saturate(crust * 0.86h * IN.color.a);

                half3 glowCol = lerp(_EdgeColor.rgb, _CoreColor.rgb, saturate(crackCore * 1.35h)) * IN.color.rgb;
                half finalAlpha = saturate(max(crustAlpha, glowMask * 0.90h));
                half3 premul = clamp(_CrustColor.rgb * crustAlpha + glowCol * glowMask, half3(0.0h, 0.0h, 0.0h), half3(5.0h, 5.0h, 5.0h));
                return half4(premul, finalAlpha);
            }
            ENDHLSL
        }
    }
}
