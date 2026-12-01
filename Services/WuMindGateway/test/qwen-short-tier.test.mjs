import test from "node:test";
import assert from "node:assert/strict";
import { qwenFlashShortTierError as check } from "../src/index.js";
import { classifyModelMetadata } from "../src/model-catalog.js";

const q = (messages, system = "") => check("qwen-flash", "aihubmix", system, messages);
const block = "input_too_large_for_price_tier";

test("short text and exact 96,000-byte boundary are accepted", () => {
  assert.equal(q([{ content: "a".repeat(96000) }]), null);
  assert.equal(q([{ content: "汉".repeat(32000) }]), null);
});

test("long system, user and accumulated history are rejected", () => {
  assert.equal(q([{ content: "a".repeat(96001) }]).code, block);
  assert.equal(q([{ content: "你好" }], "a".repeat(95995)).code, block);
  assert.equal(q([{ content: "b".repeat(48000) }, { role: "assistant", content: "a".repeat(48001) }]).code, block);
});

test("blocks images, non-text array payloads and unbounded empty turn count", () => {
  assert.equal(q([{ content: "image", images: [{ base64Data: "abc" }] }]).code, "vision_not_supported");
  assert.equal(q([{ content: [{ type: "text", text: "abc" }] }]).code, "invalid_short_tier_input");
  assert.equal(q(Array.from({ length: 129 }, () => ({ content: "" }))).code, block);
});

test("scope is exact, not applied to another provider or model", () => {
  assert.equal(check("qwen-flash", "openAI", "", [{ content: "a".repeat(96001) }]), null);
  assert.equal(check("qwen-flash-2025-07-28", "aihubmix", "", [{ content: "a".repeat(96001) }]), null);
});

test("catalog marks text-only qwen-flash as supportsVision=false while keeping qwen-vl vision=true", () => {
  const flash = classifyModelMetadata("qwen-flash", "aihubmix");
  assert.equal(flash.supportedParams.supportsVision, false);
  const vl = classifyModelMetadata("qwen2.5-vl-72b-instruct", "aihubmix");
  assert.equal(vl.supportedParams.supportsVision, true);
});
