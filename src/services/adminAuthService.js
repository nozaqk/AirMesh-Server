import { randomUUID } from "node:crypto";
import { generateOpaqueId, nowIso, sha256Hex } from "../security/crypto.js";
import { isValidUsername, normalizeUsername } from "../security/validation.js";

const ADMIN_MIN_PASSWORD_LEN = 12;

// Built-in Server Administrator created on first start when no administrator exists.
// Its password must be changed once at first login (the dashboard enforces this).
// The default is public in the source code; it is a product decision and should be rotated on any exposed server.
export const DEFAULT_ADMIN_USERNAME = "AirMesh.Bit";
export const DEFAULT_ADMIN_PASSWORD = "Airmesh123";

// Administration methods still allowed while the default password has not been changed.
export const PASSWORD_CHANGE_ALLOWED_METHODS = Object.freeze([
  "admin.status",
  "admin.login",
  "admin.changePassword",
  "admin.logout"
]);

/**
 * Server Administrator identity service (local IPC only).
 * - Completely separate from Node (`accounts`) identities.
 * - On first start with no administrator, creates the built-in default administrator flagged for a mandatory password change.
 * - Passwords are hashed with the configured password hasher; plaintext is never stored or logged.
 */
export class AdminAuthService {
  constructor({ db, config, passwordHasher, tokenManager, auditService = null }) {
    this.db = db;
    this.config = config;
    this.passwordHasher = passwordHasher;
    this.tokenManager = tokenManager;
    this.auditService = auditService;
  }

  hasAdministrators() {
    const row = this.db.prepare("SELECT COUNT(*) AS count FROM admin_accounts").get();
    return (row?.count || 0) > 0;
  }

  /**
   * Create the built-in default administrator when no administrator exists yet. Idempotent.
   */
  async ensureDefaultAdministrator() {
    if (this.hasAdministrators()) {
      return { created: false };
    }

    const adminId = generateOpaqueId("adm");
    const passwordHash = await this.passwordHasher.hash(DEFAULT_ADMIN_PASSWORD);
    const now = nowIso();

    this.db
      .prepare(
        `INSERT INTO admin_accounts (
          id, username, password_hash, role, status, created_at, updated_at, last_login_at, must_change_password
        ) VALUES (?, ?, ?, 'owner', 'active', ?, ?, ?, 1)`
      )
      .run(adminId, DEFAULT_ADMIN_USERNAME, passwordHash, now, now, now);

    if (this.auditService) {
      this.auditService.record({
        actorType: "system",
        actorId: null,
        action: "admin.default_created",
        targetType: "admin_account",
        targetId: adminId,
        outcome: "success",
        details: { username: DEFAULT_ADMIN_USERNAME, passwordChangeRequired: true }
      });
    }

    return { created: true, adminId };
  }

  mustChangePassword(adminId) {
    const row = this.db
      .prepare("SELECT must_change_password FROM admin_accounts WHERE id = ?")
      .get(adminId);
    return Boolean(row?.must_change_password);
  }

  /**
   * Change the signed-in administrator's password (username is fixed).
   * Revokes all other sessions for this administrator; the current session stays signed in.
   */
  async changePassword({ adminId, sessionId, currentPassword, newPassword }) {
    if (typeof currentPassword !== "string" || currentPassword.length === 0) {
      throw new Error("Enter your current password.");
    }
    if (typeof newPassword !== "string" || newPassword.length < ADMIN_MIN_PASSWORD_LEN || newPassword.length > 128) {
      throw new Error(`Administrator password must be between ${ADMIN_MIN_PASSWORD_LEN} and 128 characters.`);
    }
    if (newPassword === DEFAULT_ADMIN_PASSWORD) {
      throw new Error("Choose a password different from the default.");
    }

    const row = this.db.prepare("SELECT * FROM admin_accounts WHERE id = ?").get(adminId);
    if (!row || row.status !== "active") {
      throw new Error("Administrator account is not available.");
    }

    const check = await this.passwordHasher.verify(currentPassword, row.password_hash);
    if (!check.valid) {
      throw new Error("Current password is incorrect.");
    }
    if (newPassword === currentPassword) {
      throw new Error("Choose a password different from the current one.");
    }

    const newHash = await this.passwordHasher.hash(newPassword);
    const now = nowIso();
    const tx = this.db.transaction(() => {
      this.db
        .prepare("UPDATE admin_accounts SET password_hash = ?, must_change_password = 0, updated_at = ? WHERE id = ?")
        .run(newHash, now, adminId);
      this.db
        .prepare("UPDATE admin_sessions SET revoked_at = COALESCE(revoked_at, ?) WHERE admin_id = ? AND id != ?")
        .run(now, adminId, sessionId);
    });
    tx();

    if (this.auditService) {
      this.auditService.record({
        actorType: "admin",
        actorId: adminId,
        action: "admin.password.change",
        targetType: "admin_account",
        targetId: adminId,
        outcome: "success"
      });
    }

    return { changed: true };
  }

