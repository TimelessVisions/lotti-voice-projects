import { digest, equal, randomToken, requireInput } from "./store.mjs";

const scope = "project:read project:propose";
const methods = ["S256"];
const encodeHtml = (s) =>
  String(s).replace(
    /[<>&"']/g,
    (c) =>
      ({ "<": "&lt;", ">": "&gt;", "&": "&amp;", '"': "&quot;", "'": "&#39;" })[
        c
      ],
  );
const escapeForm = (s) =>
  '<input type="hidden" name="request" value="' + encodeHtml(s) + '">';

function consentPage(res, data, request, retry = false) {
  const host = encodeHtml(new URL(data.redirect_uri).host);
  const grants = (data.scope || scope).split(" ");
  const permissions = [
    grants.includes("project:read") &&
      "Read the published title, description and linked task list.",
    grants.includes("project:propose") &&
      "Suggest title or description changes for you to review in Lotti.",
  ].filter(Boolean);
  res.writeHead(retry ? 403 : 200, {
    "Content-Type": "text/html; charset=utf-8",
    "Referrer-Policy": "same-origin",
    "Content-Security-Policy":
      `default-src 'none'; style-src 'unsafe-inline'; form-action 'self' ${new URL(data.redirect_uri).origin}; frame-ancestors 'none'; base-uri 'none'`,
  });
  res.end(`<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Connect to Lotti</title><style>
:root{color-scheme:light dark;font:17px/1.5 system-ui}main{max-width:28rem;margin:8vh auto;padding:0 1.25rem}
h1{font-size:1.8rem;line-height:1.2}form,label{display:grid;gap:.5rem}form{gap:1rem}input,button{box-sizing:border-box;font:inherit;padding:.7rem;border-radius:.5rem}button{cursor:pointer}
</style><main><h1>Connect to your Lotti project</h1><p>Allow <strong>${host}</strong> to use this project.</p>
<ul>${permissions.map((p) => "<li>" + p + "</li>").join("")}</ul>
${retry ? '<p role="alert">Check the project connection passphrase and try again.</p>' : ""}
<form action="/authorize" method="post">${escapeForm(request)}<label>Project connection passphrase
<input required type="password" name="key" autocomplete="current-password"></label><button>Allow access</button></form></main></html>`);
}
const validRedirect = (raw) => {
  try {
    const u = new URL(raw);
    return (
      !u.hash &&
      !u.username &&
      !u.password &&
      (u.protocol === "https:" ||
        (u.protocol === "http:" &&
          ["localhost", "127.0.0.1", "[::1]"].includes(u.hostname)))
    );
  } catch {
    return false;
  }
};

export function authRoutes({
  store,
  publicUrl,
  consentKey,
  reply,
  body,
  registrationRedirects,
}) {
  const resource = publicUrl + "/mcp";
  const allowedScopes = scope.split(" ");
  const failures = new Map();
  function issueTokens(
    res,
    clientId,
    grantedScope,
    connection = randomToken(),
  ) {
    const grant = { clientId, scope: grantedScope, resource, connection };
    reply(res, 200, {
      access_token: store.issue("access", grant, 3600),
      refresh_token: store.issue("refresh", grant, 30 * 86400),
      token_type: "Bearer",
      expires_in: 3600,
      scope: grantedScope,
    });
  }
  function validRequested(p) {
    const scopes = (p.get("scope") || scope).split(" ").filter(Boolean);
    return (
      p.get("response_type") === "code" &&
      store.validClient(p.get("client_id"), p.get("redirect_uri")) &&
      p.get("code_challenge_method") === "S256" &&
      /^[A-Za-z0-9_-]{43}$/.test(p.get("code_challenge") || "") &&
      (!p.has("resource") || p.get("resource") === resource) &&
      scopes.length > 0 &&
      scopes.every((s) => allowedScopes.includes(s))
    );
  }
  return async function route(req, res, url) {
    if (
      req.method === "GET" &&
      [
        "/.well-known/oauth-protected-resource/mcp",
        "/.well-known/oauth-protected-resource",
      ].includes(url.pathname)
    ) {
      reply(res, 200, {
        resource,
        authorization_servers: [publicUrl],
        scopes_supported: allowedScopes,
        bearer_methods_supported: ["header"],
      });
      return true;
    }
    if (
      req.method === "GET" &&
      url.pathname === "/.well-known/oauth-authorization-server"
    ) {
      reply(res, 200, {
        issuer: publicUrl,
        authorization_endpoint: publicUrl + "/authorize",
        token_endpoint: publicUrl + "/token",
        revocation_endpoint: publicUrl + "/revoke",
        registration_endpoint: publicUrl + "/register",
        response_types_supported: ["code"],
        code_challenge_methods_supported: methods,
        grant_types_supported: ["authorization_code", "refresh_token"],
        token_endpoint_auth_methods_supported: ["none"],
        scopes_supported: allowedScopes,
      });
      return true;
    }
    if (req.method === "POST" && url.pathname === "/register") {
      const input = JSON.parse(await body(req, 16384));
      const uris = input?.redirect_uris;
      requireInput(
        Array.isArray(uris) &&
          uris.length > 0 &&
          uris.length <= 8 &&
          uris.every(
            (u) =>
              typeof u === "string" &&
              u.length <= 2048 &&
              validRedirect(u) &&
              registrationRedirects.includes(u),
          ),
        "The relay operator must allow each exact connector callback URL.",
      );
      const id = store.register(uris);
      reply(res, 201, {
        client_id: id,
        redirect_uris: uris,
        grant_types: ["authorization_code", "refresh_token"],
        response_types: ["code"],
        token_endpoint_auth_method: "none",
      });
      return true;
    }
    if (req.method === "GET" && url.pathname === "/authorize") {
      requireInput(
        validRequested(url.searchParams),
        "Invalid client, callback, scope or PKCE challenge.",
      );
      const data = Object.fromEntries(url.searchParams);
      const request = store.issue("consent", data, 300);
      consentPage(res, data, request);
      return true;
    }
    if (req.method === "POST" && url.pathname === "/authorize") {
      requireInput(
        req.headers.origin === publicUrl,
        "Open the authorization page at its configured address.",
        403,
      );
      const form = new URLSearchParams(await body(req, 8192));
      const ip = req.socket.remoteAddress;
      const now = Date.now();
      for (const [k, f] of failures)
        if (now - f.since >= 600000) failures.delete(k);
      const f = failures.get(ip) || { since: now, count: 0 };
      requireInput(
        f.count < 12,
        "Too many attempts. Try again in ten minutes.",
        429,
      );
      const request = form.get("request");
      const data = store.lookup("consent", request);
      requireInput(
        data,
        "Connection request expired. Reconnect from the assistant.",
      );
      if (!equal(form.get("key"), consentKey)) {
        failures.set(ip, { ...f, count: f.count + 1 });
        consentPage(res, data, request, true);
        return true;
      }
      store.lookup("consent", request, true);
      const callback = new URL(data.redirect_uri);
      callback.searchParams.set("code", store.issue("code", data, 120));
      if (data.state) callback.searchParams.set("state", data.state);
      res.writeHead(303, { Location: callback.href });
      res.end();
      return true;
    }
    if (req.method === "POST" && url.pathname === "/revoke") {
      const form = new URLSearchParams(await body(req, 8192));
      const token = form.get("token");
      const grant =
        store.lookup("refresh", token) || store.lookup("access", token);
      if (grant && grant.clientId === form.get("client_id"))
        store.revokeConnection(grant.connection);
      reply(res, 200, {});
      return true;
    }
    if (req.method === "POST" && url.pathname === "/token") {
      const p = new URLSearchParams(await body(req, 16384));
      if (p.get("grant_type") === "refresh_token") {
        const token = p.get("refresh_token");
        const grant = store.lookup("refresh", token);
        if (
          !grant ||
          grant.clientId !== p.get("client_id") ||
          grant.resource !== resource ||
          (p.has("resource") && p.get("resource") !== resource)
        ) {
          reply(res, 400, { error: "invalid_grant" });
          return true;
        }
        const requested = p.get("scope") || grant.scope;
        if (
          !requested.split(" ").every((s) => grant.scope.split(" ").includes(s))
        ) {
          reply(res, 400, { error: "invalid_scope" });
          return true;
        }
        store.lookup("refresh", token, true);
        issueTokens(res, grant.clientId, requested, grant.connection);
        return true;
      }
      const data = store.lookup("code", p.get("code"));
      const verifier = p.get("code_verifier") || "";
      if (
        p.get("grant_type") !== "authorization_code" ||
        !data ||
        data.client_id !== p.get("client_id") ||
        data.redirect_uri !== p.get("redirect_uri") ||
        !/^[A-Za-z0-9._~-]{43,128}$/.test(verifier) ||
        !equal(data.code_challenge, digest(verifier)) ||
        (p.has("resource") && p.get("resource") !== resource)
      ) {
        reply(res, 400, { error: "invalid_grant" });
        return true;
      }
      store.lookup("code", p.get("code"), true);
      issueTokens(res, data.client_id, data.scope || scope);
      return true;
    }
    return false;
  };
}
