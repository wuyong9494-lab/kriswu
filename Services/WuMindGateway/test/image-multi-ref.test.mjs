import test from "node:test";
import assert from "node:assert/strict";
import { handleManagedImageRoute } from "../src/media-routes.js";

const TINY_PNG_B64 =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
const TINY_PNG_B64_2 =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
const TINY_PNG_B64_3 =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";
const TINY_PNG_B64_4 =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/PchI7wAAAABJRU5ErkJggg==";
const TINY_PNG_B64_5 =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNgYGBgAAAABAABJzQnCgAAAABJRU5ErkJggg==";

function createMockEnv() {
  const statements = [];
  const db = {
    prepare(sql) {
      return {
        sql,
        args: [],
        bind(...args) {
          this.args = args;
          return this;
        },
        async first() {
          statements.push({ op: "first", sql, args: this.args });
          if (sql.includes("FROM users")) {
            return { id: "u_admin", balance_micros: 100_000_000, reserved_micros: 0 };
          }
          if (sql.includes("FROM user_works")) return null;
          if (sql.includes("FROM model_catalog")) {
            return {
              model_id: "gemini-3.1-flash-image",
              display_name: "Nano Banana 2",
              vendor: "Google",
              provider: "aihubmix",
              upstream_provider: "aihubmix",
              modality: "image",
              capabilities_json: JSON.stringify(["text_to_image", "image_edit"]),
              supported_params_json: JSON.stringify({ protocol: "aihubmix_gemini_image" }),
              enabled: 1,
              probe_status: "verified",
              pricing_status: "official_verified",
              pricing_source: "official_verified",
              pricing_mode: "per_image",
              unit_price_yuan: 0.35,
              input_price_per_1m_yuan: 0,
              output_price_per_1m_yuan: 0,
              upstream_unit_cost_usd: 0.04,
            };
          }
          return null;
        },
        async run() {
          statements.push({ op: "run", sql, args: this.args });
          return { success: true, meta: { changes: 1 } };
        },
        async all() {
          if (sql.includes("FROM model_catalog")) {
            return {
              results: [
                {
                  model_id: "gemini-3.1-flash-image",
                  display_name: "Nano Banana 2",
                  vendor: "Google",
                  provider: "aihubmix",
              upstream_provider: "aihubmix",
                  modality: "image",
                  capabilities_json: JSON.stringify(["text_to_image", "image_edit"]),
                  supported_params_json: JSON.stringify({ protocol: "aihubmix_gemini_image" }),
                  enabled: 1,
                  probe_status: "verified",
                  pricing_status: "official_verified",
                  pricing_source: "official_verified",
                  pricing_mode: "per_image",
                  unit_price_yuan: 0.35,
                  input_price_per_1m_yuan: 0,
                  output_price_per_1m_yuan: 0,
                  upstream_unit_cost_usd: 0.04,
                },
              ],
            };
          }
          return { results: [] };
        },
      };
    },
    async batch(stmts) {
      return Promise.all(stmts.map((s) => s.run()));
    },
  };
  return {
    DB: db,
    ADMIN_EXEMPT_USER_IDS: "u_admin",
    AIHUBMIX_API_KEY: "test-aihubmix-key",
    AIHUBMIX_BASE_URL: "https://aihubmix.com",
    OPEN_ALL_MODELS: "true",
  };
}

function makeHelpers() {
  return {
    json: (obj, status = 200) =>
      new Response(JSON.stringify(obj), {
        status,
        headers: { "Content-Type": "application/json" },
      }),
    authenticateUser: async () => ({ id: "u_admin", role: "admin" }),
    loadCommercialConfig: async () => ({ pricing: { "gemini-3.1-flash-image": { enabled: true } }, disabledModels: [] }),
    parseAIHubMixAllowlist: () => new Set(["gemini-3.1-flash-image"]),
    randomCode: (len = 8) => "a".repeat(len),
  };
}

