/**
 * Official Direct Video Providers for WUMIND Gateway:
 * - Kling Open Platform (`api.klingai.com`, HS256 JWT signed via WebCrypto from KLING_ACCESS_KEY + KLING_SECRET_KEY)
 *   Unlocks: 6-axis camera_control, dynamic_masks/static_mask (Motion Brush), native video-extend, native lip-sync.
 * - Volcengine Ark / Jimeng Seedance (`ark.cn-beijing.volces.com`, VOLCENGINE_ARK_API_KEY)
 *   Unlocks: return_last_frame lossless chaining, first/last frame lock, multi-modal reference_image, low-latency domestic route.
 */

const textEncoder = new TextEncoder();

function base64UrlEncodeBytes(bytes) {
  let bin = "";
  for (let i = 0; i < bytes.length; i++) {
    bin += String.fromCharCode(bytes[i]);
  }
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function base64UrlEncodeJSON(obj) {
  return base64UrlEncodeBytes(textEncoder.encode(JSON.stringify(obj)));
}

function stripDataURIPrefix(uri) {
  const s = String(uri || "").trim();
  if (!s) return "";
  const m = s.match(/^data:[^;]+;base64,(.+)$/is);
  return m ? m[1].replace(/\s+/g, "") : s;
}

function clampAxis(val) {
  const n = Number(val);
  if (!Number.isFinite(n)) return 0;
  return Math.max(-10, Math.min(10, Math.round(n * 10) / 10));
}

export async function signKlingJWT(accessKey, secretKey, nowSeconds = Math.floor(Date.now() / 1000)) {
  const ak = String(accessKey || "").trim();
  const sk = String(secretKey || "").trim();
  if (!ak || !sk) {
    throw new Error("Missing KLING_ACCESS_KEY or KLING_SECRET_KEY");
  }
  const headerB64 = base64UrlEncodeJSON({ alg: "HS256", typ: "JWT" });
  const payloadB64 = base64UrlEncodeJSON({
    iss: ak,
    exp: nowSeconds + 1800,
    nbf: nowSeconds - 5,
  });
  const signingInput = `${headerB64}.${payloadB64}`;
  const key = await crypto.subtle.importKey(
    "raw",
    textEncoder.encode(sk),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"]
  );
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", key, textEncoder.encode(signingInput)));
  return `${signingInput}.${base64UrlEncodeBytes(sig)}`;
}

export function maskSecret(raw) {
  const s = String(raw || "").trim();
  if (!s) return "";
  if (s.length <= 6) return "••••";
  return `${s.slice(0, 3)}••••${s.slice(-4)}`;
}

export function validateHttpsOrigin(raw) {
  const trimmed = String(raw || "").trim().replace(/\/+$/, "");
  if (!trimmed) return { ok: true, value: "" };
  let parsed;
  try {
    parsed = new URL(trimmed);
  } catch {
    return { ok: false, error: "接口地址格式不正确，请输入合法的 HTTPS 地址。" };
  }
  if (parsed.protocol !== "https:") {
    return { ok: false, error: "接口地址必须使用 HTTPS 协议。" };
  }
  if (parsed.username || parsed.password) {
    return { ok: false, error: "接口地址不能包含用户名或密码。" };
  }
  const host = parsed.hostname.toLowerCase();
  if (
    !host ||
    host === "localhost" ||
    host.endsWith(".local") ||
    /^127\./.test(host) ||
    /^10\./.test(host) ||
    /^192\.168\./.test(host) ||
    /^172\.(1[6-9]|2\d|3[01])\./.test(host)
  ) {
    return { ok: false, error: "不允许使用本机或内网地址。" };
  }
  return { ok: true, value: `${parsed.origin}${parsed.pathname}`.replace(/\/+$/, "") };
}

function bytesToBase64(bytes) {
  let bin = "";
  for (let i = 0; i < bytes.length; i++) {
    bin += String.fromCharCode(bytes[i]);
  }
  return btoa(bin);
}

function base64ToBytes(b64) {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function deriveCredentialsKey(secret) {
  const material = await crypto.subtle.digest(
    "SHA-256",
    textEncoder.encode(`wumind-official-creds-v1:${String(secret || "")}`)
  );
  return crypto.subtle.importKey("raw", material, { name: "AES-GCM" }, false, ["encrypt", "decrypt"]);
}

export async function encryptOfficialCredentials(obj, secret) {
  if (!secret) throw new Error("Missing ADMIN_SECRET for credential encryption");
  const key = await deriveCredentialsKey(secret);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const plain = textEncoder.encode(JSON.stringify(obj || {}));
  const cipher = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, plain));
  return `v1.${bytesToBase64(iv)}.${bytesToBase64(cipher)}`;
}