  async login({ username, password, clientInfo = "local-ipc" }) {
    if (!this.hasAdministrators()) {
      throw new Error("No administrator account exists yet.");
    }
    if (!isValidUsername(username) || typeof password !== "string" || password.length === 0) {
      throw new Error("Enter a valid administrator username and password.");
    }

    const normalized = normalizeUsername(username);
    const row = this.db
      .prepare("SELECT * FROM admin_accounts WHERE username = ? COLLATE NOCASE")
      .get(normalized);

    if (!row || row.status !== "active") {
      if (this.auditService) {
        this.auditService.record({
          actorType: "admin",
          actorId: null,
          action: "admin.login",
          targetType: "admin_username",
          targetId: normalized,
          outcome: "failure"
        });
      }
      throw new Error("Invalid administrator credentials.");
    }

    const check = await this.passwordHasher.verify(password, row.password_hash);
    if (!check.valid) {
      if (this.auditService) {
        this.auditService.record({
          actorType: "admin",
          actorId: row.id,
          action: "admin.login",
          targetType: "admin_account",
          targetId: row.id,
          outcome: "failure"
        });
      }
      throw new Error("Invalid administrator credentials.");
    }

    const now = nowIso();
    this.db
      .prepare("UPDATE admin_accounts SET last_login_at = ?, updated_at = ? WHERE id = ?")
      .run(now, now, row.id);

    const session = this._createAdminSession({
      adminId: row.id,
      username: row.username,
      role: row.role,
      clientInfo
    });

    if (this.auditService) {
      this.auditService.record({
        actorType: "admin",
        actorId: row.id,
        action: "admin.login",
        targetType: "admin_account",
        targetId: row.id,
        outcome: "success",
        details: { clientInfo }
      });
    }

    return {
      admin: {
        id: row.id,
        username: row.username,
        role: row.role,
        passwordChangeRequired: Boolean(row.must_change_password)
      },
      token: session.token,
      sessionId: session.sessionId,
      expiresAt: session.expiresAt
    };
  }

  _createAdminSession({ adminId, username, role, clientInfo = "local-ipc" }) {
    const sid = randomUUID();
    const signed = this.tokenManager.signAdminToken({
      adminId,
      username,
      role,
      sessionId: sid,
      ttl: "8h"
    });
    const now = nowIso();
    this.db
      .prepare(
        `INSERT INTO admin_sessions (
          id, admin_id, token_hash, client_info, created_at, expires_at, last_used_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?)`
      )
      .run(
        sid,
        adminId,
        sha256Hex(signed.token),
        clientInfo ? String(clientInfo).slice(0, 120) : "local-ipc",
        now,
        signed.expiresAt,
        now
      );

    return { sessionId: sid, token: signed.token, expiresAt: signed.expiresAt };
  }

  verifyAdminToken(token) {
    let claims;
    try {
      claims = this.tokenManager.verifyAdminToken(token);
    } catch {
      return { ok: false, message: "Invalid or expired administrator session." };
    }

    const row = this.db
      .prepare(
        `SELECT s.id, s.admin_id, s.expires_at, s.revoked_at,
                a.username, a.role, a.status
         FROM admin_sessions s
         JOIN admin_accounts a ON a.id = s.admin_id
         WHERE s.id = ? AND s.token_hash = ?`
      )
      .get(claims.sid, sha256Hex(token));

    if (!row || row.revoked_at || row.status !== "active" || Date.parse(row.expires_at) <= Date.now()) {
      return { ok: false, message: "Administrator session is revoked or expired." };
    }

    this.db.prepare("UPDATE admin_sessions SET last_used_at = ? WHERE id = ?").run(nowIso(), row.id);
    return {
      ok: true,
      sessionId: row.id,
      admin: { id: row.admin_id, username: row.username, role: row.role }
    };
  }

  listAdminSessions() {
    const now = nowIso();
    return this.db
      .prepare(
        `SELECT s.id, s.admin_id, a.username, a.role, s.client_info,
                s.created_at, s.expires_at, s.last_used_at, s.revoked_at
         FROM admin_sessions s
         JOIN admin_accounts a ON a.id = s.admin_id
         ORDER BY s.created_at DESC
         LIMIT 100`
      )
      .all()
      .map((r) => ({
        id: r.id,
        adminId: r.admin_id,
        username: r.username,
        role: r.role,
        clientInfo: r.client_info,
        status: r.revoked_at ? "revoked" : r.expires_at <= now ? "expired" : "active",
        createdAt: r.created_at,
        expiresAt: r.expires_at,
        lastUsedAt: r.last_used_at,
        revokedAt: r.revoked_at
      }));
  }

  revokeAdminSession(sessionId, actorId = "admin") {
    const res = this.db
      .prepare("UPDATE admin_sessions SET revoked_at = COALESCE(revoked_at, ?) WHERE id = ?")
      .run(nowIso(), sessionId);
    if (res.changes > 0 && this.auditService) {
      this.auditService.record({
        actorType: "admin",
        actorId,
        action: "admin.session.revoke",
        targetType: "admin_session",
        targetId: sessionId,
        outcome: "success"
      });
    }
    return { revoked: res.changes > 0, sessionId };
  }
}
