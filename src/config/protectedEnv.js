import { parse as parseDotenv } from "dotenv";
import { existsSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join, resolve, win32 } from "node:path";

/**
 * Resolve the protected environment file for this process.
 *
 * Order: an explicit DOTENV_CONFIG_PATH, then AIRMESH_ENV_FILE, then (on Windows only)
 * server.env inside the protected ProgramData data directory the installer creates.
 * Returns null when no protected file applies (for example Linux, where systemd's
 * EnvironmentFile supplies the variables).
 */
export function resolveProtectedEnvFile(env = process.env, platform = process.platform) {
  if (env.DOTENV_CONFIG_PATH) return env.DOTENV_CONFIG_PATH;
  if (env.AIRMESH_ENV_FILE) return env.AIRMESH_ENV_FILE;
  if (platform === "win32") {
    const base = env.ProgramData || env.PROGRAMDATA || "C:\\ProgramData";
    return win32.join(base, "AirMeshServer", "server.env");
  }
  return null;
}

/**
 * Resolve the disk log directory before full config validation runs so early startup
 * errors (missing secret, bad env value, port conflict, DB error) are still persisted
 * to airmesh-server.log for offline desktop diagnostics.
 */
export function resolveBootstrapLogDir(env = process.env, platform = process.platform) {
  if (env.AIRMESH_LOG_DIR && String(env.AIRMESH_LOG_DIR).trim()) {
    return resolve(String(env.AIRMESH_LOG_DIR).trim());
  }
  if (env.AIRMESH_DATA_DIR && String(env.AIRMESH_DATA_DIR).trim()) {
    return join(resolve(String(env.AIRMESH_DATA_DIR).trim()), "logs");
  }
  if (env.AIRMESH_USE_OS_DATA_DIR === "true" || platform === "win32") {
    if (platform === "win32") {
      const base = env.ProgramData || env.PROGRAMDATA || "C:\\ProgramData";
      return win32.join(base, "AirMeshServer", "logs");
    }
    if (platform === "darwin") {
      return join(homedir(), "Library", "Application Support", "AirMeshServer", "logs");
    }
    const xdg = env.XDG_DATA_HOME || join(homedir(), ".local", "share");
    return join(xdg, "airmesh-server", "logs");
  }
  return resolve("./data/logs");
}

/**
 * Decode an env file buffer while stripping UTF-8 BOM or converting UTF-16LE / UTF-16BE BOMs
 * produced by Windows PowerShell 5.1 Set-Content / Out-File redirection.
 */
function decodeEnvBuffer(buf) {
  if (buf.length >= 3 && buf[0] === 0xef && buf[1] === 0xbb && buf[2] === 0xbf) {
    return buf.subarray(3).toString("utf8");
  }
  if (buf.length >= 2 && buf[0] === 0xff && buf[1] === 0xfe) {
    return buf.subarray(2).toString("utf16le");
  }
  if (buf.length >= 2 && buf[0] === 0xfe && buf[1] === 0xff) {
    const swapped = Buffer.allocUnsafe(buf.length - 2);
    for (let i = 2; i + 1 < buf.length; i += 2) {
      swapped[i - 2] = buf[i + 1];
      swapped[i - 1] = buf[i];
    }
    return swapped.toString("utf16le");
  }
  return buf.toString("utf8").replace(/^\uFEFF/, "");
}

/**
 * Load the protected environment file into process.env without overriding values that are
 * already set, so explicit service or shell configuration always wins.
 */
export function loadProtectedEnv(env = process.env, platform = process.platform) {
  const file = resolveProtectedEnvFile(env, platform);
  if (!file) return { path: null, exists: false, loaded: false, error: null };
  const exists = existsSync(file);
  if (!exists) return { path: file, exists: false, loaded: false, error: "file not found" };
  try {
    const raw = readFileSync(file);
    const decoded = decodeEnvBuffer(raw);
    const parsed = parseDotenv(decoded);
    for (const [key, value] of Object.entries(parsed)) {
      if (!Object.prototype.hasOwnProperty.call(process.env, key)) {
        process.env[key] = value;
      }
    }
    return {
      path: file,
      exists: true,
      loaded: true,
      error: null
    };
  } catch (err) {
    return {
      path: file,
      exists: true,
      loaded: false,
      error: err.message || String(err)
    };
  }
}

// Load eagerly when imported by the Server entry point, before any module reads configuration.
const startup = loadProtectedEnv();
export const protectedEnvStatus = startup;

if (startup.path) {
  // Startup diagnostics go to stderr so they appear in the service error log.
  console.error(
    `[protected-env] path=${startup.path} exists=${startup.exists} loaded=${startup.loaded}` +
      (startup.error ? ` error=${startup.error}` : "")
  );
}
