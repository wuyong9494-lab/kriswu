Shader "BladeRift/URP/SF4_HeroPBR"
{
    Properties
    {
        _BaseMap ("Albedo (RGB) Alpha (A)", 2D) = "white" {}
        _BaseColor ("Base Color", Color) = (1,1,1,1)
        _BumpMap ("Normal Map", 2D) = "bump" {}
        _BumpScale ("Normal Strength", Range(0, 2.5)) = 1.25
        _MetallicGlossMap ("Metallic (B) Roughness (G) AO (R)", 2D) = "white" {}
        _Metallic ("Metallic Multiplier", Range(0, 1)) = 1.0
        _Smoothness ("Smoothness Multiplier", Range(0, 1)) = 1.0
        _OcclusionStrength ("AO Strength", Range(0, 1)) = 0.85

        [Header(SF4 Sculpted Realism)]
        _EdgeWearStrength ("Forged Steel Curvature Wear", Range(0, 1)) = 0.34
        _AnisoHighlight ("Armor Anisotropic Glint", Range(0, 1)) = 0.28
        _SkinWrap ("Portrait Skin Subsurface Wrap", Range(0, 0.5)) = 0.0
        _RimColor ("Shadow-World Fresnel Rim", Color) = (0.24, 0.88, 1.0, 1)
        _RimPower ("Rim Power", Range(1.2, 6.0)) = 2.6
        _RimIntensity ("Rim Intensity", Range(0, 4.0)) = 0.35

        [Header(Combat Dynamic Flash)]
        [HDR] _ImpactFlashColor ("Impact / Armor Flash", Color) = (1.6, 1.2, 0.65, 1)
        _ImpactFlash ("Impact Flash Weight", Range(0, 1)) = 0.0
        _ShadowWorldBlend ("Shadow World Blend", Range(0, 1)) = 0.0
    }

    SubShader
    {
        Tags { "RenderType"="Opaque" "RenderPipeline"="UniversalPipeline" "Queue"="Geometry" }
        LOD 300

        Pass
        {
            Name "ForwardLit"
            Tags { "LightMode"="UniversalForward" }
            Cull Back
            ZWrite On

            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex vert
            #pragma fragment frag
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE
            #pragma multi_compile _ _ADDITIONAL_LIGHTS_VERTEX _ADDITIONAL_LIGHTS
            #pragma multi_compile_fragment _ _SHADOWS_SOFT
            #pragma multi_compile_fog

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

            struct Attributes
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
                float4 tangentOS  : TANGENT;
                float2 uv         : TEXCOORD0;
            };

            struct Varyings
            {
                float4 positionCS  : SV_POSITION;
                float2 uv          : TEXCOORD0;
                float3 positionWS  : TEXCOORD1;
                float3 normalWS    : TEXCOORD2;
                float4 tangentWS   : TEXCOORD3;
                float  fogFactor   : TEXCOORD4;
            };

            TEXTURE2D(_BaseMap);          SAMPLER(sampler_BaseMap);
            TEXTURE2D(_BumpMap);          SAMPLER(sampler_BumpMap);
            TEXTURE2D(_MetallicGlossMap); SAMPLER(sampler_MetallicGlossMap);

            CBUFFER_START(UnityPerMaterial)
                float4 _BaseMap_ST;
                half4  _BaseColor;
                half   _BumpScale;
                half   _Metallic;
                half   _Smoothness;
                half   _OcclusionStrength;
                half   _EdgeWearStrength;
                half   _AnisoHighlight;
                half   _SkinWrap;
                half4  _RimColor;
                half   _RimPower;
                half   _RimIntensity;
                half4  _ImpactFlashColor;
                half   _ImpactFlash;
                half   _ShadowWorldBlend;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                VertexPositionInputs posInputs = GetVertexPositionInputs(IN.positionOS.xyz);
                VertexNormalInputs normInputs = GetVertexNormalInputs(IN.normalOS, IN.tangentOS);
                OUT.positionCS = posInputs.positionCS;
                OUT.positionWS = posInputs.positionWS;
                OUT.normalWS = normInputs.normalWS;
                OUT.tangentWS = float4(normInputs.tangentWS, IN.tangentOS.w);
                OUT.uv = TRANSFORM_TEX(IN.uv, _BaseMap);
                OUT.fogFactor = ComputeFogFactor(posInputs.positionCS.z);
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                half4 albedoTex = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv) * _BaseColor;
                half3 orm = SAMPLE_TEXTURE2D(_MetallicGlossMap, sampler_MetallicGlossMap, IN.uv).rgb;
                half ao = lerp(1.0h, orm.r, _OcclusionStrength);
                half roughness = saturate(orm.g);
                half metallic = saturate(orm.b * _Metallic);

                // Calibrated SF4 PBR separation: crisp forged steel vs matte woven cloth (zero plastic sheen!)
                half metalMask = smoothstep(0.22h, 0.62h, metallic);
                half calibratedRough = lerp(max(roughness, 0.78h), clamp(roughness, 0.14h, 0.34h), metalMask);
                half smoothness = saturate((1.0h - calibratedRough) * _Smoothness);

                half3 nTS = UnpackNormalScale(SAMPLE_TEXTURE2D(_BumpMap, sampler_BumpMap, IN.uv), _BumpScale);
                half3 bitangent = cross(IN.normalWS, IN.tangentWS.xyz) * IN.tangentWS.w;
                half3x3 tbn = half3x3(IN.tangentWS.xyz, bitangent, IN.normalWS);
                half3 N = normalize(mul(nTS, tbn));
                half3 V = normalize(GetWorldSpaceViewDir(IN.positionWS));

                // Screen-space derivative curvature edge wear on forged steel ridges
                half3 dNdx = ddx(N);
                half3 dNdy = ddy(N);
                half curvature = saturate((length(dNdx) + length(dNdy)) * 3.8h);
                half edgeWear = curvature * metalMask * _EdgeWearStrength * ao;
                half3 albedo = albedoTex.rgb + edgeWear * half3(0.26h, 0.28h, 0.32h);

                // Standard URP PBR lighting + soft shadows
                InputData inputData = (InputData)0;
                inputData.positionWS = IN.positionWS;
                inputData.normalWS = N;
                inputData.viewDirectionWS = V;
                inputData.shadowCoord = TransformWorldToShadowCoord(IN.positionWS);
                inputData.fogCoord = IN.fogFactor;
                inputData.bakedGI = SampleSH(N) * ao;
                inputData.normalizedScreenSpaceUV = GetNormalizedScreenSpaceUV(IN.positionCS);

                SurfaceData surf = (SurfaceData)0;
                surf.albedo = albedo;
                surf.metallic = metallic;
                surf.smoothness = smoothness;
                surf.occlusion = ao;
                surf.alpha = 1.0h;

                half4 lit = UniversalFragmentPBR(inputData, surf);

                // Sculpted 3/4 portrait subsurface wrap on skin (eliminates harsh shadow terminator without flattening!)
                Light mainLight = GetMainLight(inputData.shadowCoord);
                half ndl = dot(N, mainLight.direction);
                if (_SkinWrap > 0.001h)
                {
                    half wrap = saturate((ndl + _SkinWrap) / (1.0h + _SkinWrap));
                    half subScatter = saturate(wrap - max(0.0h, ndl)) * _SkinWrap * 1.15h;
                    lit.rgb += albedo * mainLight.color * half3(1.0h, 0.46h, 0.34h) * subScatter * ao;
                }

                // Forged steel anisotropic catchlight band across shoulders & blades
                half3 H = normalize(mainLight.direction + V);
                half aniso = pow(saturate(1.0h - abs(dot(normalize(IN.tangentWS.xyz), H))), 10.0h) * max(0.0h, ndl);
                lit.rgb += mainLight.color * aniso * metalMask * _AnisoHighlight * ao;

                // Shadow-World / Heroic Fresnel rim light (HDR values > 1.0 bloom cleanly through URP Bloom!)
                half fresnel = pow(1.0h - saturate(dot(N, V)), _RimPower);
                half rimBoost = _RimIntensity + _ShadowWorldBlend * 1.85h;
                lit.rgb += _RimColor.rgb * fresnel * rimBoost * (0.35h + 0.65h * metalMask);

                // Visceral impact hit-flash (HDR white-gold armor glint on connected strikes!)
                lit.rgb = lerp(lit.rgb, lit.rgb + _ImpactFlashColor.rgb * (0.55h + 0.85h * fresnel), _ImpactFlash);
                lit.rgb = MixFog(lit.rgb, IN.fogFactor);
                return half4(lit.rgb, 1.0h);
            }
            ENDHLSL
        }

        Pass
        {
            Name "ShadowCaster"
            Tags { "LightMode"="ShadowCaster" }
            ZWrite On
            ZTest LEqual
            ColorMask 0
            Cull Back

            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex ShadowVert
            #pragma fragment ShadowFrag

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Shadows.hlsl"

            float3 _LightDirection;

            struct ShadowAttributes
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
            };

            struct ShadowVaryings
            {
                float4 positionCS : SV_POSITION;
            };

            ShadowVaryings ShadowVert(ShadowAttributes IN)
            {
                ShadowVaryings OUT;
                float3 posWS = TransformObjectToWorld(IN.positionOS.xyz);
                float3 normWS = TransformObjectToWorldNormal(IN.normalOS);
                float4 posCS = TransformWorldToHClip(ApplyShadowBias(posWS, normWS, _LightDirection));
                #if UNITY_REVERSED_Z
                    posCS.z = min(posCS.z, UNITY_NEAR_CLIP_VALUE);
                #else
                    posCS.z = max(posCS.z, UNITY_NEAR_CLIP_VALUE);
                #endif
                OUT.positionCS = posCS;
                return OUT;
            }

            half4 ShadowFrag(ShadowVaryings IN) : SV_Target
            {
                return 0;
            }
            ENDHLSL
        }
    }
}
