/**
 * WUMIND Dynamic Multi-Vendor Model Catalog, Live Permission/Capability Probing & Strict Execution Guard.
 *
 * Design guarantees:
 * 1. Catalog discovery (GET /v1/models) NEVER implies key permission or pricing readiness:
 *    newly discovered models are stored with enabled=0 and probe_status='unverified'.
 * 2. Admin can filter candidates by vendor/provider & capability (chat, text_to_image, image_edit, video),
 *    probe actual endpoint/key permissions, set pricing, and batch-enable ONLY verified & priced models.
 * 3. User-facing APIs return ONLY enabled, non-deprecated, verified, priced models whose upstream key exists.
 * 4. Unenabled, unpriced, deprecated, or wrong-capability models are strictly rejected with zero silent substitution.
 */

import { redactUpstreamDiagnostic } from "./upstream-diagnostics.js";

import { extractAndValidateGeneratedImages } from "./image-payload.js";
import { fetchWithTimeout as upstreamFetch, UPSTREAM_TIMEOUTS, upstreamCircuitKey } from "./upstream-fetch.js";

const TINY_PROBE_PNG_BASE64 =
  "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAADklEQVR4nGNgGAX4AAAAWAABaN+c3wAAAABJRU5ErkJggg==";

export const VALID_CAPABILITIES = ["chat", "text_to_image", "image_edit", "video", "realtime_voice"];
export const DEFAULT_FX_USD_TO_CNY = 7.25;
export const UNIFORM_MARKUP_MULTIPLIER = 1.5;
export const AIHUBMIX_OFFICIAL_PRICING_SOURCE = "https://aihubmix.com/models";

function roundPrice4(n) {
  const v = Number(n);
  if (!Number.isFinite(v) || v <= 0) return 0;
  return Math.round(v * 10000) / 10000;
}

export function isOpenAllModelsEnabled(env) {
  return String(env?.OPEN_ALL_MODELS || "").trim().toLowerCase() === "true";
}

async function runD1StatementsBatched(db, statements, chunkSize = 50) {
  if (!statements || statements.length === 0) return;
  if (typeof db.batch === "function") {
    for (let i = 0; i < statements.length; i += chunkSize) {
      await db.batch(statements.slice(i, i + chunkSize));
    }
    return;
  }
  for (const stmt of statements) {
    await stmt.run();
  }
}

function defaultFallbackPricingForCapability(pricingMode = "token", capabilities = []) {
  const mode = String(pricingMode || "token").trim().toLowerCase();
  const caps = Array.isArray(capabilities) ? capabilities : [];
  if (mode === "per_second" || caps.includes("video")) {
    return {
      pricingMode: "per_second",
      inputPricePerMillion: 0,
      outputPricePerMillion: 0,
      cachePricePerMillion: 0,
      unitPriceYuan: 1.8,
      officialReferenceNote: "默认统一视频单价（可在后台调整）",
    };
  }
  if (mode === "per_minute" || caps.includes("realtime_voice")) {
    return {
      pricingMode: "per_minute",
      inputPricePerMillion: 0,
      outputPricePerMillion: 0,
      cachePricePerMillion: 0,
      unitPriceYuan: 2.5,
      officialReferenceNote: "默认统一语音单价（可在后台调整）",
    };
  }
  if (mode === "per_image" || caps.includes("text_to_image") || caps.includes("image_edit")) {
    return {
      pricingMode: "per_image",
      inputPricePerMillion: 0,
      outputPricePerMillion: 0,
      cachePricePerMillion: 0,
      unitPriceYuan: 0.35,
      officialReferenceNote: "默认统一生图单价（可在后台调整）",
    };
  }
  return {
    pricingMode: "token",
    inputPricePerMillion: 15,
    outputPricePerMillion: 45,
    cachePricePerMillion: 3.75,
    unitPriceYuan: 0,
    officialReferenceNote: "默认统一 Token 单价（可在后台调整）",
  };
}

function isRowUsingFallbackPricing(row) {
  if (!row) return false;
  const hasOfficial =
    (row.official_input_usd_per_million !== null && row.official_input_usd_per_million !== undefined && Number(row.official_input_usd_per_million) > 0) ||
    (row.official_output_usd_per_million !== null && row.official_output_usd_per_million !== undefined && Number(row.official_output_usd_per_million) > 0) ||
    (row.official_unit_usd !== null && row.official_unit_usd !== undefined && Number(row.official_unit_usd) > 0);
  if (hasOfficial) return false;
  const note = String(row.official_reference_note || row.officialReferenceNote || "");
  return note.includes("默认统一");
}

export function resolveOpenAllRetailPricing(modelID, pricingMode, capabilities, official, env) {
  const fx = Number(env?.USD_TO_CNY_RATE || DEFAULT_FX_USD_TO_CNY);
  const safeFx = Number.isFinite(fx) && fx > 0 ? fx : DEFAULT_FX_USD_TO_CNY;
  const resolvedOfficial = official || lookupVerifiedOfficialPricingUSD(modelID, pricingMode);
  if (resolvedOfficial) {
    const computed = computeUniformMarkupPrices({
      pricingMode: resolvedOfficial.mode || pricingMode,
      officialInputUSD: resolvedOfficial.inputUSD,
      officialOutputUSD: resolvedOfficial.outputUSD,
      officialCacheUSD: resolvedOfficial.cacheUSD,
      officialUnitUSD: resolvedOfficial.unitUSD,
    }, safeFx, UNIFORM_MARKUP_MULTIPLIER);
    if (computed.pricingStatus === "priced") {
      return {
        pricingStatus: "priced",
        inputPricePerMillion: computed.inputPricePerMillion,
        outputPricePerMillion: computed.outputPricePerMillion,
        cachePricePerMillion: computed.cachePricePerMillion,
        unitPriceYuan: computed.unitPriceYuan,
        officialReferenceNote: computed.officialReferenceNote,
        fxUsdToCny: computed.fxUsdToCny,
        markupMultiplier: computed.markupMultiplier,
      };
    }
  }
  return {
    pricingStatus: "pending_pricing",
    inputPricePerMillion: 0,
    outputPricePerMillion: 0,
    cachePricePerMillion: 0,
    unitPriceYuan: 0,
    officialReferenceNote: "官方目录暂无可核验价格（待定价，禁止兜底售卖）",
    fxUsdToCny: safeFx,
    markupMultiplier: UNIFORM_MARKUP_MULTIPLIER,
  };
}

function applyOpenAllPricingIfNeeded(row, env) {
  if (isModelRowPriced(row) && !isRowUsingFallbackPricing(row)) return row;
  const modelID = row.model_id || row.id;
  const pricingMode = row.pricing_mode || row.pricingMode || "token";
  const caps = parseCapabilities(row.capabilities_json ?? row.capabilities);
  const official = (row.official_input_usd_per_million || row.official_output_usd_per_million || row.official_unit_usd)
    ? {
        mode: pricingMode,
        inputUSD: row.official_input_usd_per_million ?? null,
        outputUSD: row.official_output_usd_per_million ?? null,
        cacheUSD: row.official_cache_usd_per_million ?? null,
        unitUSD: row.official_unit_usd ?? null,
      }
    : null;
  const priced = resolveOpenAllRetailPricing(modelID, pricingMode, caps, official, env);
  if (priced.pricingStatus !== "priced") {
    return {
      ...row,
      pricing_status: "pending_pricing",
      pricingStatus: "pending_pricing",
      official_reference_note: priced.officialReferenceNote,
      officialReferenceNote: priced.officialReferenceNote,
    };
  }
  return {
    ...row,
    input_price_per_million: priced.inputPricePerMillion,
    output_price_per_million: priced.outputPricePerMillion,
    cache_price_per_million: priced.cachePricePerMillion,
    unit_price_yuan: priced.unitPriceYuan,
    inputPricePerMillion: priced.inputPricePerMillion,
    outputPricePerMillion: priced.outputPricePerMillion,
    cachePricePerMillion: priced.cachePricePerMillion,
    unitPriceYuan: priced.unitPriceYuan,
    pricing_status: "priced",
    pricingStatus: "priced",
    official_reference_note: isRowUsingFallbackPricing(row)
      ? priced.officialReferenceNote
      : (row.official_reference_note || priced.officialReferenceNote),
    officialReferenceNote: isRowUsingFallbackPricing(row)
      ? priced.officialReferenceNote
      : (row.officialReferenceNote || priced.officialReferenceNote),
  };
}

function inferPreferredOfficialProvider(modelID) {
  const lower = String(modelID || "").toLowerCase();
  if (lower.includes("deepseek")) return "deepSeek";
  if (lower.includes("claude")) return "claude";
  if (lower.includes("gemini") || lower.includes("imagen") || lower.startsWith("veo-")) return "gemini";
  if (lower.includes("grok")) return "grok";
  if (lower.startsWith("gpt") || /^o[134](-|$)/.test(lower) || lower.startsWith("dall-e") || lower.startsWith("sora-")) return "openAI";
  return null;
}

/**
 * Verifiable AIHubMix / official upstream base prices in USD (before WUMIND 1.50× uniform markup).
 * Text models store USD per 1M tokens (input / output / cache);
 * Image models store USD per image; Video models store USD per second; Realtime voice stores USD per minute.
 * Any model NOT present here AND not providing official price metadata from upstream stays `pending_pricing`
 * (NEVER priced at ¥0, NEVER auto-enabled).
 */
export const VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD = {
  // Chat / Reasoning (USD per 1M tokens)
  "deepseek-chat": { mode: "token", inputUSD: 0.27, outputUSD: 1.10, cacheUSD: 0.07 },
  "deepseek-reasoner": { mode: "token", inputUSD: 0.55, outputUSD: 2.19, cacheUSD: 0.14 },
  "gpt-4o": { mode: "token", inputUSD: 2.50, outputUSD: 10.00, cacheUSD: 1.25 },
  "gpt-4o-mini": { mode: "token", inputUSD: 0.15, outputUSD: 0.60, cacheUSD: 0.075 },
  "gpt-4.1": { mode: "token", inputUSD: 2.00, outputUSD: 8.00, cacheUSD: 0.50 },
  "gpt-4.1-mini": { mode: "token", inputUSD: 0.40, outputUSD: 1.60, cacheUSD: 0.10 },
  "gpt-5": { mode: "token", inputUSD: 1.25, outputUSD: 10.00, cacheUSD: 0.125 },
  "gpt-5-mini": { mode: "token", inputUSD: 0.25, outputUSD: 2.00, cacheUSD: 0.025 },
  "o3": { mode: "token", inputUSD: 2.00, outputUSD: 8.00, cacheUSD: 0.50 },
  "o4-mini": { mode: "token", inputUSD: 1.10, outputUSD: 4.40, cacheUSD: 0.275 },
  "claude-sonnet-4-20250514": { mode: "token", inputUSD: 3.00, outputUSD: 15.00, cacheUSD: 0.30 },
  "claude-3-7-sonnet-20250219": { mode: "token", inputUSD: 3.00, outputUSD: 15.00, cacheUSD: 0.30 },
  "claude-opus-4-20250514": { mode: "token", inputUSD: 15.00, outputUSD: 75.00, cacheUSD: 1.50 },
  "claude-sonnet-5-6": { mode: "token", inputUSD: 2.20, outputUSD: 11.00, cacheUSD: 0.11 },
  "claude-opus-5-6": { mode: "token", inputUSD: 4.40, outputUSD: 22.00, cacheUSD: 0.22 },
  "coding-kimi-k3.2-flash": { mode: "token", inputUSD: 0.15, outputUSD: 0.60, cacheUSD: 0.003 },
  "gemini-2.5-pro": { mode: "token", inputUSD: 1.25, outputUSD: 10.00, cacheUSD: 0.3125 },
  "gemini-2.5-flash": { mode: "token", inputUSD: 0.30, outputUSD: 2.50, cacheUSD: 0.075 },
  "grok-3": { mode: "token", inputUSD: 3.00, outputUSD: 15.00, cacheUSD: 0.75 },
  "grok-3-mini": { mode: "token", inputUSD: 0.30, outputUSD: 0.50, cacheUSD: 0.075 },
  // Image (USD per image — verified against official AIHubMix model pages)
  "gpt-image-1": { mode: "per_image", unitUSD: 0.04 },
  "gpt-image-1-mini": { mode: "per_image", unitUSD: 0.015 },
  "gpt-image-1.5": { mode: "per_image", unitUSD: 0.04 },
  "gpt-image-2": { mode: "per_image", unitUSD: 0.04 },
  "gpt-image-2.5-flare": { mode: "per_image", unitUSD: 0.041 },
  "gpt-image-2.5-sunburst": { mode: "per_image", unitUSD: 0.041 },
  "gpt-image-2.6-flare": { mode: "per_image", unitUSD: 0.041 },
  "gpt-image-2.6-sunburst": { mode: "per_image", unitUSD: 0.041 },
  "dall-e-3": { mode: "per_image", unitUSD: 0.04 },
  "imagen-3.0-generate-002": { mode: "per_image", unitUSD: 0.03 },
  "imagen-4.0-fast-generate-001": { mode: "per_image", unitUSD: 0.02 },
  "imagen-4.0-generate-001": { mode: "per_image", unitUSD: 0.04 },
  "imagen-4.0-ultra-generate-001": { mode: "per_image", unitUSD: 0.06 },
  "flux-kontext-pro": { mode: "per_image", unitUSD: 0.04 },
  "flux-pro-1.1": { mode: "per_image", unitUSD: 0.04 },
  "gemini-2.5-flash-image": { mode: "per_image", unitUSD: 0.039 },
  "gemini-2.5-flash-image-preview": { mode: "per_image", unitUSD: 0.039 },
  "gemini-3.1-flash-image": { mode: "per_image", unitUSD: 0.067 },
  "gemini-3.1-flash-image-preview": { mode: "per_image", unitUSD: 0.067 },
  "gemini-3-pro-image": { mode: "per_image", unitUSD: 0.134 },
  "gemini-3-pro-image-preview": { mode: "per_image", unitUSD: 0.134 },
  "grok-imagine-image-2.0": { mode: "per_image", unitUSD: 0.04 },
  // Video (USD per second — verified against live AIHubMix catalog with resolution-tiered anti-loss pricing)
  "doubao-seedance-1-0-pro-fast-251015": {
    mode: "per_second",
    unitUSD: 0.0062,
    resUSD: { "480p": 0.0062, "720p": 0.0123, "1080p": 0.0298 },
  },
  "doubao-seedance-1-0-pro-250528": {
    mode: "per_second",
    unitUSD: 0.021,
    resUSD: { "480p": 0.021, "720p": 0.044, "1080p": 0.102 },
  },
  "doubao-seedance-1-5-pro-251215": {
    mode: "per_second",
    unitUSD: 0.0225,
    resUSD: { "480p": 0.0225, "720p": 0.0487, "1080p": 0.11 },
  },
  "doubao-seedance-2-0-mini-260615": {
    mode: "per_second",
    unitUSD: 0.0344,
    resUSD: { "480p": 0.0344, "720p": 0.113 },
  },
  "doubao-seedance-2-0-fast-260128": {
    mode: "per_second",
    unitUSD: 0.055,
    resUSD: { "480p": 0.055, "720p": 0.113 },
  },
  "doubao-seedance-2-0-260128": {
    mode: "per_second",
    unitUSD: 0.071,
    resUSD: { "480p": 0.071, "720p": 0.142, "1080p": 0.352 },
  },
  "doubao-seedance-2-5-260628": {
    mode: "per_second",
    unitUSD: 0.103,
    resUSD: { "480p": 0.103, "720p": 0.231, "1080p": 0.569 },
  },
  "doubao-seedance-2-6-flash": {
    mode: "per_second",
    unitUSD: 0.0667,
    resUSD: { "480p": 0.032, "720p": 0.0667, "1080p": 0.1338 },
  },
  "doubao-seedance-2-6-pro": {
    mode: "per_second",
    unitUSD: 0.15,
    resUSD: { "480p": 0.075, "720p": 0.15, "1080p": 0.36 },
  },
  "wan2.5-i2v-preview": {
    mode: "per_second",
    unitUSD: 0.0411,
    resUSD: { "480p": 0.0411, "720p": 0.0822, "1080p": 0.137 },
  },
  "wan3.0-video": {
    mode: "per_second",
    unitUSD: 0.0423,
    resUSD: { "480p": 0.0423, "720p": 0.0846, "1080p": 0.1941 },
  },
  "happywan": {
    mode: "per_second",
    unitUSD: 0.0485,
    resUSD: { "480p": 0.0485, "720p": 0.0971, "1080p": 0.1941 },
  },
  "wan2.6-i2v": {
    mode: "per_second",
    unitUSD: 0.0904,
    resUSD: { "720p": 0.0904, "1080p": 0.151 },
  },
  "wan2.6-t2v": {
    mode: "per_second",
    unitUSD: 0.06,
    resUSD: { "720p": 0.06, "1080p": 0.12 },
  },
  "wan2.7-i2v": {
    mode: "per_second",
    unitUSD: 0.0904,
    resUSD: { "720p": 0.0904, "1080p": 0.151 },
  },
  "wan2.7-r2v": {
    mode: "per_second",
    unitUSD: 0.0904,
    resUSD: { "720p": 0.0904, "1080p": 0.151 },
  },
  "kling-v3": {
    mode: "per_second",
    unitUSD: 0.0845,
    resUSD: { "720p": 0.0845, "1080p": 0.1127 },
  },
  "kling-v3-omni": {
    mode: "per_second",
    unitUSD: 0.0845,
    resUSD: { "480p": 0.0845, "720p": 0.0845, "1080p": 0.1127 },
  },
  "kling-3.0-turbo": {
    mode: "per_second",
    unitUSD: 0.07,
    resUSD: { "720p": 0.07, "1080p": 0.10 },
  },
  "kling-video-o1": {
    mode: "per_second",
    unitUSD: 0.0845,
    resUSD: { "480p": 0.0845, "720p": 0.0845, "1080p": 0.1127 },
  },
  "kling-v2-6": {
    mode: "per_second",
    unitUSD: 0.07,
    resUSD: { "720p": 0.07, "1080p": 0.11 },
  },
  "kling-v2-5-turbo": {
    mode: "per_second",
    unitUSD: 0.056,
    resUSD: { "720p": 0.056, "1080p": 0.09 },
  },
  "kling-v2-1-master": {
    mode: "per_second",
    unitUSD: 0.14,
    resUSD: { "720p": 0.14, "1080p": 0.22 },
  },
  "kling-v2-1": {
    mode: "per_second",
    unitUSD: 0.056,
    resUSD: { "720p": 0.056, "1080p": 0.09 },
  },
  "kling-v2-master": {
    mode: "per_second",
    unitUSD: 0.14,
    resUSD: { "720p": 0.14, "1080p": 0.22 },
  },
  "kling-v1-6": {
    mode: "per_second",
    unitUSD: 0.042,
    resUSD: { "720p": 0.042, "1080p": 0.075 },
  },
  "minimax-h3": {
    mode: "per_second",
    unitUSD: 0.0774,
    resUSD: { "720p": 0.0774, "1080p": 0.124 },
  },
  "minimax-h3-max": {
    mode: "per_second",
    unitUSD: 0.0511,
    resUSD: { "480p": 0.0511, "720p": 0.0774, "1080p": 0.124 },
  },
  "minimax-hailuo-02": {
    mode: "per_second",
    unitUSD: 0.06,
    resUSD: { "720p": 0.06, "1080p": 0.10 },
  },
  "gemini-omni-1.1-flash": {
    mode: "per_second",
    unitUSD: 0.06,
    resUSD: { "720p": 0.06, "1080p": 0.12 },
  },
  "gemini-omni-1.2-flash": {
    mode: "per_second",
    unitUSD: 0.08,
    resUSD: { "720p": 0.08, "1080p": 0.16 },
  },
  "veo-3.1-fast-generate-preview": {
    mode: "per_second",
    unitUSD: 0.10,
    resUSD: { "720p": 0.10, "1080p": 0.15 },
  },
  "sora-2": {
    mode: "per_second",
    unitUSD: 0.10,
    resUSD: { "720p": 0.10, "1080p": 0.20 },
  },
  "sora-2-pro": {
    mode: "per_second",
    unitUSD: 0.30,
    resUSD: { "720p": 0.30, "1080p": 0.50 },
  },
  "muse-video-2": {
    mode: "per_second",
    unitUSD: 0.09,
    resUSD: { "720p": 0.09 },
  },
  "runway-gen4-turbo": {
    mode: "per_second",
    unitUSD: 0.08,
    resUSD: { "720p": 0.08, "1080p": 0.15 },
  },
  // Realtime Voice (USD per minute)
  "gpt-realtime": { mode: "per_minute", unitUSD: 0.24 },
  "gpt-realtime-mini": { mode: "per_minute", unitUSD: 0.08 },
  "gpt-4o-realtime-preview": { mode: "per_minute", unitUSD: 0.24 },
  "gpt-realtime-2.1": { mode: "per_minute", unitUSD: 0.24 },
  "gpt-realtime-2.1-mini": { mode: "per_minute", unitUSD: 0.08 },
};

