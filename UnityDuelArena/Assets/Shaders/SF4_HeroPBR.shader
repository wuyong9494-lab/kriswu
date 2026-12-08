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
            TEXTURE2D(_OcclusionMap);     SAMPLER(sampler_OcclusionMap);
            TEXTURE2D(_EmissionMap);      SAMPLER(sampler_EmissionMap);

            CBUFFER_START(UnityPerMaterial)
                float4 _BaseMap_ST;
                half4  _BaseColor;
                half   _BumpScale;
                half   _HasNormalMap;
                half   _Metallic;
                half   _Roughness;
                half   _OcclusionStrength;
                half4  _EmissionColor;
                half   _AlphaClip;
                half   _Cutoff;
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

            half4 frag(Varyings IN, FRONT_FACE_TYPE cullFace : FRONT_FACE_SEMANTIC) : SV_Target
            {
                half4 albedoTex = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv) * _BaseColor;
                if (_AlphaClip > 0.5h)
                {
                    clip(albedoTex.a - _Cutoff);
                }

                // glTF 2.0 MetallicRoughness packing: G = roughness, B = metallic; Occlusion: R = ao
                half4 mrSample = SAMPLE_TEXTURE2D(_MetallicGlossMap, sampler_MetallicGlossMap, IN.uv);
                half roughness = saturate(mrSample.g * _Roughness);
                half metallic = saturate(mrSample.b * _Metallic);
                half aoTex = SAMPLE_TEXTURE2D(_OcclusionMap, sampler_OcclusionMap, IN.uv).r;
                half ao = lerp(1.0h, aoTex, _OcclusionStrength);

                // Respect glTF PBR roughness faithfully without turning cloth/skin into chrome
                half metalMask = smoothstep(0.30h, 0.70h, metallic);
                half smoothness = saturate(1.0h - clamp(roughness, 0.12h, 0.96h));

                // Flip geometric normal cleanly for double-sided capes, banners & foliage
                half3 geoN = normalize(IN.normalWS);
                geoN = IS_FRONT_VFACE(cullFace, geoN, -geoN);

                half3 N = geoN;
                if (_HasNormalMap > 0.5h)
                {
                    float tanLenSq = dot(IN.tangentWS.xyz, IN.tangentWS.xyz);
                    if (tanLenSq > 1e-4)
                    {
                        // glTFast loads PNG/JPG normal maps as linear RGBA32 RGB tangent normals [0..1]
                        half3 rawN = SAMPLE_TEXTURE2D(_BumpMap, sampler_BumpMap, IN.uv).rgb * 2.0h - 1.0h;
                        rawN.xy *= _BumpScale;
                        half3 nTS = normalize(rawN);
                        half3 T = normalize(IN.tangentWS.xyz);
                        half3 B = normalize(cross(geoN, T) * (IN.tangentWS.w >= 0.0h ? 1.0h : -1.0h));
                        N = normalize(mul(nTS, half3x3(T, B, geoN)));
                    }
                }
                half3 V = normalize(GetWorldSpaceViewDir(IN.positionWS));

                // Subtle forged-steel curvature edge wear (heroes metallic armor only)
                half3 albedo = albedoTex.rgb;
                if (_EdgeWearStrength > 0.001h && metalMask > 0.05h)
                {
                    half3 dNdx = ddx(N);
                    half3 dNdy = ddy(N);
                    half curvature = saturate((length(dNdx) + length(dNdy)) * 3.2h);
                    half edgeWear = curvature * metalMask * _EdgeWearStrength * ao;
                    albedo += edgeWear * half3(0.18h, 0.20h, 0.24h);
                }

                // URP PBR lighting + soft shadows + additional lights + SH ambient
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
                surf.emission = SAMPLE_TEXTURE2D(_EmissionMap, sampler_EmissionMap, IN.uv).rgb * _EmissionColor.rgb;
                surf.alpha = 1.0h;

                half4 lit = UniversalFragmentPBR(inputData, surf);

                Light mainLight = GetMainLight(inputData.shadowCoord);
                half ndl = dot(N, mainLight.direction);

                // Sculpted 3/4 portrait subsurface wrap on skin (warm natural faces, zero washed-out white)
                if (_SkinWrap > 0.001h)
                {
                    half wrap = saturate((ndl + _SkinWrap) / (1.0h + _SkinWrap));
                    half subScatter = saturate(wrap - max(0.0h, ndl)) * _SkinWrap * 0.85h;
                    lit.rgb += albedo * mainLight.color * half3(1.0h, 0.44h, 0.30h) * subScatter * ao;
                }

                // Forged steel anisotropic glint on hero armor/blades
                if (_AnisoHighlight > 0.001h && metalMask > 0.05h)
                {
                    float tanLenSq = dot(IN.tangentWS.xyz, IN.tangentWS.xyz);
                    if (tanLenSq > 1e-4)
                    {
                        half3 H = normalize(mainLight.direction + V);
                        half aniso = pow(saturate(1.0h - abs(dot(normalize(IN.tangentWS.xyz), H))), 12.0h) * max(0.0h, ndl);
                        lit.rgb += mainLight.color * aniso * metalMask * _AnisoHighlight * ao * 0.45h;
                    }
                }

                // Controlled silhouette rim in normal combat; dramatic HDR surge only during Shadow World / Hit-Flash
                half fresnel = pow(1.0h - saturate(dot(N, V)), _RimPower);
                if (_RimIntensity > 0.001h || _ShadowWorldBlend > 0.001h)
                {
                    half3 subtleRimCol = normalize(max(_RimColor.rgb, half3(0.05h, 0.05h, 0.05h)));
                    lit.rgb += subtleRimCol * fresnel * _RimIntensity * (0.45h + 0.55h * metalMask);
                    if (_ShadowWorldBlend > 0.001h)
                    {
                        lit.rgb += _RimColor.rgb * fresnel * (_ShadowWorldBlend * 1.15h);
                    }
                }

                // Visceral impact hit-flash
                if (_ImpactFlash > 0.001h)
                {
                    lit.rgb += _ImpactFlashColor.rgb * (0.35h + 0.65h * fresnel) * _ImpactFlash;
                }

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
            Cull [_Cull]

            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex ShadowVert
            #pragma fragment ShadowFrag

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Shadows.hlsl"

            float3 _LightDirection;

            TEXTURE2D(_BaseMap); SAMPLER(sampler_BaseMap);

            CBUFFER_START(UnityPerMaterial)
                float4 _BaseMap_ST;
                half4  _BaseColor;
                half   _BumpScale;
                half   _HasNormalMap;
                half   _Metallic;
                half   _Roughness;
                half   _OcclusionStrength;
                half4  _EmissionColor;
                half   _AlphaClip;
                half   _Cutoff;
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
                float3 normWS = TransformObjectToWorldNormal(IN.normalOS);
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
                if (_AlphaClip > 0.5h)
                {
                    half alpha = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv).a * _BaseColor.a;
                    clip(alpha - _Cutoff);
                }
                return 0;
            }
            ENDHLSL
        }
    }
}
