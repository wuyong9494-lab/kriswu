// The isolated TestFlight Worker has a single legacy chat entry. Expand that
// bootstrap configuration only, without changing production, D1 or any secrets.
// A populated administrator catalog always wins, including explicitly disabled rows.
import {
  buildUpstreamSupplyEndpoints, classifyModelMetadata, isRetiredVideoModel,
  resolveOpenAllRetailPricing, resolveVideoResolutionPricingMaps,
  VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD as reviewed
} from "./model-catalog.js";

const source = "testing-supply-v1";
let memo; // Per Worker isolate. Never cache credentials, requests or response bodies.

async function availableIDs(supply) {
  const fingerprint = new Uint8Array(await crypto.subtle.digest("SHA-256",
    new TextEncoder().encode(supply.modelsURL + "\0" + supply.key)));
  if (memo && memo.expires > Date.now() && fingerprint.every((b,i) => b === memo.fingerprint[i])) {
    return memo.ids;
  }
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 5000);
  let ids = new Set();
  try {
    const res = await fetch(supply.modelsURL, {
      method:"GET", redirect:"error", signal: controller.signal,
      headers:{ ...supply.extraHeaders, Accept:"application/json", Authorization:"Bearer " + supply.key }
    });
    if (res.ok && Number(res.headers.get("content-length") || 0) <= 4_000_000) {
      const body = await res.json();
      const items = body?.data ?? body?.models;
      if (Array.isArray(items)) {
        for (const row of items) {
          const id = typeof row === "string" ? row : row?.id;
          if (typeof id === "string" && Object.hasOwn(reviewed, id) &&
              row?.enabled !== false && row?.deprecated !== true && !isRetiredVideoModel("aihubmix", id)) ids.add(id);
        }
      }
    }
  } catch { /* Keep existing routes. Do not guess live availability or log upstream content. */ }
  finally { clearTimeout(timer); }
  memo = { fingerprint, ids, expires:Date.now() + (ids.size ? 900_000 : 45_000) };
  return ids;
}

function entry(id, env) {
  const meta = classifyModelMetadata(id, "aihubmix");
  const official = reviewed[id];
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
    enabled:true, probeStatus:"unverified", deprecated:false, discoveredFrom:source
  };
}

export function testingDirectory(env) {
  const supply = buildUpstreamSupplyEndpoints("aihubmix", env);
  if (!supply || supply.modelsURL !== "https://aihubmix.com/v1/models" ||
      String(env.AIHUBMIX_ALLOWED_MODELS || "").trim() !== "gpt-4o") return undefined;
  let pending;
  // This map is private to the current request. Only entries issued by the
  // server-side catalog can reach execution, never a client-supplied list.
  const approved = new Map();
  return {
    async extend(existing, pricing) {
      const seen = new Set(existing.map(m => m.id));
      const disabled = new Set((pricing || []).filter(m => m.enabled === false).map(m => m.id));
      const ids = await (pending ??= availableIDs(supply));
      const result = [...existing];
      for (const id of Object.keys(reviewed)) {
        if (!ids.has(id) || disabled.has(id) || seen.has(id)) continue;
        const model = entry(id, env);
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