export async function decryptOfficialCredentials(cipherText, secret) {
  if (!cipherText || !secret) return {};
  const parts = String(cipherText).split(".");
  if (parts.length !== 3 || parts[0] !== "v1") return {};
  const key = await deriveCredentialsKey(secret);
  const iv = base64ToBytes(parts[1]);
  const cipher = base64ToBytes(parts[2]);
  const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv }, key, cipher);
  const parsed = JSON.parse(new TextDecoder().decode(plain));
  return parsed && typeof parsed === "object" ? parsed : {};
}

export async function buildKlingAuthToken(config, nowSeconds = Math.floor(Date.now() / 1000)) {
  const apiKey = String(config?.apiKey || "").trim();
  if (apiKey) return apiKey;
  const accessKey = String(config?.accessKey || "").trim();
  const secretKey = String(config?.secretKey || "").trim();
  if (accessKey && secretKey) {
    return await signKlingJWT(accessKey, secretKey, nowSeconds);
  }
  throw new Error("Missing KLING_API_KEY or KLING_ACCESS_KEY + KLING_SECRET_KEY");
}

export function getKlingOfficialConfig(env) {
  const apiKey = String(env?.KLING_API_KEY || "").trim();
  const accessKey = String(env?.KLING_ACCESS_KEY || "").trim();
  const secretKey = String(env?.KLING_SECRET_KEY || "").trim();
  if (!apiKey && (!accessKey || !secretKey)) return null;
  const rawBase = String(env?.KLING_BASE_URL || "https://api-beijing.klingai.com").trim().replace(/\/+$/, "");
  return {
    provider: "kling_official",
    authMode: apiKey ? "api_key" : "jwt",
    apiKey,
    accessKey,
    secretKey,
    baseOrigin: rawBase || "https://api-beijing.klingai.com",
  };
}

export function getVolcengineArkConfig(env) {
  const apiKey = String(env?.VOLCENGINE_ARK_API_KEY || "").trim();
  if (!apiKey) return null;
  const rawBase = String(env?.VOLCENGINE_ARK_BASE_URL || "https://ark.cn-beijing.volces.com").trim().replace(/\/+$/, "");
  const defaultModel = String(env?.VOLCENGINE_ARK_DEFAULT_MODEL || env?.JIMENG_ENDPOINT_ID || "").trim();
  return {
    provider: "volcengine_ark",
    apiKey,
    baseOrigin: rawBase || "https://ark.cn-beijing.volces.com",
    defaultModel,
  };
}

export function getVolcengineVisualConfig(env) {
  const accessKey = String(env?.VOLCENGINE_ACCESS_KEY || "").trim();
  const secretKey = String(env?.VOLCENGINE_SECRET_KEY || "").trim();
  if (!accessKey || !secretKey) return null;
  return {
    provider: "volcengine_visual",
    accessKey,
    secretKey,
    endpointID: String(env?.JIMENG_ENDPOINT_ID || "").trim(),
    region: String(env?.JIMENG_REGION || "cn-north-1").trim() || "cn-north-1",
    baseOrigin: "https://visual.volcengineapi.com",
  };
}

export function buildOfficialChannelCapabilities(env) {
  const kling = getKlingOfficialConfig(env);
  const ark = getVolcengineArkConfig(env);
  const visual = getVolcengineVisualConfig(env);
  const aihubmix = Boolean(String(env?.AIHUBMIX_API_KEY || "").trim());
  return {
    officialChannels: {
      klingDirect: Boolean(kling),
      volcengineArkDirect: Boolean(ark),
      volcengineVisualDirect: Boolean(visual),
      aihubmix,
    },
    supportedProFeatures: {
      lipSync: Boolean(kling),
      nativeVideoExtend: Boolean(kling || ark),
      lastFrameExtendFallback: true,
      motionBrush: Boolean(kling),
      cameraControl6Axis: Boolean(kling),
      arkLastFrameChain: Boolean(ark),
    },
    setupEnvKeys: {
      kling: ["KLING_API_KEY", "KLING_ACCESS_KEY", "KLING_SECRET_KEY"],
      volcengineArk: ["VOLCENGINE_ARK_API_KEY"],
      volcengineVisual: ["VOLCENGINE_ACCESS_KEY", "VOLCENGINE_SECRET_KEY"],
    },
  };
}

