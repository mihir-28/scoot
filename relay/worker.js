// Turns a report sent from Scoot into an issue on GitHub, so people don't need a GitHub account.
// It runs on Cloudflare Workers. Only the relay holds the key, and the key can only touch issues in one repository.
//
//   POST /report     a form with "report", {id, kind, area, title, what, email?, about: {scoot, macos, phone}}, and maybe "screenshot", a JPEG
//                    ->  {number, url}
//   GET  /shot/<id>  a screenshot that came with a report

const LIMIT = { body: 1_600_000, shot: 1_500_000, title: 120, what: 5000, about: 80, hourly: 5, daily: 60 };
const LABELS = { problem: "bug", idea: "enhancement" };
const AREAS = { connecting: "connecting", copying: "copying", backup: "backup", wifi: "wi-fi", search: "browsing and search", updates: "updates" };
const HOUR = 3600, DAY = 24 * HOUR, YEAR = 365 * DAY;

class Refusal extends Error {
  constructor(status, message) { super(message); this.status = status; }
}

export default {
  async fetch(request, env) {
    try {
      const { pathname } = new URL(request.url);
      if (request.method === "POST" && pathname === "/report") return json(201, await report(request, env));
      const shot = pathname.match(/^\/shot\/([0-9a-f]{32})\.jpg$/);
      if (request.method === "GET" && shot) return await picture(shot[1], env);
      throw new Refusal(404, "There's nothing here.");
    } catch (e) {
      if (!(e instanceof Refusal)) console.error(e);
      return json(e.status ?? 502, { message: e instanceof Refusal ? e.message : "The report couldn't be passed on. Try again later." });
    }
  },
};

const json = (status, body) => Response.json(body, { status, headers: { "cache-control": "no-store" } });

async function report(request, env) {
  const { sent, picture } = await form(request);
  const { id, labels, title, what, email, about } = read(sent), shot = picture && jpeg(picture);
  // Sent again because the answer got lost: give the same answer.
  const before = await env.STORE.get(`done:${id}`, "json");
  if (before) return before;
  await count(request, env);

  let link = "";
  const name = shot && hex(crypto.getRandomValues(new Uint8Array(16)));
  if (shot) {
    await env.STORE.put(`shot:${name}`, shot, { expirationTtl: YEAR });
    link = `${new URL(request.url).origin}/shot/${name}.jpg`;
  }
  try {
    const issue = await createIssue(env, title, text(what, about, link, email), labels);
    const answer = { number: issue.number, url: issue.html_url };
    await env.STORE.put(`done:${id}`, JSON.stringify(answer), { expirationTtl: DAY });
    // Kept apart from the issue, which is public. docs/reports.md says how to look one up.
    if (email) await env.STORE.put(`email:${issue.number}`, email, { expirationTtl: YEAR });
    return answer;
  } catch (e) {
    if (shot) await env.STORE.delete(`shot:${name}`);
    throw e;
  }
}

// MARK: What was sent

/// The picture comes as a plain file. Unpacking it from text would use up the time a free Worker gets.
async function form(request) {
  const size = Number(request.headers.get("content-length"));
  if (!size) throw new Refusal(411, "The report couldn't be read.");
  if (size > LIMIT.body) throw new Refusal(413, "The report is too big.");
  try {
    const parts = await request.formData(), picture = parts.get("screenshot");
    return { sent: JSON.parse(parts.get("report")), picture: picture && typeof picture !== "string" ? new Uint8Array(await picture.arrayBuffer()) : null };
  } catch { throw new Refusal(400, "The report couldn't be read."); }
}

function read(sent) {
  const line = (value, longest) => (typeof value === "string" ? value : "").replace(/[\p{Cc}\p{Cf}\s]+/gu, " ").trim().slice(0, longest);
  const id = String(sent?.id ?? "");
  if (!/^[0-9A-Fa-f-]{36}$/.test(id)) throw new Refusal(400, "The report couldn't be read.");
  // Only labels from these lists. Whatever else is sent is left out.
  const one = (list, key) => (Object.hasOwn(list, String(key)) ? [list[key]] : []);
  const labels = ["from the app", ...one(LABELS, sent.kind), ...(sent.kind === "problem" ? one(AREAS, sent.area) : [])];
  const title = line(sent.title, LIMIT.title);
  const what = (typeof sent.what === "string" ? sent.what : "").replace(/\r\n?/g, "\n").replace(/[^\P{Cc}\n\t]/gu, "").trim().slice(0, LIMIT.what);
  if (!title || !what) throw new Refusal(400, "A report needs a title and a description.");
  const email = line(sent.email, 255);
  if (email && !(email.length < 255 && /^[^\s@]+@[^\s@]+\.[^\s@.]{2,}$/.test(email))) throw new Refusal(400, "That doesn't look like an email address.");
  const about = Object.fromEntries(["scoot", "macos", "phone"].map((key) => [key, line(sent.about?.[key], LIMIT.about)]));
  return { id: id.toLowerCase(), labels, title, what, email, about };
}

