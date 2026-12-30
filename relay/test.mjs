// Runs the relay against a pretend GitHub and a pretend store: node --test relay/
import assert from "node:assert/strict";
import { createVerify, generateKeyPairSync, randomUUID } from "node:crypto";
import { beforeEach, test } from "node:test";
import relay from "./worker.js";

const pair = generateKeyPairSync("rsa", { modulusLength: 2048 });
const old = pair.privateKey.export({ type: "pkcs1", format: "pem" }), modern = pair.privateKey.export({ type: "pkcs8", format: "pem" });
const shot = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(500, 7), Buffer.from([0xff, 0xd9])]);
let env, asked, broken;

class Store extends Map {
  async get(key, kind) { const v = super.get(key); return v === undefined ? null : kind === "json" ? JSON.parse(v) : kind === "arrayBuffer" ? v.buffer.slice(v.byteOffset, v.byteOffset + v.length) : v; }
  async put(key, value) { super.set(key, value); }
}
const report = (more = {}) => ({ id: randomUUID(), kind: "problem", area: "backup", title: "It broke", what: "I clicked and nothing happened.", about: { scoot: "0.14", macos: "27.3.1", phone: "Pixel 9 Pro" }, ...more });
const send = async (content, ip = "192.0.2.1", picture) => {
  const form = new FormData();
  form.set("report", typeof content === "string" ? content : JSON.stringify(content));
  if (picture) form.set("screenshot", new Blob([picture], { type: "image/jpeg" }), "scoot.jpg");
  const packed = new Response(form), body = await packed.arrayBuffer();
  const headers = { "cf-connecting-ip": ip, "content-type": packed.headers.get("content-type"), "content-length": String(body.byteLength) };
  const answer = await relay.fetch(new Request("https://relay.test/report", { method: "POST", body, headers }), env);
  return { status: answer.status, ...(await answer.json()) };
};
const issues = () => asked.filter((a) => a.path.endsWith("/issues"));

beforeEach(() => {
  env = { STORE: new Store(), APP_ID: "123", PRIVATE_KEY: old, REPO: "someone/thing" };
  asked = [];
  broken = false;
  console.error = () => {};
  globalThis.fetch = async (url, { method, headers, body }) => {
    const path = new URL(url).pathname, pass = headers.authorization.slice(7);
    assert.equal(new URL(url).host, "api.github.com");
    asked.push({ path, method, body: body && JSON.parse(body) });
    if (path === "/repos/someone/thing/issues") {
      assert.equal(pass, "one-hour-key");
      return broken ? new Response("no", { status: 500 }) : Response.json({ number: 12, html_url: "https://github.com/someone/thing/issues/12" }, { status: 201 });
    }
    const [head, claims, signature] = pass.split(".");
    assert(createVerify("RSA-SHA256").update(`${head}.${claims}`).verify(pair.publicKey, signature, "base64url"), "signed by the app");
    const { iss, iat, exp } = JSON.parse(Buffer.from(claims, "base64url"));
    assert(iss === "123" && exp - iat <= 600);
    return Response.json(path.endsWith("/installation") ? { id: 77 } : { token: "one-hour-key" });
  };
});