export function normalizeCameraControl6Axis(raw) {
  if (!raw || typeof raw !== "object") return null;
  const cfg = {
    horizontal: clampAxis(raw.horizontal),
    vertical: clampAxis(raw.vertical),
    pan: clampAxis(raw.pan),
    tilt: clampAxis(raw.tilt),
    roll: clampAxis(raw.roll),
    zoom: clampAxis(raw.zoom),
  };
  const hasMotion = Object.values(cfg).some((v) => Math.abs(v) > 0.01);
  return hasMotion ? cfg : null;
}

export function cameraControlFallbackPrompt(cameraControl) {
  const cfg = normalizeCameraControl6Axis(cameraControl);
  if (!cfg) return "";
  const parts = [];
  if (cfg.horizontal > 0) parts.push(`镜头向右平移(强度${cfg.horizontal})`);
  else if (cfg.horizontal < 0) parts.push(`镜头向左平移(强度${Math.abs(cfg.horizontal)})`);
  if (cfg.vertical > 0) parts.push(`镜头向上升降(强度${cfg.vertical})`);
  else if (cfg.vertical < 0) parts.push(`镜头向下升降(强度${Math.abs(cfg.vertical)})`);
  if (cfg.zoom > 0) parts.push(`镜头向前推进变焦(强度${cfg.zoom})`);
  else if (cfg.zoom < 0) parts.push(`镜头向后拉远变焦(强度${Math.abs(cfg.zoom)})`);
  if (cfg.pan > 0) parts.push(`镜头右摇(强度${cfg.pan})`);
  else if (cfg.pan < 0) parts.push(`镜头左摇(强度${Math.abs(cfg.pan)})`);
  if (cfg.tilt > 0) parts.push(`镜头上仰(强度${cfg.tilt})`);
  else if (cfg.tilt < 0) parts.push(`镜头下俯(强度${Math.abs(cfg.tilt)})`);
  if (cfg.roll > 0) parts.push(`镜头顺时针倾斜旋转(强度${cfg.roll})`);
  else if (cfg.roll < 0) parts.push(`镜头逆时针倾斜旋转(强度${Math.abs(cfg.roll)})`);
  return parts.length ? `，专业6轴运镜：${parts.join("、")}` : "";
}

export function motionBrushFallbackPrompt(motionBrush) {
  if (!motionBrush || typeof motionBrush !== "object") return "";
  const strokes = Array.isArray(motionBrush.strokes) ? motionBrush.strokes : [];
  const staticBoxes = Array.isArray(motionBrush.staticRegionBoxes) ? motionBrush.staticRegionBoxes : [];
  const parts = [];
  for (let i = 0; i < Math.min(strokes.length, 4); i++) {
    const pts = Array.isArray(strokes[i]?.points) ? strokes[i].points : [];
    if (pts.length < 2) continue;
    const p0 = pts[0];
    const p1 = pts[pts.length - 1];
    const dx = Number(p1.x) - Number(p0.x);
    const dy = Number(p1.y) - Number(p0.y);
    if (!Number.isFinite(dx) || !Number.isFinite(dy)) continue;
    const h = Math.abs(dx) > 0.08 ? (dx > 0 ? "向右" : "向左") : "";
    const v = Math.abs(dy) > 0.08 ? (dy > 0 ? "向下" : "向上") : "";
    const dir = `${h}${v}` || "轻微局部律动";
    parts.push(`轨迹${i + 1}从画面(${Math.round(Number(p0.x) * 100)}%,${Math.round(Number(p0.y) * 100)}%)${dir}平滑运动`);
  }
  if (staticBoxes.length > 0) {
    parts.push(`保持${staticBoxes.length}处指定背景区域绝对静止`);
  }
  return parts.length ? `，运动控制：${parts.join("；")}` : "";
}

function normalizeKlingModelName(modelID) {
  const raw = String(modelID || "").trim();
  const lower = raw.toLowerCase();
  if (lower.includes("v3-omni") || lower.includes("v3_omni") || lower.includes("3.0-omni")) return "kling-v3-omni";
  if (lower.includes("3.0-turbo") || lower.includes("v3-turbo") || lower.includes("v3_turbo")) return "kling-3.0-turbo";
  if (lower === "kling-v3" || lower === "kling-3.0" || lower.includes("v3.0")) return "kling-v3";
  if (lower.includes("o1")) return "kling-video-o1";
  if (lower.includes("v2-6") || lower.includes("v2.6") || lower.includes("v2_6")) return "kling-v2-6";
  if (lower.includes("v2-5-turbo") || lower.includes("v2.5-turbo") || lower.includes("v2_5_turbo")) return "kling-v2-5-turbo";
  if (lower.includes("v2-1-master") || lower.includes("v2.1-master") || lower.includes("v2_1_master")) return "kling-v2-1-master";
  if (lower.includes("v2-master") || lower.includes("v2_master")) return "kling-v2-master";
  if (lower.includes("v2-1") || lower.includes("v2.1") || lower.includes("v2_1")) return "kling-v2-1";
  if (lower.includes("v1-6") || lower.includes("v1.6") || lower.includes("v1_6")) return "kling-v1-6";
  return raw || "kling-v1-6";
}