/// Only a real JPEG is kept, because it's shown to anyone with the link.
function jpeg(bytes) {
  const n = bytes.length;
  if (n > LIMIT.shot) throw new Refusal(413, "The screenshot is too big.");
  if (n < 100 || bytes[0] !== 0xff || bytes[1] !== 0xd8 || bytes[2] !== 0xff || bytes[n - 2] !== 0xff || bytes[n - 1] !== 0xd9) throw new Refusal(400, "The screenshot couldn't be read.");
  return bytes;
}

/// Written by a stranger, so nothing in it may act as Markdown, mention anyone or refer to other issues.
const plain = (s) => s.replace(/[\\`*_{}[\]()#+\-!|<>~&]/g, "\\$&").replace(/@/g, "@\u200b");

function text(what, about, link, email) {
  const rows = [["Scoot", about.scoot], ["macOS", about.macos], ["Phone", about.phone]].filter(([, value]) => value);
  return [plain(what), link && `![What Scoot looked like](${link})`, rows.map(([name, value]) => `- **${name}:** ${plain(value)}`).join("\n"), `_Sent from Scoot.${email ? " An email address for answers was left privately." : ""}_`]
    .filter(Boolean).join("\n\n");
}

// MARK: Not too many

/// Roughly enough: the counts can lag a little, which is fine for keeping a flood out.
async function count(request, env) {
  const today = new Date().toISOString().slice(0, 10);
  // The address itself is never stored, only a mix of it that changes every day.
  const who = hex(new Uint8Array(await crypto.subtle.digest("SHA-256", encode(`${today} ${env.APP_ID} ${request.headers.get("cf-connecting-ip")}`)))).slice(0, 24);
  const [mine, all] = await Promise.all([`from:${who}`, `day:${today}`].map(async (key) => ({ key, n: Number(await env.STORE.get(key)) || 0 })));
  if (mine.n >= LIMIT.hourly) throw new Refusal(429, "That's a lot of reports in a short time. Try again in an hour.");
  if (all.n >= LIMIT.daily) throw new Refusal(429, "Scoot has had too many reports today. Try again tomorrow.");
  await Promise.all([
    env.STORE.put(mine.key, String(mine.n + 1), { expirationTtl: HOUR }),
    env.STORE.put(all.key, String(all.n + 1), { expirationTtl: 2 * DAY }),
  ]);
}

async function picture(id, env) {
  const bytes = await env.STORE.get(`shot:${id}`, "arrayBuffer");
  if (!bytes) throw new Refusal(404, "This screenshot isn't kept any more.");
  return new Response(bytes, { headers: { "content-type": "image/jpeg", "x-content-type-options": "nosniff", "content-security-policy": "default-src 'none'", "cache-control": "public, max-age=3600" } });
}

// MARK: GitHub

async function github(path, token, method = "GET", content) {
  const answer = await fetch(`https://api.github.com${path}`, {
    method,
    headers: { authorization: `Bearer ${token}`, accept: "application/vnd.github+json", "x-github-api-version": "2022-11-28", "user-agent": "scoot-reports" },
    body: content && JSON.stringify(content),
  });
  if (!answer.ok) throw new Error(`GitHub said ${answer.status} to ${method} ${path}: ${(await answer.text()).slice(0, 300)}`);
  return answer.json();
}

async function createIssue(env, title, body, labels) {
  const pass = await appPass(env.APP_ID, env.PRIVATE_KEY);
  const { id } = await github(`/repos/${env.REPO}/installation`, pass);
  // A key for this one job: issues, in this one repository, for an hour at most.
  const { token } = await github(`/app/installations/${id}/access_tokens`, pass, "POST", { repositories: [env.REPO.split("/")[1]], permissions: { issues: "write" } });
  return github(`/repos/${env.REPO}/issues`, token, "POST", { title, body, labels });
}

/// Proves to GitHub that this is the app, for the next few minutes.
async function appPass(app, pem) {
  const now = Math.floor(Date.now() / 1000);
  const part = (value) => base64url(encode(JSON.stringify(value)));
  const claim = `${part({ alg: "RS256", typ: "JWT" })}.${part({ iat: now - 60, exp: now + 540, iss: String(app) })}`;
  const key = await crypto.subtle.importKey("pkcs8", pkcs8(pem), { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  return `${claim}.${base64url(new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, encode(claim))))}`;
}

/// GitHub hands out keys in an older wrapping than Workers can open, so put the newer one around it.
function pkcs8(pem) {
  const der = Uint8Array.from(atob(pem.replace(/-----[^-]+-----|\\n|\s/g, "")), (c) => c.charCodeAt(0));
  if (!pem.includes("BEGIN RSA PRIVATE KEY")) return der;
  const wrap = (tag, bytes) => {
    const n = bytes.length;
    const length = n < 128 ? [n] : n < 256 ? [0x81, n] : n < 65536 ? [0x82, n >> 8, n & 255] : [0x83, n >> 16, (n >> 8) & 255, n & 255];
    return Uint8Array.of(tag, ...length, ...bytes);
  };
  const rsa = [0x02, 0x01, 0x00, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00];
  return wrap(0x30, Uint8Array.of(...rsa, ...wrap(0x04, der)));
}

const encode = (s) => new TextEncoder().encode(s);
const hex = (bytes) => [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
const base64url = (bytes) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
