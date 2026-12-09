Shader "BladeRift/URP/SF4_HeroPBR"
{
    Properties
    {
        _BaseMap ("Albedo (RGB) Alpha (A)", 2D) = "white" {}
        [HDR] _BaseColor ("Base Color", Color) = (1,1,1,1)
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
        _RimPower ("Rim Power", Range(1.2, 6.0)) = 3.6
        _RimIntensity ("Rim Intensity", Range(0, 2.0)) = 0.0
        _IsStage ("Is Stage Environment", Float) = 0.0
        _FloorSheen ("Stage Floor Wet/Worn Specular Glaze", Range(0, 1)) = 0.0

        [Header(Combat Dynamic Flash)]
        [HDR] _ImpactFlashColor ("Impact / Armor Flash", Color) = (1.35, 1.05, 0.55, 1)
        _ImpactFlash ("Impact Flash Weight", Range(0, 1)) = 0.0
        _ShadowWorldBlend ("Shadow World Blend", Range(0, 1)) = 0.0
        _PaladinArmorMode ("XuXiao White Paladin Armor Mode (0=Off, 1=Plate, 2=Surcoat)", Float) = 0.0
        _PreserveOutwardNormal ("Skip VFACE Flip (Outward Normals)", Float) = 0.0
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

        float _SF4GlobalShadowWorld;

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
            float  _IsStage;
            float  _FloorSheen;
            float  _ImpactFlash;
            float  _ShadowWorldBlend;
            float  _PaladinArmorMode;
            float  _PreserveOutwardNormal;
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
            #pragma multi_compile_local_fragment _ _ALPHATEST_ON
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE _MAIN_LIGHT_SHADOWS_SCREEN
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
                // Compile-time _ALPHATEST_ON preserves Apple Metal TBDR Hardware Early-Z (HSR) on 100% of opaque pixels!
                #ifdef _ALPHATEST_ON
                    clip(albedoTex.a - (half)_Cutoff);
                #endif

                // glTF 2.0 MetallicRoughness packing: G = roughness, B = metallic; Occlusion: R = ao
                half4 mrSample = SAMPLE_TEXTURE2D(_MetallicGlossMap, sampler_MetallicGlossMap, IN.uv);
                half roughness = saturate(mrSample.g * (half)_Roughness);
                half metallic = saturate(mrSample.b * (half)_Metallic);
                half aoTex = SAMPLE_TEXTURE2D(_OcclusionMap, sampler_OcclusionMap, IN.uv).r;
                half ao = lerp(1.0h, aoTex, (half)_OcclusionStrength);

                half3 V = (half3)SafeNormalize(GetWorldSpaceViewDir(IN.positionWS));
                half3 geoN = (half3)SafeNormalize(IN.normalWS);

                // CRITICAL PORTRAIT & WARHORSE FIX: Donor photogrammetry heads & warhorse barding/hair contain inverted-winding
                // triangles whose vertex NORMALs are already outward! Never flip geoN inward on skin or _PreserveOutwardNormal meshes!
                half skinWrap = max(0.0h, (half)_SkinWrap);
                half isSkinMask = step(0.05h, skinWrap);
                half preserveOutward = step(0.05h, max(skinWrap, (half)_PreserveOutwardNormal));
                half3 vfaceN = IS_FRONT_VFACE(facing, geoN, -geoN);
                geoN = (half3)SafeNormalize(lerp(vfaceN, geoN, preserveOutward));

                // Always sample normal map outside divergent control flow (Metal/OpenGL gradient safety)
                half3 rawN = SAMPLE_TEXTURE2D(_BumpMap, sampler_BumpMap, IN.uv).rgb * 2.0h - 1.0h;
                rawN.xy *= (half)_BumpScale;
                rawN.z = max(0.05h, rawN.z);
                half3 nTS = (half3)SafeNormalize(rawN);

                float tanLenSq = dot(IN.tangentWS.xyz, IN.tangentWS.xyz);
                half3 safeT = (tanLenSq > 0.01) ? (half3)SafeNormalize(IN.tangentWS.xyz) : half3(1.0h, 0.0h, 0.0h);
                safeT = (half3)SafeNormalize(safeT - geoN * dot(geoN, safeT));
                half3 rawB = cross(geoN, safeT);
                half3 safeB = (dot(rawB, rawB) > 1e-4h)
                    ? (half3)SafeNormalize(rawB) * (IN.tangentWS.w < 0.0 ? -1.0h : 1.0h)
                    : (half3)SafeNormalize(cross(geoN, abs(geoN.y) < 0.9h ? half3(0.0h, 1.0h, 0.0h) : half3(1.0h, 0.0h, 0.0h)));
                half3 mappedN = (half3)SafeNormalize(nTS.x * safeT + nTS.y * safeB + nTS.z * geoN);
                half useNormal = ((_HasNormalMap > 0.5) && (tanLenSq > 0.01) && (dot(mappedN, geoN) > 0.05h)) ? 1.0h : 0.0h;
                half3 N = (half3)SafeNormalize(lerp(geoN, mappedN, useNormal));

                // Stage floor wet/worn stone specular glaze (SF4-signature grazing reflections across courtyard flagstones!)
                half floorMask = saturate((half)_FloorSheen * smoothstep(0.72h, 0.96h, geoN.y));
                float puddleWave = sin(IN.positionWS.x * 0.72 + IN.positionWS.z * 0.58) * cos(IN.positionWS.x * 0.41 - IN.positionWS.z * 0.89);
                float puddleDetail = sin(IN.positionWS.x * 2.15 - IN.positionWS.z * 1.75) * 0.5 + 0.5;
                half wetPatch = smoothstep(-0.15h, 0.65h, (half)(puddleWave * 0.65 + puddleDetail * 0.35)) * floorMask;
                roughness = lerp(roughness, min(roughness, 0.24h), wetPatch * 0.82h);

                // Royal White-Ivory & 24k Gold Paladin Armor transformation for Xu Xiao (immune to private-assets zip updates!)
                if (_PaladinArmorMode > 0.5)
                {
                    half rawLuma = dot(albedoTex.rgb, half3(0.299h, 0.587h, 0.114h));
                    if (_PaladinArmorMode < 1.5)
                    {
                        // Mode 1 (`mat_legion_king_arm`): preserve gold filigree trim as gleaming 24k gold,
                        // transform dark steel plates into sculpted royal white-ivory porcelain/enamel plate!
                        half rawMetal = smoothstep(0.32h, 0.62h, metallic);
                        half isGoldTrim = smoothstep(0.035h, 0.11h, albedoTex.r - albedoTex.b) * rawMetal;
                        half plateMask = rawMetal * (1.0h - isGoldTrim);
                        half3 royalWhitePlate = lerp(half3(0.72h, 0.72h, 0.74h), half3(0.96h, 0.95h, 0.92h), smoothstep(0.03h, 0.42h, rawLuma));
                        half3 royalGoldTrim = clamp(albedoTex.rgb * half3(1.55h, 1.30h, 0.78h) + half3(0.18h, 0.13h, 0.03h), 0.0h, 1.0h);
                        half3 royalUndercloth = lerp(half3(0.20h, 0.19h, 0.22h), half3(0.56h, 0.54h, 0.56h), smoothstep(0.02h, 0.35h, rawLuma));
                        albedoTex.rgb = lerp(royalUndercloth, royalWhitePlate, plateMask);
                        albedoTex.rgb = lerp(albedoTex.rgb, royalGoldTrim, isGoldTrim);
                        metallic = lerp(lerp(0.10h, 0.24h, plateMask), 0.90h, isGoldTrim);
                        roughness = lerp(lerp(0.62h, 0.26h, plateMask), 0.22h, isGoldTrim);
                    }
                    else
                    {
                        // Mode 2 (`mat_legion_king_cloak` waist skirt & front tabard): luminous pearl-white cloth with royal gold trim!
                        half isGoldBorder = smoothstep(0.03h, 0.10h, albedoTex.r - albedoTex.b);
                        half3 whiteCloth = lerp(half3(0.66h, 0.66h, 0.69h), half3(0.95h, 0.94h, 0.91h), smoothstep(0.02h, 0.38h, rawLuma));
                        half3 goldThread = half3(0.86h, 0.68h, 0.28h);
                        albedoTex.rgb = lerp(whiteCloth, goldThread, isGoldBorder * 0.85h);
                        metallic = lerp(0.04h, 0.72h, isGoldBorder * 0.85h);
                        roughness = lerp(0.68h, 0.30h, isGoldBorder * 0.85h);
                    }
                }

                half metalMask = smoothstep(0.30h, 0.70h, metallic);
                half smoothness = saturate(1.0h - clamp(roughness, 0.10h, 0.95h));

                // Unconditional screen-space derivatives (NEVER inside a pixel-varying branch!)
                half3 dNdx = ddx(N);
                half3 dNdy = ddy(N);
                half curvature = saturate((length(dNdx) + length(dNdy)) * 3.2h);
                half edgeWear = curvature * metalMask * (half)_EdgeWearStrength * ao;
                half3 albedo = albedoTex.rgb * lerp(1.0h, 0.78h, wetPatch * 0.55h) + edgeWear * half3(0.18h, 0.20h, 0.24h);

                // Dramatic SF4 Shadow-World plunge on stage geometry (arena sinks into deep indigo shadow while heroes blaze!)
                half stageShadowDim = saturate((half)_SF4GlobalShadowWorld) * step(0.5h, (half)_IsStage);
                albedo = lerp(albedo, albedo * half3(0.24h, 0.30h, 0.44h), stageShadowDim * 0.86h);

                // Sculpted Trilight Hemisphere GI
                half upFactor = saturate(N.y * 0.5h + 0.5h);
                half3 hemiBottom = lerp((half3)unity_AmbientGround.rgb, (half3)unity_AmbientEquator.rgb, saturate(N.y + 1.0h));
                half3 hemiAmbient = lerp(hemiBottom, (half3)unity_AmbientSky.rgb, upFactor);
                half3 gi = max(SampleSH(N), hemiAmbient) * lerp(1.0h, 0.28h, stageShadowDim);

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

                // Single cheap shadow-free main light fetch (avoids duplicate 9-tap PCF!)
                Light mainLight = GetMainLight();
                half ndl = dot(N, (half3)mainLight.direction);
                half shadowVis = (floorMask > 0.01h) ? MainLightRealtimeShadow(inputData.shadowCoord) : 1.0h;

                // Crisp SF4 sculptural cast-shadow contrast on the courtyard floor so fighter shadows pop clearly!
                lit.rgb *= lerp(1.0h, lerp(0.56h, 1.0h, shadowVis), floorMask * 0.68h);

                // Zero-cost analytical 3-point Portrait Fill + Back Rim Kicker (replaces 2 extra URP Directional Lights!)
                half isHeroMask = 1.0h - step(0.5h, (half)_IsStage);
                half3 fillDir = half3(-0.56h, 0.31h, -0.77h);
                half3 backRimDir = half3(-0.35h, 0.34h, 0.87h);
                half fillNdl = saturate(dot(N, fillDir));
                half backRimNdl = saturate(dot(N, backRimDir));
                half3 fillBounce = albedo * (1.0h - metallic * 0.65h) * half3(0.46h, 0.44h, 0.42h) * fillNdl * ao * isHeroMask;
                half3 kickerCol = lerp((half3)mainLight.color, (half3)unity_AmbientSky.rgb * 2.2h, 0.35h);
                half3 backKicker = albedo * kickerCol * backRimNdl * 0.24h * ao * isHeroMask;
                lit.rgb += (fillBounce + backKicker) * lerp(1.0h, 0.40h, saturate((half)_SF4GlobalShadowWorld));

                // Sculpted 3/4 warm portrait skin lighting (symmetric camera-front bounce ensures P1 AND P2 faces read clearly on ALL 4 stages!)
                half wrap = saturate((ndl + max(skinWrap, 0.001h)) / (1.0h + max(skinWrap, 0.001h)));
                half subScatter = saturate(wrap - max(0.0h, ndl)) * skinWrap * 0.90h;
                lit.rgb += albedo * (half3)mainLight.color * half3(1.0h, 0.48h, 0.30h) * subScatter * ao;

                half3 portraitDir = (half3)SafeNormalize((float3)V * 0.82 + float3(0.0, 0.34, 0.0));
                half portraitNdl = saturate((dot(N, portraitDir) + 0.42h) / 1.42h);
                half shadowDeficit = saturate(1.0h - max(0.0h, ndl));
                half3 portraitBounceCol = lerp(half3(1.00h, 0.91h, 0.82h), half3(0.62h, 0.80h, 1.00h), saturate((half)_SF4GlobalShadowWorld) * 0.60h);
                half portraitStrength = isSkinMask * portraitNdl * (0.28h + 0.78h * shadowDeficit) * lerp(1.0h, 0.72h, saturate((half)_SF4GlobalShadowWorld));
                lit.rgb += albedo * portraitBounceCol * portraitStrength * ao;

                // Soft highlight roll-off on human skin so bright key lights NEVER clip P1's forehead/cheek into cartoon orange!
                half skinLuma = dot(lit.rgb, half3(0.2126h, 0.7152h, 0.0722h));
                half skinRoll = 1.0h / (1.0h + max(0.0h, skinLuma - 0.68h) * 0.60h);
                lit.rgb *= lerp(1.0h, skinRoll, isSkinMask);

                // Forged steel anisotropic catchlight band across armor & weapons
                half3 H = (half3)SafeNormalize((half3)mainLight.direction + V);
                half anisoBase = max(1e-4h, saturate(1.0h - abs(dot(safeT, H))));
                half aniso = pow(anisoBase, 14.0h) * max(0.0h, ndl) * ((tanLenSq > 0.01) ? 1.0h : 0.0h);
                lit.rgb += (half3)mainLight.color * aniso * metalMask * (half)_AnisoHighlight * ao * 0.52h;

                // Grazing Fresnel sky/sun reflection glaze on damp/worn stone flagstones
                half fresnelBase = max(1e-4h, 1.0h - saturate(dot(N, V)));
                half floorGlaze = pow(fresnelBase, 4.2h) * wetPatch * (0.35h + 0.65h * shadowVis);
                lit.rgb += lerp((half3)unity_AmbientSky.rgb, (half3)mainLight.color, 0.45h) * floorGlaze * 0.42h;

                // Controlled silhouette rim in normal combat; razor-focused edge during Shadow World (STRICTLY capped on skin!)
                half rimPow = max(1.2h, (half)_RimPower);
                half fresnel = pow(fresnelBase, rimPow);
                half skinRimCap = lerp(1.0h, 0.16h, isSkinMask);
                half3 subtleRimCol = (half3)SafeNormalize(max((half3)_RimColor.rgb, half3(0.05h, 0.05h, 0.05h)));
                lit.rgb += subtleRimCol * fresnel * (half)_RimIntensity * (0.35h + 0.65h * metalMask) * skinRimCap;
                lit.rgb += (half3)_RimColor.rgb * pow(fresnelBase, rimPow + 0.6h) * ((half)_ShadowWorldBlend * 0.78h * skinRimCap);
                lit.rgb += (half3)_ImpactFlashColor.rgb * (0.14h + 0.52h * fresnel) * ((half)_ImpactFlash * 0.62h * lerp(1.0h, 0.35h, isSkinMask));

                // SF4 Height-Exponential Atmospheric Depth Haze + Sun Mie Glow (keeps Z=0 fighters 100% razor sharp!)
                float camDist = length(_WorldSpaceCameraPos - IN.positionWS);
                float depthPastArena = max(0.0, camDist - 6.2);
                float heightAtten = exp(-max(0.0, IN.positionWS.y + 0.15) * 0.24);
                half aerialMist = (half)saturate((1.0 - exp(-depthPastArena * 0.075)) * (0.55 + 0.45 * heightAtten));
                half sunAlign = pow(max(1e-4h, saturate(dot(-V, (half3)mainLight.direction))), 6.0h);
                half3 hazeCol = lerp((half3)unity_FogColor.rgb * 1.35h, (half3)mainLight.color * 0.55h, sunAlign * 0.48h);
                hazeCol = lerp(hazeCol, half3(0.03h, 0.07h, 0.14h), stageShadowDim * 0.88h);
                lit.rgb = lerp(lit.rgb, hazeCol, aerialMist * 0.62h);

                // Final NaN/Inf safety guard
                if (any(isnan(lit.rgb)) || any(isinf(lit.rgb)))
                {
                    lit.rgb = albedo * max(hemiAmbient, half3(0.14h, 0.12h, 0.11h)) + surf.emission;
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
            #pragma multi_compile_local_fragment _ _ALPHATEST_ON
            #pragma multi_compile_vertex _ _CASTING_PUNCTUAL_LIGHT_SHADOW

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

            float3 _LightDirection;
            float3 _LightPosition;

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
                #if _CASTING_PUNCTUAL_LIGHT_SHADOW
                    float3 lightDirWS = SafeNormalize(_LightPosition - posWS);
                #else
                    float3 lightDirWS = _LightDirection;
                #endif
                float4 posCS = TransformWorldToHClip(ApplyShadowBias(posWS, normWS, lightDirWS));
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
                #ifdef _ALPHATEST_ON
                    half alpha = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv).a * (half)_BaseColor.a;
                    clip(alpha - (half)_Cutoff);
                #endif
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
            #pragma multi_compile_local_fragment _ _ALPHATEST_ON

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
                #ifdef _ALPHATEST_ON
                    half alpha = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv).a * (half)_BaseColor.a;
                    clip(alpha - (half)_Cutoff);
                #endif
                return 0;
            }
            ENDHLSL
        }

        Pass
        {
            Name "DepthNormals"
            Tags { "LightMode"="DepthNormals" }
            ZWrite On
            Cull [_Cull]

            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex DepthNormVert
            #pragma fragment DepthNormFrag
            #pragma multi_compile_local_fragment _ _ALPHATEST_ON

            struct DepthNormAttributes
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
                float2 uv         : TEXCOORD0;
            };

            struct DepthNormVaryings
            {
                float4 positionCS : SV_POSITION;
                float3 normalWS   : TEXCOORD0;
                float2 uv         : TEXCOORD1;
            };

            DepthNormVaryings DepthNormVert(DepthNormAttributes IN)
            {
                DepthNormVaryings OUT;
                OUT.positionCS = TransformObjectToHClip(IN.positionOS.xyz);
                OUT.normalWS = SafeNormalize(TransformObjectToWorldNormal(IN.normalOS));
                OUT.uv = TRANSFORM_TEX(IN.uv, _BaseMap);
                return OUT;
            }

            half4 DepthNormFrag(DepthNormVaryings IN) : SV_Target
            {
                #ifdef _ALPHATEST_ON
                    half alpha = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv).a * (half)_BaseColor.a;
                    clip(alpha - (half)_Cutoff);
                #endif
                return half4(SafeNormalize(IN.normalWS), 0.0h);
            }
            ENDHLSL
        }
    }
}
