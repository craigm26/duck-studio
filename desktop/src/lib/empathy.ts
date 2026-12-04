// Optional local Empathy sidecar client (`duckbatch/scripts/empathy_server.py`).
//
// Zero hosted default. Nothing is ever sent unless the user explicitly enters
// a local address (e.g. http://127.0.0.1:8772) in Settings.

export const EMPATHY_URL_KEY = 'studio.empathy.url.v1';

export interface EmpathyHealth {
  ok: boolean;
  mode?: string;
  emotions?: string[];
  error?: string;
}

export interface EmpathyReply {
  emotion: string;
  probability: number;
  preempted_by: string | null;
  should_play: boolean;
  latency_ms: number;
}

export function loadEmpathyURL(): string {
  try {
    return (localStorage.getItem(EMPATHY_URL_KEY) ?? '').trim();
  } catch {
    return '';
  }
}

export function saveEmpathyURL(url: string): string {
  const cleaned = url.trim().replace(/\/+$/, '');
  try {
    if (cleaned) localStorage.setItem(EMPATHY_URL_KEY, cleaned);
    else localStorage.removeItem(EMPATHY_URL_KEY);
  } catch {
    // ignore storage errors in restricted contexts
  }
  return cleaned;
}

export function isAllowedLocalURL(url: string): boolean {
  try {
    const u = new URL(url);
    if (u.protocol !== 'http:' && u.protocol !== 'https:') return false;
    if (u.protocol === 'https:') return true;
    const h = u.hostname.toLowerCase();
    return h === '127.0.0.1' || h === 'localhost' || h === '::1' || h.endsWith('.local')
      || h.startsWith('192.168.') || h.startsWith('10.') || h.startsWith('100.');
  } catch {
    return false;
  }
}

export async function checkEmpathyHealth(url: string): Promise<EmpathyHealth> {
  const base = url.trim().replace(/\/+$/, '');
  if (!isAllowedLocalURL(base)) {
    return { ok: false, error: 'Use http:// on this computer or your LAN, or https://.' };
  }
  try {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 3000);
    const res = await fetch(`${base}/health`, { signal: ctrl.signal });
    clearTimeout(timer);
    if (!res.ok) return { ok: false, error: `HTTP ${res.status}` };
    const body = await res.json();
    return { ok: !!body.ok, mode: body.mode, emotions: body.emotions };
  } catch (e: any) {
    return { ok: false, error: e?.name === 'AbortError' ? 'Timed out' : 'Could not reach sidecar' };
  }
}

export async function classifyEmpathy(
  url: string,
  text: string,
  expressiveness: string = 'when_sure',
): Promise<EmpathyReply | null> {
  const base = url.trim().replace(/\/+$/, '');
  if (!base || !isAllowedLocalURL(base)) return null;
  try {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 2500);
    const res = await fetch(`${base}/empathy`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ text, kind: 'react', expressiveness }),
      signal: ctrl.signal,
    });
    clearTimeout(timer);
    if (!res.ok) return null;
    return (await res.json()) as EmpathyReply;
  } catch {
    return null;
  }
}