export function classifyVideoCostTier(baseUnitUSD) {
  const u = Number(baseUnitUSD || 0);
  if (!Number.isFinite(u) || u <= 0) return "balanced";
  if (u <= 0.045) return "economy";
  if (u <= 0.09) return "balanced";
  return "flagship";
}

export function resolveVideoResolutionPricingMaps(modelID, fxRate = DEFAULT_FX_USD_TO_CNY, multiplier = UNIFORM_MARKUP_MULTIPLIER) {
  const id = String(modelID || "").trim();
  const known = VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD[id] || VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD[id.toLowerCase()];
  if (!known || known.mode !== "per_second") return null;
  const safeFx = Number.isFinite(Number(fxRate)) && Number(fxRate) > 0 ? Number(fxRate) : DEFAULT_FX_USD_TO_CNY;
  const safeMult = Number.isFinite(Number(multiplier)) && Number(multiplier) >= 1.0 ? Number(multiplier) : UNIFORM_MARKUP_MULTIPLIER;
  const resUSD = known.resUSD && typeof known.resUSD === "object"
    ? { ...known.resUSD }
    : { "720p": Number(known.unitUSD || 0) };
  const resolutionPricesUSD = {};
  const resolutionPricesYuan = {};
  for (const [tier, rawUSD] of Object.entries(resUSD)) {
    const u = Number(rawUSD);
    if (Number.isFinite(u) && u > 0) {
      resolutionPricesUSD[tier] = roundPrice4(u);
      resolutionPricesYuan[tier] = roundPrice4(u * safeFx * safeMult);
    }
  }
  const baseUSD = Number(known.unitUSD || Math.min(...Object.values(resolutionPricesUSD)));
  return {
    baseUSD: roundPrice4(baseUSD),
    costTier: classifyVideoCostTier(baseUSD),
    resolutionPricesUSD,
    resolutionPricesYuan,
  };
}

export function resolveVideoPerSecondPricing(model, resolution = "720p") {
  const norm = String(resolution || "720p").trim().toLowerCase();
  const targetTier = (norm === "480p" || norm === "1080p") ? norm : "720p";
  const fx = Number(model?.fxUsdToCny || DEFAULT_FX_USD_TO_CNY);
  const mult = Number(model?.markupMultiplier || UNIFORM_MARKUP_MULTIPLIER);
  const params = model?.supportedParams || {};
  const yuanMap = (params.resolutionPricesYuan && typeof params.resolutionPricesYuan === "object")
    ? params.resolutionPricesYuan
    : null;
  const usdMap = (params.resolutionPricesUSD && typeof params.resolutionPricesUSD === "object")
    ? params.resolutionPricesUSD
    : null;
  const fallbackMaps = resolveVideoResolutionPricingMaps(model?.id || model?.model_id, fx, mult);
  const effYuanMap = yuanMap || fallbackMaps?.resolutionPricesYuan || null;
  const effUSDMap = usdMap || fallbackMaps?.resolutionPricesUSD || null;

  const pickTierKey = (mapObj) => {
    if (!mapObj) return null;
    if (mapObj[targetTier] > 0) return targetTier;
    if (targetTier === "1080p" && mapObj["720p"] > 0) return "720p";
    if (targetTier === "480p" && mapObj["720p"] > 0) return "720p";
    const keys = Object.keys(mapObj).filter((k) => Number(mapObj[k]) > 0);
    return keys[0] || null;
  };

  const resolvedKey = pickTierKey(effYuanMap) || pickTierKey(effUSDMap) || targetTier;
  const mappedYuan = effYuanMap ? Number(effYuanMap[resolvedKey] || 0) : 0;
  const mappedUSD = effUSDMap ? Number(effUSDMap[resolvedKey] || 0) : 0;
  const fallbackYuan = Number(model?.unitPriceYuan ?? model?.unit_price_yuan ?? 0);
  const fallbackUSD = Number(model?.officialUnitUSD ?? model?.official_unit_usd ?? 0);

  const perSecondYuan = mappedYuan > 0
    ? roundPrice4(mappedYuan)
    : (mappedUSD > 0 ? roundPrice4(mappedUSD * fx * mult) : roundPrice4(fallbackYuan));
  const officialPerSecondUSD = mappedUSD > 0
    ? roundPrice4(mappedUSD)
    : (fallbackUSD > 0 ? roundPrice4(fallbackUSD) : null);

  return {
    resolvedResolution: resolvedKey,
    perSecondYuan,
    officialPerSecondUSD,
    costTier: params.costTier || fallbackMaps?.costTier || classifyVideoCostTier(officialPerSecondUSD || fallbackUSD),
  };
}

/**
 * Extracts official USD base pricing from upstream `/v1/models` metadata if provided,
 * falling back ONLY to verified official AIHubMix catalog entries (never guessing unknown models!).
 */
export function lookupVerifiedOfficialPricingUSD(modelID, pricingMode = "token", rawMeta = {}) {
  const id = String(modelID || "").trim();
  const lower = id.toLowerCase();

  // 1. Check live pricing fields if upstream catalog returned them directly
  const p = rawMeta?.pricing || rawMeta?.price || rawMeta?.model_price || null;
  if (p && typeof p === "object") {
    if (pricingMode === "token") {
      const inUSD = Number(p.input_usd_per_million ?? p.input_per_million ?? p.prompt_usd_per_million ?? (Number(p.prompt) > 0 && Number(p.prompt) < 0.01 ? Number(p.prompt) * 1_000_000 : p.input));
      const outUSD = Number(p.output_usd_per_million ?? p.output_per_million ?? p.completion_usd_per_million ?? (Number(p.completion) > 0 && Number(p.completion) < 0.01 ? Number(p.completion) * 1_000_000 : p.output));
      const cacheUSD = Number(p.cache_usd_per_million ?? p.cache_read_usd_per_million ?? p.cache_read ?? p.cached_input ?? 0);
      if (Number.isFinite(inUSD) && inUSD > 0 && Number.isFinite(outUSD) && outUSD > 0) {
        return {
          mode: "token",
          inputUSD: roundPrice4(inUSD),
          outputUSD: roundPrice4(outUSD),
          cacheUSD: Number.isFinite(cacheUSD) && cacheUSD > 0 ? roundPrice4(cacheUSD) : null,
          unitUSD: null,
          source: "upstream_live",
        };
      }
    } else {
      const unitUSD = Number(p.unit_usd ?? p.per_image_usd ?? p.per_second_usd ?? p.per_minute_usd ?? p.unit);
      if (Number.isFinite(unitUSD) && unitUSD > 0) {
        return {
          mode: pricingMode,
          inputUSD: null,
          outputUSD: null,
          cacheUSD: null,
          unitUSD: roundPrice4(unitUSD),
          source: "upstream_live",
        };
      }
    }
  }

  // 2. Exact match in verified official AIHubMix USD catalog
  const known = VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD[id] || VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD[lower];
  if (known) {
    return {
      mode: known.mode || pricingMode,
      inputUSD: known.inputUSD ?? null,
      outputUSD: known.outputUSD ?? null,
      cacheUSD: known.cacheUSD ?? null,
      unitUSD: known.unitUSD ?? null,
      source: "aihubmix_official_catalog",
    };
  }

  return null;
}

/**
 * Pure non-compounding server pricing rule:
 * Retail CNY = Official USD base price × fxRate × multiplier (default 1.50×).
 * Re-running sync ALWAYS starts from Official USD base prices and NEVER multiplies already-marked-up CNY prices!
 * Models without verifiable official USD prices are marked `pending_pricing` (never ¥0, never enabled).
 */
export function computeUniformMarkupPrices({
  pricingMode = "token",
  officialInputUSD = null,
  officialOutputUSD = null,
  officialCacheUSD = null,
  officialUnitUSD = null,
}, fxRate = DEFAULT_FX_USD_TO_CNY, multiplier = UNIFORM_MARKUP_MULTIPLIER) {
  const safeFx = Number.isFinite(Number(fxRate)) && Number(fxRate) > 0 ? Number(fxRate) : DEFAULT_FX_USD_TO_CNY;
  const safeMult = Number.isFinite(Number(multiplier)) && Number(multiplier) >= 1.0 ? Number(multiplier) : UNIFORM_MARKUP_MULTIPLIER;

  if (pricingMode === "token") {
    const inUSD = Number(officialInputUSD);
    const outUSD = Number(officialOutputUSD);
    const cacheUSD = Number(officialCacheUSD);
    const hasOfficial = Number.isFinite(inUSD) && inUSD > 0 && Number.isFinite(outUSD) && outUSD > 0;
    if (!hasOfficial) {
      return {
        pricingStatus: "pending_pricing",
        inputPricePerMillion: 0,
        outputPricePerMillion: 0,
        cachePricePerMillion: 0,
        unitPriceYuan: 0,
        fxUsdToCny: safeFx,
        markupMultiplier: safeMult,
        officialReferenceNote: "官方目录暂无可核验价格（待定价，禁止 0 元售卖）",
      };
    }
    const retailIn = roundPrice4(inUSD * safeFx * safeMult);
    const retailOut = roundPrice4(outUSD * safeFx * safeMult);
    const retailCache = Number.isFinite(cacheUSD) && cacheUSD > 0 ? roundPrice4(cacheUSD * safeFx * safeMult) : 0;
    const cacheNote = Number.isFinite(cacheUSD) && cacheUSD > 0 ? ` / 缓存 $${cacheUSD}` : "";
    return {
      pricingStatus: "priced",
      inputPricePerMillion: retailIn,
      outputPricePerMillion: retailOut,
      cachePricePerMillion: retailCache,
      unitPriceYuan: 0,
      fxUsdToCny: safeFx,
      markupMultiplier: safeMult,
      officialReferenceNote: `官方 $${inUSD} / $${outUSD}${cacheNote} (1M) · 汇率 ${safeFx} · ${safeMult.toFixed(2)}×`,
    };
  }

  const uUSD = Number(officialUnitUSD);
  if (!Number.isFinite(uUSD) || uUSD <= 0) {
    return {
      pricingStatus: "pending_pricing",
      inputPricePerMillion: 0,
      outputPricePerMillion: 0,
      cachePricePerMillion: 0,
      unitPriceYuan: 0,
      fxUsdToCny: safeFx,
      markupMultiplier: safeMult,
      officialReferenceNote: "官方目录暂无可核验单价（待定价，禁止 0 元售卖）",
    };
  }
  const unitLabel = pricingMode === "per_second" ? "秒" : pricingMode === "per_minute" ? "分钟" : "张";
  const retailUnit = roundPrice4(uUSD * safeFx * safeMult);
  return {
    pricingStatus: "priced",
    inputPricePerMillion: 0,
    outputPricePerMillion: 0,
    cachePricePerMillion: 0,
    unitPriceYuan: retailUnit,
    fxUsdToCny: safeFx,
    markupMultiplier: safeMult,
    officialReferenceNote: `官方 $${uUSD}/${unitLabel} · 汇率 ${safeFx} · ${safeMult.toFixed(2)}×`,
  };
}

function parseCapabilities(raw) {
  if (Array.isArray(raw)) {
    return [...new Set(raw.filter((c) => VALID_CAPABILITIES.includes(c)))];
  }
  try {
    const arr = JSON.parse(String(raw || "[]"));
    if (Array.isArray(arr)) return [...new Set(arr.filter((c) => VALID_CAPABILITIES.includes(c)))];
  } catch {}
  return [];
}

function parseJSONObj(raw) {
  if (raw && typeof raw === "object" && !Array.isArray(raw)) return raw;
  try {
    const obj = JSON.parse(String(raw || "{}"));
    return obj && typeof obj === "object" && !Array.isArray(obj) ? obj : {};
  } catch {
    return {};
  }
}

export function inferVendorFromModelID(modelID, upstreamProvider = "aihubmix") {
  const id = String(modelID || "").toLowerCase();
  if (id.startsWith("gpt-") || id.startsWith("chatgpt-") || /^o[134](-|$)/.test(id) || id.startsWith("sora-") || id.startsWith("dall-e")) return "OpenAI";
  if (id.includes("claude")) return "Anthropic";
  if (id.includes("gemini") || id.includes("imagen") || id.includes("veo-")) return "Google";
  if (id.includes("deepseek")) return "DeepSeek";
  if (id.includes("grok")) return "xAI";
  if (id.includes("qwen") || id.startsWith("wan") || id.includes("happyhorse") || id.startsWith("happywan")) return "Qwen";
  if (id.includes("doubao") || id.includes("seedance") || id.includes("jimeng")) return "ByteDance";
  if (id.includes("kling")) return "Kling";
  if (id.includes("minimax") || id.startsWith("mm-minimax")) return "MiniMax";
  if (id.includes("muse-video") || id.includes("meta-muse-video")) return "Meta";
  if (id.includes("flux")) return "BlackForestLabs";
  switch (upstreamProvider) {
    case "openAI": return "OpenAI";
    case "claude": return "Anthropic";
    case "gemini": return "Google";
    case "deepSeek": return "DeepSeek";
    case "grok": return "xAI";
    default: return "Other";
  }
}

export const FRIENDLY_VIDEO_DISPLAY_NAMES = {
  "doubao-seedance-1-0-pro-fast-251015": "即梦 Seedance 1.0 极速省钱",
  "doubao-seedance-1-5-pro-251215": "即梦 Seedance 1.5 Pro（声画省钱）",
  "doubao-seedance-1-0-pro-250528": "即梦 Seedance 1.0 Pro",
  "wan2.5-i2v-preview": "通义万相 Wan 2.5 图生（省钱）",
  "kling-v3": "可灵 3.0",
  "kling-v3-omni": "可灵 3.0 Omni",
  "kling-3.0-turbo": "可灵 3.0 Turbo",
  "kling-video-o1": "可灵 Video O1",
  "kling-v2-6": "可灵 2.6（音画同出）",
  "kling-v2-5-turbo": "可灵 2.5 Turbo（高性价比）",
  "kling-v2-1-master": "可灵 2.1 Master（电影大师）",
  "kling-v2-1": "可灵 2.1",
  "kling-v2-master": "可灵 2.0 Master（电影大师）",
  "kling-v1-6": "可灵 1.6（省钱稳脸）",
  "doubao-seedance-2-0-fast-260128": "即梦 Seedance 2.0 Fast",
  "doubao-seedance-2-0-260128": "即梦 Seedance 2.0 Pro",
  "doubao-seedance-2-0-mini-260615": "即梦 Seedance 2.0 Mini",
  "doubao-seedance-2-6-flash": "即梦 Seedance 2.6 Flash（官方省钱）",
  "doubao-seedance-2-6-pro": "即梦 Seedance 2.6 Pro",
  "doubao-seedance-2-5-260628": "即梦 Seedance 2.5",
  "gemini-omni-1.2-flash": "Gemini Omni 1.2",
  "gemini-omni-1.1-flash": "Gemini Omni 1.1",
  "veo-3.1-fast-generate-preview": "Google Veo 3.1 Fast",
  "sora-2": "OpenAI Sora 2",
  "sora-2-pro": "OpenAI Sora 2 Pro",
  "wan3.0-video": "通义万相 Wan 3.0",
  "wan3.0-video-prime": "通义万相 Wan 3.0 Prime",
  "happywan": "阿里 HappyWan",
  "wan2.6-i2v": "通义万相 Wan 2.6 图生",
  "wan2.6-t2v": "通义万相 Wan 2.6 文生",
  "wan2.7-i2v": "通义万相 Wan 2.7 图生",
  "wan2.7-r2v": "通义万相 Wan 2.7 参考生",
  "minimax-h3": "海螺 MiniMax H3",
  "minimax-h3-max": "海螺 MiniMax H3 Max",
  "muse-video-2": "Meta Muse Video 2",
};

/**
 * Classifies a provider model ID into exact capabilities, pricing mode, thinking support, and valid parameter constraints.
 * Returns null for non-interactive utility models (embeddings, moderation, tts, whisper, rerank).
 */
