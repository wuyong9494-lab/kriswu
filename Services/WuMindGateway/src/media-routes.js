import { bindProjectPayload, expireAudioReplay, ProjectBudgetError } from "./project-budget.js";
/**
 * WUMIND Managed Media Gateway Routes (Image Generation, Reference-Image Editing & Video Generation):
 * - Enforces dynamic catalog capability, permission, and per-model parameter validation (zero silent fallback).
 * - Uses atomic pre-request credit reservation -> post-success actual settlement -> failure full release.
 * - Uses idempotency_key deduplication to prevent duplicate generation & double-charging on retries.
 */

import { redactUpstreamDiagnostic } from "./upstream-diagnostics.js";

import {
  extractIdempotencyKey,
  reserveCreditAtomic,
  settleReservationAtomic,
  releaseReservationAtomic,
} from "./billing-safety.js";
import {
  resolveCatalogModelForExecution,
  buildUpstreamSupplyEndpoints,
  buildAIHubMixNativeVideoPayload,
  buildAIHubMixWan26VideoRequest,
  getPublicCallableModels,
  resolveVideoPerSecondPricing,
} from "./model-catalog.js";
import {
  isUserBillingExempt,
  checkAdminExemptQuota,
  recordAdminExemptUsage,
  isUpstreamBalanceError,
  upsertWorkFromGatewayTask,
  isWorksObjectStorageConfigured,
  storeWorkBinaryInR2,
} from "./admin-ops-works.js";

import {
  encodeUint8ArrayBase64,
  decodeBase64BytesStrict,
  extractAndValidateGeneratedImages,
} from "./image-payload.js";
import { fetchWithTimeout as upstreamFetch, UPSTREAM_TIMEOUTS } from "./upstream-fetch.js";
import {
  signKlingJWT,
  buildKlingAuthToken,
  getKlingOfficialConfig,
  getVolcengineArkConfig,
  cameraControlFallbackPrompt,
  motionBrushFallbackPrompt,
  buildKlingOfficialVideoRequest,
  buildKlingOfficialExtendRequest,
  buildKlingOfficialLipSyncRequest,
  parseKlingTaskStatus,
  buildArkOfficialVideoRequest,
  parseArkTaskStatus,
} from "./official-video-providers.js";

const MICROS_PER_YUAN = 1_000_000;

function microsToYuan(micros) {
  return Math.round((Number(micros || 0) / MICROS_PER_YUAN) * 10000) / 10000;
}

function yuanToMicros(yuan) {
  const n = Number(yuan);
  if (!Number.isFinite(n) || n < 0) return 0;
  return Math.round(n * MICROS_PER_YUAN);
}

