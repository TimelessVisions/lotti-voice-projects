import { DatabaseSync } from "node:sqlite";
import { randomBytes, createHash, timingSafeEqual } from "node:crypto";

export const randomToken = () => randomBytes(32).toString("base64url");
export const digest = (value) =>
  createHash("sha256").update(value).digest("base64url");
export const equal = (a, b) =>
  typeof a === "string" &&
  typeof b === "string" &&
  timingSafeEqual(Buffer.from(digest(a)), Buffer.from(digest(b)));

export class RequestError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}
export function requireInput(condition, message, status = 400) {
  if (!condition) throw new RequestError(status, message);
}
export function object(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}
function validString(value, max, empty = false) {
  return (
    typeof value === "string" &&
    (empty || value.trim().length > 0) &&
    value.length <= max
  );
}

export function openStore(filename) {
  const db = new DatabaseSync(filename);
  db.exec(`
    PRAGMA journal_mode=WAL;
    CREATE TABLE IF NOT EXISTS project (slot INTEGER PRIMARY KEY CHECK(slot=1), snapshot TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS proposals (id TEXT PRIMARY KEY, body TEXT NOT NULL, status TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS clients (id TEXT PRIMARY KEY, redirects TEXT NOT NULL, created INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS credentials (digest TEXT PRIMARY KEY, kind TEXT NOT NULL, data TEXT NOT NULL, expires INTEGER NOT NULL);
  `);
  function snapshot() {
    const row = db.prepare("SELECT snapshot FROM project WHERE slot=1").get();
    if (!row)
      throw new RequestError(404, "Publish this project from Lotti first.");
    return JSON.parse(row.snapshot);
  }
  return {
    close: () => db.close(),
    snapshot,
    publish(value) {
      requireInput(
        object(value) &&
          validString(value.id, 200) &&
          typeof value.revision === "string" &&
          /^[a-f0-9]{64}$/.test(value.revision) &&
          validString(value.title, 1000) &&
          validString(value.description, 50000, true),
        "Invalid project snapshot.",
      );
      requireInput(
        value.tasks === undefined ||
          (Array.isArray(value.tasks) && value.tasks.length <= 2000),
        "Invalid tasks.",
      );
      const out = {
        id: value.id,
        revision: value.revision,
        title: value.title,
        description: value.description,
      };
      if (value.tasks !== undefined)
        out.tasks = value.tasks.map((task) => {
          requireInput(
            object(task) && validString(task.title, 1000),
            "Invalid task.",
          );
          const safe = { title: task.title };
          for (const field of ["id", "status"])
            if (task[field] !== undefined) {
              requireInput(
                validString(task[field], 256),
                "Invalid task field.",
              );
              safe[field] = task[field];
            }
          return safe;
        });
      const row = db.prepare("SELECT snapshot FROM project WHERE slot=1").get();
      requireInput(
        !row || JSON.parse(row.snapshot).id === out.id,
        "This relay is paired with another project.",
        409,
      );
      db.prepare(
        "INSERT OR REPLACE INTO project(slot,snapshot) VALUES(1,?)",
      ).run(JSON.stringify(out));
      return { id: out.id, revision: out.revision };
    },
    propose(input) {
      const project = snapshot();
      requireInput(
        object(input) &&
          input.projectId === project.id &&
          input.baseRevision === project.revision,
        "Refresh the project before proposing an edit.",
        409,
      );
      const changes = input.changes;
      requireInput(
        object(changes) &&
          Object.keys(changes).length > 0 &&
          Object.keys(changes).every(
            (k) => k === "title" || k === "description",
          ),
        "Unsupported changes.",
      );
      if ("title" in changes)
        requireInput(validString(changes.title, 1000), "Invalid title.");
      if ("description" in changes)
        requireInput(
          validString(changes.description, 50000, true),
          "Invalid description.",
        );
      if (input.reason !== undefined)
        requireInput(validString(input.reason, 4000, true), "Invalid reason.");
      const serialized = JSON.stringify({
        projectId: project.id,
        baseRevision: project.revision,
        changes: Object.fromEntries(
          Object.entries(changes).sort(([a], [b]) => a.localeCompare(b)),
        ),
        reason: input.reason ?? "",
      });
      const id = digest(serialized);
      const existing = db
        .prepare("SELECT status FROM proposals WHERE id=?")
        .get(id);
      if (existing) return { id, status: existing.status };
      const queued = db
        .prepare(
          "SELECT count(*) AS total FROM proposals WHERE status='pending'",
        )
        .get().total;
      requireInput(
        queued < 200,
        "Review pending proposals in Lotti first.",
        429,
      );
      db.prepare("INSERT INTO proposals VALUES(?,?,'pending')").run(
        id,
        serialized,
      );
      return { id, status: "pending" };
    },
    pending() {
      return {
        proposals: db
          .prepare(
            "SELECT id, body FROM proposals WHERE status='pending' ORDER BY rowid",
          )
          .all()
          .map((row) => ({ id: row.id, ...JSON.parse(row.body) })),
      };
    },
    decide(id, status) {
      requireInput(
        ["applied", "rejected"].includes(status),
        "Invalid proposal status.",
      );
      const result = db
        .prepare(
          "UPDATE proposals SET status=? WHERE id=? AND status IN ('pending',?)",
        )
        .run(status, id, status);
      requireInput(
        result.changes === 1,
        "Unknown proposal or conflicting decision.",
        409,
      );
      return { id, status };
    },
    register(redirects) {
      db.prepare("DELETE FROM clients WHERE created < ?").run(
        Date.now() - 90 * 86400000,
      );
      const total = db.prepare("SELECT count(*) AS n FROM clients").get().n;
      requireInput(total < 2000, "Client registration limit reached.", 429);
      const id = randomToken();
      db.prepare("INSERT INTO clients VALUES(?,?,?)").run(
        id,
        JSON.stringify(redirects),
        Date.now(),
      );
      return id;
    },
    validClient(id, redirect) {
      const row = db
        .prepare("SELECT redirects FROM clients WHERE id=?")
        .get(id || "");
      return !!row && JSON.parse(row.redirects).includes(redirect);
    },
    issue(kind, data, seconds) {
      db.prepare("DELETE FROM credentials WHERE expires<=?").run(Date.now());
      const token = randomToken();
      db.prepare("INSERT INTO credentials VALUES(?,?,?,?)").run(
        digest(token),
        kind,
        JSON.stringify(data),
        Date.now() + seconds * 1000,
      );
      return token;
    },
    revokeConnection(connection) {
      db.prepare(
        "DELETE FROM credentials WHERE kind IN ('access','refresh') AND json_extract(data,'$.connection')=?",
      ).run(connection);
    },
    lookup(kind, token, consume = false) {
      if (!token) return null;
      const row = db
        .prepare(
          "SELECT data FROM credentials WHERE digest=? AND kind=? AND expires>?",
        )
        .get(digest(token), kind, Date.now());
      if (!row) return null;
      if (consume)
        db.prepare("DELETE FROM credentials WHERE digest=?").run(digest(token));
      return JSON.parse(row.data);
    },
  };
}
