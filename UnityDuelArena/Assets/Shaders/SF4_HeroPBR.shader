Shader "BladeRift/URP/SF4_HeroPBR"
{
    Properties
    {
        _BaseMap ("Albedo (RGB) Alpha (A)", 2D) = "white" {}
        _BaseColor ("Base Color", Color) = (1,1,1,1)
        _BumpMap ("glTF Tangent Normal Map", 2D) = "bump" {}
        _BumpScale ("Normal Strength", Range(0, 2.5)) = 1.0
        _HasNormalMap ("Has glTF Normal Map", Float) = 0.0
        _MetallicGlossMap ("glTF Metallic (B) Roughness (G)", 2D) = "white" {}
        _Metallic ("Metallic Factor", Range(0, 1)) = 0.0
        _Roughness ("Roughness Factor", Range(0, 1)) = 0.85
        _OcclusionMap ("Occlusion Map (R)", 2D) = "white" {}
        _OcclusionStrength ("AO Strength", Range(0, 1)) = 0.85
        _EmissionMap ("Emission Map", 2D) = "white" {}
        [HDR] _EmissionColor ("Emission Color", Color) = (0,0,0,1)
        _AlphaClip ("Alpha Clip", Float) = 0.0
        _Cutoff ("Alpha Cutoff", Range(0, 1)) = 0.5
        [Enum(UnityEngine.Rendering.CullMode)] _Cull ("Cull Mode", Float) = 2

        [Header(SF4 Sculpted Realism)]
        _EdgeWearStrength ("Forged Steel Curvature Wear", Range(0, 1)) = 0.0
        _AnisoHighlight ("Armor Anisotropic Glint", Range(0, 1)) = 0.0
        _SkinWrap ("Portrait Skin Subsurface Wrap", Range(0, 0.5)) = 0.0
        _RimColor ("Hero / Shadow-World Rim", Color) = (0.65, 0.78, 0.95, 1)
        _RimPower ("Rim Power", Range(1.2, 6.0)) = 3.2
        _RimIntensity ("Rim Intensity", Range(0, 2.0)) = 0.0

        [Header(Combat Dynamic Flash)]
        [HDR] _ImpactFlashColor ("Impact / Armor Flash", Color) = (1.35, 1.05, 0.55, 1)
        _ImpactFlash ("Impact Flash Weight", Range(0, 1)) = 0.0
        _ShadowWorldBlend ("Shadow World Blend", Range(0, 1)) = 0.0
    }

    SubShader
    {
        Tags { "RenderType"="Opaque" "RenderPipeline"="UniversalPipeline" "Queue"="Geometry" }
        LOD 300

        HLSLINCLUDE
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

        TEXTURE2D(_BaseMap);          SAMPLER(sampler_BaseMap);
        TEXTURE2D(_BumpMap);          SAMPLER(sampler_BumpMap);
        TEXTURE2D(_MetallicGlossMap); SAMPLER(sampler_MetallicGlossMap);
        TEXTURE2D(_OcclusionMap);     SAMPLER(sampler_OcclusionMap);
        TEXTURE2D(_EmissionMap);      SAMPLER(sampler_EmissionMap);

        // Shared byte-identical float32 UnityPerMaterial CBUFFER across all passes for 100% URP 14 SRP Batcher compatibility
        CBUFFER_START(UnityPerMaterial)
            float4 _BaseMap_ST;
            float4 _BaseColor;
            float4 _EmissionColor;
            float4 _RimColor;
            float4 _ImpactFlashColor;
            float  _BumpScale;
            float  _HasNormalMap;
            float  _Metallic;
            float  _Roughness;
            float  _OcclusionStrength;
            float  _AlphaClip;
            float  _Cutoff;
            float  _EdgeWearStrength;
            float  _AnisoHighlight;
            float  _SkinWrap;
            float  _RimPower;
            float  _RimIntensity;
            float  _ImpactFlash;
            float  _ShadowWorldBlend;
        CBUFFER_END
        ENDHLSL

        Pass
        {
            Name "ForwardLit"
            Tags { "LightMode"="UniversalForward" }
            Cull [_Cull]
            ZWrite On

            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex vert
            #pragma fragment frag
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE
            #pragma multi_compile _ _ADDITIONAL_LIGHTS_VERTEX _ADDITIONAL_LIGHTS
            #pragma multi_compile_fragment _ _SHADOWS_SOFT
            #pragma multi_compile_fog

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

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                VertexPositionInputs posInputs = GetVertexPositionInputs(IN.positionOS.xyz);
                OUT.positionCS = posInputs.positionCS;
                OUT.positionWS = posInputs.positionWS;

                float3 nWS = SafeNormalize(TransformObjectToWorldNormal(IN.normalOS));
                OUT.normalWS = nWS;

                // Only transform tangent if mesh actually carries a valid TANGENT stream (avoid 0-vector NaN)
                float rawTanLenSq = dot(IN.tangentOS.xyz, IN.tangentOS.xyz);
                if (rawTanLenSq > 1e-4)
                {
                    float3 tWS = SafeNormalize(TransformObjectToWorldDir(IN.tangentOS.xyz));
                    float signW = (IN.tangentOS.w < 0.0) ? -1.0 : 1.0;
                    OUT.tangentWS = float4(tWS, signW);
                }
                else
                {
                    OUT.tangentWS = float4(0.0, 0.0, 0.0, 1.0);
                }

                OUT.uv = TRANSFORM_TEX(IN.uv, _BaseMap);
                OUT.fogFactor = ComputeFogFactor(posInputs.positionCS.z);
                return OUT;
            }

            half4 frag(Varyings IN, FRONT_FACE_TYPE facing : FRONT_FACE_SEMANTIC) : SV_Target
            {
                half4 albedoTex = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv) * (half4)_BaseColor;
                if (_AlphaClip > 0.5)
                {
                    clip(albedoTex.a - (half)_Cutoff);
                }

                // glTF 2.0 MetallicRoughness packing: G = roughness, B = metallic; Occlusion: R = ao
                half4 mrSample = SAMPLE_TEXTURE2D(_MetallicGlossMap, sampler_MetallicGlossMap, IN.uv);
                half roughness = saturate(mrSample.g * (half)_Roughness);
                half metallic = saturate(mrSample.b * (half)_Metallic);
                half aoTex = SAMPLE_TEXTURE2D(_OcclusionMap, sampler_OcclusionMap, IN.uv).r;
                half ao = lerp(1.0h, aoTex, (half)_OcclusionStrength);

                // Respect glTF PBR roughness faithfully without turning cloth/skin into chrome
                half metalMask = smoothstep(0.30h, 0.70h, metallic);
                half smoothness = saturate(1.0h - clamp(roughness, 0.12h, 0.96h));

                half3 V = (half3)SafeNormalize(GetWorldSpaceViewDir(IN.positionWS));
                half3 geoN = (half3)SafeNormalize(IN.normalWS);
                geoN = IS_FRONT_VFACE(facing, geoN, -geoN);

                // Always sample normal map outside divergent control flow (Metal/OpenGL gradient safety)
                half3 rawN = SAMPLE_TEXTURE2D(_BumpMap, sampler_BumpMap, IN.uv).rgb * 2.0h - 1.0h;
                rawN.xy *= (half)_BumpScale;
                rawN.z = max(0.05h, rawN.z);
                half3 nTS = (half3)SafeNormalize(rawN);

                float tanLenSq = dot(IN.tangentWS.xyz, IN.tangentWS.xyz);
                half3 safeT = (tanLenSq > 0.01) ? (half3)SafeNormalize(IN.tangentWS.xyz) : half3(1.0h, 0.0h, 0.0h);
                // Re-orthogonalize T against geoN so cross(geoN, T) can NEVER degenerate to zero
                safeT = (half3)SafeNormalize(safeT - geoN * dot(geoN, safeT));
                half3 rawB = cross(geoN, safeT);
                half3 safeB = (dot(rawB, rawB) > 1e-4h)
                    ? (half3)SafeNormalize(rawB) * (IN.tangentWS.w < 0.0 ? -1.0h : 1.0h)
                    : (half3)SafeNormalize(cross(geoN, abs(geoN.y) < 0.9h ? half3(0.0h, 1.0h, 0.0h) : half3(1.0h, 0.0h, 0.0h)));
                half3 mappedN = (half3)SafeNormalize(nTS.x * safeT + nTS.y * safeB + nTS.z * geoN);
                half useNormal = ((_HasNormalMap > 0.5) && (tanLenSq > 0.01) && (dot(mappedN, geoN) > 0.05h)) ? 1.0h : 0.0h;
                half3 N = (half3)SafeNormalize(lerp(geoN, mappedN, useNormal));

                // Unconditional screen-space derivatives (NEVER inside a pixel-varying branch!)
                half3 dNdx = ddx(N);
                half3 dNdy = ddy(N);
                half curvature = saturate((length(dNdx) + length(dNdy)) * 3.2h);
                half edgeWear = curvature * metalMask * (half)_EdgeWearStrength * ao;
                half3 albedo = albedoTex.rgb + edgeWear * half3(0.18h, 0.20h, 0.24h);

                // URP PBR lighting + soft shadows + additional lights + custom HDR reflection cubemap IBL
                // Combine SampleSH(N) with analytic Trilight Hemisphere ambient so unbaked scenes ALWAYS have lush sculptural GI!
                half upFactor = saturate(N.y * 0.5h + 0.5h);
                half3 hemiBottom = lerp((half3)unity_AmbientGround.rgb, (half3)unity_AmbientEquator.rgb, saturate(N.y + 1.0h));
                half3 hemiAmbient = lerp(hemiBottom, (half3)unity_AmbientSky.rgb, upFactor);
                half3 gi = max(SampleSH(N), hemiAmbient);

                InputData inputData = (InputData)0;
                inputData.positionWS = IN.positionWS;
                inputData.positionCS = IN.positionCS;
                inputData.normalWS = N;
                inputData.viewDirectionWS = V;
                inputData.shadowCoord = TransformWorldToShadowCoord(IN.positionWS);
                inputData.shadowMask = half4(1.0h, 1.0h, 1.0h, 1.0h);
                inputData.fogCoord = IN.fogFactor;
                inputData.bakedGI = gi * ao;
                inputData.normalizedScreenSpaceUV = GetNormalizedScreenSpaceUV(IN.positionCS);

                SurfaceData surf = (SurfaceData)0;
                surf.albedo = albedo;
                surf.metallic = metallic;
                surf.smoothness = smoothness;
                surf.occlusion = ao;
                surf.emission = SAMPLE_TEXTURE2D(_EmissionMap, sampler_EmissionMap, IN.uv).rgb * (half3)_EmissionColor.rgb;
                surf.alpha = 1.0h;

                half4 lit = UniversalFragmentPBR(inputData, surf);

                Light mainLight = GetMainLight(inputData.shadowCoord);
                half ndl = dot(N, (half3)mainLight.direction);

                // Sculpted 3/4 portrait subsurface wrap on skin (warm natural faces, zero washed-out white)
                half skinWrap = max(0.0h, (half)_SkinWrap);
                half wrap = saturate((ndl + max(skinWrap, 0.001h)) / (1.0h + max(skinWrap, 0.001h)));
                half subScatter = saturate(wrap - max(0.0h, ndl)) * skinWrap * 0.85h;
                lit.rgb += albedo * (half3)mainLight.color * half3(1.0h, 0.44h, 0.30h) * subScatter * ao;

                // Forged steel anisotropic catchlight band across armor & weapons (strictly guarded pow!)
                half3 H = (half3)SafeNormalize((half3)mainLight.direction + V);
                half anisoBase = max(1e-4h, saturate(1.0h - abs(dot(safeT, H))));
                half aniso = pow(anisoBase, 12.0h) * max(0.0h, ndl) * ((tanLenSq > 0.01) ? 1.0h : 0.0h);
                lit.rgb += (half3)mainLight.color * aniso * metalMask * (half)_AnisoHighlight * ao * 0.45h;

                // Controlled silhouette rim in normal combat; crisp Fresnel HDR aura during Shadow World / Hit-Flash
                half rimPow = max(0.5h, (half)_RimPower);
                half fresnelBase = max(1e-4h, 1.0h - saturate(dot(N, V)));
                half fresnel = pow(fresnelBase, rimPow);
                half3 subtleRimCol = (half3)SafeNormalize(max((half3)_RimColor.rgb, half3(0.05h, 0.05h, 0.05h)));
                lit.rgb += subtleRimCol * fresnel * (half)_RimIntensity * (0.40h + 0.60h * metalMask);
                lit.rgb += (half3)_RimColor.rgb * fresnel * ((half)_ShadowWorldBlend * 0.72h);
                lit.rgb += (half3)_ImpactFlashColor.rgb * (0.16h + 0.55h * fresnel) * ((half)_ImpactFlash * 0.65h);

                // Final NaN/Inf safety guard (mathematically prevents black-NaN pixels on any GPU)
                if (any(isnan(lit.rgb)) || any(isinf(lit.rgb)))
                {
                    lit.rgb = albedo * max(hemiAmbient, half3(0.18h, 0.16h, 0.14h)) + surf.emission;
                }

                lit.rgb = MixFog(lit.rgb, IN.fogFactor);
                return half4(max(half3(0.0h, 0.0h, 0.0h), lit.rgb), 1.0h);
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
            Cull [_Cull]

            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex ShadowVert
            #pragma fragment ShadowFrag

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

            float3 _LightDirection;

            struct ShadowAttributes
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
                float2 uv         : TEXCOORD0;
            };

            struct ShadowVaryings
            {
                float4 positionCS : SV_POSITION;
                float2 uv         : TEXCOORD0;
            };

            ShadowVaryings ShadowVert(ShadowAttributes IN)
            {
                ShadowVaryings OUT;
                float3 posWS = TransformObjectToWorld(IN.positionOS.xyz);
                float3 normWS = SafeNormalize(TransformObjectToWorldNormal(IN.normalOS));
                float4 posCS = TransformWorldToHClip(ApplyShadowBias(posWS, normWS, _LightDirection));
                #if UNITY_REVERSED_Z
                    posCS.z = min(posCS.z, UNITY_NEAR_CLIP_VALUE);
                #else
                    posCS.z = max(posCS.z, UNITY_NEAR_CLIP_VALUE);
                #endif
                OUT.positionCS = posCS;
                OUT.uv = TRANSFORM_TEX(IN.uv, _BaseMap);
                return OUT;
            }

            half4 ShadowFrag(ShadowVaryings IN) : SV_Target
            {
                half alpha = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv).a * (half)_BaseColor.a;
                if (_AlphaClip > 0.5)
                {
                    clip(alpha - (half)_Cutoff);
                }
                return 0;
            }
            ENDHLSL
        }

        Pass
        {
            Name "DepthOnly"
            Tags { "LightMode"="DepthOnly" }
            ZWrite On
            ColorMask 0
            Cull [_Cull]

            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex DepthVert
            #pragma fragment DepthFrag

            struct DepthAttributes
            {
                float4 positionOS : POSITION;
                float2 uv         : TEXCOORD0;
            };

            struct DepthVaryings
            {
                float4 positionCS : SV_POSITION;
                float2 uv         : TEXCOORD0;
            };

            DepthVaryings DepthVert(DepthAttributes IN)
            {
                DepthVaryings OUT;
                OUT.positionCS = TransformObjectToHClip(IN.positionOS.xyz);
                OUT.uv = TRANSFORM_TEX(IN.uv, _BaseMap);
                return OUT;
            }

            half4 DepthFrag(DepthVaryings IN) : SV_Target
            {
                half alpha = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv).a * (half)_BaseColor.a;
                if (_AlphaClip > 0.5)
                {
                    clip(alpha - (half)_Cutoff);
                }
                return 0;
            }
            ENDHLSL
        }
    }
}