function decodeBase64Bytes(b64) {
  const clean = String(b64 || "").replace(/^data:[^;]+;base64,/i, "").replace(/\s+/g, "");
  const bin = atob(clean);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function sanitizeErrorMessage(status, rawText, supply) {
  let msg = "";
  let code = "";
  try {
    const parsed = JSON.parse(rawText);
    msg = parsed?.error?.message || parsed?.message || parsed?.error || "";
    code = parsed?.error?.code || parsed?.code || "";
    if (typeof msg === "object") msg = JSON.stringify(msg);
  } catch {
    msg = String(rawText || "");
  }
  const clean = redactUpstreamDiagnostic(msg, supply.key, supply.extraHeaders).trim().slice(0, 320);
  return { clean: clean || `上游接口返回 HTTP ${status}`, code: redactUpstreamDiagnostic(code, supply.key, supply.extraHeaders).slice(0, 120) };
}

function isValidMP4Header(bytes) {
  return bytes instanceof Uint8Array &&
    bytes.length >= 12 &&
    bytes[4] === 0x66 && bytes[5] === 0x74 && bytes[6] === 0x79 && bytes[7] === 0x70; // "ftyp"
}

const ALLOWED_ASPECT_RATIOS = new Set([
  "1:1", "2:3", "3:2", "3:4", "4:3", "4:5", "5:4", "9:16", "16:9", "21:9",
]);

function normalizeImageAspectRatio(rawRatio, size) {
  const candidate = String(rawRatio || "").trim();
  if (ALLOWED_ASPECT_RATIOS.has(candidate)) return candidate;
  const s = String(size || "").trim().toLowerCase();
  if (s === "1536x1024" || s === "1792x1024") return "3:2";
  if (s === "1024x1536" || s === "1024x1792") return "2:3";
  return "1:1";
}

/**
 * Handles BOTH POST /v1/images/generations (text-to-image) AND POST /v1/images/edits (reference image editing).
 * If a referenceImage is supplied, strictly requires `image_edit` capability — NEVER silently drops the reference image!
 */
export async function handleManagedImageRoute(request, env, forceEditMode, {
  json,
  authenticateUser,
  loadCommercialConfig,
  parseAIHubMixAllowlist,
  randomCode,
  ctx = null,
}) {
  const requestID = `REQ-${randomCode(10)}`;
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权，请重新激活 WUMIND 账户。", code: "unauthorized", requestID, route: "managed_gateway" }, 401);

  let body;
  try {
    body = await request.json();
  } catch {
    return json({ error: "请求 JSON 格式不正确。", code: "invalid_json", requestID, route: "managed_gateway" }, 400);
  }

  await bindProjectPayload(env, user.id, body);
  const modelID = String(body.model || "").trim();
  const prompt = String(body.prompt || "").trim();
  if (!prompt || prompt.length > 8000) {
    return json({ error: "请输入有效的生图提示词（1~8000 字）。", code: "invalid_prompt", requestID, route: "managed_gateway" }, 400);
  }

  const refObj = body.referenceImage && typeof body.referenceImage === "object" ? body.referenceImage : null;
  const rawRefArray = Array.isArray(body.referenceImages) ? body.referenceImages : [];
  const rawRefObjects = [];
  const seenRefData = new Set();
  const pushRawRef = (candidate) => {
    if (!candidate || typeof candidate !== "object" || rawRefObjects.length >= 4) return;
    const rawB64 = typeof candidate.base64Data === "string" ? candidate.base64Data.trim() : "";
    if (!rawB64) return;
    const cleanB64 = rawB64.replace(/^data:[^;]+;base64,/i, "").replace(/\s+/g, "");
    if (!cleanB64 || seenRefData.has(cleanB64)) return;
    seenRefData.add(cleanB64);
    rawRefObjects.push({
      cleanBase64: cleanB64,
      mimeType: typeof candidate.mimeType === "string" && candidate.mimeType.startsWith("image/") ? candidate.mimeType : "image/png",
      filename: String(candidate.filename || "reference.png").slice(0, 64),
      label: typeof candidate.label === "string" ? candidate.label.trim().slice(0, 120) : "",
    });
  };
  for (const item of rawRefArray) pushRawRef(item);
  if (rawRefObjects.length === 0 && refObj) pushRawRef(refObj);
  const hasReferenceImage = Boolean(forceEditMode || rawRefObjects.length > 0);
  if (forceEditMode && rawRefObjects.length === 0) {
    return json({ error: "图生图/参考图编辑接口缺少 referenceImage.base64Data 或 referenceImages。", code: "missing_reference_image", requestID, route: "managed_gateway" }, 400);
  }

  const n = Math.min(4, Math.max(1, parseInt(body.n || 1, 10) || 1));
  const size = String(body.size || "1024x1024").trim();
  const aspectRatio = normalizeImageAspectRatio(body.aspectRatio || body.aspect_ratio, size);
  const quality = ["low", "medium", "high"].includes(String(body.quality || "").toLowerCase())
    ? String(body.quality).toLowerCase()
    : "medium";
  const outputFormat = String(body.outputFormat || body.output_format || "jpeg").toLowerCase() === "png" ? "png" : "jpeg";

  const config = await loadCommercialConfig(env);
  const requiredCap = hasReferenceImage ? "image_edit" : "text_to_image";
  const resolved = await resolveCatalogModelForExecution(env, config, modelID, requiredCap, parseAIHubMixAllowlist);
  if (resolved.error || !resolved.model || !resolved.supply) {
    let suggestedModels = [];
    if (resolved.code === "reference_image_not_supported") {
      const callable = await getPublicCallableModels(env, config.pricing, parseAIHubMixAllowlist);
      suggestedModels = callable.filter((m) => m.capabilities.includes("image_edit")).map((m) => ({
        id: m.id,
        displayName: m.displayName,
        vendor: m.vendor,
        unitPriceYuan: m.unitPriceYuan,
      }));
    }
    return json({
      error: resolved.error,
      code: resolved.code || "model_unavailable",
      requestID,
      route: "managed_gateway",
      modelID,
      billingResult: "not_charged",
      suggestedModels,
    }, resolved.status || 403);
  }

  const { model, supply } = resolved;
  const unitMicros = Math.max(10_000, yuanToMicros(model.unitPriceYuan || 0));
  const reserveMicros = unitMicros * n;
  const idempotencyKey = extractIdempotencyKey(request, body);
  const requestStartMs = Date.now();
  const isExempt = isUserBillingExempt(env, user);

  let reservationID = null;
  if (isExempt) {
    // Check idempotency against user_works for exempt admins too so retries never double-generate
    if (!env.projectBudget && idempotencyKey) {
      const existingWork = await env.DB.prepare(
        "SELECT * FROM user_works WHERE user_id = ? AND idempotency_key = ?"
      ).bind(user.id, idempotencyKey).first();
      if (existingWork && existingWork.status === "completed" && existingWork.asset_base64) {
        return json({
          ok: true,
          requestID,
          route: "managed_gateway",
          workID: existingWork.id,
          model: existingWork.model_id,
          mode: hasReferenceImage ? "image_edit" : "text_to_image",
          data: [{ b64_json: existingWork.asset_base64, mime_type: existingWork.asset_mime || "image/png" }],
          billing: { exempt: true, costYuan: 0, balanceYuan: 0 },
          billingResult: "idempotent_replay_exempt",
          idempotentReplay: true,
        });
      }
    }
    const capCheck = await checkAdminExemptQuota(env, user, reserveMicros);
    if (!capCheck.allowed) {
      return json({ error: capCheck.error, code: capCheck.code, requestID, route: "managed_gateway", billingResult: "not_charged" }, capCheck.status);
    }
  }
  if (!isExempt || env.projectBudget) {
    // Atomic pre-request credit reservation + idempotency deduplication
    const reserve = await reserveCreditAtomic(env, {
      userID: user.id,
      idempotencyKey,
      kind: hasReferenceImage ? "image_edit" : "image",
      modelID: model.id,
      reserveMicros: isExempt ? 0 : reserveMicros,
      ttlSeconds: 360,
      randomCode,
    });

    if (reserve.duplicateSettled) {
      const u = await env.DB.prepare("SELECT balance_micros, reserved_micros FROM users WHERE id = ?").bind(user.id).first();
      const settledBilling = {
        alreadySettled: true,
        reservationID: reserve.reservation?.id || null,
        reservedYuan: microsToYuan(reserve.reservation?.reserved_micros || 0),
        costYuan: env.projectBudget ? 0 : microsToYuan(reserve.reservation?.actual_micros || 0),
        balanceYuan: microsToYuan(u?.balance_micros || 0),
        availableYuan: microsToYuan(Math.max(0, Number(u?.balance_micros || 0) - Number(u?.reserved_micros || 0))),
      };
      if (reserve.cachedResponse && Array.isArray(reserve.cachedResponse.data) && reserve.cachedResponse.data.length > 0) {
        return json({
          ...reserve.cachedResponse,
          requestID,
          billing: reserve.cachedResponse.billing || settledBilling,
          billingResult: "idempotent_replay_no_extra_charge",
          idempotentReplay: true,
        });
      }
      if (idempotencyKey) {
        const existingWork = await env.DB.prepare(
          "SELECT * FROM user_works WHERE user_id = ? AND idempotency_key = ?"
        ).bind(user.id, idempotencyKey).first();
        if (existingWork) {
          let replayB64 = existingWork.asset_base64 || null;
          if (!replayB64 && existingWork.asset_object_key && isWorksObjectStorageConfigured(env)) {
            const obj = await env.WORKS_BUCKET.get(existingWork.asset_object_key);
            if (obj) {
              replayB64 = encodeUint8ArrayBase64(new Uint8Array(await obj.arrayBuffer()));
            }
          }
          if (replayB64) {
            return json({
              ...(reserve.cachedResponse || {}),
              ok: true,
              requestID,
              route: reserve.cachedResponse?.route || "managed_gateway",
              workID: existingWork.id,
              model: existingWork.model_id || model.id,
              mode: hasReferenceImage ? "image_edit" : "text_to_image",
              data: [{ b64_json: replayB64, mime_type: existingWork.asset_mime || "image/png" }],
              billing: settledBilling,
              billingResult: "idempotent_replay_no_extra_charge",
              idempotentReplay: true,
            });
          }
        }
      }
      return json({
        ...(reserve.cachedResponse || {}),
        ok: true,
        requestID,
        model: model.id,
        billing: settledBilling,
        billingResult: "idempotent_replay_no_extra_charge",
        idempotentReplay: true,
      });
    }
    if (reserve.duplicateInFlight) {
      return json({
        error: "相同生图请求正在处理中，请勿重复提交。",
        code: "duplicate_in_flight",
        requestID,
        route: "managed_gateway",
        billingResult: "in_flight_deduplicated",
      }, 409);
    }
    if (reserve.insufficient) {
      return json({
        error: `可用余额不足（可用 ¥${microsToYuan(reserve.availableMicros)}，本次需预留 ¥${microsToYuan(reserve.requiredMicros)}），请先充值。`,
        code: "insufficient_balance",
        requestID,
        route: "managed_gateway",
        billingResult: "insufficient_balance",
        availableYuan: microsToYuan(reserve.availableMicros),
        requiredReserveYuan: microsToYuan(reserve.requiredMicros),
      }, 402);
    }
    reservationID = reserve.reservationID;
  }

  let workID = `WRK-${randomCode(12)}`;
  const workParams = { size, aspectRatio, quality, outputFormat, n, hasReferenceImage };
  const refMeta = rawRefObjects.map((r) => ({ filename: r.filename, mimeType: r.mimeType, ...(r.label ? { label: r.label } : {}) }));
  const gatewaySubmitMs = Math.max(1, Date.now() - requestStartMs);
  const upstreamStartMs = Date.now();
  let targetURL = "";
  let routeLabel = "managed_gateway:openai_images";

  const executionPromise = (async () => {
  try {
    workID = (await upsertWorkFromGatewayTask(env, {
      id: workID,
      userID: user.id,
      workType: "image",
      title: prompt.slice(0, 48),
      prompt,
      modelID: model.id,
      params: workParams,
      referenceAssets: refMeta,
      status: "in_progress",
      progress: 15,
      idempotencyKey,
    })) || workID;
    let upstreamRes;
    let rawText = "";
    const modelProtocol = model.supportedParams?.protocol || "";
    const lowerModelID = model.id.toLowerCase();
    const isGeminiImageModel = lowerModelID.includes("gemini") && lowerModelID.includes("image");
    const isGeminiOfficial = (modelProtocol === "gemini_generate_content" || isGeminiImageModel) && supply.style === "gemini";
    const isAIHubMixGemini = (modelProtocol === "aihubmix_gemini_image" || isGeminiImageModel) && supply.provider === "aihubmix";

    // Pre-validate reference image bytes once when present (<= 10MB each, <= 20MB total)
    const validatedRefs = [];
    let totalRefBytes = 0;
    for (const rawRef of rawRefObjects) {
      const bytes = decodeBase64Bytes(rawRef.cleanBase64);
      totalRefBytes += bytes.length;
      if (bytes.length === 0 || bytes.length > 10 * 1024 * 1024 || totalRefBytes > 20 * 1024 * 1024) {
        if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: "invalid_reference_image_size" });
        await upsertWorkFromGatewayTask(env, { id: workID, userID: user.id, workType: "image", title: prompt.slice(0, 48), prompt, modelID: model.id, params: workParams, status: "failed", progress: 0, errorMessage: "参考图文件为空或超过大小限制（单张 10MB / 总计 20MB）。" });
        return json({ error: "参考图文件为空或超过大小限制（单张 10MB / 总计 20MB）。", code: "invalid_reference_image", requestID, route: "managed_gateway", billingResult: "released_no_charge", workID }, 400);
      }
      validatedRefs.push({
        mime: rawRef.mimeType,
        cleanBase64: rawRef.cleanBase64,
        bytes,
        filename: rawRef.filename,
        label: rawRef.label,
      });
    }

    const callAIHubMixUnified = async () => {
      routeLabel = "managed_gateway:aihubmix_unified";
      targetURL = supply.unifiedImageGenURL || `${supply.baseOrigin}/ai/v1/images/generations`;
      const unifiedPayload = {
        model: model.id,
        prompt,
        n,
        aspect_ratio: aspectRatio,
        output_format: outputFormat,
        response_format: "b64_json",
      };
      if (validatedRefs.length > 0) {
        const dataURIs = validatedRefs.map((r) => `data:${r.mime};base64,${r.cleanBase64}`);
        unifiedPayload.image = dataURIs[0];
        if (dataURIs.length > 1) {
          unifiedPayload.images = dataURIs;
        }
      }
      const res = await upstreamFetch(targetURL, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${supply.key}`,
          ...(supply.extraHeaders || {}),
        },
        body: JSON.stringify(unifiedPayload),
      }, UPSTREAM_TIMEOUTS.media);
      return { res, text: await res.text() };
    };

    let geminiPreMergedImages = null;
    if (isGeminiOfficial || isAIHubMixGemini) {
      routeLabel = isAIHubMixGemini ? "managed_gateway:aihubmix_gemini_image" : "managed_gateway:gemini_official";
      const geminiBase = isAIHubMixGemini
        ? (supply.geminiNativeBaseURL || `${supply.baseOrigin}/gemini/v1beta/models`)
        : supply.chatURL;
      targetURL = `${geminiBase}/${encodeURIComponent(model.id)}:generateContent`;
      const parts = [];
      for (let i = 0; i < validatedRefs.length; i++) {
        const ref = validatedRefs[i];
        if (ref.label || validatedRefs.length > 1) {
          parts.push({ text: `[参考图${i + 1}${ref.label ? `：${ref.label}` : ""}]` });
        }
        parts.push({ inline_data: { mime_type: ref.mime, data: ref.cleanBase64 } });
      }
      parts.push({ text: prompt });
      const geminiBody = JSON.stringify({
        contents: [{ role: "user", parts }],
        generationConfig: {
          responseModalities: ["TEXT", "IMAGE"],
          imageConfig: {
            aspectRatio,
            imageSize: quality === "high" ? "2K" : "1K",
          },
        },
      });
      const callSingleGemini = () => upstreamFetch(targetURL, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-goog-api-key": supply.key,
          ...(supply.extraHeaders || {}),
        },
        body: geminiBody,
      }, UPSTREAM_TIMEOUTS.media);

      if (n > 1) {
        const settled = await Promise.allSettled(
          Array.from({ length: n }, () => callSingleGemini().then(async (res) => ({ res, text: await res.text() })))
        );
        const collectedImages = [];
        const collectedRejects = [];
        let firstFailure = null;
        for (const entry of settled) {
          if (entry.status !== "fulfilled") {
            if (!firstFailure) firstFailure = { res: new Response("", { status: 502 }), text: String(entry.reason?.message || entry.reason || "network_error") };
            continue;
          }
          const { res, text } = entry.value;
          if (!res.ok) {
            if (!firstFailure) firstFailure = { res, text };
            continue;
          }
          try {
            const p = JSON.parse(text);
            const extracted = await extractAndValidateGeneratedImages(p, { supply });
            collectedImages.push(...extracted.images);
            collectedRejects.push(...extracted.rejectedReasons);
          } catch {
            collectedRejects.push("invalid_json");
          }
        }
        if (collectedImages.length > 0) {
          upstreamRes = new Response(JSON.stringify({ ok: true }), { status: 200, headers: { "Content-Type": "application/json" } });
          rawText = JSON.stringify({ ok: true });
          geminiPreMergedImages = { images: collectedImages, rejectedReasons: collectedRejects };
        } else if (firstFailure) {
          upstreamRes = firstFailure.res;
          rawText = firstFailure.text;
        } else {
          upstreamRes = new Response("", { status: 502 });
          rawText = JSON.stringify({ error: { message: "no_image" } });
        }
      } else {
        upstreamRes = await callSingleGemini();
        rawText = await upstreamRes.text();
      }
      // A project approves a specific generation. Do not submit a second
      // provider request on a protocol error or change the approved input.
      if (!env.projectBudget && !upstreamRes.ok && isAIHubMixGemini && (upstreamRes.status === 404 || rawText.includes("protocol_not_supported") || rawText.includes("/ai/v1/images"))) {
        const fallback = await callAIHubMixUnified();
        upstreamRes = fallback.res;
        rawText = fallback.text;
        geminiPreMergedImages = null;
      }
    } else if (hasReferenceImage) {
      // Real multipart/form-data POST /v1/images/edits (OpenAI & AIHubMix GPT-Image spec)
      routeLabel = "managed_gateway:openai_images";
      targetURL = supply.imageEditURL || `${supply.baseOrigin}/v1/images/edits`;
      const form = new FormData();
      form.append("model", model.id);
      form.append("prompt", prompt);
      form.append("n", String(n));
      form.append("size", size);
      form.append("quality", quality);
      form.append("output_format", outputFormat);
      const multipartField = validatedRefs.length > 1 ? "image[]" : "image";
      for (let i = 0; i < validatedRefs.length; i++) {
        const ref = validatedRefs[i];
        const ext = ref.mime.includes("jpeg") || ref.mime.includes("jpg") ? "jpg" : ref.mime.includes("webp") ? "webp" : "png";
        form.append(multipartField, new Blob([ref.bytes], { type: ref.mime }), String(ref.filename || `reference_${i + 1}.${ext}`).slice(0, 64));
      }

      upstreamRes = await upstreamFetch(targetURL, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${supply.key}`,
          ...(supply.extraHeaders || {}),
        },
        body: form,
      }, UPSTREAM_TIMEOUTS.media);
      rawText = await upstreamRes.text();
      if (!env.projectBudget && !upstreamRes.ok && supply.provider === "aihubmix" && (rawText.includes("protocol_not_supported") || rawText.includes("/ai/v1/images"))) {
        const fallback = await callAIHubMixUnified();
        upstreamRes = fallback.res;
        rawText = fallback.text;
      }
    } else {
      routeLabel = "managed_gateway:openai_images";
      targetURL = supply.imageGenURL || `${supply.baseOrigin}/v1/images/generations`;
      const reqPayload = {
        model: model.id,
        prompt,
        n,
        size,
        quality,
        output_format: outputFormat,
      };
      if (supply.provider === "grok") {
        delete reqPayload.output_format;
        reqPayload.response_format = "b64_json";
      }
      upstreamRes = await upstreamFetch(targetURL, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${supply.key}`,
          ...(supply.extraHeaders || {}),
        },
        body: JSON.stringify(reqPayload),
      }, UPSTREAM_TIMEOUTS.media);
      rawText = await upstreamRes.text();
      if (!env.projectBudget && !upstreamRes.ok && supply.provider === "aihubmix" && (rawText.includes("protocol_not_supported") || rawText.includes("/ai/v1/images"))) {
        const fallback = await callAIHubMixUnified();
        upstreamRes = fallback.res;
        rawText = fallback.text;
      }
    }

    const upstreamGenerateMs = Math.max(1, Date.now() - upstreamStartMs);
    if (!upstreamRes.ok) {
      const { clean, code } = sanitizeErrorMessage(upstreamRes.status, rawText, supply);
      if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: `upstream_${upstreamRes.status}` });
      const upstreamOutOfFunds = isUpstreamBalanceError(upstreamRes.status, rawText);
      const isAsyncDisabled = rawText.toLowerCase().includes("async_not_enabled");
      const isUpstreamAuth = !upstreamOutOfFunds && !isAsyncDisabled && (upstreamRes.status === 401 || upstreamRes.status === 403);
      const errCode = upstreamOutOfFunds
        ? "upstream_balance_insufficient"
        : isAsyncDisabled
          ? "upstream_async_not_enabled"
          : isUpstreamAuth
            ? "upstream_auth_failed"
            : (code || `upstream_http_${upstreamRes.status}`);
      const errMsg = upstreamOutOfFunds
        ? "上游 API 余额不足，请管理员前往上游控制台充值（非 App 钱包余额问题）。"
        : isAsyncDisabled
          ? "上游 AIHubMix 尚未开启异步任务开关（async_not_enabled），请联系管理员检查上游通道设置，本次未扣费。"
          : isUpstreamAuth
            ? `上游 API 鉴权失败（HTTP ${upstreamRes.status}：${clean}），请联系管理员核对服务端密钥，本次未扣费。`
            : `上游生图接口拒绝请求（${clean}），本次未扣费。`;
      await upsertWorkFromGatewayTask(env, {
        id: workID,
        userID: user.id,
        workType: "image",
        title: prompt.slice(0, 48),
        prompt,
        modelID: model.id,
        params: workParams,
        referenceAssets: refMeta,
        status: "failed",
        progress: 0,
        errorMessage: errMsg,
        timing: { gatewaySubmitMs, upstreamGenerateMs },
      });
      // Never return 401 for upstream auth failure so client does not confuse it with WuMind session expiry
      const clientStatus = (upstreamOutOfFunds || isUpstreamAuth)
        ? 502
        : (upstreamRes.status >= 400 && upstreamRes.status < 500 ? upstreamRes.status : 502);
      return json({
        error: errMsg,
        code: errCode,
        requestID,
        route: routeLabel,
        workID,
        modelID: model.id,
        endpoint: targetURL,
        httpStatus: upstreamRes.status,
        billingResult: "released_no_charge",
      }, clientStatus);
    }

    let images;
    let rejectedReasons;
    if (geminiPreMergedImages) {
      images = geminiPreMergedImages.images;
      rejectedReasons = geminiPreMergedImages.rejectedReasons;
    } else {
      let parsed;
      try { parsed = JSON.parse(rawText); } catch {
        if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: "invalid_upstream_json" });
        await upsertWorkFromGatewayTask(env, { id: workID, userID: user.id, workType: "image", title: prompt.slice(0, 48), prompt, modelID: model.id, params: workParams, status: "failed", progress: 0, errorMessage: "上游生图接口返回无法解析的数据。" });
        return json({ error: "上游生图接口返回无法解析的数据，本次未扣费。", code: "invalid_upstream_response", requestID, route: routeLabel, billingResult: "released_no_charge", workID }, 502);
      }

      const extracted = await extractAndValidateGeneratedImages(parsed, { supply });
      images = extracted.images;
      rejectedReasons = extracted.rejectedReasons;
    }

    if (images.length === 0) {
      const hasCorruptPayload = rejectedReasons.some((r) => r !== "blocked_off_origin_content_url");
      const errCode = hasCorruptPayload ? "invalid_image_payload" : "no_image";
      const errMsg = hasCorruptPayload
        ? `上游返回的图片无法解码或格式损坏（${rejectedReasons[0]}），本次未扣费。`
        : "上游未返回有效图片数据，本次未扣费。";
      if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: errCode });
      await upsertWorkFromGatewayTask(env, { id: workID, userID: user.id, workType: "image", title: prompt.slice(0, 48), prompt, modelID: model.id, params: workParams, status: "failed", progress: 0, errorMessage: errMsg });
      return json({ error: errMsg, code: errCode, requestID, route: routeLabel, billingResult: "released_no_charge", workID }, 502);
    }

    const actualMicros = unitMicros * images.length;
    const timing = { gatewaySubmitMs, upstreamGenerateMs };
    const responseData = {
      ok: true,
      requestID,
      route: routeLabel,
      workID,
      model: model.id,
      mode: hasReferenceImage ? "image_edit" : "text_to_image",
      endpoint: targetURL,
      timing,
      data: images,
    };

    const receipt = isExempt
      ? await recordAdminExemptUsage(env, {
          userID: user.id, reservationID,
          kind: hasReferenceImage ? "image_edit" : "image",
          provider: model.upstreamProvider,
          model: model.id,
          upstreamCostMicros: actualMicros,
          note: `${hasReferenceImage ? "参考图编辑" : "文生图"} · ${images.length} 张 (${size})`,
        })
      : await settleReservationAtomic(env, {
          reservationID,
          userID: user.id,
          actualMicros,
          kind: hasReferenceImage ? "image_edit" : "image",
          provider: model.upstreamProvider,
          model: model.id,
          note: `${hasReferenceImage ? "参考图编辑" : "文生图"} · ${images.length} 张 (${size})`,
          responsePayload: responseData,
        });

    await upsertWorkFromGatewayTask(env, {
      id: workID,
      userID: user.id,
      workType: "image",
      title: prompt.slice(0, 48),
      prompt,
      modelID: model.id,
      params: workParams,
      referenceAssets: refMeta,
      status: "completed",
      progress: 100,
      idempotencyKey,
      assetMime: images[0].mime_type,
      assetBase64: images[0].b64_json,
      timing,
    });

    return json({
      ...responseData,
      billing: receipt,
      billingResult: isExempt ? "admin_exempt_recorded" : "settled",
    });
  } catch (err) {
    if (err instanceof ProjectBudgetError) throw err;
    if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: "upstream_exception" });
    const msg = `生图请求异常（${redactUpstreamDiagnostic(err?.message || err, supply.key, supply.extraHeaders).slice(0, 160)}），本次未扣费。`;
    try {
      await upsertWorkFromGatewayTask(env, { id: workID, userID: user.id, workType: "image", title: prompt.slice(0, 48), prompt, modelID: model.id, params: workParams, status: "failed", progress: 0, errorMessage: msg });
    } catch {}
    return json({
      error: msg,
      code: "upstream_network_error",
      requestID,
      route: routeLabel,
      workID,
      modelID: model.id,
      endpoint: targetURL,
      billingResult: "released_no_charge",
    }, 502);
  }
  })();
  if (ctx && typeof ctx.waitUntil === "function") {
    ctx.waitUntil(executionPromise.then(() => {}, () => {}));
  }
  return await executionPromise;
}

/**
 * Validates requested video parameters against the model's exact supported schema BEFORE reserving or calling upstream.
 */
export function validateVideoParamsForModel(model, rawSeconds, rawSize) {
  const params = model.supportedParams || {};
  const allowedSeconds = Array.isArray(params.seconds) && params.seconds.length > 0
    ? params.seconds.map(String)
    : ["4", "5", "8", "10", "12"];
  const allowedSizes = Array.isArray(params.sizes) && params.sizes.length > 0
    ? params.sizes.map(String)
    : ["1280x720", "720x1280", "1920x1080", "1080x1920"];

  const secondsStr = String(rawSeconds || params.defaultSeconds || allowedSeconds[0]).trim();
  const sizeStr = String(rawSize || params.defaultSize || allowedSizes[0]).trim();

  if (!allowedSeconds.includes(secondsStr)) {
    return {
      valid: false,
      code: "unsupported_video_duration",
      error: `模型 ${model.displayName}（${model.id}）不支持 ${secondsStr} 秒时长；仅支持：${allowedSeconds.join(" / ")} 秒（不会静默修改或换模型）。`,
      allowedSeconds,
      allowedSizes,
    };
  }
  const COMMON_MULTI_RES_SIZES = new Set(["480x854", "854x480", "720x1280", "1280x720", "1080x1920", "1920x1080", "768x1024", "1024x1024"]);
  const isSoraOnly = String(model.id || "").toLowerCase().startsWith("sora-2");
  if (!allowedSizes.includes(sizeStr) && (isSoraOnly || !COMMON_MULTI_RES_SIZES.has(sizeStr))) {
    return {
      valid: false,
      code: "unsupported_video_size",
      error: `模型 ${model.displayName}（${model.id}）不支持分辨率 ${sizeStr}；仅支持：${allowedSizes.join(" / ")}。`,
      allowedSeconds,
      allowedSizes,
    };
  }
  return { valid: true, seconds: Number(secondsStr), secondsStr, size: sizeStr };
}

// A synced work can precede submission. Only a real video_jobs row owned by the
// same account is a receipt. Paid jobs can also be found before the work syncs.
async function findManagedVideo(env, userID, key) {
  if (!key) return {};
  const [work, reservation] = await Promise.all([
    env.DB.prepare("SELECT id, work_type, upstream_job_id FROM user_works WHERE user_id = ? AND idempotency_key = ?")
      .bind(userID, key).first(),
    env.DB.prepare("SELECT id, kind FROM credit_reservations WHERE user_id = ? AND idempotency_key = ?")
      .bind(userID, key).first(),
  ]);
  if ((work && work.work_type !== "video") || (reservation && reservation.kind !== "video")) {
    return { conflict: true };
  }
  if (!work && !reservation) return {};
  const { results } = await env.DB.prepare(
    `SELECT id, work_id, reservation_id, model_id, status, progress, seconds, size,
            upstream_route, is_admin_exempt, estimated_cost_micros, error_message
     FROM video_jobs WHERE user_id = ? AND (id = ? OR reservation_id = ? OR work_id = ?) LIMIT 2`
  ).bind(userID, work?.upstream_job_id || null, reservation?.id || null, work?.id || null).all();
  if (results.length > 1) return { conflict: true };
  const row = results[0];
  if (!row) return { workID: work?.id };
  if (reservation && row.reservation_id !== reservation.id) return { conflict: true };
  return { job: {
    id: row.id,
    workID: work?.id || row.work_id || null,
    model: row.model_id,
    status: row.status,
    progress: row.progress,
    seconds: String(row.seconds),
    size: row.size,
    upstreamRoute: row.upstream_route,
    adminExempt: Boolean(row.is_admin_exempt),
    reservedYuan: row.is_admin_exempt ? 0 : microsToYuan(row.estimated_cost_micros),
    error: row.error_message || null,
    contentPath: row.status === "completed" ? `/v1/videos/${encodeURIComponent(row.id)}/content` : null,
    idempotentReplay: true,
  } };
}

export async function handleManagedVideoRecovery(request, env, { json, authenticateUser }) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权。" }, 401);
  const key = request.headers.get("Idempotency-Key")?.trim();
  if (!key || key !== extractIdempotencyKey(request)) {
    return json({ error: "缺少或无效的视频请求编号。", code: "invalid_idempotency_key" }, 400);
  }
  const { job, conflict } = await findManagedVideo(env, user.id, key);
  if (conflict) return json({ error: "请求编号冲突，无法确认原视频任务。", code: "idempotency_conflict" }, 409);
  return json({ idempotencyKey: key, job: job || null });
}

async function beginVideo(env, user, { idempotencyKey, modelID, reserveMicros, description, randomCode, json }) {
  const existing = await findManagedVideo(env, user.id, idempotencyKey);
  if (existing.conflict) {
    return { response: json({ error: "请求编号已用于其他任务。", code: "idempotency_conflict" }, 409) };
  }
  if (existing.job) return { response: json(existing.job) };

  const isExempt = isUserBillingExempt(env, user);
  if (isExempt) {
    const cap = await checkAdminExemptQuota(env, user, reserveMicros);
    if (!cap.allowed) {
      const { allowed, status, ...details } = cap;
      return { response: json(details, status) };
    }
  }
  let reservationID;
  if (!isExempt || idempotencyKey) {
    const reserve = await reserveCreditAtomic(env, {
      userID: user.id, idempotencyKey, kind: "video", modelID,
      reserveMicros: isExempt ? 0 : reserveMicros, ttlSeconds: 1800, randomCode,
    });
    if (reserve.duplicateSettled) {
      return { response: json({ error: "该请求已结算，未重新提交。", code: "duplicate_settled" }, 409) };
    }
    if (reserve.duplicateInFlight) {
      return { response: json({ error: "相同视频任务正在处理中，请勿重复提交。", code: "duplicate_in_flight" }, 409) };
    }
    if (reserve.insufficient) {
      return { response: json({
        error: `可用余额不足（可用 ¥${microsToYuan(reserve.availableMicros)}，本次 ${description} 需预留 ¥${microsToYuan(reserve.requiredMicros)}），请先充值。`,
        code: "insufficient_balance",
        availableYuan: microsToYuan(reserve.availableMicros),
        requiredReserveYuan: microsToYuan(reserve.requiredMicros),
      }, 402) };
    }
    reservationID = reserve.reservationID;
  } else {
    reservationID = `EXEMPT-${randomCode(10)}`;
  }
  return {
    userID: user.id, idempotencyKey, modelID, reserveMicros, isExempt, reservationID,
    workID: existing.workID || `WRK-${randomCode(12)}`,
  };
}

async function saveVideoJob(env, submission, {
  localJobID, upstreamJobID, route, base, prompt, seconds, size,
  params = {}, status = "queued", progress = 5, downloadURL = null,
}) {
  const { userID, idempotencyKey, modelID, reserveMicros, isExempt, reservationID, workID } = submission;
  const insert = env.DB.prepare(
    `INSERT INTO video_jobs
     (id, user_id, upstream_job_id, upstream_route, upstream_base_url, model_id, reservation_id, seconds, size, status, progress, download_url, is_admin_exempt, estimated_cost_micros, work_id)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
  ).bind(localJobID, userID, upstreamJobID, route, base, modelID, reservationID,
    seconds, size, status, progress, downloadURL, isExempt ? 1 : 0, reserveMicros, workID);
  if (isExempt && idempotencyKey && !env.projectBudget) {
    // Only the zero-cost submission lock closes here. Upstream usage is still
    // tracked at completion, and paid reservations stay active until then.
    await env.DB.batch([
      insert,
      env.DB.prepare(
        `UPDATE credit_reservations SET status = 'settled', settled_at = datetime('now')
         WHERE id = ? AND user_id = ? AND status = 'reserved' AND reserved_micros = 0`
      ).bind(reservationID, userID),
    ]);
  } else {
    await insert.run();
  }
  const syncedWorkID = await upsertWorkFromGatewayTask(env, {
    id: workID, userID, workType: "video", title: prompt.slice(0, 48), prompt, modelID,
    params: { seconds, size, upstreamRoute: route, ...params },
    status: status === "completed" ? "completed" : "in_progress",
    progress: Math.max(5, progress), upstreamJobID: localJobID, idempotencyKey, assetMime: "video/mp4",
  });
  // A client work can arrive while the provider is accepting the job.
  if (syncedWorkID !== workID) {
    await env.DB.prepare("UPDATE video_jobs SET work_id = ? WHERE id = ? AND user_id = ?")
      .bind(syncedWorkID, localJobID, userID).run();
  }
  return syncedWorkID;
}

/**
 * POST /v1/videos — Creates an async video generation job with exact pre-reservation & idempotency.
 */
export async function handleManagedVideoCreate(request, env, {
  json,
  authenticateUser,
  loadCommercialConfig,
  parseAIHubMixAllowlist,
  randomCode,
}) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权，请重新激活 WUMIND 账户。" }, 401);

  let body;
  try { body = await request.json(); } catch { return json({ error: "请求 JSON 格式不正确。" }, 400); }
  await bindProjectPayload(env, user.id, body);

  const modelID = String(body.model || "").trim();
  const prompt = String(body.prompt || "").trim();
  if (!prompt || prompt.length > 4000) {
    return json({ error: "请输入有效的视频描述提示词（1~4000 字）。" }, 400);
  }

  const config = await loadCommercialConfig(env);
  const resolved = await resolveCatalogModelForExecution(env, config, modelID, "video", parseAIHubMixAllowlist);
  if (resolved.error || !resolved.model || !resolved.supply) {
    return json({
      error: resolved.error,
      code: resolved.code || "video_model_unavailable",
      modelID,
    }, resolved.status || 403);
  }

  const { model, supply } = resolved;
  const paramCheck = validateVideoParamsForModel(model, body.seconds ?? body.duration, body.size);
  if (!paramCheck.valid) {
    return json({
      error: paramCheck.error,
      code: paramCheck.code,
      modelID: model.id,
      allowedSeconds: paramCheck.allowedSeconds,
      allowedSizes: paramCheck.allowedSizes,
    }, 400);
  }

  const ALLOWED_VIDEO_ASPECTS = new Set(["9:16", "16:9", "3:4", "1:1"]);
  const ALLOWED_VIDEO_RESOLUTIONS = new Set(["480p", "720p", "1080p"]);
  const rawAspect = String(body.aspect_ratio || body.aspectRatio || "").trim();
  const aspectRatio = ALLOWED_VIDEO_ASPECTS.has(rawAspect)
    ? rawAspect
    : (() => {
        if (paramCheck.size === "768x1024" || paramCheck.size === "1080x1440" || paramCheck.size === "480x640") return "3:4";
        if (paramCheck.size === "1024x1024" || paramCheck.size === "720x720" || paramCheck.size === "480x480" || paramCheck.size === "1080x1080") return "1:1";
        if (paramCheck.size === "480x854" || paramCheck.size === "720x1280" || paramCheck.size === "1080x1920" || paramCheck.size === "1024x1792") return "9:16";
        return "16:9";
      })();
  const rawRes = String(body.resolution || "").trim().toLowerCase();
  const resolution = ALLOWED_VIDEO_RESOLUTIONS.has(rawRes)
    ? rawRes
    : (paramCheck.size.includes("480") ? "480p" : (paramCheck.size.includes("1920") || paramCheck.size.includes("1792") ? "1080p" : "720p"));

  // Strict capability guard for Wave B V2V live-action fusion & in-video region mask editing (0 charge on rejection!)
  const referenceVideoURL = typeof body.reference_video_url === "string"
    ? body.reference_video_url.trim()
    : (typeof body.referenceVideoURL === "string" ? body.referenceVideoURL.trim() : "");
  const regionEdit = (body.region_edit && typeof body.region_edit === "object")
    ? body.region_edit
    : ((body.regionEdit && typeof body.regionEdit === "object") ? body.regionEdit : null);
  const preCheckModelLower = String(model.id || "").toLowerCase();
  const preCheckKlingDirect = (body.preferOfficialDirect !== false && preCheckModelLower.startsWith("kling-"))
    ? getKlingOfficialConfig(env)
    : null;
  if (referenceVideoURL && !preCheckModelLower.includes("kling")) {
    return json({
      error: `当前模型「${model.id}」不支持实拍 V2V 视频驱动，本次未扣费。请切换可灵系列模型。`,
      code: "capability_not_supported",
      requiredCapability: "v2v",
      modelID: model.id,
    }, 422);
  }
  if (regionEdit && !(preCheckKlingDirect && preCheckModelLower.includes("kling"))) {
    return json({
      error: "当前通道未实测支持视频内框选局部编辑（需启用可灵官方直连），本次未扣费。",
      code: "capability_not_supported",
      requiredCapability: "region_mask_edit",
      modelID: model.id,
    }, 422);
  }

  const rateInfo = resolveVideoPerSecondPricing(model, resolution);
  const perSecondMicros = Math.max(10_000, yuanToMicros(rateInfo.perSecondYuan));
  const reserveMicros = perSecondMicros * paramCheck.seconds;
  const idempotencyKey = extractIdempotencyKey(request, body);
  const submission = await beginVideo(env, user, {
    idempotencyKey, modelID: model.id, reserveMicros, randomCode, json,
    description: `${paramCheck.seconds}s ${rateInfo.resolvedResolution} 视频`,
  });
  if (submission.response) return submission.response;
  const { isExempt, reservationID, workID } = submission;
  const workParams = { seconds: paramCheck.seconds, size: paramCheck.size, resolution: rateInfo.resolvedResolution };
  const protocol = model.supportedParams?.protocol || "aihubmix_videos";
  const sanitizeImageURI = (raw) => {
    const s = typeof raw === "string" ? raw.trim() : "";
    if (!s || s.length > 6_000_000) return null;
    if (/^https:\/\//i.test(s) || /^data:image\//i.test(s)) return s;
    return null;
  };
  const safeInputRef = sanitizeImageURI(body.input_reference);
  const safeFirstFrame = sanitizeImageURI(body.first_frame) || safeInputRef;
  const safeLastFrame = sanitizeImageURI(body.last_frame);
  const rawRefList = Array.isArray(body.reference_images) ? body.reference_images : [];
  const safeRefImages = [];
  for (const item of rawRefList) {
    if (safeRefImages.length >= 4) break;
    const candidate = typeof item === "string"
      ? sanitizeImageURI(item)
      : (item && typeof item === "object" ? sanitizeImageURI(item.url || item.image_url?.url) : null);
    if (candidate && !safeRefImages.includes(candidate)) {
      safeRefImages.push(candidate);
    }
  }
  const soundSetting = body.sound === "off" ? "off" : "on";
  const wantAudio = soundSetting === "on";
  const lowerModelID = model.id.toLowerCase();
  const stripAudioFields = (obj) => {
    if (!obj || typeof obj !== "object") return { stripped: obj, changed: false };
    let changed = false;
    const copy = { ...obj };
    for (const k of ["sound", "audio", "generate_audio", "generateAudio"]) {
      if (k in copy) {
        delete copy[k];
        changed = true;
      }
    }
    if (copy.extra_body && typeof copy.extra_body === "object") {
      const nested = stripAudioFields(copy.extra_body);
      if (nested.changed) {
        copy.extra_body = nested.stripped;
        changed = true;
      }
    }
    if (copy.parameters && typeof copy.parameters === "object") {
      const nested = stripAudioFields(copy.parameters);
      if (nested.changed) {
        copy.parameters = nested.stripped;
        changed = true;
      }
    }
    return { stripped: copy, changed };
  };
  const stripImageRefFields = (obj) => {
    if (!obj || typeof obj !== "object") return { stripped: obj, changed: false };
    let changed = false;
    const copy = { ...obj };
    for (const k of [
      "frame_images",
      "input_references",
      "input_reference",
      "image_url",
      "first_frame",
      "last_frame",
      "reference_images",
    ]) {
      if (k in copy) {
        delete copy[k];
        changed = true;
      }
    }
    if (Array.isArray(copy.content)) {
      const hasTextItem = copy.content.some((item) => item && item.type === "text");
      if (hasTextItem) {
        const filtered = copy.content.filter((item) => !(item && item.type === "image_url"));
        if (filtered.length !== copy.content.length) {
          copy.content = filtered;
          changed = true;
        }
      }
    }
    return { stripped: copy, changed };
  };
  const allowRealPersonTextFallback = body.allowRealPersonTextFallback !== false;
  let realPersonRefStripped = false;
  const cameraControl = body.cameraControl || body.camera_control || null;
  const motionBrush = body.motionBrush || body.motion_brush || null;
  const returnLastFrame = body.returnLastFrame !== false && body.return_last_frame !== false;
  const preferOfficialDirect = body.preferOfficialDirect !== false;
  const klingDirect = (preferOfficialDirect && lowerModelID.startsWith("kling-")) ? getKlingOfficialConfig(env) : null;
  const arkDirect = (preferOfficialDirect && lowerModelID.startsWith("doubao-seedance-")) ? getVolcengineArkConfig(env) : null;
  const effectiveRoute = klingDirect ? "kling_official" : (arkDirect ? "volcengine_ark" : model.upstreamProvider);
  let activePrompt = prompt;
  if (!klingDirect) {
    activePrompt = `${activePrompt}${cameraControlFallbackPrompt(cameraControl)}${motionBrushFallbackPrompt(motionBrush)}`.slice(0, 4000);
  }
  let submitURL = "";
  let storedVideoBase = supply.baseOrigin;

  try {
    let upstreamRes;
    let rawText = "";
    let lastHeaders = null;
    let lastBodyObj = null;
    if (klingDirect) {
      const jwtToken = await buildKlingAuthToken(klingDirect);
      const rawNegPrompt = typeof body.negative_prompt === "string"
        ? body.negative_prompt.trim()
        : (typeof body.negativePrompt === "string" ? body.negativePrompt.trim() : "");
      const klingReq = buildKlingOfficialVideoRequest(klingDirect, model.id, {
        prompt,
        negativePrompt: rawNegPrompt || "two heads, double face, janus face, extra head, deformed face, disfigured, extra limbs, mutated hands, text, watermark, subtitle, split screen",
        seconds: paramCheck.seconds,
        resolution,
        aspectRatio,
        firstFrame: safeFirstFrame,
        lastFrame: safeLastFrame,
        wantAudio,
        cameraControl,
        motionBrush,
      });
      submitURL = storedVideoBase = klingReq.url;
      lastHeaders = { "Content-Type": "application/json", Authorization: `Bearer ${jwtToken}` };
      if (referenceVideoURL) {
        klingReq.body.video_url = referenceVideoURL;
      }
      if (regionEdit && typeof regionEdit === "object") {
        const rx = Number(regionEdit.normX ?? regionEdit.x ?? 0.25);
        const ry = Number(regionEdit.normY ?? regionEdit.y ?? 0.15);
        const rw = Number(regionEdit.normWidth ?? regionEdit.width ?? 0.5);
        const rh = Number(regionEdit.normHeight ?? regionEdit.height ?? 0.35);
        klingReq.body.dynamic_masks = Array.isArray(klingReq.body.dynamic_masks) ? klingReq.body.dynamic_masks : [];
        klingReq.body.dynamic_masks.push({
          mask_box: {
            x: Math.max(0, Math.min(1, rx)),
            y: Math.max(0, Math.min(1, ry)),
            width: Math.max(0.05, Math.min(1, rw)),
            height: Math.max(0.05, Math.min(1, rh)),
          },
          instruction: String(regionEdit.editInstruction || regionEdit.instruction || "").slice(0, 300),
          preserve_background: regionEdit.preserveBackground !== false,
        });
      }
      lastBodyObj = klingReq.body;
      upstreamRes = await upstreamFetch(submitURL, {
        method: "POST",
        headers: lastHeaders,
        body: JSON.stringify(lastBodyObj),
      }, UPSTREAM_TIMEOUTS.media);
      rawText = await upstreamRes.text();
    } else if (arkDirect) {
      const arkReq = buildArkOfficialVideoRequest(arkDirect, model.id, {
        prompt: activePrompt,
        seconds: paramCheck.seconds,
        resolution,
        aspectRatio,
        firstFrame: safeFirstFrame,
        lastFrame: safeLastFrame,
        referenceImages: safeRefImages,
        wantAudio,
        returnLastFrame,
      });
      submitURL = storedVideoBase = arkReq.url;
      lastHeaders = { "Content-Type": "application/json", Authorization: `Bearer ${arkDirect.apiKey}` };
      lastBodyObj = arkReq.body;
      upstreamRes = await upstreamFetch(submitURL, {
        method: "POST",
        headers: lastHeaders,
        body: JSON.stringify(lastBodyObj),
      }, UPSTREAM_TIMEOUTS.media);
      rawText = await upstreamRes.text();
    } else if (protocol === "gemini_interactions" && supply.style === "gemini") {
      submitURL = `${supply.baseOrigin}/v1beta/interactions`;
      storedVideoBase = submitURL;
      lastHeaders = { "Content-Type": "application/json", "x-goog-api-key": supply.key };
      lastBodyObj = {
        model: model.id,
        input: activePrompt,
        response_format: {
          type: "video",
          delivery: "uri",
          resolution,
          aspect_ratio: aspectRatio,
          duration: `${paramCheck.seconds}s`,
        },
        background: true,
        store: true,
        stream: false,
      };
      upstreamRes = await upstreamFetch(submitURL, {
        method: "POST",
        headers: lastHeaders,
        body: JSON.stringify(lastBodyObj),
      }, UPSTREAM_TIMEOUTS.media);
      rawText = await upstreamRes.text();
    } else if (protocol === "gemini_veo" && supply.style === "gemini") {
      submitURL = `${supply.chatURL}/${encodeURIComponent(model.id)}:predictLongRunning`;
      const veoInstance = { prompt: activePrompt };
      if (safeInputRef && /^data:image\//i.test(safeInputRef)) {
        const match = safeInputRef.match(/^data:(image\/[a-z0-9.+-]+);base64,(.+)$/is);
        if (match) {
          veoInstance.image = {
            mimeType: match[1].toLowerCase(),
            bytesBase64Encoded: match[2].replace(/\s+/g, ""),
          };
        }
      }
      const veoParameters = { aspectRatio, durationSeconds: paramCheck.seconds, resolution };
      if (!lowerModelID.startsWith("veo-2")) {
        veoParameters.generateAudio = wantAudio;
      }
      lastHeaders = { "Content-Type": "application/json", "x-goog-api-key": supply.key };
      lastBodyObj = {
        instances: [veoInstance],
        parameters: veoParameters,
      };
      upstreamRes = await upstreamFetch(submitURL, {
        method: "POST",
        headers: lastHeaders,
        body: JSON.stringify(lastBodyObj),
      }, UPSTREAM_TIMEOUTS.media);
      rawText = await upstreamRes.text();
    } else if (protocol === "grok_videos" && supply.provider === "grok") {
      submitURL = supply.videosURL;
      const grokBody = { model: model.id, prompt: activePrompt, duration: paramCheck.seconds, aspect_ratio: aspectRatio, resolution };
      if (safeInputRef) grokBody.image = { url: safeInputRef };
      lastHeaders = { "Content-Type": "application/json", Authorization: `Bearer ${supply.key}` };
      lastBodyObj = grokBody;
      upstreamRes = await upstreamFetch(submitURL, {
        method: "POST",
        headers: lastHeaders,
        body: JSON.stringify(lastBodyObj),
      }, UPSTREAM_TIMEOUTS.media);
      rawText = await upstreamRes.text();
    } else {
      // Unified native AIHubMix POST /ai/v1/videos (schema-verified) or OpenAI POST /v1/videos
      const headers = {
        "Content-Type": "application/json",
        Authorization: `Bearer ${supply.key}`,
        ...(supply.extraHeaders || {}),
      };
      lastHeaders = headers;
      const primaryVideosURL = supply.videosURL || `${supply.baseOrigin}/v1/videos`;
      const asyncVideosURL = `${supply.baseOrigin}/ai/v1/videos`;
      let wireBody;
      let fallbackRequest = null;

      if (supply.provider === "aihubmix") {
        submitURL = storedVideoBase = asyncVideosURL;
        wireBody = buildAIHubMixNativeVideoPayload(model.id, {
          prompt: activePrompt,
          seconds: paramCheck.seconds,
          size: paramCheck.size,
          aspectRatio,
          resolution,
          firstFrame: safeFirstFrame,
          lastFrame: safeLastFrame,
          referenceImages: safeRefImages,
          wantAudio,
        });
        if (referenceVideoURL && lowerModelID.includes("kling")) {
          wireBody.reference_video_url = referenceVideoURL;
        }
        // Only fall back to legacy /v1/videos on 404/405/async_not_enabled, with strictly valid legacy fields!
        fallbackRequest = {
          url: primaryVideosURL,
          statuses: [404, 405],
          body: {
            model: model.id,
            prompt,
            seconds: paramCheck.secondsStr,
            size: paramCheck.size,
            ...(safeFirstFrame ? { input_reference: safeFirstFrame } : {}),
          },
        };
      } else {
        submitURL = storedVideoBase = primaryVideosURL;
        wireBody = {
          model: model.id,
          prompt,
          seconds: paramCheck.secondsStr,
          size: paramCheck.size,
        };
        if (safeFirstFrame) {
          wireBody.input_reference = safeFirstFrame;
        }
      }

      lastBodyObj = wireBody;
      upstreamRes = await upstreamFetch(submitURL, {
        method: "POST",
        headers,
        body: JSON.stringify(wireBody),
      }, UPSTREAM_TIMEOUTS.media);
      rawText = await upstreamRes.text();

      // Project requests must keep the originally authorized duration,
      // references and audio. The following retries apply to legacy calls only.
      // Smart media-combination retry on /ai/v1/videos (NEVER silently drop face lock!):
      // 1) If BOTH frame_images and input_references failed with unsupported_input_combination/schema_violation,
      //    retry with frame_images ONLY (preserving first/last frame lock).
      // 2) If frame_images alone failed on an R2V-only model, retry with input_references ONLY (preserving face image).
      if (!env.projectBudget && !upstreamRes.ok
        && supply.provider === "aihubmix"
        && (upstreamRes.status === 400 || upstreamRes.status === 422)
        && /unsupported_input_combination|schema_violation|frame_images|input_references/i.test(rawText)
        && wireBody && (wireBody.frame_images || wireBody.input_references)) {
        if (wireBody.frame_images && wireBody.input_references) {
          const framesOnly = { ...wireBody };
          delete framesOnly.input_references;
          const r1 = await upstreamFetch(submitURL, {
            method: "POST",
            headers,
            body: JSON.stringify(framesOnly),
          }, UPSTREAM_TIMEOUTS.media);
          const t1 = await r1.text();
          if (r1.ok || r1.status < 500) {
            upstreamRes = r1;
            rawText = t1;
            lastBodyObj = framesOnly;
          }
        }
        if (!upstreamRes.ok
          && (upstreamRes.status === 400 || upstreamRes.status === 422)
          && /unsupported_input_combination|schema_violation|frame_images/i.test(rawText)
          && lastBodyObj?.frame_images && (safeRefImages.length > 0 || safeFirstFrame)) {
          const refsOnly = { ...lastBodyObj };
          const fallbackRefs = safeRefImages.length > 0
            ? safeRefImages
            : [safeFirstFrame].filter(Boolean);
          delete refsOnly.frame_images;
          refsOnly.input_references = fallbackRefs.slice(0, 4).map((url) => ({ type: "image_url", url }));
          const r2 = await upstreamFetch(submitURL, {
            method: "POST",
            headers,
            body: JSON.stringify(refsOnly),
          }, UPSTREAM_TIMEOUTS.media);
          const t2 = await r2.text();
          if (r2.ok || r2.status < 500) {
            upstreamRes = r2;
            rawText = t2;
            lastBodyObj = refsOnly;
          }
        }
      }

      if (!env.projectBudget && !upstreamRes.ok && fallbackRequest && fallbackRequest.statuses.includes(upstreamRes.status)) {
        const retryRes = await upstreamFetch(fallbackRequest.url, {
          method: "POST",
          headers,
          body: JSON.stringify(fallbackRequest.body),
        }, UPSTREAM_TIMEOUTS.media);
        const retryText = await retryRes.text();
        if (retryRes.ok || retryRes.status < 500) {
          upstreamRes = retryRes;
          rawText = retryText;
          submitURL = storedVideoBase = fallbackRequest.url;
          lastBodyObj = fallbackRequest.body;
        }
      }
    }

    // Safety net: if an upstream model strictly rejects an invalid duration (e.g. kling-video-o1 rejecting 15s),
    // automatically clamp down to the nearest standard tier (10s or 5s) and retry once.
    if (!env.projectBudget && !upstreamRes.ok
      && (upstreamRes.status === 400 || upstreamRes.status === 422)
      && /duration.*invalid|invalid.*duration|unsupported.*duration|duration.*must be|duration value/i.test(rawText)
      && lastBodyObj && lastHeaders) {
      const curDur = Number(lastBodyObj.duration ?? lastBodyObj.seconds ?? paramCheck.seconds ?? 0);
      if (Number.isFinite(curDur) && curDur > 5) {
        const fallbackDur = curDur > 10 ? 10 : 5;
        const clampedBody = { ...lastBodyObj };
        if ("duration" in clampedBody) clampedBody.duration = fallbackDur;
        if ("seconds" in clampedBody) clampedBody.seconds = typeof clampedBody.seconds === "string" ? String(fallbackDur) : fallbackDur;
        const durRetryRes = await upstreamFetch(submitURL, {
          method: "POST",
          headers: lastHeaders,
          body: JSON.stringify(clampedBody),
        }, UPSTREAM_TIMEOUTS.media);
        const durRetryText = await durRetryRes.text();
        if (durRetryRes.ok || durRetryRes.status < 500) {
          upstreamRes = durRetryRes;
          rawText = durRetryText;
          lastBodyObj = clampedBody;
          if (durRetryRes.ok) {
            paramCheck.seconds = fallbackDur;
            paramCheck.secondsStr = String(fallbackDur);
          }
        }
      }
    }

    // Safety net: if an upstream model strictly rejects an optional audio parameter (400/422), strip it and retry once.
    if (!env.projectBudget && !upstreamRes.ok
      && (upstreamRes.status === 400 || upstreamRes.status === 422)
      && /unknown|unrecognized|unsupported|invalid|extra_forbidden|not allowed/i.test(rawText)
      && /\b(sound|audio|generate_audio|generateAudio)\b/i.test(rawText)
      && lastBodyObj && lastHeaders) {
      const { stripped, changed } = stripAudioFields(lastBodyObj);
      if (changed) {
        const stripRetryRes = await upstreamFetch(submitURL, {
          method: "POST",
          headers: lastHeaders,
          body: JSON.stringify(stripped),
        }, UPSTREAM_TIMEOUTS.media);
        const stripRetryText = await stripRetryRes.text();
        upstreamRes = stripRetryRes;
        rawText = stripRetryText;
        lastBodyObj = stripped;
      }
    }

    // Safety net: if ByteDance/Volcengine rejects a photorealistic face image with doubao_real_person_required,
    // automatically strip image reference fields and retry ONCE on the exact same model as text-to-video.
    if (!env.projectBudget && !upstreamRes.ok
      && (upstreamRes.status === 400 || upstreamRes.status === 422 || upstreamRes.status === 403)
      && /doubao_real_person_required|real[-_ ]?person/i.test(rawText)
      && allowRealPersonTextFallback
      && lastBodyObj && lastHeaders) {
      const { stripped, changed } = stripImageRefFields(lastBodyObj);
      if (changed) {
        const rpRetryRes = await upstreamFetch(submitURL, {
          method: "POST",
          headers: lastHeaders,
          body: JSON.stringify(stripped),
        }, UPSTREAM_TIMEOUTS.media);
        const rpRetryText = await rpRetryRes.text();
        upstreamRes = rpRetryRes;
        rawText = rpRetryText;
        lastBodyObj = stripped;
        if (rpRetryRes.ok) {
          realPersonRefStripped = true;
        }
      }
    }

    if (!upstreamRes.ok) {
      const { clean, code } = sanitizeErrorMessage(upstreamRes.status, rawText, supply);
      if (!isExempt || idempotencyKey) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: `video_submit_http_${upstreamRes.status}` });
      const upstreamOutOfFunds = isUpstreamBalanceError(upstreamRes.status, rawText);
      const asyncDisabled = supply.provider === "aihubmix" && upstreamRes.status === 403
        && /async_not_enabled|does not support asynchronous calls/i.test(rawText);
      const isDoubaoRealPerson = /doubao_real_person_required|real[-_ ]?person/i.test(rawText);
      const isEndpointClosed = /endpoint.*currently closed|temporarily unavailable|ModelNotOpen|endpoint.*not found/i.test(rawText);
      const errMsg = upstreamOutOfFunds
        ? "上游 API 余额不足，请管理员前往上游控制台充值（非 App 钱包余额问题）。"
        : isDoubaoRealPerson
          ? "即梦 Seedance 检测到真人照片素材，需先在火山方舟完成真人认证；建议本镜改选「可灵 3.0 Omni」「通义万相 Wan 3.0」「阿里 HappyWan」或「海螺 H3」直接锁脸出片，本次未扣费。"
          : asyncDisabled
            ? "本内置通道所用的 AIHubMix 账号尚未开启异步任务，请管理员检查上游设置。本次未扣费。"
            : isEndpointClosed
              ? `「${model.displayName || model.id}」上游节点当前已关闭或维护中，请切换「即梦 Seedance 1.5 Pro / 2.0 Mini / 通义万相 Wan 3.0 / 可灵 3.0 Omni」重试，本次未扣费。`
              : `上游视频接口拒绝提交（${clean}），本次未扣费。`;
      await upsertWorkFromGatewayTask(env, {
        id: workID,
        userID: user.id,
        workType: "video",
        title: prompt.slice(0, 48),
        prompt,
        modelID: model.id,
        params: workParams,
        status: "failed",
        progress: 0,
        errorMessage: errMsg,
      });
      return json({
        error: errMsg,
        code: upstreamOutOfFunds ? "upstream_balance_insufficient" : (isDoubaoRealPerson ? "doubao_real_person_required" : (asyncDisabled ? "upstream_async_not_enabled" : (isEndpointClosed ? "upstream_endpoint_closed" : (code || `upstream_http_${upstreamRes.status}`)))),
        workID,
        modelID: model.id,
        endpoint: submitURL,
        httpStatus: upstreamRes.status,
      }, upstreamOutOfFunds ? 502 : (upstreamRes.status >= 400 && upstreamRes.status < 500 ? upstreamRes.status : 502));
    }

    let created;
    try { created = JSON.parse(rawText); } catch {
      if (!isExempt || idempotencyKey) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: "video_invalid_json" });
      return json({ error: "上游视频接口返回无法解析的响应，本次未扣费。", code: "invalid_upstream_response" }, 502);
    }

    const upstreamJobID = String(
      created.id || created.data?.task_id || created.task_id || created.request_id || created.name || ""
    ).trim();
    if (!upstreamJobID) {
      if (!isExempt || idempotencyKey) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: "video_missing_job_id" });
      return json({ error: "上游视频接口未返回任务编号，本次未扣费。", code: "invalid_job_response" }, 502);
    }

    const localJobID = `VID-${randomCode(12)}`;
    const rawInitSt = String(created.status || created.data?.task_status || "queued").toLowerCase();
    const initialStatus = (["cancelled", "canceled", "expired"].includes(rawInitSt)) ? "failed" : (rawInitSt === "pending" || rawInitSt === "submitted") ? "queued" : (rawInitSt === "processing" || rawInitSt === "running" ? "in_progress" : (rawInitSt === "succeed" || rawInitSt === "succeeded" ? "completed" : rawInitSt));
    const initialProgress = Number(created.progress || 0);
    const createdOutputURL = created.output?.[0]?.content_url || created.output?.find?.((o) => o?.content_url || o?.url)?.content_url || created.url || created.output?.find?.((o) => o?.url)?.url || created.data?.task_result?.videos?.[0]?.url || created.content?.video_url || null;

    const syncedWorkID = await saveVideoJob(env, submission, {
      localJobID, upstreamJobID, route: effectiveRoute, base: storedVideoBase, prompt,
      seconds: paramCheck.seconds, size: paramCheck.size, status: initialStatus, progress: initialProgress,
      downloadURL: createdOutputURL,
      params: { resolution: rateInfo.resolvedResolution, ...(realPersonRefStripped ? { realPersonRefStripped: true } : {}) },
    });

    // A synchronous terminal result may have no later provider poll.
    // Persist the job first, so recovery can still find the original ID.
    let billing = null;
    if (env.projectBudget && ["completed", "failed"].includes(initialStatus)) {
      const job = await env.DB.prepare(
        "SELECT * FROM video_jobs WHERE id = ? AND user_id = ?"
      ).bind(localJobID, user.id).first();
      billing = await finalizeVideoBilling(env, job, initialStatus);
    }

    return json({
      id: localJobID,
      workID: syncedWorkID,
      upstreamJobID,
      upstreamRoute: effectiveRoute,
      model: model.id,
      endpoint: submitURL,
      status: initialStatus,
      ...(billing ? { billing } : {}),
      progress: initialProgress,
      seconds: paramCheck.secondsStr,
      size: paramCheck.size,
      resolution: rateInfo.resolvedResolution,
      unitPriceYuan: rateInfo.perSecondYuan,
      officialUnitUSD: rateInfo.officialPerSecondUSD,
      reservedYuan: isExempt ? 0 : microsToYuan(reserveMicros),
      adminExempt: isExempt,
      ...(realPersonRefStripped ? { realPersonRefStripped: true } : {}),
    });
  } catch (err) {
    if (err instanceof ProjectBudgetError) throw err;
    if (!isExempt || idempotencyKey) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: "video_submit_exception" });
    return json({
      error: `提交视频任务失败（${redactUpstreamDiagnostic(err?.message || err, supply.key, supply.extraHeaders).slice(0, 160)}），本次未扣费。`,
      code: "upstream_network_error",
      modelID: model.id,
      endpoint: submitURL,
    }, 502);
  }
}