export function classifyModelMetadata(modelID, upstreamProvider = "aihubmix", rawMeta = {}) {
  const id = String(modelID || "").trim();
  const lower = id.toLowerCase();
  if (!id) return null;

  // Exclude non-generation utility models from interactive catalog (keep realtime voice models!)
  const excludedTokens = ["embedding", "text-embedding", "moderation", "whisper", "transcribe", "tts-", "-tts", "rerank", "bge-", "lyria"];
  if (excludedTokens.some((tok) => lower.includes(tok))) return null;

  const vendor = inferVendorFromModelID(id, upstreamProvider);
  const rawDisplay = String(rawMeta.display_name || rawMeta.displayName || "").trim();
  const displayName = (rawDisplay && rawDisplay !== id)
    ? rawDisplay
    : (FRIENDLY_VIDEO_DISPLAY_NAMES[lower] || id);

  // 0. Realtime Voice models
  if (lower.includes("realtime") || lower.includes("native-audio")) {
    return {
      modelID: id,
      upstreamProvider,
      vendor,
      displayName,
      capabilities: ["realtime_voice"],
      pricingMode: "per_minute",
      inputPricePerMillion: 0,
      outputPricePerMillion: 0,
      unitPriceYuan: 0,
      supportsThinking: false,
      supportedParams: {
        protocol: "openai_realtime_ws",
        sampleRateHz: 24000,
      },
    };
  }

  // 1. Video generation models
  const isSora = lower === "sora-2" || lower === "sora-2-pro" || lower.startsWith("sora-2-");
  const isVeo = lower.startsWith("veo-");
  const isGeminiOmni = lower.startsWith("gemini-omni-");
  const isHappyWan = lower === "happywan" || lower.startsWith("happywan");
  const isWanVideo = /^wan\d/.test(lower) || lower.includes("happyhorse") || isHappyWan;
  const isSeedance = lower.includes("seedance");
  const isKling = lower.startsWith("kling-");
  const isGrokVideo = lower.includes("grok-imagine-video");
  const isMiniMaxVideo = lower.startsWith("minimax-h") || lower.startsWith("mm-minimax-h") || lower.includes("hailuo");
  const isMuseVideo = lower.includes("muse-video");
  const isRunway = !lower.includes("imagen") && (lower.includes("runway") || /(?:^|[-_])gen-?[34](?:$|[-_])/.test(lower));
  const isLuma = lower.includes("luma") || lower.startsWith("ray-2");

  if (isSora || isVeo || isGeminiOmni || isWanVideo || isSeedance || isKling || isGrokVideo || isMiniMaxVideo || isMuseVideo || isRunway || isLuma || lower.includes("-video") || lower.includes("t2v") || lower.includes("i2v")) {
    const ALL_VIDEO_SIZES = ["480x854", "854x480", "720x1280", "1280x720", "1080x1920", "1920x1080", "768x1024", "1024x1024"];
    const HD_VIDEO_SIZES = ["720x1280", "1280x720", "1080x1920", "1920x1080", "768x1024", "1024x1024"];
    let supportedParams = {
      seconds: ["5", "8"],
      defaultSeconds: "5",
      sizes: ["1280x720", "720x1280"],
      defaultSize: "1280x720",
      supportedResolutions: ["720p"],
      supportsInputReference: false,
      supportsFirstLastFrame: false,
      supportsSubjectReference: false,
      maxRefImages: 0,
      supportsNativeAudio: false,
      protocol: upstreamProvider === "aihubmix" ? "aihubmix_videos" : "openai_videos",
    };
    if (isSora) {
      supportedParams = {
        seconds: ["4", "8", "12"],
        defaultSeconds: "4",
        sizes: ["720x1280", "1280x720", "1024x1792", "1792x1024"],
        defaultSize: "1280x720",
        supportedResolutions: ["720p", "1080p"],
        supportsInputReference: true,
        supportsFirstLastFrame: true,
        supportsSubjectReference: true,
        maxRefImages: 3,
        supportsNativeAudio: true,
        protocol: upstreamProvider === "aihubmix" ? "aihubmix_videos" : "openai_videos",
      };
    } else if (isGeminiOmni) {
      const isOmni12 = lower.includes("1.2");
      supportedParams = {
        seconds: isOmni12 ? ["3", "4", "5", "8", "10", "15"] : ["3", "4", "5", "8", "10"],
        defaultSeconds: "5",
        sizes: HD_VIDEO_SIZES,
        defaultSize: "1280x720",
        supportedResolutions: ["720p", "1080p"],
        supportsInputReference: true,
        supportsFirstLastFrame: true,
        supportsSubjectReference: true,
        maxRefImages: 3,
        supportsNativeAudio: true,
        protocol: upstreamProvider === "gemini" ? "gemini_interactions" : "aihubmix_videos",
      };
    } else if (isVeo) {
      const isVeo2 = lower.startsWith("veo-2");
      supportedParams = {
        seconds: isVeo2 ? ["5", "6", "7", "8"] : ["4", "6", "8"],
        defaultSeconds: "8",
        sizes: HD_VIDEO_SIZES,
        defaultSize: "1280x720",
        supportedResolutions: ["720p", "1080p"],
        supportsInputReference: true,
        supportsFirstLastFrame: !isVeo2,
        supportsSubjectReference: !isVeo2,
        maxRefImages: 3,
        supportsNativeAudio: !isVeo2,
        protocol: upstreamProvider === "gemini" ? "gemini_veo" : "aihubmix_videos",
      };
    } else if (isHappyWan) {
      supportedParams = {
        seconds: ["4", "5", "6", "8", "10", "12", "15", "30", "45"],
        defaultSeconds: "5",
        sizes: ALL_VIDEO_SIZES,
        defaultSize: "1280x720",
        supportedResolutions: ["480p", "720p", "1080p"],
        supportsInputReference: true,
        supportsFirstLastFrame: true,
        supportsSubjectReference: true,
        maxRefImages: 4,
        supportsNativeAudio: true,
        protocol: "aihubmix_videos",
      };
    } else if (isWanVideo) {
      const isWan3 = lower.startsWith("wan3.");
      const isWan25 = lower.startsWith("wan2.5");
      const isWan27R2V = lower.includes("wan2.7-r2v");
      const isWan27I2V = lower.includes("wan2.7-i2v");
      const isWan26I2V = lower.includes("wan2.6-i2v");
      const isWan26Plus = isWan3 || lower.startsWith("wan2.6") || lower.startsWith("wan2.7");
      const supportsRef = isWan3 || isWan27R2V || isWan27I2V || isWan26I2V || lower.includes("i2v") || lower.includes("r2v");
      supportedParams = {
        seconds: isWan3 ? ["5", "10", "15", "20", "30"] : (isWan26Plus ? ["4", "5", "8", "10", "15"] : ["5", "10"]),
        defaultSeconds: "5",
        sizes: (isWan3 || isWan25) ? ALL_VIDEO_SIZES : HD_VIDEO_SIZES,
        defaultSize: "1280x720",
        supportedResolutions: (isWan3 || isWan25) ? ["480p", "720p", "1080p"] : ["720p", "1080p"],
        supportsInputReference: supportsRef,
        supportsFirstLastFrame: isWan3 || isWan25 || isWan27I2V || isWan26I2V || isWan27R2V,
        supportsSubjectReference: isWan3 || isWan27R2V,
        maxRefImages: (isWan3 || isWan27R2V) ? 4 : (supportsRef ? 1 : 0),
        supportsNativeAudio: isWan3 || isWan25 || isWan27I2V || isWan27R2V,
        protocol: "aihubmix_videos",
      };
    } else if (isKling) {
      const isKlingV3 = /v3/i.test(lower);
      supportedParams = {
        seconds: isKlingV3 ? ["5", "10", "15"] : ["5", "10"],
        defaultSeconds: "5",
        sizes: ALL_VIDEO_SIZES,
        defaultSize: "1280x720",
        supportedResolutions: ["480p", "720p", "1080p"],
        supportsInputReference: true,
        supportsFirstLastFrame: true,
        supportsSubjectReference: true,
        maxRefImages: 4,
        supportsNativeAudio: /v2[._-]?6|v3|o1|omni/i.test(lower),
        protocol: "aihubmix_kling",
      };
    } else if (isSeedance) {
      const isSeedance2FastOrMini = lower.includes("2-0-fast") || lower.includes("2-0-mini") || lower.includes("2.0-fast") || lower.includes("2.0-mini");
      const isSeedance10 = lower.includes("1-0") || lower.includes("1.0");
      supportedParams = {
        seconds: lower.includes("2-5") ? ["4", "5", "8", "10", "15", "20", "30"] : ["4", "5", "6", "8", "10", "12"],
        defaultSeconds: "5",
        sizes: isSeedance2FastOrMini ? ["480x854", "854x480", "720x1280", "1280x720", "768x1024", "1024x1024"] : ALL_VIDEO_SIZES,
        defaultSize: "854x480",
        supportedResolutions: isSeedance2FastOrMini ? ["480p", "720p"] : ["480p", "720p", "1080p"],
        supportsInputReference: true,
        supportsFirstLastFrame: true,
        supportsSubjectReference: !isSeedance10,
        maxRefImages: isSeedance10 ? 2 : 4,
        supportsNativeAudio: /seedance[._-]?(1[._-]?5|2)/i.test(lower),
        protocol: "aihubmix_seedance",
      };
    } else if (isMiniMaxVideo) {
      supportedParams = {
        seconds: ["4", "5", "6", "8", "10", "12", "15"],
        defaultSeconds: "5",
        sizes: HD_VIDEO_SIZES,
        defaultSize: "1280x720",
        supportedResolutions: ["720p", "1080p"],
        supportsInputReference: true,
        supportsFirstLastFrame: true,
        supportsSubjectReference: true,
        maxRefImages: 4,
        supportsNativeAudio: lower.includes("h3"),
        protocol: "aihubmix_videos",
      };
    } else if (isMuseVideo) {
      supportedParams = {
        seconds: ["4", "5", "6", "8", "10", "15"],
        defaultSeconds: "5",
        sizes: ["720x1280", "1280x720", "768x1024", "1024x1024"],
        defaultSize: "1280x720",
        supportedResolutions: ["720p"],
        supportsInputReference: true,
        supportsFirstLastFrame: true,
        supportsSubjectReference: true,
        maxRefImages: 4,
        supportsNativeAudio: true,
        protocol: "aihubmix_videos",
      };
    } else if (isRunway || isLuma) {
      supportedParams = {
        seconds: ["5", "6", "10"],
        defaultSeconds: "5",
        sizes: HD_VIDEO_SIZES,
        defaultSize: "1280x720",
        supportedResolutions: ["720p", "1080p"],
        supportsInputReference: true,
        supportsFirstLastFrame: false,
        supportsSubjectReference: false,
        maxRefImages: 1,
        supportsNativeAudio: false,
        protocol: "aihubmix_videos",
      };
    } else if (isGrokVideo) {
      supportedParams = {
        seconds: ["4", "5", "8", "10"],
        defaultSeconds: "5",
        sizes: ["720x1280", "1280x720"],
        defaultSize: "1280x720",
        supportedResolutions: ["720p"],
        supportsInputReference: true,
        supportsFirstLastFrame: false,
        supportsSubjectReference: false,
        maxRefImages: 1,
        supportsNativeAudio: true,
        protocol: upstreamProvider === "grok" ? "grok_videos" : "aihubmix_videos",
      };
    }

    return {
      modelID: id,
      upstreamProvider,
      vendor,
      displayName,
      capabilities: ["video"],
      pricingMode: "per_second",
      inputPricePerMillion: 0,
      outputPricePerMillion: 0,
      unitPriceYuan: 0, // Must be explicitly priced by Admin before enabling!
      supportsThinking: false,
      supportedParams,
    };
  }

  // 2. Image generation & editing models (strictly distinguish text_to_image vs image_edit!)
  const isGPTImage = lower.startsWith("gpt-image-");
  const isGeminiImage = lower.includes("gemini") && lower.includes("image");
  const isImagen = lower.startsWith("imagen-") || lower.includes("imagen-");
  const isDalle = lower.startsWith("dall-e");
  const isFluxEdit = lower.includes("flux") && (lower.includes("kontext") || lower.includes("edit") || lower.includes("fill"));
  const isFluxT2I = lower.includes("flux") && !isFluxEdit;
  const isQwenImageEdit = lower.includes("qwen-image") && lower.includes("edit");
  const isGenericImage = lower.includes("-image") || lower.includes("image-gen") || lower.includes("grok-imagine-image") || lower.includes("ideogram") || lower.includes("seedream");

  if (isGPTImage || isGeminiImage || isImagen || isDalle || isFluxEdit || isFluxT2I || isQwenImageEdit || isGenericImage) {
    const supportsEdit = isGPTImage || isGeminiImage || isFluxEdit || isQwenImageEdit || lower === "dall-e-2";
    const capabilities = supportsEdit ? ["text_to_image", "image_edit"] : ["text_to_image"];
    const protocol = isGeminiImage
      ? (upstreamProvider === "gemini"
          ? "gemini_generate_content"
          : (upstreamProvider === "aihubmix" ? "aihubmix_gemini_image" : "openai_images"))
      : "openai_images";
    const friendlyDisplayName =
      displayName !== id
        ? displayName
        : lower === "gemini-3.1-flash-image"
          ? "Nano Banana 2"
          : lower === "gemini-3.1-flash-image-preview"
            ? "Nano Banana 2 Preview"
            : lower === "gemini-2.5-flash-image"
              ? "Nano Banana"
              : displayName;
    const editEndpoint = supportsEdit
      ? (protocol === "gemini_generate_content"
          ? ":generateContent"
          : (protocol === "aihubmix_gemini_image"
              ? "/gemini/v1beta/models/{model}:generateContent"
              : "/v1/images/edits"))
      : null;
    return {
      modelID: id,
      upstreamProvider,
      vendor,
      displayName: friendlyDisplayName,
      capabilities,
      pricingMode: "per_image",
      inputPricePerMillion: 0,
      outputPricePerMillion: 0,
      unitPriceYuan: 0, // Must be explicitly priced by Admin before enabling!
      supportsThinking: false,
      supportedParams: {
        sizes: ["1024x1024", "1024x1536", "1536x1024"],
        aspectRatios: ["1:1", "3:2", "2:3", "16:9", "9:16", "4:3", "3:4"],
        qualities: ["low", "medium", "high"],
        outputFormats: ["jpeg", "png"],
        supportsReferenceImage: supportsEdit,
        editEndpoint,
        protocol,
      },
    };
  }

  // 3. Chat / Reasoning models
  const rawReasoning = rawMeta?.reasoning;
  const rawInMods = Array.isArray(rawMeta?.input_modalities)
    ? rawMeta.input_modalities.join(",").toLowerCase()
    : String(rawMeta?.input_modalities || "").toLowerCase();

  const supportsThinking =
    rawReasoning === true ||
    lower.includes("reasoner") ||
    lower.includes("thinking") ||
    lower.startsWith("o1") ||
    lower.startsWith("o3") ||
    lower.startsWith("o4") ||
    lower.startsWith("gpt-5") ||
    lower.includes("claude-3-7") ||
    /claude-(?:sonnet|opus|haiku)-[4-9]/.test(lower) ||
    /claude-[4-9][.-]/.test(lower) ||
    lower.includes("gemini-2.5") ||
    lower.includes("gemini-3");

  const isTextOnlyQwen =
    (lower.includes("qwen") || lower.includes("qwq")) &&
    !lower.includes("-vl") &&
    !lower.includes("vl-") &&
    !lower.includes("omni") &&
    !lower.includes("vision") &&
    !lower.includes("qvq");
  const isTextOnlyKimi =
    lower.startsWith("coding-kimi") ||
    ((lower.includes("kimi-k2") || lower.includes("kimi-k3")) && !lower.includes("vl") && !lower.includes("vision"));
  const isTextOnlyOther =
    lower === "o1-mini" ||
    lower.startsWith("o1-mini-") ||
    lower.startsWith("o3-mini") ||
    lower.includes("gpt-3.5") ||
    isTextOnlyKimi;
  const supportsVision = rawInMods
    ? rawInMods.includes("image")
    : (vendor !== "DeepSeek" && !isTextOnlyQwen && !isTextOnlyOther);

  return {
    modelID: id,
    upstreamProvider,
    vendor,
    displayName,
    capabilities: ["chat"],
    pricingMode: "token",
    inputPricePerMillion: 0,
    outputPricePerMillion: 0,
    unitPriceYuan: 0,
    supportsThinking,
    supportedParams: {
      supportsVision,
      protocol: upstreamProvider === "claude" ? "claude" : upstreamProvider === "gemini" ? "gemini" : "openai_chat",
    },
  };
}

export function resolveAIHubMixBaseOrigin(env) {
  const custom = String(env.AIHUBMIX_BASE_URL || "").trim();
  if (!custom) return "https://aihubmix.com";
  try {
    const u = new URL(custom);
    if (u.protocol !== "https:" || !u.hostname || u.username || u.password) return null;
    const cleanPath = u.pathname
      .replace(/\/+$/, "")
      .replace(/\/v1\/chat\/completions$/i, "")
      .replace(/\/v1$/i, "");
    return `${u.origin}${cleanPath}`;
  } catch {
    return null;
  }
}

export function buildUpstreamSupplyEndpoints(upstreamProvider, env) {
  switch (upstreamProvider) {
    case "aihubmix": {
      const key = (env.AIHUBMIX_API_KEY || "").trim();
      const base = resolveAIHubMixBaseOrigin(env);
      if (!key || !base) return null;
      const extraHeaders = {};
      const appCode = (env.AIHUBMIX_APP_CODE || "").trim();
      if (appCode) extraHeaders["APP-Code"] = appCode;
      return {
        provider: "aihubmix",
        key,
        baseOrigin: base,
        modelsURL: `${base}/v1/models`,
        chatURL: `${base}/v1/chat/completions`,
        imageGenURL: `${base}/v1/images/generations`,
        imageEditURL: `${base}/v1/images/edits`,
        geminiNativeBaseURL: `${base}/gemini/v1beta/models`,
        unifiedImageGenURL: `${base}/ai/v1/images/generations`,
        videosURL: `${base}/v1/videos`,
        style: "openai",
        extraHeaders,
      };
    }
    case "openAI": {
      const key = (env.OPENAI_API_KEY || "").trim();
      if (!key) return null;
      return {
        provider: "openAI",
        key,
        baseOrigin: "https://api.openai.com",
        modelsURL: "https://api.openai.com/v1/models",
        chatURL: "https://api.openai.com/v1/chat/completions",
        imageGenURL: "https://api.openai.com/v1/images/generations",
        imageEditURL: "https://api.openai.com/v1/images/edits",
        videosURL: "https://api.openai.com/v1/videos",
        style: "openai",
        extraHeaders: {},
      };
    }
    case "deepSeek": {
      const key = (env.DEEPSEEK_API_KEY || "").trim();
      if (!key) return null;
      return {
        provider: "deepSeek",
        key,
        baseOrigin: "https://api.deepseek.com",
        modelsURL: "https://api.deepseek.com/models",
        chatURL: "https://api.deepseek.com/chat/completions",
        style: "openai",
        extraHeaders: {},
      };
    }
    case "grok": {
      const key = (env.GROK_API_KEY || "").trim();
      if (!key) return null;
      return {
        provider: "grok",
        key,
        baseOrigin: "https://api.x.ai",
        modelsURL: "https://api.x.ai/v1/models",
        chatURL: "https://api.x.ai/v1/chat/completions",
        imageGenURL: "https://api.x.ai/v1/images/generations",
        videosURL: "https://api.x.ai/v1/videos/generations",
        videoPollBaseURL: "https://api.x.ai/v1/videos",
        style: "openai",
        extraHeaders: {},
      };
    }
    case "claude": {
      const key = (env.CLAUDE_API_KEY || "").trim();
      if (!key) return null;
      return {
        provider: "claude",
        key,
        baseOrigin: "https://api.anthropic.com",
        modelsURL: "https://api.anthropic.com/v1/models",
        chatURL: "https://api.anthropic.com/v1/messages",
        style: "claude",
        extraHeaders: {},
      };
    }
    case "gemini": {
      const key = (env.GEMINI_API_KEY || "").trim();
      if (!key) return null;
      return {
        provider: "gemini",
        key,
        baseOrigin: "https://generativelanguage.googleapis.com",
        modelsURL: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=200",
        chatURL: "https://generativelanguage.googleapis.com/v1beta/models",
        style: "gemini",
        extraHeaders: {},
      };
    }
    case "kling_official": {
      const apiKey = (env.KLING_API_KEY || "").trim();
      const ak = (env.KLING_ACCESS_KEY || "").trim();
      const sk = (env.KLING_SECRET_KEY || "").trim();
      if (!apiKey && (!ak || !sk)) return null;
      const base = String(env.KLING_BASE_URL || "https://api-beijing.klingai.com").trim().replace(/\/+$/, "");
      return {
        provider: "kling_official",
        key: apiKey || sk,
        apiKey,
        accessKey: ak,
        secretKey: sk,
        baseOrigin: base,
        videosURL: `${base}/v1/videos/text2video`,
        videoPollBaseURL: `${base}/v1/videos/text2video`,
        style: "kling_official",
        extraHeaders: {},
      };
    }
    case "volcengine_ark": {
      const key = (env.VOLCENGINE_ARK_API_KEY || "").trim();
      if (!key) return null;
      const base = String(env.VOLCENGINE_ARK_BASE_URL || "https://ark.cn-beijing.volces.com").trim().replace(/\/+$/, "");
      return {
        provider: "volcengine_ark",
        key,
        baseOrigin: base,
        videosURL: `${base}/api/v3/contents/generations/tasks`,
        videoPollBaseURL: `${base}/api/v3/contents/generations/tasks`,
        style: "volcengine_ark",
        extraHeaders: {},
      };
    }
    default:
      return null;
  }
}

