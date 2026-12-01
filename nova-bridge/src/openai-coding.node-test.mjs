import { test } from "node:test";
import assert from "node:assert/strict";
import { isCodingFile, requestOpenAICoding } from "./openai-coding.ts";

test("limits repository inputs to regular source paths", () => {
  assert.equal(isCodingFile("src/gary.ts"), true);
  for (const name of ["../key.ts", "C:/test.js", "src/.env", "src/private-key.ts", "src/tokens.ts", "data.json", "src\\\\escape.swift", "src/x*.ts"]) {
    assert.equal(isCodingFile(name), false, name);
  }
});
test("uses the Responses API without storage or executable tools", async () => {
  const fake = async (url, options) => {
    assert.equal(url, "https://api.openai.com/v1/responses");
    const payload = JSON.parse(String(options?.body));
    assert.equal(payload.model, "gpt-6.2-sol");
    assert.equal(payload.store, false);
    assert.equal(payload.tools, undefined);
    assert.match(payload.input, /explain/);
    return Response.json({ status: "completed", output: [
      { type: "reasoning" },
      { type: "message", content: [{ type: "output_text", text: "A proposed fix." }] },
    ] });
  };
  const result = await requestOpenAICoding({ key: "fake", model: "gpt-6.2-sol", prompt: "explain", context: {} }, fake);
  assert.equal(result.result, "A proposed fix.");
});
test("does not reflect upstream response bodies as errors", async () => {
  const fake = async () => new Response("sensitive body", { status: 429 });
  await assert.rejects(requestOpenAICoding({ key: "fake", model: "gpt-6.2-sol", prompt: "help", context: {} }, fake),
    { message: "openai_coding_http_429" });
});