function extractGeminiInteractionVideoPart(data) {
  const steps = Array.isArray(data?.steps) ? data.steps : [];
  for (const step of steps) {
    const content = Array.isArray(step?.content) ? step.content : [];
    for (const part of content) {
      if (part?.type === "video" || String(part?.mime_type || "").startsWith("video/")) {
        if (part.uri || part.data) return part;
      }
    }
  }
  const outputs = Array.isArray(data?.outputs) ? data.outputs : [];
  for (const part of outputs) {
    if (part?.type === "video" || String(part?.mime_type || "").startsWith("video/")) {
      if (part.uri || part.data) return part;
    }
  }
  return null;
}

/**
 * GET /v1/videos — Lists authenticated user's video jobs (supports ?status=active&limit=30)
 * so clients can recover in-flight cloud renders after lock screen, disconnect, or app restart.
 */
export async function handleListVideoJobs(request, env, { json, authenticateUser }) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权。" }, 401);

  const url = new URL(request.url);
  const statusFilter = String(url.searchParams.get("status") || "").trim().toLowerCase();
  const limitRaw = Number(url.searchParams.get("limit") || 30);
  const limit = Number.isFinite(limitRaw) ? Math.max(1, Math.min(100, Math.floor(limitRaw))) : 30;

  let stmt;
  if (statusFilter === "active") {
    stmt = env.DB.prepare(
      `SELECT id, model_id, status, progress, seconds, size, upstream_route,
              estimated_cost_micros, work_id, error_message, created_at, updated_at
       FROM video_jobs
       WHERE user_id = ? AND status IN ('queued', 'in_progress', 'pending', 'processing', 'submitted')
       ORDER BY created_at DESC
       LIMIT ?`
    ).bind(user.id, limit);
  } else {
    stmt = env.DB.prepare(
      `SELECT id, model_id, status, progress, seconds, size, upstream_route,
              estimated_cost_micros, work_id, error_message, created_at, updated_at
       FROM video_jobs
       WHERE user_id = ?
       ORDER BY created_at DESC
       LIMIT ?`
    ).bind(user.id, limit);
  }
  const { results } = await stmt.all();
  const jobs = (results || []).map((row) => ({
    id: row.id,
    model: row.model_id,
    status: row.status,
    progress: Number(row.progress || 0),
    seconds: Number(row.seconds || 0),
    size: row.size || null,
    upstreamRoute: row.upstream_route || null,
    estimatedCostYuan: microsToYuan(Number(row.estimated_cost_micros || 0)),
    workID: row.work_id || null,
    error: row.error_message || null,
    createdAt: row.created_at || null,
    updatedAt: row.updated_at || null,
  }));
  return json({ jobs });
}