function normalizeKlingDynamicMasks(motionBrush) {
  if (!motionBrush || typeof motionBrush !== "object") return [];
  const strokes = Array.isArray(motionBrush.strokes) ? motionBrush.strokes : [];
  const masks = [];
  for (const s of strokes.slice(0, 6)) {
    const pts = Array.isArray(s?.points) ? s.points : [];
    if (pts.length < 2) continue;
    const trajectories = pts.slice(0, 77).map((p) => ({
      x: Math.max(0, Math.min(1, Math.round(Number(p.x || 0) * 1000) / 1000)),
      y: Math.max(0, Math.min(1, Math.round(Number(p.y || 0) * 1000) / 1000)),
    }));
    const item = { trajectories };
    if (typeof s.mask === "string" && s.mask.trim()) {
      item.mask = stripDataURIPrefix(s.mask);
    }
    masks.push(item);
  }
  return masks;
}

export function buildKlingOfficialVideoRequest(config, modelID, {
  prompt,
  negativePrompt = "",
  seconds = 5,
  resolution = "720p",
  aspectRatio = "9:16",
  firstFrame = null,
  lastFrame = null,
  wantAudio = true,
  cameraControl = null,
  motionBrush = null,
} = {}) {
  const isImage2Video = Boolean(firstFrame);
  const path = isImage2Video ? "/v1/videos/image2video" : "/v1/videos/text2video";
  const url = `${config.baseOrigin}${path}`;
  const sec = Number(seconds || 5);
  const klingDuration = sec >= 8 ? "10" : "5";
  const mode = String(resolution || "").toLowerCase() === "1080p" ? "pro" : "std";
  const body = {
    model_name: normalizeKlingModelName(modelID),
    prompt: String(prompt || "").trim(),
    duration: klingDuration,
    mode,
  };
  if (negativePrompt) body.negative_prompt = String(negativePrompt).trim();
  if (!isImage2Video && aspectRatio) body.aspect_ratio = aspectRatio;
  if (isImage2Video) {
    body.image = stripDataURIPrefix(firstFrame);
    if (lastFrame) body.image_tail = stripDataURIPrefix(lastFrame);
  }
  if (/3[._-]?0-turbo|v3|v2[._-]?6|o1|omni/i.test(String(modelID || ""))) {
    body.sound = wantAudio ? "on" : "off";
  }
  const camCfg = normalizeCameraControl6Axis(cameraControl);
  if (camCfg) {
    body.camera_control = { type: "simple", config: camCfg };
  }
  if (isImage2Video && motionBrush) {
    const dynMasks = normalizeKlingDynamicMasks(motionBrush);
    if (dynMasks.length > 0) body.dynamic_masks = dynMasks;
    if (typeof motionBrush.staticMask === "string" && motionBrush.staticMask.trim()) {
      body.static_mask = stripDataURIPrefix(motionBrush.staticMask);
    }
  }
  return { url, body };
}

export function buildKlingOfficialExtendRequest(config, {
  upstreamTaskID,
  prompt = "",
  duration = 5,
  mode = "std",
} = {}) {
  const url = `${config.baseOrigin}/v1/videos/video-extend`;
  const body = {
    task_id: String(upstreamTaskID || "").trim(),
    duration: String(Number(duration) >= 8 ? 10 : 5),
    mode: mode === "pro" ? "pro" : "std",
  };
  if (String(prompt || "").trim()) body.prompt = String(prompt).trim();
  return { url, body };
}