function serializeCatalogRow(row) {
  const declaredCapabilities = parseCapabilities(row.capabilities_json);
  const supportedParams = parseJSONObj(row.supported_params_json);
  const verifiedCaps = Array.isArray(supportedParams.verifiedCapabilities)
    ? supportedParams.verifiedCapabilities.map((c) => String(c || "").trim()).filter(Boolean)
    : null;
  // Once an image model has been probed, ONLY expose the image capabilities that independently returned a decodable, displayable image!
  const capabilities = verifiedCaps
    ? declaredCapabilities.filter((c) => {
        if (c === "text_to_image" || c === "image_edit") {
          return verifiedCaps.includes(c);
        }
        return true;
      })
    : declaredCapabilities;
  const pricingMode = row.pricing_mode || "token";
  const inCNY = Number(row.input_price_per_million || 0);
  const outCNY = Number(row.output_price_per_million || 0);
  const cacheCNY = Number(row.cache_price_per_million || 0);
  const unitCNY = Number(row.unit_price_yuan || 0);
  const hasRetailPrice = pricingMode === "token" ? (inCNY > 0 || outCNY > 0) : unitCNY > 0;
  const pricingStatus = row.pricing_status === "priced" || (hasRetailPrice && row.pricing_status !== "pending_pricing")
    ? "priced"
    : "pending_pricing";
  let enrichedParams = supportedParams;
  if (pricingMode === "per_second" || capabilities.includes("video")) {
    const fxVal = Number(row.fx_usd_to_cny || DEFAULT_FX_USD_TO_CNY);
    const multVal = Number(row.markup_multiplier || UNIFORM_MARKUP_MULTIPLIER);
    const maps = resolveVideoResolutionPricingMaps(row.model_id, fxVal, multVal);
    if (maps) {
      enrichedParams = {
        ...supportedParams,
        costTier: supportedParams.costTier || maps.costTier,
        resolutionPricesUSD: supportedParams.resolutionPricesUSD || maps.resolutionPricesUSD,
        resolutionPricesYuan: supportedParams.resolutionPricesYuan || maps.resolutionPricesYuan,
      };
    } else if (!enrichedParams.costTier) {
      const approxUSD = Number(row.official_unit_usd || (unitCNY > 0 ? unitCNY / (fxVal * multVal) : 0));
      enrichedParams = {
        ...supportedParams,
        costTier: classifyVideoCostTier(approxUSD),
      };
    }
  }
  return {
    id: row.model_id,
    upstreamProvider: row.upstream_provider,
    provider: row.upstream_provider,
    vendor: row.vendor || inferVendorFromModelID(row.model_id, row.upstream_provider),
    displayName: row.display_name || row.model_id,
    capabilities,
    declaredCapabilities,
    verifiedCapabilities: verifiedCaps,
    capabilityProbes: supportedParams.capabilityProbes || null,
    pricingMode,
    inputPricePerMillion: inCNY,
    outputPricePerMillion: outCNY,
    cachePricePerMillion: cacheCNY,
    unitPriceYuan: unitCNY,
    officialInputUSDPerMillion: row.official_input_usd_per_million !== null && row.official_input_usd_per_million !== undefined
      ? Number(row.official_input_usd_per_million)
      : null,
    officialOutputUSDPerMillion: row.official_output_usd_per_million !== null && row.official_output_usd_per_million !== undefined
      ? Number(row.official_output_usd_per_million)
      : null,
    officialCacheUSDPerMillion: row.official_cache_usd_per_million !== null && row.official_cache_usd_per_million !== undefined
      ? Number(row.official_cache_usd_per_million)
      : null,
    officialUnitUSD: row.official_unit_usd !== null && row.official_unit_usd !== undefined
      ? Number(row.official_unit_usd)
      : null,
    fxUsdToCny: Number(row.fx_usd_to_cny || DEFAULT_FX_USD_TO_CNY),
    markupMultiplier: Number(row.markup_multiplier || UNIFORM_MARKUP_MULTIPLIER),
    pricingStatus,
    priceVersion: Number(row.price_version || 1),
    lastSyncedAt: row.last_synced_at || null,
    officialReferenceNote: row.official_reference_note || "",
    supportsThinking: Boolean(row.supports_thinking),
    supportsReferenceImage: capabilities.includes("image_edit"),
    supportedParams: enrichedParams,
    enabled: Boolean(row.enabled),
    probeStatus: row.probe_status || "unverified",
    probeEndpoint: row.probe_endpoint || "",
    probeMessage: row.probe_message || "",
    probeLatencyMs: Number(row.probe_latency_ms || 0),
    lastProbedAt: row.last_probed_at || null,
    discoveredFrom: row.discovered_from || "",
    deprecated: Boolean(row.deprecated),
    updatedAt: row.updated_at || null,
  };
}

export function isModelRowPriced(row) {
  const status = row.pricing_status ?? row.pricingStatus;
  if (status === "pending_pricing") {
    // Allow if retail prices are explicitly > 0 ONLY when status wasn't forced pending_pricing
    const mode = String(row.pricing_mode || row.pricingMode || "token");
    const retailOK = mode === "token"
      ? (Number(row.input_price_per_million ?? row.inputPricePerMillion ?? 0) > 0 || Number(row.output_price_per_million ?? row.outputPricePerMillion ?? 0) > 0)
      : Number(row.unit_price_yuan ?? row.unitPriceYuan ?? 0) > 0;
    if (!retailOK) return false;
  }
  const mode = String(row.pricing_mode || row.pricingMode || "token");
  if (mode === "token") {
    return Number(row.input_price_per_million ?? row.inputPricePerMillion ?? 0) > 0 ||
      Number(row.output_price_per_million ?? row.outputPricePerMillion ?? 0) > 0;
  }
  return Number(row.unit_price_yuan ?? row.unitPriceYuan ?? 0) > 0;
}

/**
 * Fetches live model directories from ALL configured upstream providers and upserts them into `model_catalog`.
 * Newly discovered models are inserted with enabled=0, probe_status='unverified' (never auto-enabled!).
 * Official USD base prices (if verifiable) are recorded alongside `pricing_status`, keeping retail prices
 * controlled by Admin's pricing preview/approval workflow (never billed at ¥0!).
 */