/**
 * POST /v1/drama/model-quality — Records a shot QA outcome into model_quality_stats.
 * When `jobID` is provided, deduplicates strictly by `job_id` (re-running QA updates the existing sample
 * without inflating `attempts`) and prefers real settled `billing_reservations.actual_micros` over client estimates.
 */
export async function handleReportDramaModelQuality(request, env, { json, authenticateUser }) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权。" }, 401);

  let body;
  try { body = await request.json(); } catch { return json({ error: "请求 JSON 格式不正确。" }, 400); }

  let modelID = String(body.modelID || body.model_id || "").trim().slice(0, 120);
  const sceneCategory = String(body.sceneCategory || body.scene_category || "多人对白").trim().slice(0, 60);
  const jobID = String(body.jobID || body.job_id || "").trim().slice(0, 120);
  let upstreamRoute = body.upstreamRoute || body.upstream_route ? String(body.upstreamRoute || body.upstream_route).trim().slice(0, 80) : null;
  const failureReason = body.failureReason || body.failure_reason ? String(body.failureReason || body.failure_reason).trim().slice(0, 240) : null;
  if (!modelID && !jobID) return json({ error: "缺少 modelID。" }, 400);

  const passed = body.passed === true || body.status === "passed";
  const passedInt = passed ? 1 : 0;
  const qaScoreRaw = Number(body.qaScore ?? (passed ? 0.9 : 0.35));
  const qaScore = Number.isFinite(qaScoreRaw) ? Math.max(0, Math.min(1, qaScoreRaw)) : (passed ? 0.9 : 0.35);
  const billedSecondsRaw = Number(body.billedSeconds ?? body.seconds ?? 5);
  let billedSeconds = Number.isFinite(billedSecondsRaw) ? Math.max(1, Math.min(60, billedSecondsRaw)) : 5;
  const costYuanRaw = Number(body.costYuan ?? 0);
  let costMicros = Number.isFinite(costYuanRaw) && costYuanRaw >= 0 ? yuanToMicros(costYuanRaw) : 0;

  let settlementVerified = false;
  if (jobID) {
    // Prefer authoritative server-side video_jobs & credit_reservations records when available
    const jobRow = await env.DB.prepare(
      `SELECT vj.model_id, vj.upstream_route, vj.seconds, vj.estimated_cost_micros,
              cr.actual_micros AS settled_micros, cr.status AS reservation_status
       FROM video_jobs vj
       LEFT JOIN credit_reservations cr ON cr.id = vj.reservation_id
       WHERE vj.id = ? AND vj.user_id = ?`
    ).bind(jobID, user.id).first();
    if (jobRow) {
      if (jobRow.model_id) modelID = String(jobRow.model_id).trim().slice(0, 120);
      if (jobRow.upstream_route) upstreamRoute = String(jobRow.upstream_route).trim().slice(0, 80);
      const jobSec = Number(jobRow.seconds || 0);
      if (Number.isFinite(jobSec) && jobSec > 0) billedSeconds = Math.max(1, Math.min(60, jobSec));
      if (jobRow.reservation_status === "settled" && Number.isFinite(Number(jobRow.settled_micros))) {
        costMicros = Math.max(0, Number(jobRow.settled_micros));
        settlementVerified = true;
      } else if (Number.isFinite(Number(jobRow.estimated_cost_micros)) && Number(jobRow.estimated_cost_micros) > 0) {
        costMicros = Math.max(0, Number(jobRow.estimated_cost_micros));
      }
    }
    if (!modelID) return json({ error: "缺少 modelID。" }, 400);

    const existing = await env.DB.prepare(
      `SELECT model_id, scene_category, passed, qa_score, billed_seconds, cost_micros
       FROM model_quality_samples WHERE job_id = ?`
    ).bind(jobID).first();

    if (existing) {
      const oldPassed = Number(existing.passed || 0);
      const oldScore = Number(existing.qa_score || 0);
      const oldSec = Number(existing.billed_seconds || 0);
      const oldCost = Number(existing.cost_micros || 0);
      const oldModelID = String(existing.model_id);
      const oldCategory = String(existing.scene_category);

      await env.DB.prepare(
        `UPDATE model_quality_samples
         SET model_id = ?, upstream_route = ?, scene_category = ?, passed = ?, qa_score = ?,
             billed_seconds = ?, cost_micros = ?, failure_reason = ?, updated_at = datetime('now')
         WHERE job_id = ?`
      ).bind(modelID, upstreamRoute, sceneCategory, passedInt, qaScore, billedSeconds, costMicros, failureReason, jobID).run();

      if (oldModelID === modelID && oldCategory === sceneCategory) {
        await env.DB.prepare(
          `UPDATE model_quality_stats
           SET passed_count = MAX(0, passed_count + ?),
               total_qa_score = MAX(0, total_qa_score + ?),
               total_billed_seconds = MAX(0, total_billed_seconds + ?),
               total_cost_micros = MAX(0, total_cost_micros + ?),
               updated_at = datetime('now')
           WHERE model_id = ? AND scene_category = ?`
        ).bind(
          passedInt - oldPassed,
          qaScore - oldScore,
          billedSeconds - oldSec,
          costMicros - oldCost,
          modelID,
          sceneCategory
        ).run();
      } else {
        await env.DB.prepare(
          `UPDATE model_quality_stats
           SET attempts = MAX(0, attempts - 1),
               passed_count = MAX(0, passed_count - ?),
               total_qa_score = MAX(0, total_qa_score - ?),
               total_billed_seconds = MAX(0, total_billed_seconds - ?),
               total_cost_micros = MAX(0, total_cost_micros - ?),
               updated_at = datetime('now')
           WHERE model_id = ? AND scene_category = ?`
        ).bind(oldPassed, oldScore, oldSec, oldCost, oldModelID, oldCategory).run();
        await env.DB.prepare(
          `INSERT INTO model_quality_stats (model_id, scene_category, attempts, passed_count, total_qa_score, total_billed_seconds, total_cost_micros, updated_at)
           VALUES (?, ?, 1, ?, ?, ?, ?, datetime('now'))
           ON CONFLICT(model_id, scene_category) DO UPDATE SET
             attempts = attempts + 1,
             passed_count = passed_count + excluded.passed_count,
             total_qa_score = total_qa_score + excluded.total_qa_score,
             total_billed_seconds = total_billed_seconds + excluded.total_billed_seconds,
             total_cost_micros = total_cost_micros + excluded.total_cost_micros,
             updated_at = datetime('now')`
        ).bind(modelID, sceneCategory, passedInt, qaScore, billedSeconds, costMicros).run();
      }

      return json({
        ok: true,
        deduplicated: true,
        settlementVerified,
        jobID,
        modelID,
        upstreamRoute,
        sceneCategory,
        passed,
        costYuan: microsToYuan(costMicros),
      });
    }

    await env.DB.prepare(
      `INSERT INTO model_quality_samples (job_id, user_id, model_id, upstream_route, scene_category, passed, qa_score, billed_seconds, cost_micros, failure_reason, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, datetime('now'), datetime('now'))`
    ).bind(jobID, user.id, modelID, upstreamRoute, sceneCategory, passedInt, qaScore, billedSeconds, costMicros, failureReason).run();
  }

  await env.DB.prepare(
    `INSERT INTO model_quality_stats (model_id, scene_category, attempts, passed_count, total_qa_score, total_billed_seconds, total_cost_micros, updated_at)
     VALUES (?, ?, 1, ?, ?, ?, ?, datetime('now'))
     ON CONFLICT(model_id, scene_category) DO UPDATE SET
       attempts = attempts + 1,
       passed_count = passed_count + excluded.passed_count,
       total_qa_score = total_qa_score + excluded.total_qa_score,
       total_billed_seconds = total_billed_seconds + excluded.total_billed_seconds,
       total_cost_micros = total_cost_micros + excluded.total_cost_micros,
       updated_at = datetime('now')`
  ).bind(modelID, sceneCategory, passedInt, qaScore, billedSeconds, costMicros).run();

  return json({
    ok: true,
    deduplicated: false,
    settlementVerified,
    jobID: jobID || null,
    modelID,
    upstreamRoute,
    sceneCategory,
    passed,
    costYuan: microsToYuan(costMicros),
  });
}