export function buildKlingOfficialLipSyncRequest(config, {
  upstreamVideoID = null,
  videoURL = null,
  text = "",
  voiceID = "zh-female-1",
  voiceSpeed = 1.0,
  audioURL = null,
} = {}) {
  const url = `${config.baseOrigin}/v1/videos/lip-sync`;
  const input = {};
  if (upstreamVideoID) input.video_id = String(upstreamVideoID).trim();
  else if (videoURL) input.video_url = String(videoURL).trim();
  if (audioURL) {
    input.mode = "audio2video";
    input.audio_type = /^https:\/\//i.test(audioURL) ? "url" : "file";
    input.audio_url = String(audioURL).trim();
  } else {
    input.mode = "text2video";
    input.text = String(text || "").trim();
    input.voice_id = String(voiceID || "zh-female-1").trim();
    input.voice_language = "zh";
    input.voice_speed = Math.max(0.8, Math.min(2.0, Number(voiceSpeed) || 1.0));
  }
  return { url, body: { input } };
}

export function parseKlingTaskStatus(data) {
  const payload = data?.data || data || {};
  const raw = String(payload.task_status || "").toLowerCase();
  let status = "in_progress";
  let progress = 45;
  if (raw === "submitted" || raw === "queued" || raw === "pending") {
    status = "queued";
    progress = 10;
  } else if (raw === "succeed" || raw === "succeeded" || raw === "completed") {
    status = "completed";
    progress = 100;
  } else if (raw === "failed" || raw === "cancelled" || raw === "canceled") {
    status = "failed";
    progress = 0;
  }
  const firstVideo = payload.task_result?.videos?.[0] || null;
  return {
    status,
    progress,
    downloadURL: firstVideo?.url || null,
    upstreamVideoID: firstVideo?.id || null,
    duration: firstVideo?.duration ? Number(firstVideo.duration) : null,
    errorMsg: status === "failed" ? (payload.task_status_msg || data?.message || "可灵官方接口任务失败") : null,
  };
}

export function buildArkOfficialVideoRequest(config, modelID, {
  prompt,
  seconds = 5,
  resolution = "480p",
  aspectRatio = "9:16",
  firstFrame = null,
  lastFrame = null,
  referenceImages = [],
  wantAudio = true,
  returnLastFrame = true,
} = {}) {
  const url = `${config.baseOrigin}/api/v3/contents/generations/tasks`;
  const lower = String(modelID || "").toLowerCase();
  const content = [{ type: "text", text: String(prompt || "").trim() }];
  const hasFirstAndLast = Boolean(firstFrame && lastFrame);
  if (firstFrame) {
    content.push({
      type: "image_url",
      image_url: { url: firstFrame },
      role: "first_frame",
    });
  }
  if (lastFrame) {
    content.push({
      type: "image_url",
      image_url: { url: lastFrame },
      role: "last_frame",
    });
  }
  if (!hasFirstAndLast && Array.isArray(referenceImages)) {
    for (const ref of referenceImages.slice(0, 4)) {
      if (ref && ref !== firstFrame && ref !== lastFrame) {
        content.push({
          type: "image_url",
          image_url: { url: ref },
          role: "reference_image",
        });
      }
    }
  }
  const resolvedModel = (config.defaultModel && /^ep-/i.test(config.defaultModel) && lower.includes("seedance"))
    ? config.defaultModel
    : modelID;
  const body = {
    model: resolvedModel,
    content,
    resolution: ["480p", "720p", "1080p"].includes(String(resolution || "").toLowerCase())
      ? String(resolution).toLowerCase()
      : "720p",
    duration: Math.max(4, Math.min(30, Number(seconds) || 5)),
    return_last_frame: Boolean(returnLastFrame),
  };
  // Seedance 2.5 API forbids explicit ratio when first_frame + last_frame lock mode is used.
  const isSeedance25Locked = lower.includes("seedance-2-5") && hasFirstAndLast;
  if (!isSeedance25Locked && aspectRatio) {
    body.ratio = aspectRatio;
  }
  if (/seedance[._-]?(1[._-]?5|2)/i.test(lower)) {
    body.generate_audio = Boolean(wantAudio);
  }
  return { url, body };
}

export function parseArkTaskStatus(data) {
  const raw = String(data?.status || "").toLowerCase();
  let status = "in_progress";
  let progress = 45;
  if (raw === "queued" || raw === "pending") {
    status = "queued";
    progress = 10;
  } else if (raw === "succeeded" || raw === "completed") {
    status = "completed";
    progress = 100;
  } else if (raw === "failed" || raw === "expired" || raw === "cancelled" || raw === "canceled") {
    status = "failed";
    progress = 0;
  }
  return {
    status,
    progress,
    downloadURL: data?.content?.video_url || null,
    lastFrameURL: data?.content?.last_frame_url || null,
    errorMsg: status === "failed" ? (data?.error?.message || data?.error || "火山方舟 Ark 视频任务失败") : null,
  };
}