test("multi-reference image edit sends labeled text + inline_data parts in order to Gemini", async () => {
  const origFetch = globalThis.fetch;
  let capturedBody = null;
  let capturedURL = "";
  globalThis.fetch = async (url, init) => {
    capturedURL = String(url);
    capturedBody = JSON.parse(String(init?.body || "{}"));
    return new Response(
      JSON.stringify({
        candidates: [
          {
            content: {
              parts: [{ inlineData: { mimeType: "image/png", data: TINY_PNG_B64 } }],
            },
          },
        ],
      }),
      { status: 200, headers: { "Content-Type": "application/json" } }
    );
  };
  try {
    const req = new Request("https://gw.example/v1/images/edits", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        model: "gemini-3.1-flash-image",
        prompt: "咖啡馆双人同框",
        aspectRatio: "9:16",
        referenceImages: [
          { base64Data: TINY_PNG_B64, mimeType: "image/png", filename: "char1.png", label: "许知夏定妆照" },
          { base64Data: TINY_PNG_B64_2, mimeType: "image/png", filename: "char2.png", label: "陆景川定妆照" },
          { base64Data: TINY_PNG_B64_3, mimeType: "image/png", filename: "scene.png", label: "咖啡馆场景基准图" },
        ],
      }),
    });
    const res = await handleManagedImageRoute(req, createMockEnv(), true, makeHelpers());
    assert.equal(res.status, 200);
    assert.ok(capturedURL.includes("generateContent"));
    const parts = capturedBody?.contents?.[0]?.parts || [];
    assert.equal(parts.length, 7);
    assert.equal(parts[0].text, "[参考图1：许知夏定妆照]");
    assert.equal(parts[1].inline_data.data, TINY_PNG_B64);
    assert.equal(parts[2].text, "[参考图2：陆景川定妆照]");
    assert.equal(parts[3].inline_data.data, TINY_PNG_B64_2);
    assert.equal(parts[4].text, "[参考图3：咖啡馆场景基准图]");
    assert.equal(parts[5].inline_data.data, TINY_PNG_B64_3);
    assert.equal(parts[6].text, "咖啡馆双人同框");
  } finally {
    globalThis.fetch = origFetch;
  }
});

test("multi-reference caps at 4 unique images and legacy single referenceImage stays compatible", async () => {
  const origFetch = globalThis.fetch;
  let capturedParts = [];
  globalThis.fetch = async (_url, init) => {
    const parsed = JSON.parse(String(init?.body || "{}"));
    capturedParts = parsed?.contents?.[0]?.parts || [];
    return new Response(
      JSON.stringify({
        candidates: [
          { content: { parts: [{ inlineData: { mimeType: "image/png", data: TINY_PNG_B64 } }] } },
        ],
      }),
      { status: 200, headers: { "Content-Type": "application/json" } }
    );
  };
  try {
    // 5 images -> capped at 4
    const req5 = new Request("https://gw.example/v1/images/edits", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        model: "gemini-3.1-flash-image",
        prompt: "测试上限",
        referenceImages: [
          { base64Data: TINY_PNG_B64, mimeType: "image/png", label: "图1" },
          { base64Data: TINY_PNG_B64_2, mimeType: "image/png", label: "图2" },
          { base64Data: TINY_PNG_B64_3, mimeType: "image/png", label: "图3" },
          { base64Data: TINY_PNG_B64_4, mimeType: "image/png", label: "图4" },
          { base64Data: TINY_PNG_B64_5, mimeType: "image/png", label: "图5" },
        ],
      }),
    });
    const res5 = await handleManagedImageRoute(req5, createMockEnv(), true, makeHelpers());
    assert.equal(res5.status, 200);
    assert.equal(capturedParts.filter((p) => p.inline_data).length, 4);

    // Legacy single referenceImage without label -> 1 inline_data + 1 prompt text
    const reqLegacy = new Request("https://gw.example/v1/images/edits", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        model: "gemini-3.1-flash-image",
        prompt: "单图兼容",
        referenceImage: { base64Data: TINY_PNG_B64, mimeType: "image/png", filename: "single.png" },
      }),
    });
    const resLegacy = await handleManagedImageRoute(reqLegacy, createMockEnv(), true, makeHelpers());
    assert.equal(resLegacy.status, 200);
    assert.equal(capturedParts.length, 2);
    assert.equal(capturedParts[0].inline_data.data, TINY_PNG_B64);
    assert.equal(capturedParts[1].text, "单图兼容");
  } finally {
    globalThis.fetch = origFetch;
  }
});

test("empty referenceImages array on /v1/images/edits returns HTTP 400 missing_reference_image", async () => {
  const req = new Request("https://gw.example/v1/images/edits", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      model: "gemini-3.1-flash-image",
      prompt: "缺图报错",
      referenceImages: [],
    }),
  });
  const res = await handleManagedImageRoute(req, createMockEnv(), true, makeHelpers());
  assert.equal(res.status, 400);
  const body = await res.json();
  assert.equal(body.code, "missing_reference_image");
});