/**
 * GET /v1/drama/model-leaderboard — Returns per-category qualified cost per second ranking.
 */
export async function handleGetDramaModelLeaderboard(request, env, { json, authenticateUser }) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权。" }, 401);

  const url = new URL(request.url);
  const categoryFilter = String(url.searchParams.get("category") || "").trim();
  const stmt = categoryFilter
    ? env.DB.prepare(
        `SELECT model_id, scene_category, attempts, passed_count, total_qa_score, total_billed_seconds, total_cost_micros, updated_at
         FROM model_quality_stats WHERE scene_category = ?`
      ).bind(categoryFilter)
    : env.DB.prepare(
        `SELECT model_id, scene_category, attempts, passed_count, total_qa_score, total_billed_seconds, total_cost_micros, updated_at
         FROM model_quality_stats`
      );
  const { results } = await stmt.all();

  const items = (results || []).map((row) => {
    const attempts = Math.max(0, Number(row.attempts || 0));
    const passedCount = Math.max(0, Number(row.passed_count || 0));
    const billedSec = Math.max(1, Number(row.total_billed_seconds || 1));
    const costMicros = Math.max(0, Number(row.total_cost_micros || 0));
    const rawYuanPerSec = costMicros > 0 ? microsToYuan(costMicros) / billedSec : 0.85;
    const effectivePassRate = Math.max(0.25, Math.min(1.0, (passedCount + 1.5) / (attempts + 2.0)));
    const qualifiedYuanPerSec = rawYuanPerSec / effectivePassRate;
    return {
      modelID: row.model_id,
      sceneCategory: row.scene_category,
      attempts,
      passedCount,
      averageQAScore: attempts > 0 ? Number((Number(row.total_qa_score || 0) / attempts).toFixed(3)) : 0.8,
      rawYuanPerSecond: Number(rawYuanPerSec.toFixed(4)),
      effectivePassRate: Number(effectivePassRate.toFixed(4)),
      effectiveQualifiedYuanPerSecond: Number(qualifiedYuanPerSec.toFixed(4)),
      updatedAt: row.updated_at || null,
    };
  }).sort((a, b) => a.effectiveQualifiedYuanPerSecond - b.effectiveQualifiedYuanPerSecond);

  return json({ items });
}

