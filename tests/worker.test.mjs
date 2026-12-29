import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const code = readFileSync(new URL("../src/worker/worker.js", import.meta.url), "utf8");
const { default: worker } = await import("data:text/javascript," + encodeURIComponent(code));
const env = { HOSTNAME: "cicd.example.com", WAKE_URL: "https://aws.test/wake", WAKE_SECRET: "s" };

async function visit({ jenkins, mode = "navigate", method = "GET", wake = 202, host = env.HOSTNAME }) {
  let wakes = 0;
  globalThis.fetch = async (target, options) => {
    if (target !== env.WAKE_URL) return new Response("jenkins", { status: jenkins });
    assert.equal(options.headers["x-wake-secret"], "s");
    wakes++;
    return new Response("", { status: wake });
  };
  const headers = new Map([["sec-fetch-mode", mode]]);
  const response = await worker.fetch({ url: `https://${host}/`, method, headers }, env);
  return { status: response.status, text: await response.text(), wakes };
}

test("passes through when Jenkins is on", async () => {
  assert.deepEqual(await visit({ jenkins: 200 }), { status: 200, text: "jenkins", wakes: 0 });
});

test("starts the server when a person opens the page", async () => {
  const result = await visit({ jenkins: 530 });
  assert.equal(result.wakes, 1);
  assert.match(result.text, /is starting/);
});

test("background requests do not start the server", async () => {
  assert.equal((await visit({ jenkins: 530, mode: "cors" })).wakes, 0);
  assert.equal((await visit({ jenkins: 530, method: "POST" })).wakes, 0);
});

test("other hostnames get nothing", async () => {
  const result = await visit({ jenkins: 530, host: "x.workers.dev" });
  assert.deepEqual([result.status, result.wakes], [404, 0]);
});

test("tells the user when the start fails", async () => {
  assert.match((await visit({ jenkins: 530, wake: 500 })).text, /Could not start/);
});
