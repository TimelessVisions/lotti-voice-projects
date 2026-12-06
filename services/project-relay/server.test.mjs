import test from "node:test";
import assert from "node:assert/strict";
import { once } from "node:events";
import { request } from "node:http";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { makeRelay } from "./server.mjs";
import { openStore, digest, randomToken } from "./store.mjs";

const snapshot = {
  id: "test-project",
  title: "Demo",
  description: "Draft schedule",
  revision: "a".repeat(64),
  tasks: [{ id: "t1", title: "Compare dates", status: "open" }],
};
const changes = {
  projectId: snapshot.id,
  baseRevision: snapshot.revision,
  changes: { description: "Schedule reviewed" },
  reason: "Dates confirmed.",
};
const origin = "https://lotti.example";
const redirect = "https://assistant.example/callback";

async function start(t) {
  const owner = randomToken();
  const consent = randomToken();
  const server = makeRelay({
    filename: ":memory:",
    publicUrl: origin,
    ownerKey: owner,
    consentKey: consent,
    registrationRedirects: [redirect],
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  // The test proxy forwards the configured public Host, as an HTTPS reverse proxy does.
  const base = "http://127.0.0.1:" + server.address().port;
  t.after(async () => {
    const closed = once(server, "close");
    server.close();
    server.closeAllConnections();
    await closed;
  });
  const call = (path, method = "GET", value, token, options = {}) =>
    new Promise((resolve, reject) => {
      const outgoing = request(
        base + path,
        {
          method,
          headers: {
            host: new URL(origin).host,
            ...(token ? { Authorization: "Bearer " + token } : {}),
            "content-type":
              value instanceof URLSearchParams
                ? "application/x-www-form-urlencoded"
                : "application/json",
            ...options,
          },
        },
        async (incoming) => {
          try {
            const chunks = [];
            for await (const chunk of incoming) chunks.push(chunk);
            resolve(
              new Response(Buffer.concat(chunks), {
                status: incoming.statusCode,
                headers: incoming.headers,
              }),
            );
          } catch (err) {
            reject(err);
          }
        },
      );
      outgoing.on("error", reject);
      outgoing.end(
        value instanceof URLSearchParams
          ? value.toString()
          : JSON.stringify(value),
      );
    });
  return { owner, consent, call };
}

async function connect(s, scope) {
  const reg = await s.call("/register", "POST", { redirect_uris: [redirect] });
  assert.equal(reg.status, 201);
  const { client_id } = await reg.json();
  const verifier = randomToken();
  const q = new URLSearchParams({
    client_id,
    redirect_uri: redirect,
    scope,
    response_type: "code",
    resource: origin + "/mcp",
    state: "state123",
    code_challenge: digest(verifier),
    code_challenge_method: "S256",
  });
  const page = await s.call("/authorize?" + q);
  assert.equal(page.status, 200);
  assert.equal(page.headers.get("referrer-policy"), "same-origin");
  const formPolicy = page.headers.get("content-security-policy").split(";")
    .map((directive) => directive.trim()).find((value) => value.startsWith("form-action "));
  assert.ok(formPolicy.includes("'self'") && formPolicy.includes(new URL(redirect).origin));
  const pageText = await page.text();
  assert.ok(
    !pageText.includes(snapshot.title) &&
      !pageText.includes(snapshot.description),
  );
  const request = pageText.match(/name="request" value="([^"]+)"/)[1];
  const retry = await s.call(
    "/authorize",
    "POST",
    new URLSearchParams({ request, key: "mistyped" }),
    null,
    { origin },
  );
  assert.equal(retry.status, 403);
  assert.equal(retry.headers.get("referrer-policy"), "same-origin");
  assert.equal(retry.headers.get("content-security-policy"), page.headers.get("content-security-policy"));
  assert.ok((await retry.text()).includes("try again"));
  const accepted = await s.call(
    "/authorize",
    "POST",
    new URLSearchParams({ request, key: s.consent }),
    null,
    { origin },
  );
  assert.equal(accepted.status, 303);
  const url = new URL(accepted.headers.get("location"));
  assert.equal(url.searchParams.get("state"), "state123");
  const form = new URLSearchParams({
    client_id,
    redirect_uri: redirect,
    resource: origin + "/mcp",
    grant_type: "authorization_code",
    code: url.searchParams.get("code"),
    code_verifier: verifier,
  });
  const wrong = new URLSearchParams(form);
  wrong.set("code_verifier", randomToken());
  assert.equal((await s.call("/token", "POST", wrong)).status, 400);
  const token = await s.call("/token", "POST", form);
  assert.equal(token.status, 200);
  assert.equal((await s.call("/token", "POST", form)).status, 400);
  const login = await token.json();
  const renew = new URLSearchParams({
    grant_type: "refresh_token",
    client_id,
    refresh_token: login.refresh_token,
  });
  const escalated = new URLSearchParams(renew);
  escalated.set("scope", "owner");
  assert.equal((await s.call("/token", "POST", escalated)).status, 400);
  const renewed = await s.call("/token", "POST", renew);
  assert.equal(renewed.status, 200);
  assert.equal((await s.call("/token", "POST", renew)).status, 400);
  return { ...(await renewed.json()), client_id, original: login.access_token };
}

test("owner shares a project, assistant reads and proposes, owner reviews and republishes", async (t) => {
  const s = await start(t);
  const denied = await s.call("/mcp", "POST", {});
  assert.equal(denied.status, 401);
  assert.ok(
    denied.headers
      .get("www-authenticate")
      .includes("oauth-protected-resource/mcp"),
  );
  assert.equal(
    (
      await s.call("/register", "POST", {
        redirect_uris: ["https://unknown.example/callback"],
      })
    ).status,
    400,
  );
  assert.equal(
    (await s.call("/v1/project", "PUT", snapshot, s.owner)).status,
    200,
  );
  assert.equal(
    (await s.call("/v1/project", "PUT", { ...snapshot, id: "other" }, s.owner))
      .status,
    409,
  );
  const { access_token: token } = await connect(
    s,
    "project:read project:propose",
  );
  const rpc = async (method, params = {}) =>
    (
      await (
        await s.call(
          "/mcp",
          "POST",
          { jsonrpc: "2.0", id: 1, method, params },
          token,
        )
      ).json()
    ).result;
  assert.equal(
    (await rpc("initialize", { protocolVersion: "2025-11-25" }))
      .protocolVersion,
    "2025-11-25",
  );
  assert.deepEqual(
    (await rpc("tools/list")).tools.map((t) => t.name),
    ["read_project", "propose_project_edit"],
  );
  const read = () => rpc("tools/call", { name: "read_project", arguments: {} });
  assert.deepEqual(JSON.parse((await read()).content[0].text), snapshot);
  const propose = (input) =>
    rpc("tools/call", { name: "propose_project_edit", arguments: input });
  const id = JSON.parse((await propose(changes)).content[0].text).id;
  assert.equal(JSON.parse((await propose(changes)).content[0].text).id, id);
  assert.equal(
    (await propose({ ...changes, changes: { delete: true } })).isError,
    true,
  );
  assert.equal(
    (await s.call("/v1/proposals", "GET", undefined, token)).status,
    401,
  );
  assert.equal(
    (await s.call("/v1/proposals", "GET", undefined, s.consent)).status,
    401,
  );
  assert.deepEqual(
    (await (await s.call("/v1/proposals", "GET", undefined, s.owner)).json())
      .proposals,
    [{ id, ...changes }],
  );
  assert.equal(
    JSON.parse((await read()).content[0].text).description,
    snapshot.description,
  );
  assert.equal(
    (
      await s.call(
        "/v1/proposals/" + id,
        "PATCH",
        { status: "applied" },
        s.owner,
      )
    ).status,
    200,
  );
  assert.equal(
    (
      await s.call(
        "/v1/proposals/" + id,
        "PATCH",
        { status: "applied" },
        s.owner,
      )
    ).status,
    200,
  );
  assert.equal(
    (
      await s.call(
        "/v1/proposals/" + id,
        "PATCH",
        { status: "rejected" },
        s.owner,
      )
    ).status,
    409,
  );
  assert.equal(
    (
      await s.call(
        "/v1/project",
        "PUT",
        { ...snapshot, ...changes.changes, revision: "b".repeat(64) },
        s.owner,
      )
    ).status,
    200,
  );
  assert.equal(
    JSON.parse((await read()).content[0].text).description,
    changes.changes.description,
  );
  assert.equal((await propose(changes)).isError, true);
});

test("read-only connections only see read_project and cannot queue a proposal", async (t) => {
  const s = await start(t);
  await s.call("/v1/project", "PUT", snapshot, s.owner);
  const { access_token: token } = await connect(s, "project:read");
  const call = async (method, params) =>
    (
      await s.call(
        "/mcp",
        "POST",
        { jsonrpc: "2.0", id: 5, method, params },
        token,
      )
    ).json();
  assert.equal((await call("tools/list", {})).result.tools.length, 1);
  assert.ok(
    (
      await call("tools/call", {
        name: "propose_project_edit",
        arguments: changes,
      })
    ).error,
  );
  assert.equal(
    (
      await s.call("/v1/project", "PUT", snapshot, s.owner, {
        origin: "https://another.example",
      })
    ).status,
    403,
  );
});

test("disconnect invalidates access and refresh tokens for only that connection", async (t) => {
  const s = await start(t);
  await s.call("/v1/project", "PUT", snapshot, s.owner);
  const first = await connect(s, "project:read");
  const other = await connect(s, "project:read");
  const revoke = new URLSearchParams({
    token: first.refresh_token,
    client_id: first.client_id,
  });
  assert.equal((await s.call("/revoke", "POST", revoke)).status, 200);
  const ping = { jsonrpc: "2.0", id: 1, method: "ping" };
  for (const token of [first.access_token, first.original]) {
    assert.equal((await s.call("/mcp", "POST", ping, token)).status, 401);
  }
  assert.equal(
    (await s.call("/mcp", "POST", ping, other.access_token)).status,
    200,
  );
  const refresh = new URLSearchParams({
    grant_type: "refresh_token",
    refresh_token: first.refresh_token,
    client_id: first.client_id,
  });
  assert.equal((await s.call("/token", "POST", refresh)).status, 400);
});

test("project snapshot and pending decisions survive restart", async (t) => {
  const dir = await mkdtemp(join(tmpdir(), "lotti-relay-"));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const path = join(dir, "test.sqlite");
  const first = openStore(path);
  first.publish(snapshot);
  const proposal = first.propose(changes);
  first.close();
  const second = openStore(path);
  try {
    assert.deepEqual(second.snapshot(), snapshot);
    assert.equal(second.pending().proposals[0].id, proposal.id);
  } finally {
    second.close();
  }
});