// Use the submission-time reservation even when polling from a device
// without project headers. Never create a charge on a late, expired job.
async function finalizeVideoBilling(env, job, status, errorMsg, repair = false) {
  if (status !== "completed" && status !== "failed") return null;
  const row = await env.DB.prepare(
    "SELECT reserved_micros, project_id, status FROM credit_reservations WHERE id = ? AND user_id = ?"
  ).bind(job.reservation_id, job.user_id).first();
  if (repair && (!row?.project_id || row.status !== "reserved")) return null;
  const exempt = Boolean(Number(job.is_admin_exempt));
  if (status === "failed") {
    if (!exempt || row?.project_id) {
      await releaseReservationAtomic(env, {
        reservationID: job.reservation_id, userID: job.user_id, reason: errorMsg || "video_failed",
      });
    }
    return null;
  }
  if (row?.project_id && ["expired", "released"].includes(row.status)) {
    return { reservationID: job.reservation_id, costYuan: 0, released: true };
  }
  const fields = {
    userID: job.user_id, kind: "video", provider: job.upstream_route, model: job.model_id,
    note: `视频生成 · ${job.seconds}s (${job.size})`,
  };
  if (exempt) {
    return recordAdminExemptUsage(env, {
      ...fields, reservationID: row?.project_id ? job.reservation_id : null,
      upstreamCostMicros: Number(job.estimated_cost_micros || 0),
    });
  }
  return settleReservationAtomic(env, {
    ...fields, reservationID: job.reservation_id, actualMicros: Number(row?.reserved_micros || 0),
  });
}

/**
 * GET /v1/videos/:id — Polls real upstream video job progress; settles credit ONCE on completion or releases on failure.
 */
export async function handleManagedVideoStatus(request, env, jobID, { json, authenticateUser }) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权。" }, 401);

  const job = await env.DB.prepare(
    "SELECT * FROM video_jobs WHERE id = ? AND user_id = ?"
  ).bind(jobID, user.id).first();
  if (!job) return json({ error: "未找到该视频任务。" }, 404);

  if (job.status === "completed" || job.status === "failed") {
    // Repair an interrupted synchronous settlement, never poll or resubmit.
    const billing = await finalizeVideoBilling(env, job, job.status, job.error_message, true);
    return json({
      ...(billing ? { billing } : {}),
      id: job.id,
      workID: job.work_id || null,
      model: job.model_id,
      status: job.status,
      progress: job.progress,
      seconds: String(job.seconds),
      size: job.size,
      error: job.error_message || null,
      contentPath: job.status === "completed" ? `/v1/videos/${encodeURIComponent(job.id)}/content` : null,
    });
  }

  const supply = buildUpstreamSupplyEndpoints(job.upstream_route, env);
  if (!supply) return json({ error: "上游视频通道密钥已不可用。" }, 503);

  const isKlingOfficial = supply.style === "kling_official";
  const isVolcengineArk = supply.style === "volcengine_ark";
  const isGeminiInteractions = supply.style === "gemini" && (
    String(job.upstream_base_url || "").includes("/v1beta/interactions") ||
    String(job.model_id || "").toLowerCase().startsWith("gemini-omni-")
  );
  const pollBase = String(job.upstream_base_url || "").includes("/videos") || isVolcengineArk
    ? String(job.upstream_base_url).replace(/\/+$/, "")
    : (supply.videoPollBaseURL || supply.videosURL || `${supply.baseOrigin}/v1/videos`);

  const pollURL = isGeminiInteractions
    ? `${supply.baseOrigin}/v1beta/interactions/${encodeURIComponent(job.upstream_job_id)}`
    : supply.style === "gemini"
      ? `${supply.baseOrigin}/v1beta/${job.upstream_job_id.replace(/^\/+/, "")}`
      : `${pollBase}/${encodeURIComponent(job.upstream_job_id)}`;
  const headers = { Accept: "application/json", ...(supply.extraHeaders || {}) };
  if (isKlingOfficial) {
    const jwt = await buildKlingAuthToken(supply);
    headers.Authorization = `Bearer ${jwt}`;
  } else if (supply.style === "gemini") {
    headers["x-goog-api-key"] = supply.key;
  } else {
    headers.Authorization = `Bearer ${supply.key}`;
  }

  const res = await upstreamFetch(pollURL, { method: "GET", headers }, UPSTREAM_TIMEOUTS.poll);
  const rawText = await res.text();
  if (!res.ok) {
    const { clean } = sanitizeErrorMessage(res.status, rawText, supply);
    return json({ error: `查询视频进度失败（${clean}）`, code: `poll_http_${res.status}` }, 502);
  }

  let data;
  try { data = JSON.parse(rawText); } catch {
    return json({ error: "上游视频状态响应无法解析。" }, 502);
  }

  let status = "in_progress";
  let progress = Number(data.progress || job.progress || 10);
  let errorMsg = null;
  let lastFrameURL = null;
  let upstreamVideoID = null;
  let downloadURL = data.output?.[0]?.content_url || data.output?.find?.((o) => o?.content_url || o?.url)?.content_url || data.url || data.video?.url || data.output?.find?.((o) => o?.url)?.url || job.download_url || null;

  if (isKlingOfficial) {
    const parsedK = parseKlingTaskStatus(data);
    status = parsedK.status;
    progress = parsedK.progress;
    downloadURL = parsedK.downloadURL || downloadURL;
    upstreamVideoID = parsedK.upstreamVideoID || null;
    errorMsg = parsedK.errorMsg;
  } else if (isVolcengineArk) {
    const parsedA = parseArkTaskStatus(data);
    status = parsedA.status;
    progress = parsedA.progress;
    downloadURL = parsedA.downloadURL || downloadURL;
    lastFrameURL = parsedA.lastFrameURL || null;
    errorMsg = parsedA.errorMsg;
  } else if (isGeminiInteractions) {
    const rawSt = String(data.status || "in_progress").toLowerCase();
    const part = extractGeminiInteractionVideoPart(data);
    if (rawSt === "failed" || rawSt === "cancelled") {
      status = "failed";
      errorMsg = data.error?.message || "Gemini Omni 视频渲染失败。";
    } else if (rawSt === "completed" || part) {
      status = "completed";
      progress = 100;
      if (part?.uri) downloadURL = part.uri;
    } else {
      status = (rawSt === "queued" || rawSt === "pending") ? "queued" : "in_progress";
    }
  } else if (supply.style === "gemini") {
    if (data.done) {
      if (data.error?.message) {
        status = "failed";
        errorMsg = data.error.message;
      } else {
        status = "completed";
        progress = 100;
        downloadURL = data.response?.generateVideoResponse?.generatedSamples?.[0]?.video?.uri || downloadURL;
      }
    }
  } else {
    const rawSt = String(data.status || "in_progress").toLowerCase();
    if (rawSt === "completed" || rawSt === "succeeded") {
      status = "completed";
      progress = 100;
    } else if (rawSt === "failed" || rawSt === "cancelled" || rawSt === "canceled" || rawSt === "expired") {
      status = "failed";
      errorMsg = typeof data.error === "string"
        ? data.error
        : (data.error?.message || "上游视频渲染失败。");
    } else {
      status = (rawSt === "queued" || rawSt === "pending") ? "queued" : "in_progress";
    }
  }

  if (errorMsg) errorMsg = redactUpstreamDiagnostic(errorMsg, supply.key, supply.extraHeaders).slice(0, 320);
  const billingReceipt = await finalizeVideoBilling(env, job, status, errorMsg);

  const clampedProgress = Math.max(0, Math.min(100, Math.round(progress)));
  const updated = await env.DB.prepare(
    "UPDATE video_jobs SET status = ?, progress = ?, download_url = ?, error_message = ?, updated_at = datetime('now') WHERE id = ? AND status NOT IN ('completed','failed')"
  ).bind(status, clampedProgress, downloadURL, errorMsg, job.id).run();

  if (job.work_id && updated.meta?.changes !== 0) {
    await env.DB.prepare(
      "UPDATE user_works SET status = ?, progress = ?, error_message = ?, updated_at = datetime('now') WHERE id = ? AND user_id = ?"
    ).bind(status, clampedProgress, errorMsg, job.work_id, user.id).run();
  }

  return json({
    id: job.id,
    workID: job.work_id || null,
    upstreamJobID: job.upstream_job_id,
    upstreamVideoID,
    upstreamRoute: job.upstream_route,
    model: job.model_id,
    status,
    progress: clampedProgress,
    seconds: String(job.seconds),
    size: job.size,
    error: errorMsg,
    lastFrameURL,
    contentPath: status === "completed" ? `/v1/videos/${encodeURIComponent(job.id)}/content` : null,
    billing: billingReceipt,
  });
}

/**
 * GET /v1/videos/:id/content — Streams validated MP4 bytes back to the authenticated owner.
 */
