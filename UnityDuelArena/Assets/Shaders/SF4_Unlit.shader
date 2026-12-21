Shader "BladeRift/URP/SF4_Unlit"
{
    Properties
    {
        _BaseMap ("Base Texture (sRGB)", 2D) = "white" {}
        _BaseColor ("Base Color", Color) = (1,1,1,1)
        [HideInInspector] _SkyBackdrop ("Arena cyclorama", Float) = 0
        [HideInInspector] _LanternPaper ("Shrine lanterns", Float) = 0
        _AlphaClip ("Alpha Clip", Float) = 0.0
        _Cutoff ("Alpha Cutoff", Range(0, 1)) = 0.5
        [Enum(UnityEngine.Rendering.CullMode)] _Cull ("Cull Mode", Float) = 0
    }

    SubShader
    {
        Tags { "RenderType"="Opaque" "RenderPipeline"="UniversalPipeline" "Queue"="Geometry" }
        LOD 100

        Pass
        {
            Name "UnlitForward"
            Tags { "LightMode"="UniversalForward" }
            Cull [_Cull]
            ZWrite On

            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex vert
            #pragma fragment frag
            #pragma multi_compile_local_fragment _ _ALPHATEST_ON

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

            struct Attributes
            {
                float4 positionOS : POSITION;
                float2 uv         : TEXCOORD0;
            };

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float2 uv         : TEXCOORD0;
                float3 positionWS : TEXCOORD1;
            };

            TEXTURE2D(_BaseMap); SAMPLER(sampler_BaseMap);
            float _SF4GlobalShadowWorld;
            float _SF4GlobalInkFlash;
            float4 _SF4GlobalWeatherTint;

            CBUFFER_START(UnityPerMaterial)
                float4 _BaseMap_ST;
                half4  _BaseColor;
                half   _AlphaClip;
                half   _SkyBackdrop;
                half   _LanternPaper;
                half   _Cutoff;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                // The four arena skies are open cylinders. Preserve the horizon and
                // extend only the upper two rings for overhead attacks and tall guards.
                float3 p = IN.positionOS.xyz;
                p.y += _SkyBackdrop * (max(0.0, p.y - 7.27) * 1.75 - max(0.0, -p.y - 3.0));
                VertexPositionInputs posInputs = GetVertexPositionInputs(p);
                OUT.positionCS = posInputs.positionCS;
                OUT.positionWS = posInputs.positionWS;
                OUT.uv = TRANSFORM_TEX(IN.uv, _BaseMap);
                return OUT;
            }

            // U bands are authored in build_garden_stages.bamboo. Keep this
            // in panel space so the stencil stays attached during camera motion.
            half3 ShrinePaper(float2 uv)
            {
                float band = floor(uv.x * .5);
                float2 p = (uv - float2(2.0 * band, 0)) * 2.0 - 1.0;
                float2 a = abs(p);
                float2 width = max(fwidth(p), .0001);
                half globe = step(2.5h, (half)band);
                half front = 1.0h - step(.5h, (half)band);
                half body = 1.0h - step(1.5h, (half)band);

                // Warm paper, with a small hot centre and a softer amber edge.
                half r2 = (half)(p.y*p.y + p.x*p.x * (1.0 - globe) * .74);
                half through = rcp(1.0h + r2 * 2.6h);
                half3 glow = lerp(half3(.52h,.099h,.021h),half3(3.05h,1.09h,.24h),through);
                glow *= lerp(.62h,1.0h,front);
                // Existing ribs cross the upper globes. Fall off only towards
                // the two caps, avoiding a bright vertical seam at the wrap.
                glow = lerp(glow,half3(1.70h,.48h,.115h) * (.57h + .58h*through),globe);
                // Two narrow rails and an inset frame on the square lights.
                // Integrate their coverage over a pixel as the camera backs out.
                float2 edgeDist = abs(a - float2(.80,.71));
                float2 rail = saturate((float2(.045,.032)-edgeDist)/width + .5);
                half frame = (half)max(rail.x,rail.y) * body;
                half corners = (half)smoothstep(.62,1.0,max(a.x,a.y)) * body;
                glow *= 1.0h - corners * .36h;
                glow *= 1.0h - frame * .76h;
                glow = lerp(half3(.12h,.028h,.009h),glow,body+globe);
                // The surrounding frame, rain and nearby fighters still use
                // the live point lights. Keep combat colour effects separate.
                glow = lerp(glow,half3(.08h,.12h,.20h)*through,saturate((half)_SF4GlobalShadowWorld)*.89h);
                return lerp(glow,half3(.92h,.88h,.74h),saturate((half)_SF4GlobalInkFlash));
            }

            half4 frag(Varyings IN) : SV_Target
            {
                if (_LanternPaper > .5h) return half4(ShrinePaper(IN.uv), 1.0h);
                half4 col = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv) * _BaseColor;
                #ifdef _ALPHATEST_ON
                    clip(col.a - _Cutoff);
                #endif
                // Tsushima HDR Sky: lift bright sun/moon/cloud highlights into >1.0 HDR so 6-mip Bloom wraps silhouettes!
                half sw = saturate((half)_SF4GlobalShadowWorld);
                half luma = dot(col.rgb, half3(0.2126h, 0.7152h, 0.0722h));
                half hdrSunLift = smoothstep(0.62h, 0.98h, luma);
                half3 skyTint = lerp(col.rgb, luma.xxx, .14h * _SkyBackdrop);
                half3 normalSky = skyTint * (1.0h + hdrSunLift * 0.72h) * (1.0h - .14h * _SkyBackdrop);
                // Seamless lower-horizon mist fusion with arena fog color (eliminates cardboard backdrop seam!)
                half horizonMist = (1.0h - smoothstep(-0.8h, 5.5h, (half)IN.positionWS.y)) * 0.36h;
                half3 weatherFog = lerp((half3)unity_FogColor.rgb * 1.45h, (half3)_SF4GlobalWeatherTint.rgb, saturate((half)_SF4GlobalWeatherTint.w) * 0.55h);
                normalSky = lerp(normalSky, weatherFog, horizonMist);
                half3 shadowSky = lerp(half3(0.012h, 0.026h, 0.058h), half3(0.06h, 0.14h, 0.26h), saturate(luma * 1.15h));
                half3 finalRgb = lerp(min(normalSky, half3(2.20h, 2.20h, 2.20h)), shadowSky, sw * 0.90h);
                return half4(finalRgb, 1.0h);
            }
            ENDHLSL
        }
    }
}