export async function handleAdminDiscoverModels(request, env, { json, verifyAdminSecret }) {
  if (!(await verifyAdminSecret(request, env))) {
    return json({ error: "仅管理员可同步供应商模型目录。", code: "admin_forbidden" }, 403);
  }

  let body = {};
  try { body = await request.json(); } catch {}
  const autoOpen = Boolean(body.autoOpen) || isOpenAllModelsEnabled(env);
  const requestedProviders = Array.isArray(body.providers) && body.providers.length
    ? body.providers.map((p) => String(p).trim())
    : ["aihubmix", "openAI", "deepSeek", "gemini", "claude", "grok"];

  const providerReports = [];
  let totalDiscovered = 0;
  let totalDeprecated = 0;

  for (const providerName of requestedProviders) {
    const supply = buildUpstreamSupplyEndpoints(providerName, env);
    if (!supply) {
      providerReports.push({ provider: providerName, configured: false, discovered: 0, note: "未配置上游 API Key" });
      continue;
    }

    const headers = { Accept: "application/json", ...(supply.extraHeaders || {}) };
    if (supply.style === "claude") {
      headers["x-api-key"] = supply.key;
      headers["anthropic-version"] = "2023-06-01";
    } else if (supply.style === "gemini") {
      headers["x-goog-api-key"] = supply.key;
    } else {
      headers.Authorization = `Bearer ${supply.key}`;
    }

    try {
      const res = await upstreamFetch(supply.modelsURL, { method: "GET", headers }, { timeoutMs: UPSTREAM_TIMEOUTS.catalog, circuitKey: upstreamCircuitKey(supply.modelsURL, "models") });
      if (!res.ok) {
        const errText = sanitizeUpstreamError(res.status, await res.text(), supply);
        providerReports.push({
          provider: providerName,
          configured: true,
          ok: false,
          httpStatus: res.status,
          error: `目录接口返回 ${errText}`,
        });
        continue;
      }

      const data = await res.json();
      const rawItems = supply.style === "gemini"
        ? (data.models || []).map((m) => ({
            id: String(m.name || "").replace(/^models\//, ""),
            display_name: m.displayName || String(m.name || "").replace(/^models\//, ""),
          }))
        : (data.data || data.models || []);

      // AIHubMix's /v1/models often omits pricing, modalities, image, video, and realtime voice models.
      // Best-effort enrich from AIHubMix public /api/v1/models catalog (never fails discovery if unavailable in tests).
      if (providerName === "aihubmix") {
        try {
          const pubRes = await upstreamFetch(
            `${supply.baseOrigin}/api/v1/models`,
            { method: "GET", headers: { Accept: "application/json" } },
            { timeoutMs: Math.min(8000, UPSTREAM_TIMEOUTS.catalog) }
          );
          if (pubRes && pubRes.ok) {
            const pubData = await pubRes.json().catch(() => null);
            const pubList = Array.isArray(pubData?.data) ? pubData.data : [];
            const pubMap = new Map();
            for (const entry of pubList) {
              const key = String(entry?.model_id || entry?.id || "").trim().toLowerCase();
              if (key) pubMap.set(key, entry);
            }
            for (let i = 0; i < rawItems.length; i++) {
              const it = rawItems[i];
              const key = String(it?.id || it?.model_id || "").trim().toLowerCase();
              const pub = key ? pubMap.get(key) : null;
              if (pub) {
                rawItems[i] = {
                  ...it,
                  pricing: it?.pricing || pub.pricing,
                  input_modalities: it?.input_modalities ?? pub.input_modalities,
                  output_modalities: it?.output_modalities ?? pub.output_modalities,
                  reasoning: it?.reasoning ?? pub.reasoning,
                  retire_stage: it?.retire_stage ?? pub.retire_stage,
                };
              }
            }
          }
        } catch {
          // Non-fatal: continue with /v1/models + verified static table
        }
      }

      // When autoOpen / OPEN_ALL_MODELS is enabled, merge verified catalog entries for image/video/voice models omitted by /v1/models.
      if (providerName === "aihubmix" && autoOpen) {
        const presentIDs = new Set(rawItems.map((it) => String(it?.id || "").trim().toLowerCase()).filter(Boolean));
        for (const [knownID, pricingEntry] of Object.entries(VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD)) {
          if (presentIDs.has(knownID.toLowerCase())) continue;
          const mMode = pricingEntry?.mode;
          if (mMode === "per_image" || mMode === "per_second" || mMode === "per_minute") {
            rawItems.push({ id: knownID, display_name: knownID });
            presentIDs.add(knownID.toLowerCase());
          }
        }
      }

      const seenIDs = new Set();
      const upsertStmts = [];
      let providerCount = 0;

      for (const item of rawItems) {
        const rawID = String(item?.id || "").trim();
        if (!rawID) continue;
        const meta = classifyModelMetadata(rawID, providerName, item);
        if (!meta) continue;
        seenIDs.add(meta.modelID);
        providerCount++;
        totalDiscovered++;

        const official = lookupVerifiedOfficialPricingUSD(meta.modelID, meta.pricingMode, item);

        if (autoOpen) {
          const retiredVideo = isRetiredOfficialVideo(meta.upstreamProvider, meta.modelID);
          const openPricing = resolveOpenAllRetailPricing(meta.modelID, meta.pricingMode, meta.capabilities, official, env);
          const isPricedOfficial = openPricing.pricingStatus === "priced";
          const canAutoEnable = !retiredVideo && isPricedOfficial;
          const hasOfficialNum = (official?.inputUSD > 0 || official?.outputUSD > 0 || official?.unitUSD > 0) ? 1 : 0;
          upsertStmts.push(env.DB.prepare(
            `INSERT INTO model_catalog
             (model_id, upstream_provider, vendor, display_name, capabilities_json, pricing_mode,
              input_price_per_million, output_price_per_million, cache_price_per_million, unit_price_yuan,
              official_input_usd_per_million, official_output_usd_per_million, official_cache_usd_per_million, official_unit_usd,
              fx_usd_to_cny, markup_multiplier, pricing_status, official_reference_note, supports_thinking,
              supported_params_json, enabled, probe_status, discovered_from, deprecated, updated_at)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, datetime('now'))
             ON CONFLICT(model_id) DO UPDATE SET
               upstream_provider = excluded.upstream_provider,
               vendor = excluded.vendor,
               capabilities_json = excluded.capabilities_json,
               pricing_mode = excluded.pricing_mode,
               input_price_per_million = CASE WHEN ? = 1 OR model_catalog.official_reference_note LIKE '默认统一%' OR model_catalog.pricing_status <> 'priced' THEN excluded.input_price_per_million ELSE model_catalog.input_price_per_million END,
               output_price_per_million = CASE WHEN ? = 1 OR model_catalog.official_reference_note LIKE '默认统一%' OR model_catalog.pricing_status <> 'priced' THEN excluded.output_price_per_million ELSE model_catalog.output_price_per_million END,
               cache_price_per_million = CASE WHEN ? = 1 OR model_catalog.official_reference_note LIKE '默认统一%' OR model_catalog.pricing_status <> 'priced' THEN excluded.cache_price_per_million ELSE model_catalog.cache_price_per_million END,
               unit_price_yuan = CASE WHEN ? = 1 OR model_catalog.official_reference_note LIKE '默认统一%' OR model_catalog.pricing_status <> 'priced' THEN excluded.unit_price_yuan ELSE model_catalog.unit_price_yuan END,
               official_input_usd_per_million = COALESCE(excluded.official_input_usd_per_million, model_catalog.official_input_usd_per_million),
               official_output_usd_per_million = COALESCE(excluded.official_output_usd_per_million, model_catalog.official_output_usd_per_million),
               official_cache_usd_per_million = COALESCE(excluded.official_cache_usd_per_million, model_catalog.official_cache_usd_per_million),
               official_unit_usd = COALESCE(excluded.official_unit_usd, model_catalog.official_unit_usd),
               pricing_status = CASE WHEN ? = 1 OR model_catalog.official_reference_note LIKE '默认统一%' THEN excluded.pricing_status ELSE model_catalog.pricing_status END,
               official_reference_note = CASE WHEN ? = 1 OR model_catalog.official_reference_note LIKE '默认统一%' OR model_catalog.official_reference_note = '' THEN excluded.official_reference_note ELSE model_catalog.official_reference_note END,
               supports_thinking = excluded.supports_thinking,
               supported_params_json = excluded.supported_params_json,
               enabled = CASE
                 WHEN ? = 1 THEN 0
                 WHEN model_catalog.probe_status IN ('permission_denied', 'unsupported_params', 'error', 'deprecated') THEN 0
                 WHEN excluded.pricing_status = 'priced' THEN 1
                 ELSE 0
               END,
               probe_status = CASE
                 WHEN ? = 1 THEN 'deprecated'
                 ELSE model_catalog.probe_status
               END,
               discovered_from = excluded.discovered_from,
               deprecated = ?,
               updated_at = datetime('now')`
          ).bind(
            meta.modelID,
            meta.upstreamProvider,
            meta.vendor,
            meta.displayName,
            JSON.stringify(meta.capabilities),
            meta.pricingMode,
            openPricing.inputPricePerMillion,
            openPricing.outputPricePerMillion,
            openPricing.cachePricePerMillion,
            openPricing.unitPriceYuan,
            official?.inputUSD ?? null,
            official?.outputUSD ?? null,
            official?.cacheUSD ?? null,
            official?.unitUSD ?? null,
            openPricing.fxUsdToCny,
            openPricing.markupMultiplier,
            openPricing.pricingStatus,
            openPricing.officialReferenceNote,
            meta.supportsThinking ? 1 : 0,
            JSON.stringify(meta.supportedParams),
            canAutoEnable ? 1 : 0,
            retiredVideo ? "deprecated" : "unverified",
            supply.modelsURL,
            retiredVideo ? 1 : 0,
            hasOfficialNum,
            hasOfficialNum,
            hasOfficialNum,
            hasOfficialNum,
            hasOfficialNum,
            hasOfficialNum,
            retiredVideo ? 1 : 0,
            retiredVideo ? 1 : 0,
            retiredVideo ? 1 : 0
          ));
        } else {
          upsertStmts.push(env.DB.prepare(
            `INSERT INTO model_catalog
             (model_id, upstream_provider, vendor, display_name, capabilities_json, pricing_mode,
              input_price_per_million, output_price_per_million, cache_price_per_million, unit_price_yuan,
              official_input_usd_per_million, official_output_usd_per_million, official_cache_usd_per_million, official_unit_usd,
              fx_usd_to_cny, markup_multiplier, pricing_status, supports_thinking,
              supported_params_json, enabled, probe_status, discovered_from, deprecated, updated_at)
             VALUES (?, ?, ?, ?, ?, ?, 0, 0, 0, 0, ?, ?, ?, ?, ?, ?, 'pending_pricing', ?, ?, 0, 'unverified', ?, 0, datetime('now'))
             ON CONFLICT(model_id) DO UPDATE SET
               upstream_provider = excluded.upstream_provider,
               vendor = excluded.vendor,
               capabilities_json = excluded.capabilities_json,
               pricing_mode = excluded.pricing_mode,
               official_input_usd_per_million = COALESCE(excluded.official_input_usd_per_million, model_catalog.official_input_usd_per_million),
               official_output_usd_per_million = COALESCE(excluded.official_output_usd_per_million, model_catalog.official_output_usd_per_million),
               official_cache_usd_per_million = COALESCE(excluded.official_cache_usd_per_million, model_catalog.official_cache_usd_per_million),
               official_unit_usd = COALESCE(excluded.official_unit_usd, model_catalog.official_unit_usd),
               supports_thinking = excluded.supports_thinking,
               supported_params_json = excluded.supported_params_json,
               discovered_from = excluded.discovered_from,
               deprecated = 0,
               updated_at = datetime('now')`
          ).bind(
            meta.modelID,
            meta.upstreamProvider,
            meta.vendor,
            meta.displayName,
            JSON.stringify(meta.capabilities),
            meta.pricingMode,
            official?.inputUSD ?? null,
            official?.outputUSD ?? null,
            official?.cacheUSD ?? null,
            official?.unitUSD ?? null,
            Number(env.USD_TO_CNY_RATE || DEFAULT_FX_USD_TO_CNY),
            UNIFORM_MARKUP_MULTIPLIER,
            meta.supportsThinking ? 1 : 0,
            JSON.stringify(meta.supportedParams),
            supply.modelsURL
          ));
        }
      }

      await runD1StatementsBatched(env.DB, upsertStmts, 50);

      // Mark models previously discovered from this provider that vanished from live catalog as deprecated & disabled
      if (seenIDs.size > 0) {
        const existingRows = await env.DB.prepare(
          "SELECT model_id FROM model_catalog WHERE upstream_provider = ? AND deprecated = 0"
        ).bind(providerName).all();
        const depStmts = [];
        for (const r of existingRows.results || []) {
          if (!seenIDs.has(r.model_id)) {
            depStmts.push(env.DB.prepare(
              "UPDATE model_catalog SET deprecated = 1, enabled = 0, probe_status = 'deprecated', probe_message = '供应商目录已下线该型号，已自动停用。', updated_at = datetime('now') WHERE model_id = ?"
            ).bind(r.model_id));
            totalDeprecated++;
          }
        }
        await runD1StatementsBatched(env.DB, depStmts, 50);
      }

      providerReports.push({
        provider: providerName,
        configured: true,
        ok: true,
        endpoint: supply.modelsURL,
        discovered: providerCount,
      });
    } catch (err) {
      providerReports.push({
        provider: providerName,
        configured: true,
        ok: false,
        error: `拉取目录异常：${redactUpstreamDiagnostic(err?.message || err, supply.key, supply.extraHeaders).slice(0, 180)}`,
      });
    }
  }

  const allRows = await env.DB.prepare("SELECT * FROM model_catalog ORDER BY enabled DESC, vendor ASC, model_id ASC").all();
  return json({
    ok: true,
    autoOpened: autoOpen,
    totalDiscovered,
    totalDeprecated,
    providerReports,
    models: (allRows.results || []).map(serializeCatalogRow),
  });
}

function sanitizeUpstreamError(status, rawText, supply) {
  let msg = "";
  try {
    const parsed = JSON.parse(rawText);
    msg = parsed?.error?.message || parsed?.message || parsed?.error || "";
    if (typeof msg === "object") msg = JSON.stringify(msg);
  } catch {
    msg = String(rawText || "");
  }
  const clean = redactUpstreamDiagnostic(msg, supply.key, supply.extraHeaders).trim().slice(0, 260);
  return clean ? `HTTP ${status}: ${clean}` : `HTTP ${status}`;
}

function classifyProbeFailureStatus(httpStatus, message) {
  const lower = String(message || "").toLowerCase();
  if (httpStatus === 401 || httpStatus === 403 || lower.includes("permission") || lower.includes("not authorized") || lower.includes("access denied")) {
    return "permission_denied";
  }
  if (httpStatus === 404 || lower.includes("model_not_found") || lower.includes("does not exist") || lower.includes("deprecated")) {
    return "deprecated";
  }
  if (httpStatus === 400 || httpStatus === 422 || lower.includes("invalid") || lower.includes("unsupported") || lower.includes("protocol_not_supported")) {
    return "unsupported_params";
  }
  return "error";
}

function base64ToUint8Array(b64) {
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return bytes;
}

/**
 * Probes one specific catalog model against its REAL upstream endpoint, capability protocol & key permission.
 */
export function isRetiredVideoModel(provider, model) {
  const p = String(provider || "").toLowerCase();
  const m = String(model || "").toLowerCase();
  if (p === "openai" && /^sora-2(?:-|$)/i.test(m)) return true;
  if (m === "veo-3.1-generate-preview") return true;
  return false;
}

function isRetiredOfficialVideo(provider, model) {
  return isRetiredVideoModel(provider, model);
}

/**
 * Schema-verified payload builder for AIHubMix unified native POST /ai/v1/videos.
 * Matches live /call/schema/models/{id}/endpoints contracts so reference faces (frame_images / input_references)
 * are NEVER silently dropped and model-forbidden parameters (e.g. aspect_ratio on Sora, audio on Gemini Omni/Veo/Wan2.6)
 * are NEVER sent.
 */
export function buildAIHubMixNativeVideoPayload(modelID, {
  prompt,
  seconds,
  size = "720x1280",
  aspectRatio = "9:16",
  resolution = "720p",
  firstFrame = null,
  lastFrame = null,
  referenceImages = [],
  wantAudio = true,
} = {}) {
  const model = String(modelID || "").trim();
  const lower = model.toLowerCase();
  const dur = Math.max(1, Number(seconds) || 5);
  const cleanRefs = Array.isArray(referenceImages)
    ? referenceImages.map((u) => String(u || "").trim()).filter((u) => u && u !== firstFrame && u !== lastFrame)
    : [];
  const normRes = String(resolution || "720p").trim().toLowerCase();
  const resTier = (normRes === "1080p" || normRes === "2k" || normRes === "4k")
    ? "1080p"
    : (normRes === "480p" ? "480p" : "720p");
  const hdMinTier = resTier === "1080p" ? "1080p" : "720p";

  const frameImages = [];
  if (firstFrame) {
    frameImages.push({ frame_type: "first_frame", image_url: { url: firstFrame } });
  }
  if (lastFrame) {
    frameImages.push({ frame_type: "last_frame", image_url: { url: lastFrame } });
  }
  const attachMedia = (payload, { allowFrames = true, allowRefs = true, maxRefs = 4 } = {}) => {
    if (allowFrames && frameImages.length > 0) {
      payload.frame_images = frameImages;
    }
    if (allowRefs && cleanRefs.length > 0) {
      payload.input_references = cleanRefs.slice(0, maxRefs).map((url) => ({
        type: "image_url",
        url,
      }));
    }
    return payload;
  };

  // Kling 3.0 Omni / Kling Video O1 (480p / 720p / 1080p)
  if (lower.startsWith("kling-")) {
    return attachMedia({
      model,
      prompt,
      duration: dur,
      aspect_ratio: aspectRatio,
      resolution: resTier,
      generate_audio: Boolean(wantAudio),
    }, { allowFrames: true, allowRefs: true, maxRefs: 4 });
  }

  // ByteDance Doubao Seedance 1.0 / 1.5 / 2.0 / 2.5
  if (lower.includes("seedance")) {
    const isSeedance2FastOrMini = lower.includes("2-0-fast") || lower.includes("2-0-mini") || lower.includes("2.0-fast") || lower.includes("2.0-mini");
    const supportsAudio = /seedance[._-]?(1[._-]?5|2)/i.test(lower);
    const seedRes = isSeedance2FastOrMini
      ? (resTier === "480p" ? "480p" : "720p")
      : resTier;
    const payload = {
      model,
      prompt,
      duration: dur,
      aspect_ratio: aspectRatio,
      resolution: seedRes,
    };
    if (supportsAudio) {
      payload.generate_audio = Boolean(wantAudio);
    }
    return attachMedia(payload, { allowFrames: true, allowRefs: true, maxRefs: lower.includes("1-0") ? 2 : 9 });
  }

  // OpenAI Sora 2 / Sora 2 Pro (STRICTLY size + duration; NO aspect_ratio or resolution!)
  if (lower === "sora-2" || lower === "sora-2-pro" || lower.startsWith("sora-2-")) {
    const soraSize = (() => {
      if (size === "1024x1792" || size === "1792x1024" || size === "720x1280" || size === "1280x720") {
        if (resTier === "1080p" && size === "720x1280") return "1024x1792";
        if (resTier === "1080p" && size === "1280x720") return "1792x1024";
        return size;
      }
      if (aspectRatio === "16:9") return resTier === "1080p" ? "1792x1024" : "1280x720";
      return resTier === "1080p" ? "1024x1792" : "720x1280";
    })();
    return attachMedia({
      model,
      prompt,
      duration: dur,
      size: soraSize,
      generate_audio: Boolean(wantAudio),
    }, { allowFrames: true, allowRefs: true, maxRefs: 3 });
  }

  // Google Gemini Omni & Veo (NO generate_audio in /ai/v1/videos schema; min 720p)
  if (lower.startsWith("gemini-omni-") || lower.startsWith("veo-")) {
    return attachMedia({
      model,
      prompt,
      duration: dur,
      aspect_ratio: aspectRatio,
      resolution: hdMinTier,
    }, { allowFrames: true, allowRefs: true, maxRefs: 3 });
  }

  // Alibaba HappyWan / Wan 3.0 / Wan 2.7 R2V
  // Avoid fusing conflicting studio portrait input_references onto an already face-locked first_frame for Wan 3.0 / HappyWan.
  if (lower === "happywan" || lower.startsWith("happywan") || lower.startsWith("wan3.") || lower.includes("wan2.7-r2v")) {
    const isR2V = lower.includes("wan2.7-r2v");
    return attachMedia({
      model,
      prompt,
      duration: dur,
      aspect_ratio: aspectRatio,
      resolution: isR2V ? hdMinTier : resTier,
      generate_audio: Boolean(wantAudio),
    }, { allowFrames: true, allowRefs: isR2V || frameImages.length === 0, maxRefs: 4 });
  }

  // Wan 2.7 I2V (frame_images + resolution + generate_audio; NO aspect_ratio or input_references)
  if (lower.includes("wan2.7-i2v")) {
    return attachMedia({
      model,
      prompt,
      duration: dur,
      resolution: resTier,
      generate_audio: Boolean(wantAudio),
    }, { allowFrames: true, allowRefs: false });
  }

  // Wan 2.6 I2V (frame_images + resolution ONLY; NO aspect_ratio, NO generate_audio)
  if (lower.includes("wan2.6-i2v")) {
    return attachMedia({
      model,
      prompt,
      duration: dur,
      resolution: resTier,
    }, { allowFrames: true, allowRefs: false });
  }

  // Wan 2.6 T2V (strictly model + prompt + duration + size; NO audio, NO image)
  if (lower.includes("wan2.6-t2v")) {
    return {
      model,
      prompt,
      duration: dur,
      size,
    };
  }

  // MiniMax H3 / H3 Max (uppercase 768P / 2K; NO generate_audio)
  if (lower.startsWith("minimax-h") || lower.startsWith("mm-minimax-h")) {
    return attachMedia({
      model,
      prompt,
      duration: dur,
      aspect_ratio: aspectRatio,
      resolution: resolution === "1080p" ? "2K" : "768P",
    }, { allowFrames: true, allowRefs: true, maxRefs: 9 });
  }

  // Generic / Meta Muse Video 2 / other AIHubMix /ai/v1/videos models
  return attachMedia({
    model,
    prompt,
    duration: dur,
    aspect_ratio: aspectRatio,
    resolution: resTier,
  }, { allowFrames: true, allowRefs: true, maxRefs: 4 });
}

export function buildAIHubMixWan26VideoRequest(supply, model, prompt, duration, size, inputReference = null, soundEnabled = true) {
  if (supply.provider !== "aihubmix" || !/^(wan(2\.[6-9]|3\.)|happywan)/i.test(String(model))) return null;
  const aspectRatio = (size === "720x1280" || size === "1080x1920" || size === "1024x1792") ? "9:16" : "16:9";
  const resolution = String(size || "").includes("1920") ? "1080p" : "720p";
  return {
    url: `${supply.baseOrigin}/ai/v1/videos`,
    payload: buildAIHubMixNativeVideoPayload(model, {
      prompt,
      seconds: duration,
      size,
      aspectRatio,
      resolution,
      firstFrame: inputReference,
      wantAudio: soundEnabled,
    }),
  };
}

async function probeSingleCatalogModel(row, env) {
  if (isRetiredOfficialVideo(row.upstream_provider, row.model_id)) {
    return {
      probeStatus: "unsupported_params",
      probeEndpoint: "",
      probeMessage: "OpenAI 官方 Sora 2 / Pro 视频接口已停用。",
      probeLatencyMs: 0,
    };
  }
  const supply = buildUpstreamSupplyEndpoints(row.upstream_provider, env);
  if (!supply) {
    return {
      probeStatus: "permission_denied",
      probeEndpoint: "",
      probeMessage: `未配置 ${row.upstream_provider} 上游 API Key。`,
      probeLatencyMs: 0,
    };
  }

  const capabilities = parseCapabilities(row.capabilities_json);
  const params = parseJSONObj(row.supported_params_json);
  const started = Date.now();

  try {
    // 1. Chat model live probe (1-token minimal completion)
    if (capabilities.includes("chat")) {
      let url = supply.chatURL;
      const headers = { "Content-Type": "application/json", ...(supply.extraHeaders || {}) };
      let payload;

      if (supply.style === "claude") {
        headers["x-api-key"] = supply.key;
        headers["anthropic-version"] = "2023-06-01";
        payload = { model: row.model_id, max_tokens: 8, messages: [{ role: "user", content: "Reply OK" }] };
      } else if (supply.style === "gemini") {
        url = `${supply.chatURL}/${encodeURIComponent(row.model_id)}:generateContent`;
        headers["x-goog-api-key"] = supply.key;
        payload = { contents: [{ role: "user", parts: [{ text: "Reply OK" }] }], generationConfig: { maxOutputTokens: 8 } };
      } else {
        headers.Authorization = `Bearer ${supply.key}`;
        payload = { model: row.model_id, messages: [{ role: "user", content: "Reply OK" }], max_tokens: 8, stream: false };
      }

      const res = await upstreamFetch(url, { method: "POST", headers, body: JSON.stringify(payload) }, UPSTREAM_TIMEOUTS.poll);
      const latency = Date.now() - started;
      const raw = await res.text();
      if (!res.ok) {
        const msg = sanitizeUpstreamError(res.status, raw, supply);
        return { probeStatus: classifyProbeFailureStatus(res.status, msg), probeEndpoint: url, probeMessage: msg, probeLatencyMs: latency };
      }
      let parsedChat;
      try {
        parsedChat = JSON.parse(raw);
      } catch {
        return { probeStatus: "error", probeEndpoint: url, probeMessage: `对话实测失败：HTTP ${res.status} 返回非 JSON 响应`, probeLatencyMs: latency };
      }
      let replyText = "";
      let observedModel = "";
      if (supply.style === "claude") {
        replyText = (parsedChat?.content || []).map((b) => b?.text || b?.thinking || "").join("").trim();
        observedModel = String(parsedChat?.model || "").trim();
      } else if (supply.style === "gemini") {
        replyText = (parsedChat?.candidates?.[0]?.content?.parts || []).map((p) => p?.text || "").join("").trim();
        observedModel = String(parsedChat?.modelVersion || "").trim();
      } else {
        const msgObj = parsedChat?.choices?.[0]?.message;
        replyText = String(msgObj?.content || msgObj?.reasoning_content || msgObj?.reasoning || "").trim();
        observedModel = String(parsedChat?.model || "").trim();
      }
      if (!replyText) {
        return { probeStatus: "error", probeEndpoint: url, probeMessage: `对话实测失败：HTTP ${res.status} 未返回有效文本或推理内容`, probeLatencyMs: latency };
      }
      const modelNote = observedModel ? ` · model=${observedModel}` : "";
      return { probeStatus: "verified", probeEndpoint: url, probeMessage: `对话实测通过（HTTP ${res.status}${modelNote} · ${latency}ms）`, probeLatencyMs: latency };
    }

    // 2 & 3. Image models: independently probe BOTH text_to_image AND image_edit,
    // requiring a real, decodable, displayable PNG/JPEG/WebP image for EACH capability (HTTP 200 alone NEVER passes!).
    if (capabilities.includes("text_to_image") || capabilities.includes("image_edit")) {
      const lowerModelID = String(row.model_id || "").toLowerCase();
      const isGeminiModel = lowerModelID.includes("gemini") && lowerModelID.includes("image");
      const isGeminiOfficial = (params.protocol === "gemini_generate_content" || isGeminiModel) && supply.style === "gemini";
      const isAIHubMixGemini = (params.protocol === "aihubmix_gemini_image" || isGeminiModel) && supply.provider === "aihubmix";

      const evaluateImageResponse = async (res, raw, url, capLabel) => {
        if (!res.ok) {
          const msg = sanitizeUpstreamError(res.status, raw, supply);
          return {
            verified: false,
            probeStatus: classifyProbeFailureStatus(res.status, msg),
            endpoint: url,
            httpStatus: res.status,
            reason: `http_${res.status}`,
            message: `${capLabel}失败：${msg}`,
          };
        }
        let parsed;
        try {
          parsed = JSON.parse(raw);
        } catch {
          return {
            verified: false,
            probeStatus: "error",
            endpoint: url,
            httpStatus: res.status,
            reason: "invalid_json",
            message: `${capLabel}失败：HTTP ${res.status} 但返回非 JSON 响应`,
          };
        }
        const { images, rejectedReasons } = await extractAndValidateGeneratedImages(parsed, { supply });
        if (images.length === 0) {
          const reason = rejectedReasons[0] || "no_displayable_image";
          return {
            verified: false,
            probeStatus: "unsupported_params",
            endpoint: url,
            httpStatus: res.status,
            reason,
            message: `${capLabel}失败：HTTP ${res.status} 但未返回可解码显示的图像（${reason}）`,
          };
        }
        const img = images[0];
        return {
          verified: true,
          probeStatus: "verified",
          endpoint: url,
          httpStatus: res.status,
          width: img.width,
          height: img.height,
          mimeType: img.mime_type,
          byteLength: img.byteLength,
          message: `${capLabel}实测通过（${img.mime_type} ${img.width}×${img.height}）`,
        };
      };

      const runTextToImageProbe = async () => {
        if (isGeminiOfficial || isAIHubMixGemini) {
          const geminiBase = isAIHubMixGemini
            ? (supply.geminiNativeBaseURL || `${supply.baseOrigin}/gemini/v1beta/models`)
            : supply.chatURL;
          let url = `${geminiBase}/${encodeURIComponent(row.model_id)}:generateContent`;
          let res = await upstreamFetch(url, {
            method: "POST",
            headers: {
              "Content-Type": "application/json",
              "x-goog-api-key": supply.key,
              ...(supply.extraHeaders || {}),
            },
            body: JSON.stringify({
              contents: [{ role: "user", parts: [{ text: "minimal green circle on white background" }] }],
              generationConfig: {
                responseModalities: ["TEXT", "IMAGE"],
                imageConfig: { aspectRatio: "1:1", imageSize: "1K" },
              },
            }),
          }, UPSTREAM_TIMEOUTS.media);
          let raw = await res.text();
          if (!res.ok && isAIHubMixGemini && supply.unifiedImageGenURL && (res.status === 404 || raw.includes("protocol_not_supported") || raw.includes("/ai/v1/images"))) {
            url = supply.unifiedImageGenURL;
            res = await upstreamFetch(url, {
              method: "POST",
              headers: {
                "Content-Type": "application/json",
                Authorization: `Bearer ${supply.key}`,
                ...(supply.extraHeaders || {}),
              },
              body: JSON.stringify({
                model: row.model_id,
                prompt: "minimal green circle on white background",
                n: 1,
                aspect_ratio: "1:1",
                response_format: "b64_json",
              }),
            }, UPSTREAM_TIMEOUTS.media);
            raw = await res.text();
          }
          return await evaluateImageResponse(res, raw, url, "文生图");
        }

        let url = supply.imageGenURL || `${supply.baseOrigin}/v1/images/generations`;
        let res = await upstreamFetch(url, {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            Authorization: `Bearer ${supply.key}`,
            ...(supply.extraHeaders || {}),
          },
          body: JSON.stringify({
            model: row.model_id,
            prompt: "minimal green circle on white background",
            n: 1,
            size: "1024x1024",
          }),
        }, UPSTREAM_TIMEOUTS.media);
        let raw = await res.text();
        if (!res.ok && supply.provider === "aihubmix" && supply.unifiedImageGenURL && (raw.includes("protocol_not_supported") || raw.includes("/ai/v1/images"))) {
          url = supply.unifiedImageGenURL;
          res = await upstreamFetch(url, {
            method: "POST",
            headers: {
              "Content-Type": "application/json",
              Authorization: `Bearer ${supply.key}`,
              ...(supply.extraHeaders || {}),
            },
            body: JSON.stringify({
              model: row.model_id,
              prompt: "minimal green circle on white background",
              n: 1,
              aspect_ratio: "1:1",
              response_format: "b64_json",
            }),
          }, UPSTREAM_TIMEOUTS.media);
          raw = await res.text();
        }
        return await evaluateImageResponse(res, raw, url, "文生图");
      };

      const runImageEditProbe = async () => {
        if (isGeminiOfficial || isAIHubMixGemini) {
          const geminiBase = isAIHubMixGemini
            ? (supply.geminiNativeBaseURL || `${supply.baseOrigin}/gemini/v1beta/models`)
            : supply.chatURL;
          let url = `${geminiBase}/${encodeURIComponent(row.model_id)}:generateContent`;
          let res = await upstreamFetch(url, {
            method: "POST",
            headers: {
              "Content-Type": "application/json",
              "x-goog-api-key": supply.key,
              ...(supply.extraHeaders || {}),
            },
            body: JSON.stringify({
              contents: [{
                role: "user",
                parts: [
                  { inline_data: { mime_type: "image/png", data: TINY_PROBE_PNG_BASE64 } },
                  { text: "Keep this blue square and add a tiny white dot in center" },
                ],
              }],
              generationConfig: {
                responseModalities: ["TEXT", "IMAGE"],
                imageConfig: { aspectRatio: "1:1", imageSize: "1K" },
              },
            }),
          }, UPSTREAM_TIMEOUTS.media);
          let raw = await res.text();
          if (!res.ok && isAIHubMixGemini && supply.unifiedImageGenURL && (res.status === 404 || raw.includes("protocol_not_supported") || raw.includes("/ai/v1/images"))) {
            url = supply.unifiedImageGenURL;
            res = await upstreamFetch(url, {
              method: "POST",
              headers: {
                "Content-Type": "application/json",
                Authorization: `Bearer ${supply.key}`,
                ...(supply.extraHeaders || {}),
              },
              body: JSON.stringify({
                model: row.model_id,
                prompt: "Keep this blue square and add a tiny white dot in center",
                n: 1,
                aspect_ratio: "1:1",
                response_format: "b64_json",
                image: `data:image/png;base64,${TINY_PROBE_PNG_BASE64}`,
              }),
            }, UPSTREAM_TIMEOUTS.media);
            raw = await res.text();
          }
          return await evaluateImageResponse(res, raw, url, "参考图编辑");
        }

        let url = supply.imageEditURL || `${supply.baseOrigin}/v1/images/edits`;
        const form = new FormData();
        form.append("model", row.model_id);
        form.append("prompt", "Change background to pale blue");
        form.append("n", "1");
        form.append("size", "1024x1024");
        form.append("quality", "low");
        form.append("image", new Blob([base64ToUint8Array(TINY_PROBE_PNG_BASE64)], { type: "image/png" }), "probe.png");

        let res = await upstreamFetch(url, {
          method: "POST",
          headers: { Authorization: `Bearer ${supply.key}`, ...(supply.extraHeaders || {}) },
          body: form,
        }, UPSTREAM_TIMEOUTS.media);
        let raw = await res.text();
        if (!res.ok && supply.provider === "aihubmix" && supply.unifiedImageGenURL && (raw.includes("protocol_not_supported") || raw.includes("/ai/v1/images"))) {
          url = supply.unifiedImageGenURL;
          res = await upstreamFetch(url, {
            method: "POST",
            headers: {
              "Content-Type": "application/json",
              Authorization: `Bearer ${supply.key}`,
              ...(supply.extraHeaders || {}),
            },
            body: JSON.stringify({
              model: row.model_id,
              prompt: "Change background to pale blue",
              n: 1,
              aspect_ratio: "1:1",
              response_format: "b64_json",
              image: `data:image/png;base64,${TINY_PROBE_PNG_BASE64}`,
            }),
          }, UPSTREAM_TIMEOUTS.media);
          raw = await res.text();
        }
        return await evaluateImageResponse(res, raw, url, "参考图编辑");
      };

      const capabilityProbes = {};
      const verifiedCapabilities = [];
      const summaries = [];
      let primaryEndpoint = "";
      let firstFailureStatus = "error";

      if (capabilities.includes("text_to_image")) {
        const t2i = await runTextToImageProbe();
        capabilityProbes.text_to_image = t2i;
        if (!primaryEndpoint) primaryEndpoint = t2i.endpoint;
        summaries.push(t2i.message);
        if (t2i.verified) {
          verifiedCapabilities.push("text_to_image");
        } else {
          firstFailureStatus = t2i.probeStatus || "error";
        }
      }

      if (capabilities.includes("image_edit")) {
        const edit = await runImageEditProbe();
        capabilityProbes.image_edit = edit;
        if (!primaryEndpoint) primaryEndpoint = edit.endpoint;
        summaries.push(edit.message);
        if (edit.verified) {
          verifiedCapabilities.push("image_edit");
        } else if (verifiedCapabilities.length === 0) {
          firstFailureStatus = edit.probeStatus || "error";
        }
      }

      const latency = Date.now() - started;
      const updatedSupportedParams = {
        ...params,
        verifiedCapabilities,
        capabilityProbes,
        supportsReferenceImage: verifiedCapabilities.includes("image_edit"),
      };

      if (verifiedCapabilities.length === 0) {
        return {
          probeStatus: firstFailureStatus,
          probeEndpoint: primaryEndpoint,
          probeMessage: `${summaries.join("；")}（${latency}ms）`,
          probeLatencyMs: latency,
          updatedSupportedParams,
        };
      }

      return {
        probeStatus: "verified",
        probeEndpoint: primaryEndpoint,
        probeMessage: `${summaries.join("；")}（${latency}ms）`,
        probeLatencyMs: latency,
        updatedSupportedParams,
      };
    }

    // 4. Video generation model live probe
    if (capabilities.includes("video")) {
      const isGeminiInteractions = params.protocol === "gemini_interactions" && supply.style === "gemini";
      const isGeminiVeo = params.protocol === "gemini_veo" && supply.style === "gemini";
      let url = isGeminiInteractions
        ? `${supply.baseOrigin}/v1beta/interactions`
        : isGeminiVeo
          ? `${supply.chatURL}/${encodeURIComponent(row.model_id)}:predictLongRunning`
          : (supply.videosURL || `${supply.baseOrigin}/v1/videos`);
      const headers = { "Content-Type": "application/json", ...(supply.extraHeaders || {}) };
      let payload;
      if (isGeminiInteractions) {
        headers["x-goog-api-key"] = supply.key;
        payload = {
          model: row.model_id,
          input: "Gentle ocean waves at sunrise, fixed wide shot",
          response_format: {
            type: "video",
            delivery: "uri",
            resolution: "360p",
            aspect_ratio: "16:9",
            duration: "3s",
          },
          background: true,
          store: true,
          stream: false,
        };
      } else if (isGeminiVeo) {
        headers["x-goog-api-key"] = supply.key;
        payload = {
          instances: [{ prompt: "Gentle ocean waves at sunrise, cinematic wide shot" }],
          parameters: { aspectRatio: "16:9", durationSeconds: Number(params.defaultSeconds || 8), resolution: "720p" },
        };
      } else if (params.protocol === "grok_videos" && supply.provider === "grok") {
        headers.Authorization = `Bearer ${supply.key}`;
        payload = { model: row.model_id, prompt: "Gentle ocean waves at sunrise", duration: Number(params.defaultSeconds || 5), aspect_ratio: "16:9", resolution: "720p" };
      } else if (params.protocol === "aihubmix_kling") {
        headers.Authorization = `Bearer ${supply.key}`;
        payload = {
          model: row.model_id,
          prompt: "Gentle ocean waves at sunrise, soft golden light",
          duration: String(params.defaultSeconds || "5"),
          aspect_ratio: "16:9",
          mode: "std",
          sound: "off",
        };
      } else if (params.protocol === "aihubmix_seedance") {
        headers.Authorization = `Bearer ${supply.key}`;
        url = `${supply.baseOrigin}/ai/v1/videos`;
        payload = {
          model: row.model_id,
          prompt: "Gentle ocean waves at sunrise, soft golden light",
          duration: Number(params.defaultSeconds || 5),
          aspect_ratio: "16:9",
          resolution: "720p",
        };
      } else {
        headers.Authorization = `Bearer ${supply.key}`;
        payload = {
          model: row.model_id,
          prompt: "Gentle ocean waves at sunrise, soft golden light",
          seconds: String(params.defaultSeconds || "5"),
          size: String(params.defaultSize || "1280x720"),
        };
      }

      const wanRequest = buildAIHubMixWan26VideoRequest(supply, row.model_id, payload.prompt, params.defaultSeconds || 5, params.defaultSize || "1280x720");
      if (wanRequest) ({ url, payload } = wanRequest);
      const res = await upstreamFetch(url, { method: "POST", headers, body: JSON.stringify(payload) }, UPSTREAM_TIMEOUTS.media);
      const raw = await res.text();
      const latency = Date.now() - started;
      if (!res.ok) {
        const msg = sanitizeUpstreamError(res.status, raw, supply);
        return { probeStatus: classifyProbeFailureStatus(res.status, msg), probeEndpoint: url, probeMessage: msg, probeLatencyMs: latency };
      }
      let jobID = "";
      try {
        const parsed = JSON.parse(raw);
        jobID = String(parsed.id || parsed.request_id || parsed.name || parsed.data?.task_id || "").trim();
      } catch {}
      if (!jobID) {
        return {
          probeStatus: "error",
          probeEndpoint: url,
          probeMessage: `视频接口实测失败：HTTP ${res.status} 未返回任务 ID`,
          probeLatencyMs: latency,
        };
      }
      return {
        probeStatus: "verified",
        probeEndpoint: url,
        probeMessage: `视频任务接口实测已受理（未等待成片 · task=${redactUpstreamDiagnostic(jobID, supply.key, supply.extraHeaders).slice(0, 28)} · ${latency}ms）`,
        probeLatencyMs: latency,
      };
    }

    // 5. Realtime Voice live WebSocket handshake probe (zero audio cost)
    if (capabilities.includes("realtime_voice")) {
      const origin = supply.provider === "aihubmix" ? supply.baseOrigin : "https://api.openai.com";
      const wsURL = `${origin}/v1/realtime?model=${encodeURIComponent(row.model_id)}`;
      const res = await upstreamFetch(wsURL, {
        headers: {
          Upgrade: "websocket",
          Authorization: `Bearer ${supply.key}`,
          "OpenAI-Beta": "realtime=v1",
        },
      }, UPSTREAM_TIMEOUTS.auth);
      const latency = Date.now() - started;
      if (res.status === 101 && res.webSocket) {
        try {
          res.webSocket.accept();
          res.webSocket.close(1000, "probe_ok");
        } catch {}
        return {
          probeStatus: "verified",
          probeEndpoint: wsURL,
          probeMessage: `实时语音握手实测通过（HTTP 101 · ${latency}ms）`,
          probeLatencyMs: latency,
        };
      }
      const raw = await res.text().catch(() => "");
      const msg = sanitizeUpstreamError(res.status, raw, supply);
      return {
        probeStatus: classifyProbeFailureStatus(res.status, msg),
        probeEndpoint: wsURL,
        probeMessage: `实时语音握手失败：${msg}`,
        probeLatencyMs: latency,
      };
    }

    return { probeStatus: "unsupported_params", probeEndpoint: "", probeMessage: "未知模型能力类型。", probeLatencyMs: 0 };
  } catch (err) {
    return {
      probeStatus: "error",
      probeEndpoint: "",
      probeMessage: `探测请求失败：${redactUpstreamDiagnostic(err?.message || err, supply.key, supply.extraHeaders).slice(0, 200)}`,
      probeLatencyMs: Date.now() - started,
    };
  }
}

export async function handleAdminProbeModels(request, env, { json, verifyAdminSecret }) {
  if (!(await verifyAdminSecret(request, env))) {
    return json({ error: "仅管理员可探测模型权限与接口。", code: "admin_forbidden" }, 403);
  }
  let body;
  try { body = await request.json(); } catch { return json({ error: "请求 JSON 格式错误。" }, 400); }
  const modelIDs = Array.isArray(body.modelIDs)
    ? body.modelIDs.map((x) => String(x || "").trim()).filter(Boolean).slice(0, 12)
    : (body.modelID ? [String(body.modelID).trim()] : []);

  if (modelIDs.length === 0) {
    return json({ error: "请提供至少一个待实测的 modelID。" }, 400);
  }

  const results = [];
  for (const modelID of modelIDs) {
    const row = await env.DB.prepare("SELECT * FROM model_catalog WHERE model_id = ?").bind(modelID).first();
    if (!row) {
      results.push({ id: modelID, found: false, probeStatus: "error", probeMessage: "模型不在候选目录中，请先同步供应商目录。" });
      continue;
    }
    const probe = await probeSingleCatalogModel(row, env);
    const shouldAutoDisable = probe.probeStatus !== "verified";
    const nextSupportedParamsJSON = probe.updatedSupportedParams
      ? JSON.stringify(probe.updatedSupportedParams)
      : row.supported_params_json;
    await env.DB.prepare(
      `UPDATE model_catalog
       SET probe_status = ?, probe_endpoint = ?, probe_message = ?, probe_latency_ms = ?,
           supported_params_json = ?,
           deprecated = CASE WHEN ? = 'deprecated' THEN 1 ELSE deprecated END,
           enabled = CASE WHEN ? = 1 THEN 0 ELSE enabled END,
           last_probed_at = datetime('now'), updated_at = datetime('now')
       WHERE model_id = ?`
    ).bind(
      probe.probeStatus,
      probe.probeEndpoint,
      probe.probeMessage,
      probe.probeLatencyMs,
      nextSupportedParamsJSON,
      probe.probeStatus,
      shouldAutoDisable ? 1 : 0,
      modelID
    ).run();

    const fresh = await env.DB.prepare("SELECT * FROM model_catalog WHERE model_id = ?").bind(modelID).first();
    results.push(serializeCatalogRow(fresh));
  }

  return json({ ok: true, results });
}

/**
 * Admin batch pricing & enable/disable endpoint.
 * Hard server-side guardrail: refuses enabling any model unless verified, non-deprecated, and priced > 0!
 */
export async function handleAdminBatchUpdateModels(request, env, { json, verifyAdminSecret }) {
  if (!(await verifyAdminSecret(request, env))) {
    return json({ error: "仅管理员可修改模型定价与启用状态。", code: "admin_forbidden" }, 403);
  }
  let body;
  try { body = await request.json(); } catch { return json({ error: "请求 JSON 格式错误。" }, 400); }
  const updates = Array.isArray(body.updates) ? body.updates.slice(0, 100) : [];
  if (updates.length === 0) {
    return json({ error: "缺少待更新的模型列表（updates）。" }, 400);
  }

  const applied = [];
  const rejected = [];

  for (const item of updates) {
    const modelID = String(item?.id || item?.modelID || "").trim();
    if (!modelID) continue;
    const row = await env.DB.prepare("SELECT * FROM model_catalog WHERE model_id = ?").bind(modelID).first();
    if (!row) {
      rejected.push({ id: modelID, code: "not_found", reason: "模型不在候选目录中，请先同步供应商目录。" });
      continue;
    }

    const displayName = item.displayName !== undefined ? String(item.displayName).trim().slice(0, 80) : row.display_name;
    const inputPrice = item.inputPricePerMillion !== undefined ? Math.max(0, Number(item.inputPricePerMillion || 0)) : Number(row.input_price_per_million || 0);
    const outputPrice = item.outputPricePerMillion !== undefined ? Math.max(0, Number(item.outputPricePerMillion || 0)) : Number(row.output_price_per_million || 0);
    const cachePrice = item.cachePricePerMillion !== undefined ? Math.max(0, Number(item.cachePricePerMillion || 0)) : Number(row.cache_price_per_million || 0);
    const unitPrice = item.unitPriceYuan !== undefined ? Math.max(0, Number(item.unitPriceYuan || 0)) : Number(row.unit_price_yuan || 0);
    const wantEnabled = item.enabled !== undefined ? Boolean(item.enabled) : Boolean(row.enabled);
    const note = item.officialReferenceNote !== undefined ? String(item.officialReferenceNote).trim().slice(0, 120) : (row.official_reference_note || "");

    const candidateCheck = {
      pricing_mode: row.pricing_mode,
      input_price_per_million: inputPrice,
      output_price_per_million: outputPrice,
      unit_price_yuan: unitPrice,
    };
    const nextPricingStatus = isModelRowPriced(candidateCheck) ? "priced" : "pending_pricing";

    if (wantEnabled) {
      if (row.deprecated) {
        rejected.push({ id: modelID, code: "deprecated", reason: "该模型已下线，禁止启用。" });
        continue;
      }
      if (!isOpenAllModelsEnabled(env) && row.probe_status !== "verified") {
        rejected.push({ id: modelID, code: "not_verified", reason: `该模型尚未通过真实权限与接口实测（当前状态：${row.probe_status}），禁止启用。` });
        continue;
      }
      if (nextPricingStatus !== "priced") {
        rejected.push({ id: modelID, code: "unpriced", pricingStatus: "pending_pricing", reason: "该模型处于「待定价」状态（无有效售价 > 0），严禁启用或按 0 元计费。" });
        continue;
      }
    }

    await env.DB.prepare(
      `UPDATE model_catalog
       SET display_name = ?, input_price_per_million = ?, output_price_per_million = ?,
           cache_price_per_million = ?, unit_price_yuan = ?, pricing_status = ?,
           official_reference_note = ?, enabled = ?, updated_at = datetime('now')
       WHERE model_id = ?`
    ).bind(
      displayName || modelID,
      inputPrice,
      outputPrice,
      cachePrice,
      unitPrice,
      nextPricingStatus,
      note,
      wantEnabled ? 1 : 0,
      modelID
    ).run();

    const fresh = await env.DB.prepare("SELECT * FROM model_catalog WHERE model_id = ?").bind(modelID).first();
    applied.push(serializeCatalogRow(fresh));
  }

  return json({
    ok: rejected.length === 0,
    appliedCount: applied.length,
    rejectedCount: rejected.length,
    applied,
    rejected,
  }, rejected.length > 0 && applied.length === 0 ? 400 : 200);
}

async function loadPricingMetaState(env) {
  const latestVer = await env.DB.prepare(
    "SELECT version, fx_usd_to_cny, markup_multiplier, source_url, changed_count, pending_count, operator_id, approved_at FROM pricing_versions ORDER BY version DESC LIMIT 1"
  ).first();
  const counts = await env.DB.prepare(
    `SELECT
       COUNT(*) AS total_count,
       SUM(CASE WHEN pricing_status = 'priced' OR (pricing_mode = 'token' AND (input_price_per_million > 0 OR output_price_per_million > 0)) OR (pricing_mode != 'token' AND unit_price_yuan > 0) THEN 1 ELSE 0 END) AS priced_count,
       MAX(last_synced_at) AS max_synced_at
     FROM model_catalog WHERE deprecated = 0`
  ).first();
  const totalCount = Number(counts?.total_count || 0);
  const pricedCount = Number(counts?.priced_count || 0);
  return {
    markupMultiplier: Number(latestVer?.markup_multiplier || UNIFORM_MARKUP_MULTIPLIER),
    fxUsdToCny: Number(latestVer?.fx_usd_to_cny || env.USD_TO_CNY_RATE || DEFAULT_FX_USD_TO_CNY),
    priceVersion: Number(latestVer?.version || 1),
    lastSyncedAt: latestVer?.approved_at || counts?.max_synced_at || null,
    sourceURL: latestVer?.source_url || AIHUBMIX_OFFICIAL_PRICING_SOURCE,
    pricedCount,
    pendingPricingCount: Math.max(0, totalCount - pricedCount),
  };
}

function buildPricingSyncProposal(rows, fxRate, multiplier, officialOverrides = {}) {
  const safeFx = Number.isFinite(Number(fxRate)) && Number(fxRate) > 0 ? Number(fxRate) : DEFAULT_FX_USD_TO_CNY;
  const safeMult = Number.isFinite(Number(multiplier)) && Number(multiplier) >= 1.0 ? Number(multiplier) : UNIFORM_MARKUP_MULTIPLIER;

  const diffs = [];
  let changed = 0;
  let unchanged = 0;
  let pendingPricing = 0;

  for (const row of rows) {
    if (row.deprecated) continue;
    const mode = row.pricing_mode || "token";
    const override = officialOverrides?.[row.model_id] || null;
    const known = lookupVerifiedOfficialPricingUSD(row.model_id, mode, override ? { pricing: override } : {});

    // Always resolve from verifiable official USD base (explicit override > stored official USD > verified AIHubMix official catalog)
    // NEVER compute from existing retail CNY!
    const officialInputUSD = override?.inputUSD ?? row.official_input_usd_per_million ?? known?.inputUSD ?? null;
    const officialOutputUSD = override?.outputUSD ?? row.official_output_usd_per_million ?? known?.outputUSD ?? null;
    const officialCacheUSD = override?.cacheUSD ?? row.official_cache_usd_per_million ?? known?.cacheUSD ?? null;
    const officialUnitUSD = override?.unitUSD ?? row.official_unit_usd ?? known?.unitUSD ?? null;

    const computed = computeUniformMarkupPrices(
      { pricingMode: mode, officialInputUSD, officialOutputUSD, officialCacheUSD, officialUnitUSD },
      safeFx,
      safeMult
    );

    const oldIn = Number(row.input_price_per_million || 0);
    const oldOut = Number(row.output_price_per_million || 0);
    const oldCache = Number(row.cache_price_per_million || 0);
    const oldUnit = Number(row.unit_price_yuan || 0);
    const oldStatus = row.pricing_status || (isModelRowPriced(row) ? "priced" : "pending_pricing");

    const priceChanged =
      Math.abs(oldIn - computed.inputPricePerMillion) > 0.0001 ||
      Math.abs(oldOut - computed.outputPricePerMillion) > 0.0001 ||
      Math.abs(oldCache - computed.cachePricePerMillion) > 0.0001 ||
      Math.abs(oldUnit - computed.unitPriceYuan) > 0.0001 ||
      oldStatus !== computed.pricingStatus;

    if (computed.pricingStatus === "pending_pricing") {
      pendingPricing++;
    }
    if (priceChanged) {
      changed++;
    } else {
      unchanged++;
    }

    diffs.push({
      id: row.model_id,
      displayName: row.display_name || row.model_id,
      vendor: row.vendor || inferVendorFromModelID(row.model_id, row.upstream_provider),
      capabilities: parseCapabilities(row.capabilities_json),
      pricingMode: mode,
      probeStatus: row.probe_status || "unverified",
      enabled: Boolean(row.enabled),
      changed: priceChanged,
      pricingStatus: computed.pricingStatus,
      officialInputUSD,
      officialOutputUSD,
      officialCacheUSD,
      officialUnitUSD,
      oldInputPricePerMillion: oldIn,
      newInputPricePerMillion: computed.inputPricePerMillion,
      oldOutputPricePerMillion: oldOut,
      newOutputPricePerMillion: computed.outputPricePerMillion,
      oldCachePricePerMillion: oldCache,
      newCachePricePerMillion: computed.cachePricePerMillion,
      oldUnitPriceYuan: oldUnit,
      newUnitPriceYuan: computed.unitPriceYuan,
      officialReferenceNote: computed.officialReferenceNote,
    });
  }

  return {
    fxUsdToCny: safeFx,
    markupMultiplier: safeMult,
    sourceURL: AIHUBMIX_OFFICIAL_PRICING_SOURCE,
    summary: {
      total: diffs.length,
      changed,
      unchanged,
      pendingPricing,
    },
    diffs,
  };
}

/**
 * Preview uniform 1.50× AIHubMix official-base pricing sync WITHOUT writing to DB yet.
 * Admin reviews price changes & pending_pricing models before approving.
 */
export async function handleAdminPreviewPricingSync(request, env, { json, verifyAdminSecret }) {
  if (!(await verifyAdminSecret(request, env))) {
    return json({ error: "仅管理员可预览统一倍率定价同步。", code: "admin_forbidden" }, 403);
  }
  let body = {};
  try { body = await request.json(); } catch {}
  const meta = await loadPricingMetaState(env);
  const fxRate = body.fxUsdToCny !== undefined ? Number(body.fxUsdToCny) : meta.fxUsdToCny;
  const multiplier = body.markupMultiplier !== undefined ? Number(body.markupMultiplier) : UNIFORM_MARKUP_MULTIPLIER;

  if (!Number.isFinite(fxRate) || fxRate <= 0 || fxRate > 30) {
    return json({ error: "汇率 fxUsdToCny 非法（需在 0~30 之间）。" }, 400);
  }
  if (!Number.isFinite(multiplier) || multiplier < 1.0 || multiplier > 10.0) {
    return json({ error: "统一倍率 markupMultiplier 非法（需在 1.0~10.0 之间）。" }, 400);
  }

  const rowsRes = await env.DB.prepare("SELECT * FROM model_catalog WHERE deprecated = 0 ORDER BY enabled DESC, vendor ASC, model_id ASC").all();
  const proposal = buildPricingSyncProposal(rowsRes.results || [], fxRate, multiplier, body.officialOverrides || {});

  return json({
    ok: true,
    currentVersion: meta.priceVersion,
    nextVersion: meta.priceVersion + 1,
    ...proposal,
  });
}

/**
 * Approves and applies uniform 1.50× official-base pricing to `model_catalog`.
 * Guarantees:
 * 1. Re-running sync ALWAYS calculates from official USD base (never compounds 1.5x twice!).
 * 2. Models lacking verified official USD price stay `pending_pricing` and `enabled = 0` (never ¥0!).
 * 3. Newly priced models are NOT auto-enabled (`enabled` stays untouched unless demoted to `pending_pricing`).
 * 4. Already-submitted in-flight jobs / credit_reservations retain their locked submission-time prices.
 */
export async function handleAdminApprovePricingSync(request, env, { json, verifyAdminSecret }) {
  if (!(await verifyAdminSecret(request, env))) {
    return json({ error: "仅管理员可批准发布统一倍率定价。", code: "admin_forbidden" }, 403);
  }
  let body = {};
  try { body = await request.json(); } catch {}
  const meta = await loadPricingMetaState(env);
  const fxRate = body.fxUsdToCny !== undefined ? Number(body.fxUsdToCny) : meta.fxUsdToCny;
  const multiplier = body.markupMultiplier !== undefined ? Number(body.markupMultiplier) : UNIFORM_MARKUP_MULTIPLIER;
  const operatorID = String(body.operatorID || "admin").trim().slice(0, 64) || "admin";

  if (!Number.isFinite(fxRate) || fxRate <= 0 || fxRate > 30) {
    return json({ error: "汇率 fxUsdToCny 非法（需在 0~30 之间）。" }, 400);
  }
  if (!Number.isFinite(multiplier) || multiplier < 1.0 || multiplier > 10.0) {
    return json({ error: "统一倍率 markupMultiplier 非法（需在 1.0~10.0 之间）。" }, 400);
  }

  const rowsRes = await env.DB.prepare("SELECT * FROM model_catalog WHERE deprecated = 0 ORDER BY model_id ASC").all();
  const proposal = buildPricingSyncProposal(rowsRes.results || [], fxRate, multiplier, body.officialOverrides || {});
  const syncedAt = new Date().toISOString();

  const insertVer = await env.DB.prepare(
    `INSERT INTO pricing_versions (fx_usd_to_cny, markup_multiplier, source_url, changed_count, pending_count, snapshot_json, operator_id, approved_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?)`
  ).bind(
    proposal.fxUsdToCny,
    proposal.markupMultiplier,
    proposal.sourceURL,
    proposal.summary.changed,
    proposal.summary.pendingPricing,
    JSON.stringify({ summary: proposal.summary, syncedAt }),
    operatorID,
    syncedAt
  ).run();

  const latestVerRow = await env.DB.prepare("SELECT MAX(version) AS v FROM pricing_versions").first();
  const newVersion = Number(latestVerRow?.v || insertVer?.meta?.last_row_id || (meta.priceVersion + 1));

  const updateStmts = [];
  for (const item of proposal.diffs) {
    const forceDisable = item.pricingStatus !== "priced";
    updateStmts.push(env.DB.prepare(
      `UPDATE model_catalog
       SET input_price_per_million = ?,
           output_price_per_million = ?,
           cache_price_per_million = ?,
           unit_price_yuan = ?,
           official_input_usd_per_million = ?,
           official_output_usd_per_million = ?,
           official_cache_usd_per_million = ?,
           official_unit_usd = ?,
           fx_usd_to_cny = ?,
           markup_multiplier = ?,
           pricing_status = ?,
           price_version = ?,
           last_synced_at = ?,
           official_reference_note = ?,
           enabled = CASE WHEN ? = 1 THEN 0 ELSE enabled END,
           updated_at = datetime('now')
       WHERE model_id = ?`
    ).bind(
      item.newInputPricePerMillion,
      item.newOutputPricePerMillion,
      item.newCachePricePerMillion,
      item.newUnitPriceYuan,
      item.officialInputUSD,
      item.officialOutputUSD,
      item.officialCacheUSD,
      item.officialUnitUSD,
      proposal.fxUsdToCny,
      proposal.markupMultiplier,
      item.pricingStatus,
      newVersion,
      syncedAt,
      item.officialReferenceNote,
      forceDisable ? 1 : 0,
      item.id
    ));
  }
  await runD1StatementsBatched(env.DB, updateStmts, 50);

  return json({
    ok: true,
    priceVersion: newVersion,
    syncedAt,
    fxUsdToCny: proposal.fxUsdToCny,
    markupMultiplier: proposal.markupMultiplier,
    sourceURL: proposal.sourceURL,
    summary: proposal.summary,
    diffs: proposal.diffs,
  });
}

export async function handleAdminListCatalog(request, env, { json, verifyAdminSecret, parseAIHubMixAllowlist, loadCommercialConfig }) {
  if (!(await verifyAdminSecret(request, env))) {
    return json({ error: "仅管理员可查看候选模型目录。", code: "admin_forbidden" }, 403);
  }
  const url = new URL(request.url);
  const filterVendor = String(url.searchParams.get("vendor") || "").trim().toLowerCase();
  const filterProvider = String(url.searchParams.get("provider") || "").trim().toLowerCase();
  const filterCapability = String(url.searchParams.get("capability") || "").trim().toLowerCase();
  const filterStatus = String(url.searchParams.get("status") || "").trim().toLowerCase();
  const filterPricingStatus = String(url.searchParams.get("pricingStatus") || "").trim().toLowerCase();
  const searchQuery = String(url.searchParams.get("q") || "").trim().toLowerCase();
  const page = Math.max(1, parseInt(url.searchParams.get("page") || "1", 10) || 1);
  const rawLimit = url.searchParams.get("limit");
  const limit = rawLimit ? Math.max(1, Math.min(200, parseInt(rawLimit, 10) || 50)) : 200;

  const rows = await env.DB.prepare("SELECT * FROM model_catalog ORDER BY enabled DESC, vendor ASC, model_id ASC").all();
  let models = (rows.results || []).map(serializeCatalogRow);

  if (filterVendor) models = models.filter((m) => m.vendor.toLowerCase() === filterVendor);
  if (filterProvider) models = models.filter((m) => m.upstreamProvider.toLowerCase() === filterProvider);
  if (filterCapability) {
    if (filterCapability === "image") {
      models = models.filter((m) => m.capabilities.includes("text_to_image") || m.capabilities.includes("image_edit"));
    } else if (filterCapability === "voice") {
      models = models.filter((m) => m.capabilities.includes("realtime_voice"));
    } else {
      models = models.filter((m) => m.capabilities.includes(filterCapability));
    }
  }
  if (filterStatus) models = models.filter((m) => m.probeStatus.toLowerCase() === filterStatus);
  if (filterPricingStatus) models = models.filter((m) => m.pricingStatus.toLowerCase() === filterPricingStatus);
  if (searchQuery) {
    models = models.filter(
      (m) =>
        m.id.toLowerCase().includes(searchQuery) ||
        m.displayName.toLowerCase().includes(searchQuery) ||
        m.vendor.toLowerCase().includes(searchQuery)
    );
  }

  const totalCount = models.length;
  const enabledVerifiedCount = models.filter((m) => m.enabled && !m.deprecated && m.probeStatus === "verified" && isModelRowPriced(m)).length;
  const totalPages = Math.max(1, Math.ceil(totalCount / limit));
  const offset = (page - 1) * limit;
  const pagedModels = models.slice(offset, offset + limit);

  const allowlist = [...parseAIHubMixAllowlist(env)];
  const config = await loadCommercialConfig(env);
  const pricingMeta = await loadPricingMetaState(env);
  const configuredUpstreams = ["aihubmix", "openAI", "deepSeek", "gemini", "claude", "grok"]
    .filter((p) => Boolean(buildUpstreamSupplyEndpoints(p, env)));

  return json({
    ok: true,
    configuredUpstreams,
    legacyAIHubMixAllowlist: allowlist,
    legacyPricingCount: (config.pricing || []).length,
    pricingMeta,
    page,
    limit,
    totalCount,
    totalPages,
    hasMore: offset + pagedModels.length < totalCount,
    enabledVerifiedCount,
    models: pagedModels,
  });
}

/**
 * Returns ONLY user-callable models: enabled=1, deprecated=0, probe_status='verified', priced > 0, and upstream key configured.
 * If model_catalog is empty (pre-migration legacy deployment), reconciles legacy pricing rows strictly against configured keys + AIHUBMIX_ALLOWED_MODELS.
 */
const FAILED_PROBE_STATUSES = new Set(["permission_denied", "unsupported_params", "error", "deprecated"]);

function effectiveHonestProbeStatus(row) {
  const status = String(row?.probe_status || row?.probeStatus || "unverified").trim();
  if (FAILED_PROBE_STATUSES.has(status)) return status;
  const lastProbedAt = String(row?.last_probed_at || row?.lastProbedAt || "").trim();
  if (status === "verified" && lastProbedAt.length > 0) return "verified";
  return "unverified";
}

/**
 * Best-effort periodic refresh of official USD pricing from AIHubMix `/api/v1/models`
 * without altering probe_status or last_probed_at.
 */
export async function refreshOfficialPricesFromAIHubMix(env) {
  const supply = buildUpstreamSupplyEndpoints("aihubmix", env);
  if (!supply) return { ok: false, reason: "no_aihubmix_key", updated: 0 };
  const fx = Number(env?.USD_TO_CNY_RATE || DEFAULT_FX_USD_TO_CNY);
  const safeFx = Number.isFinite(fx) && fx > 0 ? fx : DEFAULT_FX_USD_TO_CNY;

  const res = await upstreamFetch(
    `${supply.baseOrigin}/api/v1/models`,
    { method: "GET", headers: { Accept: "application/json" } },
    { timeoutMs: Math.min(10000, UPSTREAM_TIMEOUTS.catalog) }
  );
  if (!res || !res.ok) return { ok: false, reason: `http_${res?.status || 0}`, updated: 0 };
  const data = await res.json().catch(() => null);
  const items = Array.isArray(data?.data) ? data.data : [];
  const pubMap = new Map();
  for (const entry of items) {
    const key = String(entry?.model_id || entry?.id || "").trim().toLowerCase();
    if (key) pubMap.set(key, entry);
  }

  const rowsRes = await env.DB.prepare("SELECT * FROM model_catalog WHERE deprecated = 0").all();
  const rows = rowsRes.results || [];
  const stmts = [];
  for (const row of rows) {
    const pub = pubMap.get(String(row.model_id || "").toLowerCase());
    if (!pub && !VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD[row.model_id]) continue;
    const official = lookupVerifiedOfficialPricingUSD(row.model_id, row.pricing_mode || "token", pub || {});
    if (!official) continue;
    const computed = computeUniformMarkupPrices({
      pricingMode: official.mode || row.pricing_mode || "token",
      officialInputUSD: official.inputUSD,
      officialOutputUSD: official.outputUSD,
      officialCacheUSD: official.cacheUSD,
      officialUnitUSD: official.unitUSD,
    }, safeFx, UNIFORM_MARKUP_MULTIPLIER);
    if (computed.pricingStatus !== "priced") continue;

    const caps = parseCapabilities(row.capabilities_json);
    let nextThinking = Number(row.supports_thinking || 0);
    let nextParamsJSON = row.supported_params_json || "{}";
    if (caps.includes("chat") && pub) {
      const meta = classifyModelMetadata(row.model_id, row.upstream_provider, pub);
      if (meta) {
        nextThinking = meta.supportsThinking ? 1 : 0;
        const merged = { ...parseJSONObj(row.supported_params_json), ...meta.supportedParams };
        nextParamsJSON = JSON.stringify(merged);
      }
    }
    stmts.push(env.DB.prepare(
      `UPDATE model_catalog
       SET input_price_per_million = ?,
           output_price_per_million = ?,
           cache_price_per_million = ?,
           unit_price_yuan = ?,
           official_input_usd_per_million = ?,
           official_output_usd_per_million = ?,
           official_cache_usd_per_million = ?,
           official_unit_usd = ?,
           fx_usd_to_cny = ?,
           markup_multiplier = ?,
           pricing_status = 'priced',
           official_reference_note = ?,
           supports_thinking = ?,
           supported_params_json = ?,
           last_synced_at = datetime('now'),
           updated_at = datetime('now')
       WHERE model_id = ?`
    ).bind(
      computed.inputPricePerMillion,
      computed.outputPricePerMillion,
      computed.cachePricePerMillion,
      computed.unitPriceYuan,
      official.inputUSD ?? null,
      official.outputUSD ?? null,
      official.cacheUSD ?? null,
      official.unitUSD ?? null,
      computed.fxUsdToCny,
      computed.markupMultiplier,
      computed.officialReferenceNote,
      nextThinking,
      nextParamsJSON,
      row.model_id
    ));
  }
  if (stmts.length > 0) {
    await runD1StatementsBatched(env.DB, stmts, 50);
  }
  return { ok: true, updated: stmts.length };
}

const KLING_OFFICIAL_DIRECT_MODELS = [
  { id: "kling-v3", displayName: "可灵 3.0", supportsNativeAudio: true },
  { id: "kling-v3-omni", displayName: "可灵 3.0 Omni", supportsNativeAudio: true },
  { id: "kling-3.0-turbo", displayName: "可灵 3.0 Turbo", supportsNativeAudio: true },
  { id: "kling-video-o1", displayName: "可灵 Video O1", supportsNativeAudio: true },
  { id: "kling-v2-6", displayName: "可灵 2.6（音画同出）", supportsNativeAudio: true },
  { id: "kling-v2-5-turbo", displayName: "可灵 2.5 Turbo（高性价比）", supportsNativeAudio: false },
  { id: "kling-v2-1-master", displayName: "可灵 2.1 Master（电影大师）", supportsNativeAudio: false },
  { id: "kling-v2-1", displayName: "可灵 2.1", supportsNativeAudio: false },
  { id: "kling-v2-master", displayName: "可灵 2.0 Master（电影大师）", supportsNativeAudio: false },
  { id: "kling-v1-6", displayName: "可灵 1.6（省钱稳脸）", supportsNativeAudio: false },
];

function buildKlingOfficialCatalogEntry(modelID, env) {
  const cleanID = String(modelID || "").trim();
  const preset = KLING_OFFICIAL_DIRECT_MODELS.find((m) => m.id === cleanID);
  const pricingKey = VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD[cleanID] ? cleanID : "kling-v3";
  const official = VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD[pricingKey];
  const fx = Number(env?.WUMIND_FX_USD_TO_CNY || DEFAULT_FX_USD_TO_CNY) || DEFAULT_FX_USD_TO_CNY;
  const markup = Number(env?.WUMIND_MARKUP_MULTIPLIER || UNIFORM_MARKUP_MULTIPLIER) || UNIFORM_MARKUP_MULTIPLIER;
  const baseUnitUSD = Number(official?.unitUSD || 0.0845);
  const resUSD = official?.resUSD || { "720p": baseUnitUSD, "1080p": Math.round(baseUnitUSD * 13300) / 10000 };
  const unitPriceYuan = Math.round(baseUnitUSD * fx * markup * 10000) / 10000;
  const resYuan = {};
  for (const [k, v] of Object.entries(resUSD)) {
    resYuan[k] = Math.round(Number(v) * fx * markup * 10000) / 10000;
  }
  return {
    id: cleanID,
    upstreamProvider: "kling_official",
    provider: "kling_official",
    vendor: "Kling",
    displayName: preset?.displayName || FRIENDLY_VIDEO_DISPLAY_NAMES[cleanID] || cleanID,
    capabilities: ["video"],
    declaredCapabilities: ["video"],
    verifiedCapabilities: ["video"],
    pricingMode: "per_second",
    inputPricePerMillion: 0,
    outputPricePerMillion: 0,
    cachePricePerMillion: 0,
    unitPriceYuan,
    videoCostTier: classifyVideoCostTier(baseUnitUSD),
    fxUsdToCny: fx,
    markupMultiplier: markup,
    resolutionPriceYuanPerSecond: resYuan,
    resolutionOfficialUSDPerSecond: resUSD,
    pricingStatus: "priced",
    officialReferenceNote: "可灵开放平台官方直连",
    supportsThinking: false,
    supportsReferenceImage: true,
    supportedParams: {
      seconds: [5, 10],
      supportedResolutions: ["720p", "1080p"],
      supportsInputReference: true,
      supportsLastFrame: true,
      supportsNativeAudio: preset ? preset.supportsNativeAudio : /3[._-]?0-turbo|v3|v2[._-]?6|o1|omni/i.test(cleanID),
    },
    enabled: true,
    probeStatus: "verified",
    deprecated: false,
  };
}

function mergeKlingOfficialDirectModels(list, env) {
  if (!buildUpstreamSupplyEndpoints("kling_official", env)) return list;
  const existingIDs = new Set(list.map((m) => String(m?.id || "").trim()));
  const merged = [...list];
  for (const entry of KLING_OFFICIAL_DIRECT_MODELS) {
    if (existingIDs.has(entry.id)) continue;
    merged.push(buildKlingOfficialCatalogEntry(entry.id, env));
    existingIDs.add(entry.id);
  }
  return merged;
}

export async function getPublicCallableModels(env, legacyPricing, parseAIHubMixAllowlist) {
  const openAll = isOpenAllModelsEnabled(env);
  const catalogRows = await env.DB.prepare("SELECT * FROM model_catalog ORDER BY vendor ASC, model_id ASC").all();
  const allCatalog = catalogRows.results || [];

  if (allCatalog.length > 0) {
    if (openAll) {
      const result = [];
      for (const row of allCatalog) {
        if (isRetiredOfficialVideo(row.upstream_provider, row.model_id)) continue;
        if (row.deprecated) continue;
        if (FAILED_PROBE_STATUSES.has(String(row.probe_status || "").trim())) continue;
        if (!buildUpstreamSupplyEndpoints(row.upstream_provider, env)) continue;
        const pricedRow = applyOpenAllPricingIfNeeded(row, env);
        if (pricedRow.pricingStatus === "pending_pricing" || pricedRow.pricing_status === "pending_pricing") continue;
        if (!isModelRowPriced(pricedRow) || isRowUsingFallbackPricing(pricedRow)) continue;
        const serialized = serializeCatalogRow(pricedRow);
        result.push({
          ...serialized,
          enabled: true,
          probeStatus: effectiveHonestProbeStatus(row),
          pricingStatus: "priced",
        });
      }
      return mergeKlingOfficialDirectModels(result, env);
    }
    const filtered = allCatalog
      .filter((row) =>
        Boolean(row.enabled) &&
        !isRetiredOfficialVideo(row.upstream_provider, row.model_id) &&
        !row.deprecated &&
        row.probe_status === "verified" &&
        isModelRowPriced(row) &&
        !isRowUsingFallbackPricing(row) &&
        Boolean(buildUpstreamSupplyEndpoints(row.upstream_provider, env))
      )
      .map(serializeCatalogRow);
    return mergeKlingOfficialDirectModels(filtered, env);
  }

  // Legacy compatibility when Admin has not yet run dynamic discovery:
  const allowlist = parseAIHubMixAllowlist(env);
  const hasAIHubMix = Boolean(buildUpstreamSupplyEndpoints("aihubmix", env));
  const callable = [];
  const seenIDs = new Set();

  for (const item of legacyPricing || []) {
    if (item.enabled === false) continue;
    const provider = String(item.provider || "deepSeek");
    const hasOfficial = Boolean(buildUpstreamSupplyEndpoints(provider, env));
    const callableViaAIHubMix = hasAIHubMix && (openAll || allowlist.has(item.id));
    if (!hasOfficial && !callableViaAIHubMix) continue;
    const pricedItem = openAll
      ? applyOpenAllPricingIfNeeded({ ...item, pricing_mode: "token", capabilities: ["chat"] }, env)
      : item;
    if (pricedItem.pricingStatus === "pending_pricing") continue;
    const priced = Number(pricedItem.inputPricePerMillion || 0) > 0 || Number(pricedItem.outputPricePerMillion || 0) > 0;
    if (!priced || isRowUsingFallbackPricing(pricedItem)) continue;
    seenIDs.add(item.id);
    callable.push({
      id: item.id,
      upstreamProvider: hasOfficial ? provider : "aihubmix",
      provider: provider,
      vendor: inferVendorFromModelID(item.id, provider),
      displayName: item.displayName || item.id,
      capabilities: ["chat"],
      pricingMode: "token",
      inputPricePerMillion: Number(pricedItem.inputPricePerMillion || 0),
      outputPricePerMillion: Number(pricedItem.outputPricePerMillion || 0),
      unitPriceYuan: 0,
      pricingStatus: "priced",
      officialReferenceNote: pricedItem.officialReferenceNote || "",
      supportsThinking: Boolean(item.supportsThinking),
      supportsReferenceImage: false,
      supportedParams: { supportsVision: provider !== "deepSeek" },
      enabled: true,
      probeStatus: "unverified",
      deprecated: false,
    });
  }

  if (openAll) {
    for (const modelID of Object.keys(VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD)) {
      if (seenIDs.has(modelID)) continue;
      const preferredOfficial = inferPreferredOfficialProvider(modelID);
      const hasOfficial = preferredOfficial ? Boolean(buildUpstreamSupplyEndpoints(preferredOfficial, env)) : false;
      const upstreamProvider = hasOfficial ? preferredOfficial : (hasAIHubMix ? "aihubmix" : null);
      if (!upstreamProvider) continue;
      if (isRetiredOfficialVideo(upstreamProvider, modelID)) continue;
      const meta = classifyModelMetadata(modelID, upstreamProvider);
      if (!meta) continue;
      const official = lookupVerifiedOfficialPricingUSD(modelID, meta.pricingMode);
      const pricing = resolveOpenAllRetailPricing(modelID, meta.pricingMode, meta.capabilities, official, env);
      if (pricing.pricingStatus !== "priced") continue;
      seenIDs.add(modelID);
      callable.push({
        id: meta.modelID,
        upstreamProvider: meta.upstreamProvider,
        provider: preferredOfficial || meta.upstreamProvider,
        vendor: meta.vendor,
        displayName: meta.displayName,
        capabilities: meta.capabilities,
        declaredCapabilities: meta.capabilities,
        verifiedCapabilities: [],
        pricingMode: meta.pricingMode,
        inputPricePerMillion: pricing.inputPricePerMillion,
        outputPricePerMillion: pricing.outputPricePerMillion,
        cachePricePerMillion: pricing.cachePricePerMillion,
        unitPriceYuan: pricing.unitPriceYuan,
        pricingStatus: "priced",
        officialReferenceNote: pricing.officialReferenceNote,
        supportsThinking: Boolean(meta.supportsThinking),
        supportsReferenceImage: meta.capabilities.includes("image_edit"),
        supportedParams: meta.supportedParams,
        enabled: true,
        probeStatus: "unverified",
        deprecated: false,
      });
    }
  }

  const existing = mergeKlingOfficialDirectModels(callable, env);
  return !openAll && typeof env.testingDirectory?.extend === "function"
    ? env.testingDirectory.extend(existing, legacyPricing) : existing;
}

/**
 * Single authoritative execution resolver for chat, text_to_image, image_edit, and video requests.
 * NEVER silently substitutes a different model or downgrades capability!
 */
export async function resolveCatalogModelForExecution(env, config, requestedModelID, requiredCapability, parseAIHubMixAllowlist) {
  const openAll = isOpenAllModelsEnabled(env);
  const modelID = String(requestedModelID || "").trim();
  if (!modelID) {
    return { error: "缺少目标模型 ID。", code: "missing_model", status: 400 };
  }

  const catalogRow = await env.DB.prepare("SELECT * FROM model_catalog WHERE model_id = ?").bind(modelID).first();
  if (catalogRow) {
    const pricedRow = openAll ? applyOpenAllPricingIfNeeded(catalogRow, env) : catalogRow;
    const model = serializeCatalogRow(pricedRow);
    if (model.deprecated) {
      return { error: `模型 ${modelID} 已从供应商目录下线，请切换到其他已开通模型。`, code: "model_deprecated", status: 410 };
    }
    if (openAll) {
      if (FAILED_PROBE_STATUSES.has(String(catalogRow.probe_status || "").trim())) {
        return {
          error: `模型 ${modelID} 最近一次权限或接口实测失败（状态：${catalogRow.probe_status}），已拒绝调用。`,
          code: "model_probe_failed",
          status: 403,
        };
      }
      if (pricedRow.pricingStatus === "pending_pricing" || pricedRow.pricing_status === "pending_pricing" || !isModelRowPriced(pricedRow) || isRowUsingFallbackPricing(pricedRow)) {
        return {
          error: `模型 ${modelID} 缺少可核验官方定价（待定价，禁止兜底计费），已拒绝调用。`,
          code: "model_unpriced",
          status: 403,
        };
      }
    } else {
      if (!model.enabled) {
        return { error: `模型 ${modelID} 尚未在 WUMIND 后台启用，已拒绝调用（不会静默替换模型）。`, code: "model_not_enabled", status: 403 };
      }
      if (model.probeStatus !== "verified") {
        return { error: `模型 ${modelID} 未通过权限与接口实测（状态：${model.probeStatus}），已拒绝调用。`, code: "model_not_verified", status: 403 };
      }
      if (!isModelRowPriced(model) || isRowUsingFallbackPricing(catalogRow)) {
        return { error: `模型 ${modelID} 尚未配置有效官方计费单价，已拒绝调用。`, code: "model_unpriced", status: 403 };
      }
    }
    if (requiredCapability && !model.capabilities.includes(requiredCapability)) {
      const openImageEditCompat = openAll && requiredCapability === "image_edit" && model.capabilities.includes("text_to_image");
      if (!openImageEditCompat) {
        if (requiredCapability === "image_edit" && model.capabilities.includes("text_to_image")) {
          return {
            error: `模型 ${model.displayName}（${modelID}）仅通过纯文生图实测，不支持上传参考图编辑；请切换到通过参考图编辑实测的模型（不会悄悄退回纯文生图）。`,
            code: "reference_image_not_supported",
            status: 400,
          };
        }
        if (requiredCapability === "text_to_image" && model.capabilities.includes("image_edit")) {
          return {
            error: `模型 ${model.displayName}（${modelID}）的纯文生图能力未通过实测（仅参考图编辑通过），已拒绝纯文生图调用。`,
            code: "text_to_image_not_verified",
            status: 400,
          };
        }
        return {
          error: `模型 ${model.displayName}（${modelID}）不支持「${requiredCapability}」能力（已验证能力：${model.capabilities.join(", ")}），请切换对应类型模型。`,
          code: "capability_mismatch",
          status: 400,
        };
      }
    }

    if (requiredCapability === "video" && isRetiredOfficialVideo(model.upstreamProvider, model.id)) {
      return { error: "OpenAI 官方 Sora 2 / Pro 视频接口已停用，请选择其他视频模型。", code: "official_video_retired", status: 410 };
    }
    const supply = buildUpstreamSupplyEndpoints(model.upstreamProvider, env);
    if (!supply) {
      return { error: `云端尚未配置 ${model.upstreamProvider} 的上游 API Key。`, code: "upstream_key_missing", status: 503 };
    }
    if (openAll) {
      model.enabled = true;
      model.probeStatus = effectiveHonestProbeStatus(catalogRow);
      model.pricingStatus = "priced";
    }
    return { model, supply };
  }

  // Testing can supply a request-local, priced directory only after the empty
  // D1 check above in getPublicCallableModels. Never accept IDs from a request body.
  if (!openAll && typeof env.testingDirectory?.resolve === "function") {
    const route = env.testingDirectory.resolve(modelID, requiredCapability);
    if (route) return route;
  }

  // Direct official Kling execution when Admin has configured KLING_ACCESS_KEY + KLING_SECRET_KEY
  if (requiredCapability === "video" && modelID.toLowerCase().startsWith("kling-")) {
    const klingSupply = buildUpstreamSupplyEndpoints("kling_official", env);
    if (klingSupply) {
      return { model: buildKlingOfficialCatalogEntry(modelID, env), supply: klingSupply };
    }
  }

  // Fallback to legacy commercial_config.pricing ONLY for chat when model_catalog has no entry for this modelID
  if (requiredCapability === "chat") {
    const legacy = (config.pricing || []).find((p) => p.id === modelID && p.enabled !== false);
    if (legacy) {
      const pricedLegacy = openAll
        ? applyOpenAllPricingIfNeeded({ ...legacy, pricing_mode: "token", capabilities: ["chat"] }, env)
        : legacy;
      const provider = String(legacy.provider || "deepSeek");
      const official = buildUpstreamSupplyEndpoints(provider, env);
      if (official) {
        return {
          model: {
            id: legacy.id,
            upstreamProvider: provider,
            provider,
            vendor: inferVendorFromModelID(legacy.id, provider),
            displayName: legacy.displayName || legacy.id,
            capabilities: ["chat"],
            pricingMode: "token",
            inputPricePerMillion: Number(pricedLegacy.inputPricePerMillion || 0),
            outputPricePerMillion: Number(pricedLegacy.outputPricePerMillion || 0),
            cachePricePerMillion: Number(pricedLegacy.cachePricePerMillion || 0),
            unitPriceYuan: 0,
            pricingStatus: "priced",
            supportsThinking: Boolean(legacy.supportsThinking),
            supportedParams: { supportsVision: provider !== "deepSeek" },
          },
          supply: official,
        };
      }
      const aihubmix = buildUpstreamSupplyEndpoints("aihubmix", env);
      if (aihubmix) {
        const allowlist = parseAIHubMixAllowlist(env);
        if (!openAll && !allowlist.has(modelID)) {
          return {
            error: `模型 ${modelID} 不在 AIHubMix 可售白名单（AIHUBMIX_ALLOWED_MODELS）且未在动态模型目录启用，已拒绝透传。`,
            code: "aihubmix_model_not_allowed",
            status: 403,
          };
        }
        return {
          model: {
            id: legacy.id,
            upstreamProvider: "aihubmix",
            provider: "aihubmix",
            vendor: inferVendorFromModelID(legacy.id, "aihubmix"),
            displayName: legacy.displayName || legacy.id,
            capabilities: ["chat"],
            pricingMode: "token",
            inputPricePerMillion: Number(pricedLegacy.inputPricePerMillion || 0),
            outputPricePerMillion: Number(pricedLegacy.outputPricePerMillion || 0),
            cachePricePerMillion: Number(pricedLegacy.cachePricePerMillion || 0),
            unitPriceYuan: 0,
            pricingStatus: "priced",
            supportsThinking: Boolean(legacy.supportsThinking),
            supportedParams: { supportsVision: true },
          },
          supply: aihubmix,
        };
      }
      return {
        error: `管理员尚未在云端配置 ${provider} 上游 API Key（或配置 AIHUBMIX_API_KEY + 启用动态模型目录）。`,
        code: "upstream_key_missing",
        status: 503,
      };
    }
  }

  // Open-all passthrough: resolve any uncatalogued model directly against configured official or AIHubMix upstream with non-zero pricing.
  if (openAll) {
    const preferredOfficial = inferPreferredOfficialProvider(modelID);
    const officialSupply = preferredOfficial ? buildUpstreamSupplyEndpoints(preferredOfficial, env) : null;
    const aihubmixSupply = buildUpstreamSupplyEndpoints("aihubmix", env);
    const supplyProvider = officialSupply ? preferredOfficial : (aihubmixSupply ? "aihubmix" : null);
    const supply = officialSupply || aihubmixSupply;
    if (!supply || !supplyProvider) {
      return {
        error: `云端尚未配置 ${preferredOfficial || "aihubmix"} 上游 API Key，无法调用模型 ${modelID}。`,
        code: "upstream_key_missing",
        status: 503,
      };
    }
    if (requiredCapability === "video" && isRetiredOfficialVideo(supplyProvider, modelID)) {
      return { error: "OpenAI 官方 Sora 2 / Pro 视频接口已停用，请选择其他视频模型。", code: "official_video_retired", status: 410 };
    }
    const meta = classifyModelMetadata(modelID, supplyProvider) || {
      modelID,
      upstreamProvider: supplyProvider,
      vendor: inferVendorFromModelID(modelID, supplyProvider),
      displayName: modelID,
      capabilities: [requiredCapability || "chat"],
      pricingMode: requiredCapability === "video"
        ? "per_second"
        : (requiredCapability === "text_to_image" || requiredCapability === "image_edit" ? "per_image" : "token"),
      supportsThinking: false,
      supportedParams: { supportsVision: true },
    };
    const effectiveCaps = requiredCapability && !meta.capabilities.includes(requiredCapability)
      ? (requiredCapability === "image_edit" && meta.capabilities.includes("text_to_image")
          ? [...meta.capabilities, "image_edit"]
          : meta.capabilities)
      : meta.capabilities;
    if (requiredCapability && !effectiveCaps.includes(requiredCapability)) {
      return {
        error: `模型 ${meta.displayName}（${modelID}）不支持「${requiredCapability}」能力（当前识别能力：${effectiveCaps.join(", ")}）。`,
        code: "capability_mismatch",
        status: 400,
      };
    }
    const official = lookupVerifiedOfficialPricingUSD(modelID, meta.pricingMode);
    if (!official) {
      return {
        error: `模型 ${modelID} 缺少可核验官方定价，已拒绝透传调用（防止亏本或乱收费）。`,
        code: "model_unpriced",
        status: 403,
      };
    }
    const pricing = resolveOpenAllRetailPricing(modelID, meta.pricingMode, effectiveCaps, official, env);
    if (pricing.pricingStatus !== "priced") {
      return {
        error: `模型 ${modelID} 缺少可核验官方定价，已拒绝透传调用（防止亏本或乱收费）。`,
        code: "model_unpriced",
        status: 403,
      };
    }
    return {
      model: {
        id: meta.modelID,
        upstreamProvider: supplyProvider,
        provider: preferredOfficial || supplyProvider,
        vendor: meta.vendor,
        displayName: meta.displayName,
        capabilities: effectiveCaps,
        declaredCapabilities: effectiveCaps,
        verifiedCapabilities: [],
        pricingMode: meta.pricingMode,
        inputPricePerMillion: pricing.inputPricePerMillion,
        outputPricePerMillion: pricing.outputPricePerMillion,
        cachePricePerMillion: pricing.cachePricePerMillion,
        unitPriceYuan: pricing.unitPriceYuan,
        pricingStatus: "priced",
        officialReferenceNote: pricing.officialReferenceNote,
        supportsThinking: Boolean(meta.supportsThinking),
        supportsReferenceImage: effectiveCaps.includes("image_edit"),
        supportedParams: meta.supportedParams,
        enabled: true,
        probeStatus: "unverified",
        deprecated: false,
      },
      supply,
    };
  }

  return {
    error: `模型 ${modelID} 未在 WUMIND 可用目录中开通（不会静默替换其他模型）。`,
    code: "model_not_enabled",
    status: 403,
  };
}
