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
        [HideInInspector] _CourtBladeFinish ("Wu steel in court light", Float) = 0.0
        [HideInInspector] _CourtLowReflection ("Low reflection on Wu's steel", Range(0,1)) = 1.0
        [HideInInspector] _CourtParryGlint ("Wu parry glint", Float) = 0.0
        [HideInInspector] _BladeSteel ("Steel response on Wu's weapon atlas", Float) = 0.0
        [HideInInspector] _UseGorgetColor ("Linear collar vertex color", Float) = 0.0
        [HideInInspector] _UseLobbyLook ("Use fighter lighting", Float) = 0.0
        [HideInInspector] _LobbySurface ("Fighter map layout, metal min/max, cloak", Vector) = (0,0,0,0)
        [HideInInspector] _NormalYSign ("Tangent normal Y convention", Float) = 1.0
        [HideInInspector] _BambooWind ("Bamboo tip travel", Float) = 0.0
        _FloorSheen ("Stage Floor Wet/Worn Specular Glaze", Range(0, 1)) = 0.0

        [Header(Combat Dynamic Flash)]
        [HDR] _ImpactFlashColor ("Impact / Armor Flash", Color) = (1.35, 1.05, 0.55, 1)
        _ImpactFlash ("Impact Flash Weight", Range(0, 1)) = 0.0
        _ImpactLocalPos ("Impact Contact World Pos (xyz) + Intensity (w)", Vector) = (0, -100, 0, 0)
        _BattleDamage ("Progressive Battle Damage", Range(0, 1)) = 0.0
        _ShadowWorldBlend ("Shadow World Blend", Range(0, 1)) = 0.0
        _PaladinArmorMode ("XuXiao White Paladin Armor Mode (0=Off, 1=Plate, 2=Surcoat)", Float) = 0.0
        _PreserveOutwardNormal ("Skip VFACE Flip (Outward Normals)", Float) = 0.0
        [HDR] _WeaponGlowColor ("Weapon / Vein HDR Accent", Color) = (0.60, 0.85, 1.40, 1)
        _WeaponGlow ("Weapon-Only Emissive Glow", Range(0, 2.0)) = 0.0
        _VeinPulse ("Shadow Beast Animated Vein Glow", Range(0, 1.5)) = 0.0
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

        float _SF4FighterExposure;
        float _SF4GlobalShadowWorld;
        float _SF4GlobalWetFloor;
        float _SF4GlobalInkFlash;
        float4 _SF4GlobalWeatherTint;
        float4 _DuelLaneBounce;

        // Shared byte-identical float32 UnityPerMaterial CBUFFER across all passes for 100% URP 14 SRP Batcher compatibility
        CBUFFER_START(UnityPerMaterial)
            float4 _BaseMap_ST;
            float4 _BaseColor;
            float4 _EmissionColor;
            float4 _RimColor;
            float4 _ImpactFlashColor;
            float4 _WeaponGlowColor;
            float4 _ImpactLocalPos;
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
            float  _BladeSteel;
            float  _CourtParryGlint;
            float  _CourtBladeFinish;
            float  _CourtLowReflection;
            float  _UseLobbyLook;
            float  _UseGorgetColor;
            float4 _LobbySurface;
            float  _NormalYSign;
            float  _FloorSheen;
            float  _BambooWind;
            float  _ImpactFlash;
            float  _ShadowWorldBlend;
            float  _PaladinArmorMode;
            float  _PreserveOutwardNormal;
            float  _WeaponGlow;
            float  _VeinPulse;
            float  _BattleDamage;
        CBUFFER_END

        // Raw U runs from 1 at the branch socket to 0 at the tip. Use the
        // same displacement in colour, depth, normals and shadow passes.
        float3 StageVertex(float3 p, float2 uv)
        {
            UNITY_BRANCH if (_BambooWind > 0.0)
            {
                float t = _Time.y;
                float hinge = saturate(1.0 - uv.x);
                float phase = dot(p, float3(.93, .49, .67));
                float gust = sin(phase - 1.53 * t) + .24 * sin(2.37 * phase - 3.9 * t);
                p += float3(.61, -.75, .32) * (gust * hinge * hinge * _BambooWind);
            }
            return p;
        }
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
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE
            #pragma multi_compile _ _ADDITIONAL_LIGHTS
            #pragma multi_compile_fragment _ _SHADOWS_SOFT _SHADOWS_SOFT_LOW _SHADOWS_SOFT_MEDIUM
            #pragma multi_compile_fog

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

            struct Attributes
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
                float4 tangentOS  : TANGENT;
                float2 uv         : TEXCOORD0;
                half4 tint        : COLOR;
            };

            struct Varyings
            {
                float4 positionCS  : SV_POSITION;
                float2 uv          : TEXCOORD0;
                float3 positionWS  : TEXCOORD1;
                float3 normalWS    : TEXCOORD2;
                float4 tangentWS   : TEXCOORD3;
                float  fogFactor   : TEXCOORD4;
                half3 tint         : TEXCOORD5;
            };

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                VertexPositionInputs posInputs = GetVertexPositionInputs(StageVertex(IN.positionOS.xyz, IN.uv));
                OUT.positionCS = posInputs.positionCS;
                OUT.positionWS = posInputs.positionWS;

                float3 nWS = SafeNormalize(TransformObjectToWorldNormal(IN.normalOS));
                OUT.normalWS = nWS;

                float rawTanLenSq = dot(IN.tangentOS.xyz, IN.tangentOS.xyz);
                if (rawTanLenSq > 1e-4)
                {
                    float3 tWS = SafeNormalize(TransformObjectToWorldDir(IN.tangentOS.xyz));
                    float signW = ((IN.tangentOS.w < 0.0) ? -1.0 : 1.0) * GetOddNegativeScale();
                    OUT.tangentWS = float4(tWS, signW);
                }
                else
                {
                    OUT.tangentWS = float4(0.0, 0.0, 0.0, 1.0);
                }

                OUT.uv = TRANSFORM_TEX(IN.uv, _BaseMap);
                OUT.fogFactor = ComputeFogFactor(posInputs.positionCS.z);
                OUT.tint = _UseGorgetColor > 0.5 ? IN.tint.rgb : half3(1,1,1);
                return OUT;
            }

            // Same material response as DuelCascadeurCharacter.applySF4PBRCalibration.
            // Profile 0 is unadjusted glTF, -1 is standard armor, 1/2 use packed smoothness.
            void ApplyLobbySurface(inout half3 color, inout half metallic, inout half roughness,
                                   half ao, half normalY)
            {
                half profile = (half)_LobbySurface.x;
                if (profile < -0.5h)
                {
                    roughness = lerp(max(roughness, 0.78h), clamp(roughness, 0.15h, 0.36h),
                        smoothstep(0.22h, 0.62h, metallic));
                }
                else if (profile > 1.5h)
                {
                    metallic = 0.0h;
                    roughness = saturate(lerp(0.82h, 0.94h, 1.0h - roughness) + (1.0h - ao) * 0.05h);
                    half cavity = lerp(0.44h, 0.92h, smoothstep(0.08h, 0.86h, ao));
                    color = max(color * half3(0.56h, 0.62h, 0.88h) * cavity, half3(0.032h, 0.036h, 0.068h))
                        + half3(0.024h, 0.026h, 0.052h) * saturate(normalY) * ao;
                }
                else if (profile > 0.5h)
                {
                    half r = 1.0h - roughness;
                    half cloak = (half)_LobbySurface.w;
                    metallic = smoothstep(0.24h, 0.68h, metallic);
                    half metalR = lerp((half)_LobbySurface.y, (half)_LobbySurface.z, smoothstep(0.18h, 0.84h, r));
                    half leather = (1.0h - smoothstep(0.45h, 0.70h, r)) * (1.0h - cloak);
                    half clothR = lerp(lerp(0.78h, 0.82h, cloak), lerp(0.93h, 0.95h, cloak), smoothstep(0.22h, 0.78h, r));
                    half leatherR = lerp(0.44h, 0.60h, saturate((r - 0.30h) / 0.38h));
                    roughness = saturate(lerp(lerp(clothR, leatherR, leather), metalR, metallic)
                        + (1.0h - ao) * lerp(0.05h, 0.14h, metallic));
                    half luma = dot(color, half3(0.2126h, 0.7152h, 0.0722h));
                    color = lerp(luma.xxx, color, lerp(0.92h, 0.96h, metallic));
                    color *= lerp(lerp(0.96h, 0.88h, smoothstep(0.32h, 0.82h, luma)), 1.0h, metallic);
                }
            }

            half4 frag(Varyings IN, FRONT_FACE_TYPE facing : FRONT_FACE_SEMANTIC) : SV_Target
            {
                // Stage meshes are authored behind the z=0 fighting lane. Bias
                // their mip level with world depth so a dolly never changes focus.
                half backdrop = (half)smoothstep(.75, 4.6, IN.positionWS.z) * step(0.5h, (half)_IsStage);
                // The alpha silhouette of a fine leaf must use the same mip
                // selection as depth. The backdrop bias belongs on opaque stone.
                #ifdef _ALPHATEST_ON
                    half4 albedoTex = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv) * (half4)_BaseColor;
                #else
                    half4 albedoTex = SAMPLE_TEXTURE2D_BIAS(_BaseMap, sampler_BaseMap, IN.uv, backdrop * 1.70h) * (half4)_BaseColor;
                #endif
                albedoTex.rgb *= IN.tint;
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

                // Always sample normal map & compute screen-space derivatives outside divergent control flow (Metal safety!)
                half3 rawN = SAMPLE_TEXTURE2D_BIAS(_BumpMap, sampler_BumpMap, IN.uv, backdrop * 1.85h).rgb * 2.0h - 1.0h;
                rawN.y *= (half)_NormalYSign;
                rawN.xy *= (half)_BumpScale;
                rawN.z = max(0.05h, rawN.z);
                half3 nTS = (half3)SafeNormalize(rawN);

                float3 dPosX = ddx(IN.positionWS);
                float3 dPosY = ddy(IN.positionWS);
                float2 dUvX  = ddx(IN.uv);
                float2 dUvY  = ddy(IN.uv);
                float3 dp2perp = cross(dPosY, (float3)geoN);
                float3 dp1perp = cross((float3)geoN, dPosX);
                float3 cotanT = dp2perp * dUvX.x + dp1perp * dUvY.x;
                float3 cotanB = dp2perp * dUvX.y + dp1perp * dUvY.y;
                float cotanMax = max(dot(cotanT, cotanT), dot(cotanB, cotanB));
                bool hasCotan = cotanMax > 1e-18;
                float cotanInv = hasCotan ? rsqrt(cotanMax) : 0.0;

                float tanLenSq = dot(IN.tangentWS.xyz, IN.tangentWS.xyz);
                bool hasVertexTan = tanLenSq > 0.01;
                half3 fallbackOrth = (abs(geoN.x) < 0.9h) ? half3(1.0h, 0.0h, 0.0h) : half3(0.0h, 0.0h, 1.0h);
                half3 safeT;
                half3 safeB;
                if (hasVertexTan)
                {
                    safeT = (half3)SafeNormalize(IN.tangentWS.xyz - (float3)geoN * dot((float3)geoN, IN.tangentWS.xyz));
                    half3 rawB = cross(geoN, safeT);
                    safeB = (dot(rawB, rawB) > 1e-4h)
                        ? (half3)SafeNormalize(rawB) * (IN.tangentWS.w < 0.0 ? -1.0h : 1.0h)
                        : (half3)SafeNormalize(cross(geoN, fallbackOrth));
                }
                else if (hasCotan)
                {
                    // Activates sculpted normal maps + anisotropic steel glints on GLB submeshes lacking TANGENT (e.g. Warhorse barding/hair)!
                    safeT = (half3)SafeNormalize(cotanT * cotanInv);
                    safeB = (half3)SafeNormalize(cotanB * cotanInv);
                }
                else
                {
                    safeT = (half3)SafeNormalize(fallbackOrth - geoN * dot(geoN, fallbackOrth));
                    safeB = (half3)SafeNormalize(cross(geoN, safeT));
                }

                half3 mappedN = (half3)SafeNormalize(nTS.x * safeT + nTS.y * safeB + nTS.z * geoN);
                half useNormal = ((_HasNormalMap > 0.5) && (hasVertexTan || hasCotan) && (dot(mappedN, geoN) > 0.05h)) ? 1.0h : 0.0h;
                half3 N = (half3)SafeNormalize(lerp(geoN, mappedN, useNormal));

                ApplyLobbySurface(albedoTex.rgb, metallic, roughness, ao, N.y);

                // Stage floor wet/worn stone specular glaze (dynamically intensified during Act 2 Monsoon Rain & Act 3 Rift!)
                // Only actual walking surfaces collect puddles. A leaf tilting
                // upwards must not inherit the floor's animated specular glaze.
                half liveWet = saturate((half)_SF4GlobalWetFloor) * step(0.01h, (half)_FloorSheen);
                half effSheen = max((half)_FloorSheen, liveWet);
                half floorMask = saturate(effSheen * smoothstep(0.72h, 0.96h, geoN.y));
                float puddleWave = sin(IN.positionWS.x * 0.72 + IN.positionWS.z * 0.58) * cos(IN.positionWS.x * 0.41 - IN.positionWS.z * 0.89);
                float puddleDetail = sin(IN.positionWS.x * 2.15 - IN.positionWS.z * 1.75) * 0.5 + 0.5;
                half wetPatch = smoothstep(-0.22h, 0.58h, (half)(puddleWave * 0.65 + puddleDetail * 0.35 + liveWet * 0.32h)) * floorMask;
                // Subtle animated raindrop micro-ripples on rain-slicked flagstones
                float rDist = length(frac(IN.positionWS.xz * 1.35) - 0.5);
                half rainRipple = (half)(sin(rDist * 26.0 - _Time.y * 11.0) * exp(-rDist * 6.0)) * liveWet * wetPatch;
                N = (half3)SafeNormalize(N + half3(rainRipple * 0.08h, 0.0h, rainRipple * 0.08h));
                roughness = lerp(roughness, min(roughness, lerp(0.24h, 0.11h, liveWet)), wetPatch * lerp(0.82h, 0.96h, liveWet));

                // Preserve genuine authored PBR albedo/metallic/roughness (no runtime PaladinArmorMode color overwrite!)
                half metalMask = smoothstep(0.30h, 0.70h, metallic);
                // Separate dark hair pixels baked inside head materials so hair NEVER gets skin wrap or grey grazing static!
                half3 col = albedoTex.rgb;
                half rawSkinLuma = dot(col, half3(0.2126h, 0.7152h, 0.0722h));
                half chroma = max(col.r, max(col.g, col.b)) - min(col.r, min(col.g, col.b));
                half laneResponse = saturate((half)_DuelLaneBounce.w) * (1.0h - saturate((half)_SF4GlobalShadowWorld));
                half pureSkinMask = isSkinMask * smoothstep(0.07h, 0.22h, rawSkinLuma)
                    * smoothstep(0.08h, 0.30h, (col.r - col.b) * 3.8h) * (1.0h - smoothstep(0.68h, 0.90h, chroma));
                half isHairMask = isSkinMask * (1.0h - smoothstep(0.07h, 0.24h, rawSkinLuma));
                half portraitR = lerp(0.42h, clamp(roughness, 0.54h, 0.68h), pureSkinMask);
                roughness = lerp(roughness, portraitR, isSkinMask);
                half smoothness = saturate(1.0h - clamp(roughness, 0.12h, 0.95h));

                // Unconditional screen-space derivatives (NEVER inside a pixel-varying branch!)
                half3 dNdx = ddx(N);
                half3 dNdy = ddy(N);
                // Specular antialiasing in roughness^4 space. Keep large
                // highlights on smooth plates, damp subpixel normal variance.
                half variance = min(.055h, .17h * (dot(dNdx,dNdx) + dot(dNdy,dNdy)));
                half perceptual = 1.0h - smoothness;
                half alpha = perceptual * perceptual;
                smoothness = 1.0h - sqrt(sqrt(min(1.0h, alpha * alpha + variance)));
                half curvature = saturate((length(dNdx) + length(dNdy)) * 1.65h);
                half edgeWear = curvature * metalMask * (half)_EdgeWearStrength * ao;
                half3 albedo = albedoTex.rgb * lerp(1.0h, 0.76h, wetPatch * 0.58h) + edgeWear * half3(0.14h, 0.16h, 0.19h);

                // GOTY Sprint 2: Progressive combat sweat sheen on skin + exposed bright steel scratches on damaged armor (zero extra textures!)
                half dmgAmt = (half)saturate(_BattleDamage) * (1.0h - step(0.5h, (half)_IsStage));
                float gn = sin(IN.uv.x * 41.3 + sin(IN.uv.y * 23.1) * 2.1) * sin(IN.uv.y * 37.7 + sin(IN.uv.x * 19.3) * 1.7);
                half grime = (half)smoothstep(0.30, 0.92, gn * 0.5 + 0.5);
                half slashScratch = (half)smoothstep(0.84, 0.98, abs(sin((IN.uv.x * 29.0 + IN.uv.y * 17.5) * 3.14159)));
                half armorScratch = dmgAmt * slashScratch * (1.0h - isSkinMask) * (0.35h + 0.65h * metalMask);
                albedo *= 1.0h - dmgAmt * 0.28h * grime * (1.0h - pureSkinMask * 0.55h);
                albedo = lerp(albedo, albedo * half3(1.0h, 0.72h, 0.68h), dmgAmt * 0.24h * grime * pureSkinMask);
                albedo += armorScratch * half3(0.18h, 0.19h, 0.22h);
                smoothness = saturate(smoothness + dmgAmt * 0.10h * pureSkinMask + armorScratch * 0.22h);

                // Height-localized jaw-to-collar AO grounding (targets lower jaw/neck transition without darkening nostrils/eyelids!)
                half collarHeightBand = smoothstep(1.62h, 1.34h, (half)IN.positionWS.y) * smoothstep(1.10h, 1.28h, (half)IN.positionWS.y);
                half neckUnderAO = pureSkinMask * collarHeightBand * smoothstep(0.05h, -0.52h, geoN.y);
                half effHeroAO = ao * lerp(1.0h, 0.78h, neckUnderAO);

                // Dramatic Shadow-World plunge on stage geometry (deep twilight indigo while keeping arena architecture clearly legible!)
                half stageShadowDim = saturate((half)_SF4GlobalShadowWorld) * step(0.5h, (half)_IsStage);
                albedo = lerp(albedo, albedo * half3(0.28h, 0.36h, 0.52h), stageShadowDim * 0.84h);

                // True Trilight Hemisphere GI (balanced sky-lit shadows preserving rich 3D depth!)
                half3 hemiAmbient = (N.y >= 0.0h)
                    ? lerp((half3)unity_AmbientEquator.rgb, (half3)unity_AmbientSky.rgb, saturate(N.y))
                    : lerp((half3)unity_AmbientEquator.rgb, (half3)unity_AmbientGround.rgb, saturate(-N.y));
                half3 gi = max(SampleSH(N), hemiAmbient * 0.78h) * lerp(1.0h, 0.36h, stageShadowDim);

                InputData inputData = (InputData)0;
                inputData.positionWS = IN.positionWS;
                inputData.positionCS = IN.positionCS;
                inputData.normalWS = N;
                inputData.viewDirectionWS = V;
                inputData.shadowCoord = TransformWorldToShadowCoord(IN.positionWS);
                inputData.shadowMask = half4(1.0h, 1.0h, 1.0h, 1.0h);
                inputData.fogCoord = IN.fogFactor;
                inputData.bakedGI = gi;
                inputData.normalizedScreenSpaceUV = GetNormalizedScreenSpaceUV(IN.positionCS);

                SurfaceData surf = (SurfaceData)0;
                surf.albedo = albedo;
                surf.metallic = saturate(metallic + armorScratch * 0.35h);
                // Broad reflections in the distance prevent leaf cards and the
                // tops of stone blocks from sparkling through the silhouette.
                surf.smoothness = lerp(smoothness, min(smoothness,.26h), backdrop);
                surf.occlusion = effHeroAO;
                surf.emission = SAMPLE_TEXTURE2D(_EmissionMap, sampler_EmissionMap, IN.uv).rgb * (half3)_EmissionColor.rgb;
                surf.emission += albedo * half3(0.032h, 0.026h, 0.022h) * pureSkinMask;
                surf.alpha = 1.0h;

                half4 lit = UniversalFragmentPBR(inputData, surf);

                // Shadow-aware main light fetch so sculpted SSS, steel glints, and chiaroscuro respect real 2048px shadows!
                Light mainLight = GetMainLight(inputData.shadowCoord);
                half shadowAtten = mainLight.shadowAttenuation;
                half ndl = dot(N, (half3)mainLight.direction);

                // Restrained Tsushima cool-sky opposite bounce (preserves deep directional shadow relief instead of flat portrait washing!)
                half isHeroMask = 1.0h - step(0.5h, (half)_IsStage);
                half3 fillDir = (half3)SafeNormalize(float3(-mainLight.direction.x, 0.32, -0.55));
                half fillNdl = saturate(dot(N, fillDir));
                half3 coolSkyFill = lerp(half3(0.18h, 0.23h, 0.32h), (half3)unity_AmbientSky.rgb * 0.95h, 0.65h);
                // Broad overcast bounce on the unlit side. Preserve the hue
                // of the cloth instead of adding a flat grey shadow floor.
                half3 fillBounce = albedo * (1.0h - metallic * .40h) * coolSkyFill *
                    (.18h + .62h * fillNdl) * effHeroAO * isHeroMask;
                half bounceWeight = saturate(.48h - .42h * geoN.z + .18h * geoN.y);
                half3 laneLight = (half3)_DuelLaneBounce.rgb * bounceWeight * effHeroAO * isHeroMask;
                // Retain the red lacquer in moonlight and a cool shadow edge at sunset.
                fillBounce += (albedo * (1.0h - .36h * metallic) + .016h * metalMask) * laneLight;
                // The sky catches the camera-facing shoulder and blade even
                // on the side turned away from both lanterns. Keep highlights,
                // faces and the lower surface of the plates out of this fill.
                half softSide = saturate(.55h + .42h * geoN.y - .32h * geoN.z);
                half shade = saturate(1.0h - 1.65h * dot(lit.rgb, half3(.2126h, .7152h, .0722h)));
                half garment = laneResponse * (1.0h - isSkinMask) * isHeroMask * effHeroAO;
                half3 archSky = half3(.19h, .245h, .32h);
                half groundEdge = 0.0h;
                half plainFlat = 0.0h;
                if (_BladeSteel > .5)
                {
                    // The atlas tangent runs along the tempered flats. Let the
                    // upright grind catch sky light from the sides of the arch.
                    // A low cut keeps its dark core against the open sky. Only
                    // the polished bevel continues to reflect across the swing.
                    half upright = smoothstep(.53h, .91h, abs(safeT.y));
                    half bevel = smoothstep(.025h, .15h, rawSkinLuma);
                    half steel = metalMask * (1.0h - smoothstep(.015h, .065h, chroma));
                    // Distinguish the ground bevel from the bright sky seen
                    // through the arch without bleaching the flat beside it.
                    groundEdge = steel * bevel;
                    half response = .29h * upright + (.21h + .52h * upright) * bevel;
                    // Apply indirect light after the direct specular term.
                    // Raising the atlas albedo also amplifies reflected sun
                    // and erases the separation of the bevel in bright guards.
                    half litSteel = dot(lit.rgb, half3(.2126h, .7152h, .0722h));
                    half headroom = rcp(1.0h + 6.0h * max(0.0h, litSteel));
                    if (_CourtBladeFinish > .5)
                    {
                        // The two long grind islands occupy the bottom of the
                        // glTF atlas. glTFast inverts V on ordinary Unity textures.
                        half atlasV = _BaseMap_ST.y > 0 ? 1.0h - (half)IN.uv.y : (half)IN.uv.y;
                        half blade = steel * smoothstep(.837h, .848h, atlasV);
                        plainFlat = blade * (1.0h - bevel) * laneResponse;

                        // Approximate the open side of the lane as a finite sky
                        // strip. The reflected height changes with view and roll.
                        // Use the broad geometry normal so subpixel scratches
                        // cannot turn the reflection on and off between frames.
                        half reflectedY = (half)IN.positionWS.y + .96h * reflect(-V, geoN).y;
                        half sky = smoothstep(.32h, 2.15h, reflectedY);
                        half skyStrip = 1.0h - smoothstep(.045h, .42h, abs(reflectedY - 1.54h));
                        half polish = lerp(.5h, 1.0h, smoothness);
                        half roll = lerp(.65h, .91h, sky) + .10h * bevel;
                        response *= lerp(1.0h, roll, blade);
                        // Reduce the old uniform fill before adding the broad
                        // reflection. Preserve the bevel and limit direct sun.
                        // Keep a low carry legible against bright stone and rain.
                        half catchLight = skyStrip * polish * (.105h + .485h * upright);
                        fillBounce += half3(.225h, .266h, .315h)
                            * (blade * garment * catchLight * headroom);

                        // The dark arch cuts off the sky strip below the waist.
                        // Reflect the open lane across the grind as it rolls down.
                        // This atlas is shared with the hilt and the unpolished spine.
                        half low = (1.0h - upright) * (1.0h - smoothstep(1.06h, 1.78h, (half)IN.positionWS.y));
                        half grind = smoothstep(.839h, .849h, atlasV) * steel;
                        half sideLight = lerp(.32h, .68h, bevel) * polish * (1.0h - .55h * skyStrip);
                        half lowReflection = low * grind * sideLight * headroom * garment
                            * (half)_CourtLowReflection * (1.0h - (half)_CourtParryGlint);
                        fillBounce += archSky * lowReflection;
                    }
                    fillBounce += archSky * (steel * garment * response * headroom);
                }
                else
                {
                    fillBounce += (albedo * .48h + .020h * metalMask) * archSky * (softSide * shade * garment);
                }
                lit.rgb += fillBounce * lerp(1.0h, 0.42h, saturate((half)_SF4GlobalShadowWorld));

                // Sculpted Ghost of Tsushima Skin SSS: warm reddish subsurface glow strictly along the shadowed light terminator!
                half wrap = saturate((ndl + max(skinWrap, 0.001h)) / (1.0h + max(skinWrap, 0.001h)));
                half terminatorGlow = exp(-abs(ndl) * 4.5h) * shadowAtten * pureSkinMask * 0.18h;
                half subScatter = saturate(wrap - max(0.0h, ndl)) * skinWrap * 0.42h * shadowAtten * pureSkinMask;
                lit.rgb += albedo * (half3)mainLight.color * half3(1.0h, 0.42h, 0.24h) * (subScatter + terminatorGlow) * effHeroAO;

                // Subtle corneal specular catchlight on eyes without un-shadowed diffuse washout
                half3 eyeHalf = (half3)SafeNormalize((half3)mainLight.direction * 0.55h + V * 0.85h);
                half eyeRegionMask = isSkinMask * smoothstep(0.32h, 0.12h, rawSkinLuma) * smoothstep(-0.10h, 0.35h, geoN.y);
                half eyeCatch = pow(max(1e-4h, saturate(dot(N, eyeHalf))), 48.0h) * eyeRegionMask * (0.25h + 0.75h * shadowAtten);
                lit.rgb += min((half3)mainLight.color, half3(1.3h, 1.3h, 1.3h)) * eyeCatch * 0.22h;

                // Physical highlight headroom roll-off on skin, sunlit armor, and alpine snow/stone BEFORE emissives/VFX
                half nonEmissiveMask = 1.0h - saturate(max(surf.emission.r, max(surf.emission.g, surf.emission.b)));
                half litLuma = dot(lit.rgb, half3(0.2126h, 0.7152h, 0.0722h));
                half skinRoll = 1.0h / (1.0h + max(0.0h, litLuma - 0.72h) * 0.65h);
                half armorRoll = 1.0h / (1.0h + max(0.0h, litLuma - 0.88h) * 0.65h);
                half stageRoll = 1.0h / (1.0h + max(0.0h, litLuma - 0.92h) * 0.55h);
                half rollFactor = lerp(
                    lerp(stageRoll, armorRoll, isHeroMask),
                    skinRoll,
                    pureSkinMask);
                lit.rgb *= lerp(1.0h, rollFactor, nonEmissiveMask);

                // Forged steel anisotropic catchlight band across armor & weapons (shadow-modulated!)
                half3 H = (half3)SafeNormalize((half3)mainLight.direction + V);
                half anisoBase = max(1e-4h, saturate(1.0h - abs(dot(safeT, H))));
                half aniso = pow(anisoBase, 16.0h) * max(0.0h, ndl) * shadowAtten * ((hasVertexTan || hasCotan) ? 1.0h : 0.0h);
                lit.rgb += (half3)mainLight.color * aniso * metalMask * (half)_AnisoHighlight * ao * 0.68h;

                // Grazing Fresnel sky/sun reflection glaze on damp/rain-slicked stone flagstones (+ Act 3 Crimson Rift tint)
                half fresnelBase = max(1e-4h, 1.0h - saturate(dot(N, V)));
                half floorGlaze = pow(fresnelBase, lerp(3.8h, 2.5h, liveWet)) * wetPatch * lerp(0.85h, 1.48h, liveWet);
                half3 weatherSkyRefl = lerp(lerp((half3)unity_AmbientSky.rgb, (half3)mainLight.color, 0.50h), (half3)_SF4GlobalWeatherTint.rgb, saturate((half)_SF4GlobalWeatherTint.w));
                lit.rgb += weatherSkyRefl * floorGlaze * lerp(0.48h, 0.88h, liveWet);

                // Offset only the neutral stage EV on the fighter. Leave combat flashes,
                // Shadow World pulses, ink transitions and the environment untouched.
                lit.rgb *= 1.0h + (half)_UseLobbyLook * (half)_SF4FighterExposure;

                // Natural sun/moon rim silhouette in normal combat; electric blazing edge ONLY in Shadow World / Shadow Arts!
                half rimPow = max(1.2h, (half)_RimPower);
                // Cloth rims follow the broad shape, not each bump texel.
                half rimBase = lerp(fresnelBase, 1.0h - saturate(dot(geoN,V)), .68h * isHeroMask);
                half fresnel = pow(max(1e-4h,rimBase), rimPow);
                half skinRimCap = lerp(1.0h, 0.14h, isSkinMask) * (1.0h - isHairMask * 0.82h);
                half3 cappedRimCol = min((half3)_RimColor.rgb, half3(3.2h, 3.2h, 3.2h));
                half sunBackBias = lerp(0.45h, 1.15h, saturate(dot(N, (half3)mainLight.direction) * 0.5h + 0.5h));
                lit.rgb += cappedRimCol * fresnel * sunBackBias * ((half)_RimIntensity * (0.42h + 0.58h * metalMask) * skinRimCap);
                half shadowSkinCap = lerp(1.0h, 0.42h, pureSkinMask) * (1.0h - isHairMask * 0.70h);
                lit.rgb += cappedRimCol * pow(fresnelBase, rimPow + 0.45h) * ((half)_ShadowWorldBlend * 1.55h * shadowSkinCap);

                // Sculpted Fresnel Rim-Only impact & guard flash: preserves armor plate grooves & filigree (zero chalky blowout!)
                half3 cappedFlashCol = min((half3)_ImpactFlashColor.rgb, half3(1.95h, 1.95h, 1.95h));
                half flashRim = pow(max(1e-4h,rimBase), 2.4h);
                lit.rgb += cappedFlashCol * (.015h + .40h * flashRim) * ((half)_ImpactFlash * 0.72h * lerp(1.0h, 0.18h, isSkinMask));

                // Localized contact burn at the exact strike point (0.45m radial falloff, decays with w)
                float3 impDelta = IN.positionWS - _ImpactLocalPos.xyz;
                half impFall = (half)saturate(1.0 - dot(impDelta, impDelta) * 4.938);
                impFall *= impFall;
                half impW = (half)saturate(_ImpactLocalPos.w);
                lit.rgb += cappedFlashCol * impFall * impW * (.65h + .76h * fresnel) * lerp(1.0h, 0.40h, isSkinMask);

                // Dedicated weapon-only emissive glow (Iaido charge heat, parry silver glint, low-guard crimson pulse, Shadow blade blaze)
                half weaponGlow = max(0.0h, (half)_WeaponGlow);
                half3 cappedWeaponCol = min((half3)_WeaponGlowColor.rgb, half3(3.8h, 3.8h, 3.8h));
                half weaponResponse = (0.38h - .14h * plainFlat) + 0.82h * fresnel;
                if (_BladeSteel > .5 && _CourtParryGlint > .5)
                {
                    // Only the polished grind carries the cold parry signal.
                    // Reserve the brightest values for the actual contact spark.
                    half available = saturate(.98h - max(lit.r, max(lit.g, lit.b)));
                    weaponResponse = available * (.035h + .036h * fresnel + .142h * groundEdge);
                }
                lit.rgb += cappedWeaponCol * weaponGlow * weaponResponse;

                // Shadow Beast procedural animated glowing abyssal veins (world-space dual-wave, 0 extra textures/variants!)
                half veinAmp = max(0.0h, (half)_VeinPulse);
                float vw1 = sin(IN.positionWS.y * 14.5 - _Time.y * 5.2 + sin(IN.positionWS.x * 8.0) * 1.4);
                float vw2 = sin(IN.positionWS.x * 11.5 + IN.positionWS.z * 9.5 + _Time.y * 3.8);
                half veinCrest = pow(max(1e-4h, saturate(1.0h - abs((half)(vw1 * 0.62 + vw2 * 0.38)))), 6.5h);
                half veinBreath = 0.72h + 0.28h * (half)sin(_Time.y * 6.4 + IN.positionWS.y * 3.5);
                half3 veinCol = lerp(half3(0.75h, 0.28h, 2.40h), half3(0.32h, 1.85h, 2.65h), saturate(fresnel * 1.35h));
                lit.rgb += veinCol * veinCrest * veinBreath * veinAmp * (0.55h + 0.85h * fresnel);

                // Single unified Tsushima Height-Exponential Atmospheric Perspective Haze + Sun Mie Scatter (no double-fog pass!)
                float depthPastArena = max(0.0, IN.positionWS.z - 1.15);
                float heightAtten = exp(-max(0.0, IN.positionWS.y + 0.10) * 0.22);
                half aerialMist = (half)saturate((1.0 - exp(-depthPastArena * 0.115)) * (0.58 + 0.42 * heightAtten));
                half sunAlign = pow(max(1e-4h, saturate(dot(-V, (half3)mainLight.direction))), 5.0h);
                half3 hazeCol = lerp((half3)unity_FogColor.rgb * 1.35h, (half3)mainLight.color * 0.68h, sunAlign * 0.56h);
                hazeCol = lerp(hazeCol, half3(0.03h, 0.07h, 0.14h), stageShadowDim * 0.88h);
                // A wider camera must not wash out skin and armor in the playable lane.
                half depthMask = (half)backdrop * nonEmissiveMask;
                #ifdef _ALPHATEST_ON
                    // Soft transmission through the leaf, independent of card-facing.
                    half3 transmitted = albedo * (gi + min((half3)mainLight.color, 1.2h)
                        * (.235h + .31h * abs(dot(geoN, (half3)mainLight.direction))));
                    lit.rgb = lerp(lit.rgb, transmitted, .64h * depthMask);
                    depthMask *= .68h;
                #endif
                half wallLuma = dot(lit.rgb, half3(.2126h,.7152h,.0722h));
                lit.rgb = lerp(lit.rgb, wallLuma.xxx, .32h * depthMask);
                // Compress bright scenery behind the lane without reducing lamp emission.
                lit.rgb /= 1.0h + depthMask * (.19h + .65h * wallLuma);
                // Separate the middle distance from dark lacquer. Use world
                // height so the effect remains still through hit-stop and zoom.
                // Leave the floor, sky, emissive lamps and distant hills alone.
                half lowMist = 1.0h - smoothstep(1.5h, 4.5h, (half)IN.positionWS.y);
                half mid = smoothstep(1.4h, 3.25h, (half)IN.positionWS.z)
                         * (1.0h - smoothstep(5.0h, 8.0h, (half)IN.positionWS.z));
                half veil = laneResponse * mid * lowMist * (1.0h - step(.01h, (half)_FloorSheen));
                half3 air = lerp(hazeCol, (half3)unity_AmbientSky.rgb, .38h * veil);
                lit.rgb = lerp(lit.rgb, air, saturate(aerialMist * .86h + .105h + .185h * veil) * depthMask);

                // ABD Signature Pillar B: Kurosawa Sumi-e Rice-Paper & Vermilion Ink Flash (`水墨朱砂一闪`)
                // Transforms deflects, guard-breaks & deathblows into stark high-contrast monochrome woodblock + vermilion edge!
                half inkFlashW = (half)saturate(_SF4GlobalInkFlash);
                if (inkFlashW > 0.005h)
                {
                    half inkLuma = dot(lit.rgb, half3(0.299h, 0.587h, 0.114h));
                    half isStageMask = step(0.5h, (half)_IsStage);
                    // Stage washes to bright rice-paper mist while warriors punch out as stark carbon ink + rim
                    half contrastInk = lerp(smoothstep(0.05h, 0.58h, inkLuma), smoothstep(0.02h, 0.42h, inkLuma * 1.18h + 0.14h), isStageMask);
                    half3 paperCol = half3(0.95h, 0.91h, 0.84h);
                    half3 carbonInk = half3(0.022h, 0.022h, 0.028h);
                    half3 sumiE = lerp(carbonInk, paperCol, contrastInk);
                    // Razor-sharp Vermilion Cinnabar Fresnel silhouette + strike-contact splatter + blade blaze on warriors!
                    half vermilionRim = pow(fresnelBase, 2.6h) * (1.0h - isStageMask) * (0.75h + 0.85h * metalMask);
                    half vermilionHit = (impFall * impW * 2.2h + weaponGlow * 1.15h) * (1.0h - isStageMask);
                    half3 vermilion = half3(3.40h, 0.18h, 0.10h) * saturate(vermilionRim * 0.95h + vermilionHit);
                    lit.rgb = lerp(lit.rgb, sumiE + vermilion, inkFlashW);
                }

                // Explicit finite HDR bounds (Apple Metal -ffast-math safe — prevents FP16 Kawase Bloom overflow!)
                lit.rgb = clamp(lit.rgb, half3(0.0h, 0.0h, 0.0h), half3(6.0h, 6.0h, 6.0h));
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
                float3 posWS = TransformObjectToWorld(StageVertex(IN.positionOS.xyz, IN.uv));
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
                OUT.positionCS = TransformObjectToHClip(StageVertex(IN.positionOS.xyz, IN.uv));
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
                OUT.positionCS = TransformObjectToHClip(StageVertex(IN.positionOS.xyz, IN.uv));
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