export async function handleManagedVideoContent(request, env, jobID, { json, authenticateUser }) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权。" }, 401);

  const job = await env.DB.prepare(
    "SELECT * FROM video_jobs WHERE id = ? AND user_id = ?"
  ).bind(jobID, user.id).first();
  if (!job) return json({ error: "未找到该视频任务。" }, 404);
  if (job.status !== "completed") {
    return json({ error: `视频尚未生成完成（当前状态：${job.status}）。`, code: "video_not_ready" }, 202);
  }

  // Serve directly from private R2 when already archived for cross-device fast replay
  if (job.work_id && isWorksObjectStorageConfigured(env)) {
    const workRow = await env.DB.prepare(
      "SELECT asset_object_key, asset_size_bytes, asset_sha256 FROM user_works WHERE id = ? AND user_id = ?"
    ).bind(job.work_id, user.id).first();
    if (workRow?.asset_object_key) {
      const cachedObj = await env.WORKS_BUCKET.get(workRow.asset_object_key);
      if (cachedObj) {
        const body = cachedObj.body ?? (await cachedObj.arrayBuffer());
        return new Response(body, {
          status: 200,
          headers: {
            "Content-Type": "video/mp4",
            "Content-Disposition": `attachment; filename="wumind_${job.id}.mp4"`,
            "Cache-Control": "private, max-age=3600",
            ...(workRow.asset_sha256 ? { "X-Asset-SHA256": workRow.asset_sha256 } : {}),
          },
        });
      }
    }
  }

  async function archiveVideoBytesIfPossible(bytes) {
    if (!job.work_id) return;
    if (isWorksObjectStorageConfigured(env)) {
      try {
        const stored = await storeWorkBinaryInR2(env, {
          userID: user.id,
          workID: job.work_id,
          bytes,
          mimeType: "video/mp4",
          kind: "asset",
        });
        await env.DB.prepare(
          `UPDATE user_works
           SET asset_object_key = ?, asset_mime = 'video/mp4', asset_size_bytes = ?, asset_sha256 = ?,
               asset_base64 = NULL, asset_sync_state = 'synced', updated_at = datetime('now')
           WHERE id = ? AND user_id = ?`
        ).bind(stored.objectKey, stored.sizeBytes, stored.sha256, job.work_id, user.id).run();
      } catch {}
    } else {
      await env.DB.prepare(
        "UPDATE user_works SET asset_mime = 'video/mp4', asset_size_bytes = ?, asset_sync_state = 'storage_unconfigured', updated_at = datetime('now') WHERE id = ? AND user_id = ?"
      ).bind(bytes.byteLength, job.work_id, user.id).run();
    }
  }

  const supply = buildUpstreamSupplyEndpoints(job.upstream_route, env);
  if (!supply) return json({ error: "上游视频通道密钥已不可用。" }, 503);

  const isGeminiInteractions = supply.style === "gemini" && (
    String(job.upstream_base_url || "").includes("/v1beta/interactions") ||
    String(job.model_id || "").toLowerCase().startsWith("gemini-omni-")
  );

  // Gemini Interactions GET returns inline base64 MP4 when no download_url was cached
  if (isGeminiInteractions && (!job.download_url || !/^https:\/\//i.test(job.download_url))) {
    const getURL = `${supply.baseOrigin}/v1beta/interactions/${encodeURIComponent(job.upstream_job_id)}`;
    const res = await upstreamFetch(getURL, { method: "GET", headers: { Accept: "application/json", "x-goog-api-key": supply.key } }, UPSTREAM_TIMEOUTS.poll);
    if (!res.ok) {
      const raw = await res.text();
      const { clean } = sanitizeErrorMessage(res.status, raw, supply);
      return json({ error: `读取 Gemini Omni 视频成片失败（${clean}）`, code: "video_download_failed" }, 502);
    }
    const parsed = await res.json();
    const part = extractGeminiInteractionVideoPart(parsed);
    if (part?.data) {
      const bytes = decodeBase64Bytes(part.data);
      if (!isValidMP4Header(bytes)) {
        return json({ error: "上游返回的数据不是合法 MP4 视频文件。", code: "invalid_mp4" }, 502);
      }
      await archiveVideoBytesIfPossible(bytes);
      return new Response(bytes, {
        status: 200,
        headers: {
          "Content-Type": "video/mp4",
          "Content-Disposition": `attachment; filename="wumind_${job.id}.mp4"`,
          "Cache-Control": "private, max-age=3600",
        },
      });
    }
    if (part?.uri && /^https:\/\//i.test(part.uri)) {
      job.download_url = part.uri;
    } else {
      return json({ error: "Gemini Omni 尚未返回可下载视频内容。", code: "video_not_ready" }, 202);
    }
  }

  const videoBase = String(job.upstream_base_url || "").includes("/videos")
    ? String(job.upstream_base_url).replace(/\/+$/, "")
    : (supply.videoPollBaseURL || supply.videosURL || `${supply.baseOrigin}/v1/videos`);
  const contentURL = job.download_url && /^https:\/\//i.test(job.download_url)
    ? job.download_url
    : `${videoBase}/${encodeURIComponent(job.upstream_job_id)}/content`;

  const headers = { ...(supply.extraHeaders || {}) };
  // Only attach upstream API key when downloading from the upstream's own host (never leak key to third-party CDN!)
  const parsedContent = new URL(contentURL);
  const parsedSupply = new URL(supply.baseOrigin);
  if (parsedContent.host.toLowerCase() === parsedSupply.host.toLowerCase()) {
    if (supply.style === "kling_official") {
      const jwt = await buildKlingAuthToken(supply);
      headers.Authorization = `Bearer ${jwt}`;
    } else if (supply.style === "gemini") {
      headers["x-goog-api-key"] = supply.key;
    } else {
      headers.Authorization = `Bearer ${supply.key}`;
    }
  }

  const res = await upstreamFetch(contentURL, { method: "GET", headers }, UPSTREAM_TIMEOUTS.download);
  if (res.status === 202) {
    return json({ error: "视频成片正在封装中，请稍后重试下载。", code: "video_still_generating" }, 202);
  }
  if (!res.ok) {
    const raw = await res.text();
    const { clean } = sanitizeErrorMessage(res.status, raw, supply);
    return json({ error: `下载 MP4 成片失败（${clean}）`, code: "video_download_failed" }, 502);
  }

  const bytes = new Uint8Array(await res.arrayBuffer());
  if (!isValidMP4Header(bytes)) {
    return json({ error: "上游返回的数据不是合法 MP4 视频文件。", code: "invalid_mp4" }, 502);
  }

  await archiveVideoBytesIfPossible(bytes);

  return new Response(bytes, {
    status: 200,
    headers: {
      "Content-Type": "video/mp4",
      "Content-Disposition": `attachment; filename="yong_${job.id}.mp4"`,
      "Cache-Control": "private, max-age=3600",
    },
  });
}

/**
 * POST /v1/videos/extend — Native Kling video-extend when source job is Kling Official;
 * otherwise seamlessly submits a first-frame continuation job using lastFrameImage on Ark/AIHubMix.
 */
export async function handleManagedVideoExtend(request, env, {
  json,
  authenticateUser,
  loadCommercialConfig,
  parseAIHubMixAllowlist,
  randomCode,
}) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权，请重新登录 Yong 账号。", code: "unauthorized" }, 401);

  let body;
  try { body = await request.json(); } catch { return json({ error: "请求 JSON 格式不正确。" }, 400); }
  await bindProjectPayload(env, user.id, body);

  const sourceJobID = String(body.sourceJobID || body.source_job_id || "").trim();
  const prompt = String(body.prompt || "无缝延续上一镜画面动作、角色姿态与光影氛围").trim().slice(0, 4000);
  const seconds = Math.max(4, Math.min(15, Number(body.seconds || 5) || 5));
  const resolution = ["480p", "720p", "1080p"].includes(String(body.resolution || "").toLowerCase())
    ? String(body.resolution).toLowerCase()
    : "480p";
  const aspectRatio = ["9:16", "16:9", "3:4", "1:1"].includes(String(body.aspectRatio || body.aspect_ratio || ""))
    ? String(body.aspectRatio || body.aspect_ratio)
    : "9:16";
  const lastFrameImage = typeof body.lastFrameImage === "string" && body.lastFrameImage.trim()
    ? body.lastFrameImage.trim()
    : (typeof body.last_frame_image === "string" ? body.last_frame_image.trim() : "");

  const sourceJob = sourceJobID
    ? await env.DB.prepare("SELECT * FROM video_jobs WHERE id = ? AND user_id = ?").bind(sourceJobID, user.id).first()
    : null;
  const klingDirect = getKlingOfficialConfig(env);

  if (sourceJob && sourceJob.upstream_route === "kling_official" && klingDirect && sourceJob.upstream_job_id) {
    const config = await loadCommercialConfig(env);
    const resolved = await resolveCatalogModelForExecution(env, config, sourceJob.model_id, "video", parseAIHubMixAllowlist);
    const rateInfo = resolved.model
      ? resolveVideoPerSecondPricing(resolved.model, resolution)
      : { perSecondYuan: 0.9189, officialPerSecondUSD: 0.0845, resolvedResolution: resolution };
    const perSecondMicros = Math.max(10_000, yuanToMicros(rateInfo.perSecondYuan));
    const reserveMicros = perSecondMicros * seconds;
    const idempotencyKey = extractIdempotencyKey(request, body);
    const submission = await beginVideo(env, user, {
      idempotencyKey, modelID: sourceJob.model_id, reserveMicros, description: "视频续写", randomCode, json,
    });
    if (submission.response) return submission.response;
    const { isExempt, reservationID } = submission;

    const jwt = await buildKlingAuthToken(klingDirect);
    const extReq = buildKlingOfficialExtendRequest(klingDirect, {
      upstreamTaskID: sourceJob.upstream_job_id,
      prompt,
      duration: seconds,
      mode: resolution === "1080p" ? "pro" : "std",
    });
    const upstreamRes = await upstreamFetch(extReq.url, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${jwt}` },
      body: JSON.stringify(extReq.body),
    }, UPSTREAM_TIMEOUTS.media);
    const rawText = await upstreamRes.text();
    if (!upstreamRes.ok) {
      if (!isExempt || idempotencyKey) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: `kling_extend_http_${upstreamRes.status}` });
      const { clean } = sanitizeErrorMessage(upstreamRes.status, rawText, { key: klingDirect.secretKey, extraHeaders: {} });
      return json({ error: `可灵官方视频延长失败（${clean}），本次未扣费。`, code: "kling_extend_failed" }, 502);
    }
    const created = JSON.parse(rawText);
    const upstreamJobID = String(created.data?.task_id || created.id || "").trim();
    if (!upstreamJobID) {
      if (!isExempt || idempotencyKey) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: "kling_extend_missing_id" });
      return json({ error: "可灵未返回续写任务编号，本次未扣费。" }, 502);
    }
    const localJobID = `VID-${randomCode(12)}`;
    const workID = await saveVideoJob(env, submission, {
      localJobID, upstreamJobID, route: "kling_official", base: extReq.url, prompt,
      seconds, size: sourceJob.size || "720x1280", params: { resolution, sourceJobID },
    });
    return json({
      id: localJobID,
      workID,
      upstreamJobID,
      upstreamRoute: "kling_official",
      mode: "native_kling_extend",
      model: sourceJob.model_id,
      status: "queued",
      progress: 5,
      seconds: String(seconds),
      size: sourceJob.size || "720x1280",
      resolution,
      reservedYuan: isExempt ? 0 : microsToYuan(reserveMicros),
      adminExempt: isExempt,
    });
  }

  // Seamless fallback: first-frame continuation via POST /v1/videos (works on Ark & AIHubMix immediately!)
  const fallbackModelID = String(body.model || sourceJob?.model_id || "doubao-seedance-1-5-pro-251215").trim();
  if (!lastFrameImage) {
    return json({
      error: "请先提供原视频尾帧图片（lastFrameImage）以进行无缝续写。",
      code: "missing_last_frame",
    }, 400);
  }
  const sizeForAspect = resolution === "1080p"
    ? (aspectRatio === "16:9" ? "1920x1080" : (aspectRatio === "1:1" ? "1440x1440" : "1080x1920"))
    : (resolution === "480p"
      ? (aspectRatio === "16:9" ? "854x480" : (aspectRatio === "1:1" ? "480x480" : "480x854"))
      : (aspectRatio === "16:9" ? "1280x720" : (aspectRatio === "1:1" ? "720x720" : "720x1280")));
  const proxyReq = new Request(new URL("/v1/videos", request.url).toString(), {
    method: "POST",
    headers: request.headers,
    body: JSON.stringify({
      model: fallbackModelID,
      idempotencyKey: extractIdempotencyKey(request, body),
      prompt,
      seconds: String(seconds),
      size: sizeForAspect,
      resolution,
      aspectRatio,
      first_frame: lastFrameImage,
      returnLastFrame: true,
    }),
  });
  return await handleManagedVideoCreate(proxyReq, env, {
    json,
    authenticateUser,
    loadCommercialConfig,
    parseAIHubMixAllowlist,
    randomCode,
  });
}

/**
 * POST /v1/videos/lip-sync — Native Kling Official Lip-Sync endpoint.
 * Returns structured 503 (`official_kling_required`) until KLING_ACCESS_KEY + KLING_SECRET_KEY are set on the Worker.
 */
export async function handleManagedVideoLipSync(request, env, {
  json,
  authenticateUser,
  randomCode,
}) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权，请重新登录 Yong 账号。", code: "unauthorized" }, 401);

  const klingDirect = getKlingOfficialConfig(env);
  if (!klingDirect) {
    return json({
      error: "独立对口型需要开通可灵官方直连：请直接前往 App「管理后台 → 官方直连 API 配置」填写可灵 API Key（或旧版 Access Key 与 Secret Key，保存即生效）。当前可先使用支持原生音的模型或免费本地配音混流。",
      code: "official_kling_required",
      requiredEnvKeys: ["KLING_API_KEY", "KLING_ACCESS_KEY", "KLING_SECRET_KEY"],
    }, 503);
  }

  let body;
  try { body = await request.json(); } catch { return json({ error: "请求 JSON 格式不正确。" }, 400); }
  await bindProjectPayload(env, user.id, body);

  const sourceJobID = String(body.sourceJobID || body.source_job_id || "").trim();
  const videoURL = typeof body.videoURL === "string" ? body.videoURL.trim() : (typeof body.video_url === "string" ? body.video_url.trim() : "");
  const audioURL = typeof body.audioURL === "string" ? body.audioURL.trim() : (typeof body.audio_url === "string" ? body.audio_url.trim() : "");
  const text = String(body.text || "").trim();
  const voiceID = String(body.voiceID || body.voice_id || "zh-female-1").trim();
  const voiceSpeed = Number(body.voiceSpeed || body.voice_speed || 1.0);
  if (!text && !audioURL) {
    return json({ error: "请填写中文台词或提供音频地址以驱动对口型。", code: "missing_lip_sync_input" }, 400);
  }

  const sourceJob = sourceJobID
    ? await env.DB.prepare("SELECT * FROM video_jobs WHERE id = ? AND user_id = ?").bind(sourceJobID, user.id).first()
    : null;
  const resolvedVideoURL = videoURL || sourceJob?.download_url || "";
  if (!resolvedVideoURL && !sourceJob?.upstream_job_id) {
    return json({ error: "找不到原视频来源，请传入 sourceJobID 或 videoURL。", code: "missing_source_video" }, 400);
  }

  const seconds = Math.max(5, Number(sourceJob?.seconds || body.seconds || 5));
  const reserveMicros = Math.max(500_000, yuanToMicros(0.65 * seconds)); // ¥0.65/s lip-sync reservation
  const idempotencyKey = extractIdempotencyKey(request, body);
  const submission = await beginVideo(env, user, {
    idempotencyKey, modelID: "kling-lip-sync", reserveMicros, description: "视频对口型", randomCode, json,
  });
  if (submission.response) return submission.response;
  const { isExempt, reservationID } = submission;

  const jwt = await buildKlingAuthToken(klingDirect);
  const lsReq = buildKlingOfficialLipSyncRequest(klingDirect, {
    upstreamVideoID: !resolvedVideoURL && sourceJob?.upstream_route === "kling_official" ? sourceJob.upstream_job_id : null,
    videoURL: resolvedVideoURL || null,
    text,
    voiceID,
    voiceSpeed,
    audioURL: audioURL || null,
  });
  const upstreamRes = await upstreamFetch(lsReq.url, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${jwt}` },
    body: JSON.stringify(lsReq.body),
  }, UPSTREAM_TIMEOUTS.media);
  const rawText = await upstreamRes.text();
  if (!upstreamRes.ok) {
    if (!isExempt || idempotencyKey) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: `kling_lipsync_http_${upstreamRes.status}` });
    const { clean } = sanitizeErrorMessage(upstreamRes.status, rawText, { key: klingDirect.secretKey, extraHeaders: {} });
    return json({ error: `可灵对口型提交失败（${clean}），本次未扣费。`, code: "kling_lipsync_failed" }, 502);
  }
  const created = JSON.parse(rawText);
  const upstreamJobID = String(created.data?.task_id || created.id || "").trim();
  if (!upstreamJobID) {
    if (!isExempt || idempotencyKey) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: "kling_lipsync_missing_id" });
    return json({ error: "可灵对口型未返回任务编号，本次未扣费。" }, 502);
  }
  const localJobID = `VID-${randomCode(12)}`;
  const workID = await saveVideoJob(env, submission, {
    localJobID, upstreamJobID, route: "kling_official", base: lsReq.url, prompt: "视频对口型",
    seconds, size: sourceJob?.size || "720x1280", params: { sourceJobID },
  });

  return json({
    id: localJobID,
    workID,
    upstreamJobID,
    upstreamRoute: "kling_official",
    model: "kling-lip-sync",
    status: "queued",
    progress: 5,
    seconds: String(seconds),
    size: sourceJob?.size || "720x1280",
    reservedYuan: isExempt ? 0 : microsToYuan(reserveMicros),
    adminExempt: isExempt,
  });
}

