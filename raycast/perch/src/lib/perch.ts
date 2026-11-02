// The Raycast side: the preferences and the toasts. The work is in cli.ts.
import { getPreferenceValues, showHUD, showToast, Toast } from "@raycast/api";
import { callJson, callText, findPerch, itemsOf, PerchError, run, CallOptions } from "./cli";

interface Preferences {
  perchPath?: string;
  automationDir?: string;
}

function settings(): { bin: string; opts: CallOptions } {
  const prefs = getPreferenceValues<Preferences>();
  const env: Record<string, string> = {};
  if (prefs.automationDir && prefs.automationDir.trim()) env.PERCH_AUTOMATION_DIR = prefs.automationDir.trim();
  return { bin: findPerch(prefs.perchPath), opts: { env } };
}

export async function perchJson(args: string[], timeoutMs?: number): Promise<unknown> {
  const { bin, opts } = settings();
  return callJson(bin, args, { ...opts, timeoutMs });
}

export async function perchList<T = Record<string, unknown>>(args: string[]): Promise<T[]> {
  return itemsOf<T>(await perchJson(args));
}

export async function perchText(args: string[], timeoutMs?: number): Promise<string> {
  const { bin, opts } = settings();
  return callText(bin, args, { ...opts, timeoutMs });
}

/** The exit code and output as they are, for a job that finishes `partial` (exit 1) and still has something to say. */
export async function perchRaw(args: string[], timeoutMs?: number) {
  const { bin, opts } = settings();
  return run(bin, args, { ...opts, timeoutMs });
}

export function explain(error: unknown): string {
  if (error instanceof PerchError) return error.hint ? `${error.message}. ${error.hint}` : error.message;
  return error instanceof Error ? error.message : String(error);
}

/** For a command with no window: run it, show what Perch said in the HUD, or the problem as a toast. */
export async function hud(args: string[], fallback: string): Promise<void> {
  try {
    const said = await perchText(args);
    await showHUD(said.split("\n")[0] || fallback);
  } catch (error) {
    await showToast({ style: Toast.Style.Failure, title: "Perch", message: explain(error) });
  }
}

/** For a command with a window: run it with a toast. */
export async function withToast(title: string, args: string[], timeoutMs?: number): Promise<string | undefined> {
  const toast = await showToast({ style: Toast.Style.Animated, title });
  try {
    const said = await perchText(args, timeoutMs);
    toast.style = Toast.Style.Success;
    toast.title = said.split("\n")[0] || title;
    return said;
  } catch (error) {
    toast.style = Toast.Style.Failure;
    toast.title = "Perch";
    toast.message = explain(error);
    return undefined;
  }
}
