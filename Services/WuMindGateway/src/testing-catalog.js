// The isolated TestFlight Worker has a single legacy chat entry. Expand that
// bootstrap configuration only, without changing production, D1 or any secrets.
// A populated administrator catalog always wins, including explicitly disabled rows.
import {
  buildUpstreamSupplyEndpoints, classifyModelMetadata, isRetiredVideoModel,
  lookupVerifiedOfficialPricingUSD, resolveOpenAllRetailPricing, resolveVideoResolutionPricingMaps,
  VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD as reviewed
} from "./model-catalog.js";

const source = "testing-supply-v1";
// These names use the existing chat-completions contract. Only admit them
// with both a matching directory entry and an explicit flat live token price.
const modern = new Set(["gpt-5.4-mini","gpt-5.4-nano","deepseek-v4-flash","deepseek-v4-pro",
  "deepseek-v4.1-flash","gemini-3.5-flash","gemini-3.5-flash-lite","claude-sonnet-4-6",
  "claude-haiku-4-5","qwen3.8-flash","qwen3.8-max","qwen3.7-plus","kimi-k2.5","grok-4.1-fast"]);
let memo; // Per Worker isolate. Never cache credentials, requests or response bodies.

async function availableIDs(supply) {
  const fingerprint = new Uint8Array(await crypto.subtle.digest("SHA-256",
    new TextEncoder().encode(supply.modelsURL + "\0" + supply.key)));
  if (memo && memo.expires > Date.now() && fingerprint.every((b,i) => b === memo.fingerprint[i])) {
    return memo;
  }
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 5000);
  const ids = new Map();
  let state = 'unreachable';
  try {
    const res = await fetch(supply.modelsURL, {
      method:"GET", redirect:"manual", signal: controller.signal,
      headers:{ ...supply.extraHeaders, Accept:"application/json", Authorization:"Bearer " + supply.key }
    });
    state = res.status === 401 || res.status === 403 ? "denied" : res.ok ? "invalid" : "unavailable";
    if (res.ok && Number(res.headers.get("content-length") || 0) <= 4_000_000) {
      const body = await res.json();
      const items = Array.isArray(body) ? body : body?.data ?? body?.models;
      if (Array.isArray(items)) {
        const names = new Set(), blocked = new Set();
        for (const row of items) {
          const id = typeof row === "string" ? row : (row?.id || row?.model_id);
          if (typeof id !== "string") continue;
          if (row?.enabled === false || row?.deprecated === true ||
              ["retired","deprecated","disabled"].includes(row?.retire_stage)) {
            blocked.add(id); names.delete(id); ids.delete(id); continue;
          }
          if (blocked.has(id)) continue;
          if (Object.hasOwn(reviewed,id) && !isRetiredVideoModel("aihubmix", id)) ids.set(id, reviewed[id]);
          if (modern.has(id)) names.add(id);
        }
        state = items.length === 0 ? "empty" : "limited";
        // AIHubMix omits entire dedicated media interfaces from the chat listing.
        // Only enrich a healthy multi-model listing. Do not expand a key that
        // lists a subset of a media family or explicitly disables a route.
        const hasVideo = [...ids.values()].some(item => item.mode === "per_second");
        const hasVoice = [...ids.values()].some(item => item.mode === "per_minute");
        const multi = ids.size + names.size > 1;
        if (names.size || (multi && (!hasVideo || !hasVoice))) {
          try {
            // Anonymous product metadata must never be sent a gateway credential.
            const metadata = await fetch("https://aihubmix.com/api/v1/models", {
              method:"GET", redirect:"manual", signal:controller.signal, headers:{Accept:"application/json"}
            });
            if (metadata.ok) for (const row of (await metadata.json())?.data ?? []) {
              const id = row?.model_id;
              if (typeof id !== "string" || blocked.has(id) || row.retire_stage !== "active" ||
                  row.enabled === false || row.deprecated === true) continue;
              const types = String(row.types).split(",");
              if (multi && Object.hasOwn(reviewed,id) && !isRetiredVideoModel("aihubmix",id)) {
                const rate = reviewed[id];
                const video = !hasVideo && rate.mode === "per_second" && types.includes("video");
                const voice = !hasVoice && rate.mode === "per_minute" && types.includes("tts") && types.includes("stt");
                if (video || voice) ids.set(id, { ...rate, dedicated:true });
              }
              if (!names.has(id) ||
                  !String(row.endpoints).split(",").includes("chat_completions") ||
                  row.pricing?.tiers?.length || !row.pricing) continue;
              const price = lookupVerifiedOfficialPricingUSD(id,"token",row);
              if (price?.source === "upstream_live" && price.inputUSD > 0 && price.outputUSD > 0) ids.set(id,price);
            }
          } catch { /* No new model without a known flat price. */ }
        }
      }
    }
  } catch { /* Keep existing routes. Do not guess live availability or log upstream content. */ }
  finally { clearTimeout(timer); }
  if (ids.size > 1) state = "listed";
  memo = { fingerprint, ids, state, expires:Date.now() + (ids.size > 1 ? 900_000 : 45_000) };
  return memo;
}