// ============================================================================
// Managed Audio TTS (POST /v1/audio/speech) & STT (POST /v1/audio/transcriptions)
// ============================================================================

const AUDIO_TTS_MODELS = new Set(["tts-1", "tts-1-hd", "gpt-4o-mini-tts"]);
const AUDIO_STT_MODELS = new Set(["whisper-1", "gpt-4o-mini-transcribe", "gpt-4o-transcribe"]);

function resolveAudioSupply(env) {
  const aihubmixKey = String(env.AIHUBMIX_API_KEY || "").trim();
  const openaiKey = String(env.OPENAI_API_KEY || "").trim();
  if (aihubmixKey) {
    const rawBase = String(env.AIHUBMIX_BASE_URL || "https://aihubmix.com").trim().replace(/\/+$/, "");
    const baseOrigin = rawBase.endsWith("/v1") ? rawBase.slice(0, -3) : rawBase;
    return { provider: "aihubmix", baseOrigin, key: aihubmixKey, extraHeaders: env.AIHUBMIX_APP_CODE ? { "APP-Code": String(env.AIHUBMIX_APP_CODE).trim() } : {} };
  }
  if (openaiKey) {
    return { provider: "openAI", baseOrigin: "https://api.openai.com", key: openaiKey, extraHeaders: {} };
  }
  return null;
}

const AUDIO_MIMES = { mp3: "audio/mpeg", wav: "audio/wav", aac: "audio/aac", opus: "audio/ogg", flac: "audio/flac" };

function speechResponse(bytes, format, model, billing, replay = false) {
  return new Response(bytes, {
    headers: {
      "Content-Type": AUDIO_MIMES[format],
      "X-WuMind-Cost-Yuan": String(billing.costYuan),
      "X-WuMind-Balance-Yuan": String(billing.balanceYuan),
      "X-WuMind-Admin-Exempt": String(Boolean(billing.adminExempt)),
      "X-WuMind-Idempotent-Replay": String(replay),
      "X-WuMind-Model": model,
      "Cache-Control": "no-store",
    },
  });
}

async function audioFingerprint(bytes) {
  return encodeUint8ArrayBase64(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)));
}

async function replayAudio(env, userID, reserve, kind, model, fingerprint, json) {
  const { reservation } = reserve;
  const cached = await expireAudioReplay(env.DB, userID, reservation) ? null : reserve.cachedResponse;
  if (reservation.kind !== kind || reservation.model_id !== model || (cached?.fingerprint && cached.fingerprint !== fingerprint)) {
    return json({ error: "请求编号已用于其他任务，未重新提交。", code: "idempotency_conflict" }, 409);
  }
  const user = await env.DB.prepare("SELECT balance_micros, reserved_micros FROM users WHERE id = ?").bind(userID).first();
  const billing = {
    promptTokens: 0, completionTokens: 0, reasoningTokens: 0,
    costYuan: 0,
    originalCostYuan: microsToYuan(reservation.actual_micros),
    balanceYuan: microsToYuan(user.balance_micros),
    availableYuan: microsToYuan(Math.max(0, user.balance_micros - user.reserved_micros)),
    adminExempt: reservation.reserved_micros === 0,
  };
  if (kind === "audio_stt" && typeof cached?.text === "string") {
    return json({ ok: true, model, text: cached.text, billing, idempotentReplay: true });
  }
  if (kind === "audio_tts" && cached?.audioBase64 && Object.hasOwn(AUDIO_MIMES, cached.format)) {
    const audio = decodeBase64BytesStrict(cached.audioBase64);
    if (audio) return speechResponse(audio.bytes, cached.format, model, billing, true);
  }
  // Old or oversized results may lack a cache. Never call the provider a second time.
  return json({
    error: "该语音任务已结算，但原结果无法恢复。未重新提交或重复扣费。",
    code: "duplicate_settled", idempotentReplay: true, billing,
  }, 409);
}

async function beginAudio(env, user, { kind, model, idempotencyKey, fingerprint, reserveMicros, randomCode, json }) {
  const exempt = isUserBillingExempt(env, user);
  let reservationID = null;
  if (!exempt || idempotencyKey) {
    const reserve = await reserveCreditAtomic(env, {
      userID: user.id, idempotencyKey, kind, modelID: model,
      reserveMicros: exempt ? 0 : reserveMicros, ttlSeconds: 300, randomCode,
    });
    if (reserve.duplicateSettled) {
      return { response: await replayAudio(env, user.id, reserve, kind, model, fingerprint, json) };
    }
    if (reserve.duplicateInFlight) {
      return { response: json({ error: "相同语音任务正在处理中，请稍候。", code: "idempotency_in_progress" }, 409) };
    }
    if (reserve.insufficient) {
      return { response: json({
        error: `可用余额不足（可用 ¥${microsToYuan(reserve.availableMicros)}，本次预估 ¥${microsToYuan(reserveMicros)}），请先充值。`,
        code: "insufficient_balance",
      }, 402) };
    }
    reservationID = reserve.reservationID;
  }
  const supply = resolveAudioSupply(env);
  const cap = exempt ? await checkAdminExemptQuota(env, user, reserveMicros) : null;
  if (!supply || (cap && !cap.allowed)) {
    const error = !supply ? { code: "upstream_key_missing", error: "网关尚未配置语音上游 Key。", status: 503 } : cap;
    if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: error.code });
    return { response: json({ error: error.error, code: error.code }, error.status) };
  }
  async function settle(payload, usage) {
    const args = {
      reservationID, userID: user.id, kind, model, provider: supply.provider, ...usage,
      responsePayload: idempotencyKey && payload ? { ...payload, fingerprint } : null,
    };
    if (exempt) return recordAdminExemptUsage(env, { ...args, upstreamCostMicros: reserveMicros });
    const billing = await settleReservationAtomic(env, { ...args, actualMicros: reserveMicros });
    return { ...billing, adminExempt: false };
  }
  return { reservationID, supply, settle };
}

export async function handleManagedAudioSpeech(request, env, { json, authenticateUser, randomCode }) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权，请先登录 WUMIND 账号。", code: "unauthorized" }, 401);

  let body;
  try { body = await request.json(); } catch { return json({ error: "请求 JSON 格式错误。" }, 400); }
  await bindProjectPayload(env, user.id, body);

  const input = String(body.input || body.text || "").trim();
  if (!input) return json({ error: "朗读文本不能为空。", code: "empty_input" }, 400);
  if (input.length > 4096) return json({ error: "单次语音合成文本不能超过 4096 字。", code: "input_too_long" }, 400);

  const requestedModel = String(body.model || "gpt-4o-mini-tts").trim();
  const model = AUDIO_TTS_MODELS.has(requestedModel) ? requestedModel : "tts-1";
  const voice = String(body.voice || "alloy").trim() || "alloy";
  const format = ["mp3", "wav", "aac", "opus", "flac"].includes(String(body.format || body.response_format || "mp3").toLowerCase())
    ? String(body.format || body.response_format || "mp3").toLowerCase()
    : "mp3";
  const rawSpeed = Number(body.speed);
  const speed = (Number.isFinite(rawSpeed) && rawSpeed > 0)
    ? Math.round(Math.max(0.7, Math.min(1.4, rawSpeed)) * 100) / 100
    : null;
  const rawInstructions = typeof body.instructions === "string"
    ? body.instructions.trim().slice(0, 400)
    : "";
  const instructions = (model === "gpt-4o-mini-tts" && rawInstructions) ? rawInstructions : "";

  // Conservative CNY retail price: ¥0.18 / 1,000 chars (min ¥0.02)
  const costYuan = Math.max(0.02, Math.round((input.length / 1000) * 0.18 * 10000) / 10000);
  const reserveMicros = yuanToMicros(costYuan);
  const idempotencyKey = extractIdempotencyKey(request, body);
  const ttsPayload = { model, input, voice, response_format: format };
  if (speed !== null && Math.abs(speed - 1.0) >= 0.02) ttsPayload.speed = speed;
  if (instructions) ttsPayload.instructions = instructions;
  const { reservationID, supply, settle, response } = await beginAudio(env, user, {
    kind: "audio_tts", model, idempotencyKey, reserveMicros, randomCode, json,
    fingerprint: idempotencyKey ? await audioFingerprint(new TextEncoder().encode(JSON.stringify(ttsPayload))) : null,
  });
  if (response) return response;

  try {
    const ttsHeaders = {
      "Content-Type": "application/json",
      Authorization: `Bearer ${supply.key}`,
      ...(supply.extraHeaders || {}),
    };
    let resp = await upstreamFetch(`${supply.baseOrigin}/v1/audio/speech`, {
      method: "POST",
      headers: ttsHeaders,
      body: JSON.stringify(ttsPayload),
    }, UPSTREAM_TIMEOUTS.download);

    if (!resp.ok && (resp.status === 400 || resp.status === 422) && ("instructions" in ttsPayload || "speed" in ttsPayload)) {
      const errPreview = await resp.text().catch(() => "");
      if (/instructions|speed|unknown|unsupported|extra_forbidden|invalid/i.test(errPreview)) {
        const fallbackPayload = { ...ttsPayload };
        if (/instructions/i.test(errPreview) || "instructions" in fallbackPayload) {
          delete fallbackPayload.instructions;
        }
        if (/speed/i.test(errPreview)) {
          delete fallbackPayload.speed;
        }
        resp = await upstreamFetch(`${supply.baseOrigin}/v1/audio/speech`, {
          method: "POST",
          headers: ttsHeaders,
          body: JSON.stringify(fallbackPayload),
        }, UPSTREAM_TIMEOUTS.download);
      } else {
        if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: `tts_http_${resp.status}` });
        const { clean } = sanitizeErrorMessage(resp.status, errPreview, supply);
        return json({ error: `语音合成失败（${clean}），本次未扣费。`, code: `tts_upstream_${resp.status}` }, 502);
      }
    }

    if (!resp.ok) {
      const raw = await resp.text().catch(() => "");
      if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: `tts_http_${resp.status}` });
      const { clean } = sanitizeErrorMessage(resp.status, raw, supply);
      return json({ error: `语音合成失败（${clean}），本次未扣费。`, code: `tts_upstream_${resp.status}` }, 502);
    }

    const audioBytes = new Uint8Array(await resp.arrayBuffer());
    if (!audioBytes.byteLength) {
      if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: "tts_empty_audio" });
      return json({ error: "上游未返回有效音频，本次未扣费。", code: "tts_empty_audio" }, 502);
    }

    // Bound Base64 + metadata below the reservation cache's 1.2 MB limit.
    const payload = idempotencyKey && audioBytes.byteLength <= 800 * 1024
      ? { audioBase64: encodeUint8ArrayBase64(audioBytes), format } : null;
    const billing = await settle(payload, {
      promptTokens: input.length, note: `语音合成 · ${model} · ${input.length}字`,
    });
    return speechResponse(audioBytes, format, model, billing);
  } catch (err) {
    if (err instanceof ProjectBudgetError) throw err;
    if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: "tts_exception" });
    return json({ error: `语音合成异常（${redactUpstreamDiagnostic(err?.message || err, supply.key, supply.extraHeaders).slice(0, 140)}），本次未扣费。`, code: "tts_exception" }, 502);
  }
}

export async function handleManagedAudioTranscriptions(request, env, { json, authenticateUser, randomCode }) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权，请先登录 WUMIND 账号。", code: "unauthorized" }, 401);

  let body;
  try { body = await request.json(); } catch { return json({ error: "请求 JSON 格式错误。" }, 400); }
  await bindProjectPayload(env, user.id, body);

  const b64 = String(body.audioBase64 || body.base64Data || "").trim();
  if (!b64) return json({ error: "录音数据不能为空。", code: "empty_audio" }, 400);
  let audioBytes;
  try {
    audioBytes = decodeBase64Bytes(b64);
  } catch {
    return json({ error: "录音 Base64 解码失败。", code: "invalid_audio_base64" }, 400);
  }
  if (!audioBytes.byteLength) return json({ error: "录音内容为空。", code: "empty_audio" }, 400);
  if (audioBytes.byteLength > 20 * 1024 * 1024) {
    return json({ error: "单次录音转写文件不能超过 20 MB。", code: "audio_too_large" }, 413);
  }

  const requestedModel = String(body.model || "whisper-1").trim();
  const model = AUDIO_STT_MODELS.has(requestedModel) ? requestedModel : "whisper-1";
  const filename = String(body.filename || "audio.m4a").replace(/[^\w.\-]/g, "_").slice(0, 80) || "audio.m4a";
  const mimeType = String(body.mimeType || "audio/m4a").split(";")[0].trim() || "audio/m4a";
  const language = String(body.language || "").trim().slice(0, 12);

  // Conservative per-request STT charge: ¥0.06 baseline + ¥0.04 per MB above 1 MB (capped at ¥1.50)
  const sizeMB = audioBytes.byteLength / (1024 * 1024);
  const costYuan = Math.min(1.5, Math.round((0.06 + Math.max(0, sizeMB - 1) * 0.04) * 10000) / 10000);
  const reserveMicros = yuanToMicros(costYuan);
  const idempotencyKey = extractIdempotencyKey(request, body);
  const { reservationID, supply, settle, response } = await beginAudio(env, user, {
    kind: "audio_stt", model, idempotencyKey, reserveMicros, randomCode, json,
    fingerprint: idempotencyKey ? `${await audioFingerprint(audioBytes)}:${language}` : null,
  });
  if (response) return response;

  try {
    const form = new FormData();
    form.append("file", new Blob([audioBytes], { type: mimeType }), filename);
    form.append("model", model);
    if (language) form.append("language", language);

    const resp = await upstreamFetch(`${supply.baseOrigin}/v1/audio/transcriptions`, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${supply.key}`,
        ...(supply.extraHeaders || {}),
      },
      body: form,
    }, UPSTREAM_TIMEOUTS.chat);

    if (!resp.ok) {
      const raw = await resp.text().catch(() => "");
      if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: `stt_http_${resp.status}` });
      const { clean } = sanitizeErrorMessage(resp.status, raw, supply);
      return json({ error: `语音转写失败（${clean}），本次未扣费。`, code: `stt_upstream_${resp.status}` }, 502);
    }

    const result = await resp.json().catch(() => null);
    if (typeof result?.text !== "string") {
      if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: "stt_invalid_response" });
      return json({ error: "上游未返回有效的转写结果，本次未扣费。", code: "stt_invalid_response" }, 502);
    }
    const text = result.text.trim();
    const billing = await settle(text.length <= 180_000 ? { text } : null, {
      completionTokens: text.length, note: `语音转写 · ${model}`,
    });
    return json({ ok: true, model, text, billing });
  } catch (err) {
    if (err instanceof ProjectBudgetError) throw err;
    if (reservationID) await releaseReservationAtomic(env, { reservationID, userID: user.id, reason: "stt_exception" });
    return json({ error: `语音转写异常（${redactUpstreamDiagnostic(err?.message || err, supply.key, supply.extraHeaders).slice(0, 140)}），本次未扣费。`, code: "stt_exception" }, 502);
  }
}