test("a report becomes an issue, with a key for that and nothing else", async () => {
  assert.deepEqual(await send(report()), { status: 201, number: 12, url: "https://github.com/someone/thing/issues/12" });
  assert.deepEqual(asked.find((a) => a.path === "/app/installations/77/access_tokens").body, { repositories: ["thing"], permissions: { issues: "write" } });
  const { title, body, labels } = issues()[0].body;
  assert.equal(title, "It broke");
  assert.deepEqual(labels, ["from the app", "bug", "backup"]);
  assert.match(body, /^I clicked and nothing happened\.\n\n- \*\*Scoot:\*\* 0\.14\n- \*\*macOS:\*\* 27\.3\.1\n- \*\*Phone:\*\* Pixel 9 Pro\n\n_Sent from Scoot\._$/);
});
test("ideas and problems are told apart, and nobody can choose other labels", async () => {
  for (const [kind, area] of [["idea", "backup"], ["problem", "wifi"], ["problem", "other"], ["problem", "toString"], ["wontfix", "backup"], [5, {}]]) await send(report({ kind, area }), `${kind}${area}`);
  assert.deepEqual(issues().map((i) => i.body.labels.slice(1)), [["enhancement"], ["bug", "wi-fi"], ["bug"], ["bug"], [], []]);
});
test("either kind of key works", async () => {
  env.PRIVATE_KEY = modern;
  assert.equal((await send(report())).status, 201);
  env.PRIVATE_KEY = old.replaceAll("\n", "\\n");
  assert.equal((await send(report())).status, 201);
});
test("what a stranger writes can't mention people, link issues or draw anything", async () => {
  await send(report({ title: "a\nb\u202e  c", what: "@octocat see #1 ![x](http://e.test/i.png) <img src=x> `code`\n# Big\n- item" }));
  const { title, body } = issues()[0].body;
  assert.equal(title, "a b c");
  assert(!body.includes("@octocat") && body.includes("\\#1") && body.includes("\\!\\[x\\]") && body.includes("\\<img") && body.includes("\n\\# Big\n\\- item"));
});
test("an email address is kept for the maker, and never made public", async () => {
  await send(report({ email: " someone@mail.test " }));
  assert.equal(env.STORE.get("email:12") instanceof Promise && (await env.STORE.get("email:12")), "someone@mail.test");
  assert(!JSON.stringify(issues()).includes("mail.test") && issues()[0].body.body.includes("left privately"));
  for (const email of ["nope", "a@b", "a b@c.de", `${"a".repeat(260)}@b.cd`]) assert.equal((await send(report({ email }))).status, 400, email);
});
test("a screenshot is kept, linked and shown as a picture only", async () => {
  await send(report(), undefined, shot);
  const link = issues()[0].body.body.match(/\((https:\/\/relay\.test\/shot\/[0-9a-f]{32}\.jpg)\)/)[1];
  const answer = await relay.fetch(new Request(link), env);
  assert.equal(answer.headers.get("content-type"), "image/jpeg");
  assert.equal(answer.headers.get("x-content-type-options"), "nosniff");
  assert.deepEqual(Buffer.from(await answer.arrayBuffer()), shot);
});
test("anything that isn't a picture is refused", async () => {
  for (const bad of [Buffer.from("<html>".repeat(50)), Buffer.alloc(1_500_001, 0xff), Buffer.alloc(5)]) assert([400, 413].includes((await send(report(), undefined, bad)).status));
  assert.equal(asked.length, 0);
});
test("empty, broken and huge reports are refused", async () => {
  for (const bad of ["", "nonsense", "null", "[]", { ...report(), title: " " }, { ...report(), what: 5 }, { ...report(), id: "../x" }]) assert.equal((await send(bad)).status, 400, JSON.stringify(bad));
  assert.equal((await send("x".repeat(1_600_001))).status, 413);
  const bare = new Request("https://relay.test/report", { method: "POST", body: "x" });
  assert.equal((await relay.fetch(bare, env)).status, 411);
  assert.equal(asked.length, 0);
});
test("sending the same report twice makes one issue", async () => {
  const one = report();
  assert.deepEqual(await send(one), await send(one));
  assert.equal(issues().length, 1);
});
test("nobody can flood it, and other people can still send", async () => {
  for (let i = 0; i < 5; i++) assert.equal((await send(report())).status, 201);
  assert.equal((await send(report())).status, 429);
  assert.equal((await send(report(), "192.0.2.2")).status, 201);
  for (let i = 0; i < 80; i++) await send(report(), `198.51.100.${i}`);
  assert.equal(issues().length, 60);
  assert(![...env.STORE.keys()].some((key) => key.includes("192.0.2")), "addresses aren't stored");
});
test("when GitHub is down it says so, keeps nothing, and works on trying again", async () => {
  broken = true;
  const one = report(), answer = await send(one, undefined, shot);
  assert.equal(answer.status, 502);
  assert(!answer.message.includes("GitHub said") && ![...env.STORE.keys()].some((key) => key.startsWith("shot:")));
  broken = false;
  assert.equal((await send(one, undefined, shot)).status, 201);
});
test("it stays quick with a big picture, as free Workers must", async () => {
  const big = Buffer.concat([shot.subarray(0, 4), Buffer.alloc(1_400_000, 7), shot.subarray(-2)]);
  await send(report(), undefined, big);
  const start = process.cpuUsage();
  for (let i = 0; i < 4; i++) assert.equal((await send(report(), undefined, big)).status, 201);
  console.log(`about ${((process.cpuUsage(start).user / 4) / 1000).toFixed(1)} ms each, packing and signing included`);
});
test("everything else is a dead end", async () => {
  for (const [path, method] of [["/", "GET"], ["/report", "GET"], ["/shot/../x", "GET"], [`/shot/${"0".repeat(32)}.jpg`, "GET"], ["/shot/x", "POST"]]) assert.equal((await relay.fetch(new Request(`https://relay.test${path}`, { method }), env)).status, 404);
});