function entry(id, env, official) {
  const meta = classifyModelMetadata(id, "aihubmix");

  if (!meta || meta.pricingMode !== official.mode) return null;
  const price = resolveOpenAllRetailPricing(id, meta.pricingMode, meta.capabilities, official, env);
  if (price.pricingStatus !== "priced") return null;
  const video = resolveVideoResolutionPricingMaps(id, price.fxUsdToCny, price.markupMultiplier);
  return {
    id, upstreamProvider:"aihubmix", provider:"aihubmix", vendor:meta.vendor, displayName:meta.displayName,
    capabilities:meta.capabilities, declaredCapabilities:meta.capabilities, verifiedCapabilities:[],
    pricingMode:meta.pricingMode, ...price, supportsThinking:Boolean(meta.supportsThinking),
    supportsReferenceImage:meta.capabilities.includes("image_edit"),
    supportedParams:{ ...meta.supportedParams, ...video },
    enabled:true, probeStatus:"unverified", deprecated:false, discoveredFrom:official.dedicated ? "testing-media-directory" : source
  };
}

export function testingDirectory(env) {
  const supply = buildUpstreamSupplyEndpoints("aihubmix", env);
  if (!supply) return { state:"not_configured" };
  if (supply.modelsURL !== "https://aihubmix.com/v1/models") return { state:"custom_endpoint" };
  const initial = new Set(String(env.AIHUBMIX_ALLOWED_MODELS || "").split(/[\s,;]+/).filter(Boolean));
  if (initial.size !== 1 || !initial.has("gpt-4o")) return { state:"managed" };
  let state = "managed";
  let pending;
  // This map is private to the current request. Only entries issued by the
  // server-side catalog can reach execution, never a client-supplied list.
  const approved = new Map();
  return {
    get state() { return state; },
    async extend(existing, pricing) {
      const seen = new Set(existing.map(m => m.id));
      const disabled = new Set((pricing || []).filter(m => m.enabled === false).map(m => m.id));
      const directory = await (pending ??= availableIDs(supply));
      state = directory.state;
      const ids = directory.ids;
      const result = [...existing];
      for (const id of [...Object.keys(reviewed), ...modern]) {
        if (!ids.has(id) || disabled.has(id) || seen.has(id)) continue;
        const model = entry(id, env, ids.get(id));
        if (!model) continue;
        approved.set(id, model);
        result.push(model);
      }
      return result;
    },
    resolve(id, capability) {
      const model = approved.get(id);
      if (!model) return null;
      if (!model.capabilities.includes(capability)) {
        return { error:"所选模型不支持本次操作，请切换模型。", code:"capability_mismatch", status:400 };
      }
      return { model, supply };
    }
  };
}
