// The part of the extension that does not depend on Raycast, so it can be tested with plain node.
import { execFile } from "node:child_process";
import { existsSync } from "node:fs";
import { homedir } from "node:os";
import { posix, win32 } from "node:path";

/** Exit codes of `perch` and what to say about them (perch help exit-codes). */
const EXIT_MESSAGES: Record<number, string> = {
  1: "Perch could not finish that",
  2: "That command was not understood",
  3: "Perch is not running",
  4: "Perch refused the token. Perch may have restarted, so try again",
  5: "Perch rejected the value",
  6: "Perch will not run that here (a permission or tier)",
  7: "That is not available on this computer",
  8: "Perch could not find that",
  9: "That took too long",
  10: "Perch is busy or the change conflicted",
  11: "That was cancelled",
  12: "More than one thing matches that name",
  13: "That needs confirmation, so do it in Perch",
};

export class PerchError extends Error {
  code: number;
  hint?: string;
  constructor(code: number, message: string, hint?: string) {
    super(message);
    this.name = "PerchError";
    this.code = code;
    this.hint = hint;
  }
}

export interface RunResult {
  code: number;
  stdout: string;
  stderr: string;
}

/** The places the tool usually is, in the order to try them. `explicit` is the preference, if the person set one. */
export function candidatePaths(explicit: string | undefined, platform: string = process.platform, home: string = homedir()): string[] {
  const list: string[] = [];
  const { join } = platform === "win32" ? win32 : posix; // the paths of the platform asked about
  if (explicit && explicit.trim()) list.push(explicit.trim().replace(/^~(?=\/|$)/, home));
  if (platform === "win32") {
    const local = process.env.LOCALAPPDATA ?? join(home, "AppData", "Local");
    const programs = process.env.ProgramFiles ?? "C:\\Program Files";
    list.push(join(local, "Programs", "Perch", "cli", "perch.exe"), join(programs, "Perch", "cli", "perch.exe"));
  } else {
    list.push(
      join(home, ".local", "bin", "perch"),
      "/usr/local/bin/perch",
      "/opt/homebrew/bin/perch",
      join(home, "Applications", "Perch.app", "Contents", "Resources", "bin", "perch"),
      "/Applications/Perch.app/Contents/Resources/bin/perch",
    );
  }
  return list;
}

/** The first candidate that exists, or plain `perch` (found on the PATH) as a last try. */
export function findPerch(explicit: string | undefined, exists: (p: string) => boolean = existsSync, platform: string = process.platform): string {
  for (const p of candidatePaths(explicit, platform)) if (exists(p)) return p;
  return platform === "win32" ? "perch.exe" : "perch";
}

export function run(bin: string, args: string[], opts: { env?: Record<string, string>; timeoutMs?: number } = {}): Promise<RunResult> {
  return new Promise((resolve, reject) => {
    // A script (the tests' stand-in for perch) is run with node: Windows cannot execute one directly.
    const script = bin.endsWith(".mjs");
    execFile(
      script ? process.execPath : bin,
      script ? [bin, ...args] : args,
      { env: { ...process.env, ...(opts.env ?? {}) }, timeout: opts.timeoutMs ?? 60_000, maxBuffer: 16 * 1024 * 1024, windowsHide: true },
      (error, stdout, stderr) => {
        if (error && (error as NodeJS.ErrnoException).code === "ENOENT") {
          reject(new PerchError(3, "The perch tool was not found", "Set its path in the extension's preferences"));
          return;
        }
        if (error && (error as { killed?: boolean }).killed) {
          reject(new PerchError(9, EXIT_MESSAGES[9]));
          return;
        }
        const code = error ? (typeof (error as { code?: unknown }).code === "number" ? ((error as { code: number }).code) : 1) : 0;
        resolve({ code, stdout: String(stdout), stderr: String(stderr) });
      },
    );
  });
}

/** What a failed run says. With --json the tool prints the error object on stdout; otherwise stderr has the sentence. */
export function errorFrom(result: RunResult): PerchError {
  let message = "";
  let hint: string | undefined;
  try {
    const parsed = JSON.parse(result.stdout);
    const e = parsed?.error ?? parsed;
    if (typeof e?.message === "string") message = e.message;
    if (typeof e?.hint === "string") hint = e.hint;
  } catch {
    /* not JSON */
  }
  if (!message) message = result.stderr.trim().split("\n").filter(Boolean).slice(-1)[0] ?? "";
  if (!message) message = EXIT_MESSAGES[result.code] ?? `perch exited with ${result.code}`;
  else if (EXIT_MESSAGES[result.code] && result.code === 3) message = EXIT_MESSAGES[3];
  return new PerchError(result.code, message, hint);
}

export interface CallOptions {
  env?: Record<string, string>;
  timeoutMs?: number;
}

/** Runs a command that prints JSON (`--json` is added) and returns what it printed. */
export async function callJson(bin: string, args: string[], opts: CallOptions = {}): Promise<unknown> {
  const result = await run(bin, [...args, "--json"], opts);
  if (result.code !== 0) throw errorFrom(result);
  const text = result.stdout.trim();
  if (!text) return null;
  try {
    return JSON.parse(text);
  } catch {
    throw new PerchError(1, "Perch printed something that was not JSON");
  }
}

/** Runs a command that prints a sentence, and returns it. */
export async function callText(bin: string, args: string[], opts: CallOptions = {}): Promise<string> {
  const result = await run(bin, args, opts);
  if (result.code !== 0) throw errorFrom(result);
  return result.stdout.trim();
}

/** The list inside a reply: `{items: [...]}` (or a bare array). */
export function itemsOf<T = Record<string, unknown>>(data: unknown): T[] {
  if (Array.isArray(data)) return data as T[];
  const items = (data as { items?: unknown } | null)?.items;
  return Array.isArray(items) ? (items as T[]) : [];
}

/** A dotted path such as `battery.percent` read from an item. */
export function pick(item: unknown, path: string): unknown {
  return path.split(".").reduce<unknown>((o, k) => (o && typeof o === "object" ? (o as Record<string, unknown>)[k] : undefined), item);
}
