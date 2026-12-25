// Best-effort App Store icon lookup for MCP subscription tasks.
// Pure outbound HTTP helper: never touches D1 or Scope Durable Objects, and must be called before
// opening a write session so external latency never sits inside a write window or DO transaction.
import {
  isValidSubscriptionImageBase64,
  MAX_SUBSCRIPTION_IMAGE_BASE64,
  MAX_SUBSCRIPTION_IMAGE_BYTES,
} from '../domain/subscription';

export const DEFAULT_APP_STORE_COUNTRY = 'tw';
export const APP_STORE_TIMEOUT_MS = 5_000;
export const MAX_APP_STORE_LOOKUPS_PER_BATCH = 5;
export const MAX_APP_STORE_SEARCH_BYTES = 2 * 1024 * 1024;
export const MAX_APP_STORE_REDIRECTS = 3;

const REDIRECT_STATUSES = new Set([301, 302, 303, 307, 308]);
const MZSTATIC_HOST_RE = /^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.mzstatic\.com$/;
const ARTWORK_SIZE_RE = /^(.*)\/\d+x\d+bb(?:\.[a-z0-9]+)?$/i;
const SUBTITLE_SPLIT_RE = /[:：\-\u2013\u2014|｜(（]|\s+by\s+/i;
const TOKEN_RE = /[\p{L}\p{N}]+/gu;
const PLAN_SUFFIX_RE =
  /^(?:premium|pro|plus|max|ultra|family|individual|duo|student|basic|standard|lite)*(?:\p{Script=Han}*(?:方案|會員|訂閱))?$/u;
const CJK_RE = /\p{Script=Han}|\p{Script=Hiragana}|\p{Script=Katakana}|\p{Script=Hangul}/u;

export interface AppStoreLookupOptions {
  /** Injected in tests so unit/integration tests never touch the network. */
  fetch?: typeof fetch;
  timeoutMs?: number;
  country?: string;
}

export type AppStoreLookupResult =
  | { ok: true; imageBase64: string; matchedName: string }
  | { ok: false; reason: string };

/**
 * Only https URLs on `apps.apple.com` or `*.mzstatic.com` (default port, no userinfo) are
 * allowed. Checked on the initial request and every manual redirect hop.
 */
export function isAllowedAppleUrl(raw: string | URL): URL | null {
  let url: URL;
  try {
    url = raw instanceof URL ? new URL(raw.toString()) : new URL(raw);
  } catch {
    return null;
  }
  if (url.protocol !== 'https:') return null;
  if (url.username !== '' || url.password !== '') return null;
  if (url.port !== '' && url.port !== '443') return null;
  const host = url.hostname.toLowerCase();
  if (host === 'apps.apple.com' || MZSTATIC_HOST_RE.test(host)) return url;
  return null;
}

/**
 * Rewrites an Apple `*.mzstatic.com` artwork URL (e.g. `.../100x100bb.jpg`) to `.../180x180bb.jpg`.
 * Returns null if the host is not an allowed `*.mzstatic.com` HTTPS host or the path does not end
 * with Apple's `<W>x<H>bb.<ext>` suffix.
 */
export function rewriteArtworkUrl180(raw: string): URL | null {
  const url = isAllowedAppleUrl(raw);
  if (!url) return null;
  if (!MZSTATIC_HOST_RE.test(url.hostname.toLowerCase())) return null;
  const match = ARTWORK_SIZE_RE.exec(url.pathname);
  if (!match) return null;
  url.pathname = `${match[1]}/180x180bb.jpg`;
  return isAllowedAppleUrl(url);
}

/** Checks the JPEG start (`FF D8 FF`) and end (`FF D9`) markers, so a truncated download is refused. */
export function isJpegBytes(bytes: Uint8Array): boolean {
  const n = bytes.byteLength;
  return (
    n >= 5 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff && bytes[n - 2] === 0xff && bytes[n - 1] === 0xd9
  );
}

function bytesToBase64(bytes: Uint8Array): string {
  const CHUNK = 0x4000;
  const parts: string[] = [];
  for (let i = 0; i < bytes.byteLength; i += CHUNK) {
    parts.push(String.fromCharCode(...bytes.subarray(i, i + CHUNK)));
  }
  return btoa(parts.join(''));
}

function primaryTitle(trackName: string): string {
  const normalized = trackName.normalize('NFKC').trim();
  const first = normalized.split(SUBTITLE_SPLIT_RE, 1)[0]?.trim() ?? '';
  return first !== '' ? first : normalized;
}

function tokenize(text: string): string[] {
  return text.normalize('NFKC').toLowerCase().match(TOKEN_RE) ?? [];
}

/**
 * Checks whether an App Store result's `trackName` plausibly matches the requested service
 * name, rejecting unrelated hits while allowing subtitles (e.g. "Spotify: Music and Podcasts")
 * and plan suffixes (e.g. "YouTube Premium" -> "YouTube", "Claude Pro" -> "Claude by Anthropic").
 */
export function matchesAppStoreResult(query: string, trackName: string): boolean {
  const qTokens = tokenize(query);
  const tAllTokens = tokenize(trackName);
  const tPrimaryTokens = tokenize(primaryTitle(trackName));
  const qCompact = qTokens.join('');
  const tAllCompact = tAllTokens.join('');
  const tPrimaryCompact = tPrimaryTokens.join('');

  if (qCompact === '' || tAllCompact === '') return false;
  if (qCompact === tPrimaryCompact || qCompact === tAllCompact) return true;

  // Query tokens are a leading prefix of the app's primary title (e.g. "1Password" -> "1Password 8").
  if (
    qCompact.length >= 2 &&
    tPrimaryTokens.length >= qTokens.length &&
    qTokens.every((tok, idx) => tPrimaryTokens[idx] === tok)
  ) {
    return true;
  }

  // Only a plan name may follow the app's title ("YouTube Premium" -> "YouTube"); any other extra
  // word names a different product ("Google Drive" is not "Google").
  const primaryLongEnough =
    tPrimaryCompact.length >= 3 ||
    tPrimaryTokens.length >= 2 ||
    (CJK_RE.test(tPrimaryCompact) && tPrimaryCompact.length >= 2);
  if (
    primaryLongEnough &&
    qCompact.startsWith(tPrimaryCompact) &&
    PLAN_SUFFIX_RE.test(qCompact.slice(tPrimaryCompact.length))
  ) {
    return true;
  }

  // CJK names often omit spaces between brand and product (e.g. "動畫瘋" -> "巴哈姆特動畫瘋").
  if (CJK_RE.test(qCompact) && qCompact.length >= 2 && tPrimaryCompact.includes(qCompact)) return true;

  return false;
}

type FetchBytesResult = { ok: true; bytes: Uint8Array } | { ok: false; reason: string };

async function readCappedBytes(resp: Response, maxBytes: number): Promise<FetchBytesResult> {
  const contentLength = resp.headers.get('Content-Length');
  if (contentLength !== null && contentLength.trim() !== '') {
    const declared = Number(contentLength);
    if (Number.isFinite(declared) && declared > maxBytes) {
      await resp.body?.cancel();
      return { ok: false, reason: `response exceeds ${maxBytes}-byte size limit` };
    }
  }

  const reader = resp.body?.getReader();
  if (!reader) {
    const buf = new Uint8Array(await resp.arrayBuffer());
    if (buf.byteLength > maxBytes) {
      return { ok: false, reason: `response exceeds ${maxBytes}-byte size limit` };
    }
    return { ok: true, bytes: buf };
  }

  const chunks: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > maxBytes) {
      await reader.cancel();
      return { ok: false, reason: `response exceeds ${maxBytes}-byte size limit` };
    }
    chunks.push(value);
  }

  const out = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    out.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return { ok: true, bytes: out };
}

/** Cancelling an already-failed stream rejects; that must not stop the task from being written. */
async function discardBody(resp: Response): Promise<void> {
  await resp.body?.cancel().catch(() => {});
}

async function fetchAppleBytes(
  initialUrl: URL,
  maxBytes: number,
  doFetch: typeof fetch,
  signal: AbortSignal,
  accept: string,
): Promise<FetchBytesResult> {
  let current: URL | null = isAllowedAppleUrl(initialUrl);
  if (!current) return { ok: false, reason: 'disallowed host' };

  for (let hops = 0; ; hops += 1) {
    let resp: Response;
    try {
      resp = await doFetch(current.toString(), {
        redirect: 'manual',
        signal,
        headers: { Accept: accept },
      });
    } catch {
      if (signal.aborted) return { ok: false, reason: 'request timed out' };
      return { ok: false, reason: 'network request failed' };
    }

    if (REDIRECT_STATUSES.has(resp.status)) {
      await discardBody(resp);
      const location = resp.headers.get('Location');
      if (!location) return { ok: false, reason: `HTTP ${resp.status} redirect without Location` };
      if (hops >= MAX_APP_STORE_REDIRECTS) return { ok: false, reason: 'too many redirects' };
      let resolved: URL;
      try {
        resolved = new URL(location, current);
      } catch {
        return { ok: false, reason: 'invalid redirect location' };
      }
      const allowed = isAllowedAppleUrl(resolved);
      if (!allowed) return { ok: false, reason: 'redirect to disallowed host blocked' };
      current = allowed;
      continue;
    }

    if (resp.status !== 200) {
      await discardBody(resp);
      return { ok: false, reason: `HTTP ${resp.status}` };
    }

    try {
      return await readCappedBytes(resp, maxBytes);
    } catch {
      if (signal.aborted) return { ok: false, reason: 'request timed out' };
      return { ok: false, reason: 'failed to read response body' };
    }
  }
}

interface SearchLockup {
  title?: unknown;
  icon?: { template?: unknown } | null;
}

const SEARCH_DATA_RE = /<script type="application\/json" id="serialized-server-data">([\s\S]*?)<\/script>/;

/** Reads the top five apps out of an App Store search page; null when the page has no readable data. */
function parseSearchPage(html: string): SearchLockup[] | null {
  const json = SEARCH_DATA_RE.exec(html)?.[1];
  if (json === undefined) return null;
  try {
    const page = JSON.parse(json) as {
      data: { data: { shelves: { items?: { lockup?: SearchLockup | null }[] }[] } }[];
    };
    return page.data
      .flatMap((entry) => entry.data.shelves)
      .flatMap((shelf) => shelf.items ?? [])
      .flatMap((item) => (item.lockup ? [item.lockup] : []))
      .slice(0, 5);
  } catch {
    return null;
  }
}

/**
 * Looks up `query` on the App Store search page (country `tw` by default; Apple answers the iTunes
 * Search API with HTTP 429 when called from Cloudflare Workers), picks the first of the top
 * results that plausibly matches `query`, downloads its 180x180bb.jpg artwork from `*.mzstatic.com`,
 * verifies JPEG magic bytes and the T1 base64 size limit, and returns base64 or a failure reason.
 * Never throws.
 */
export async function lookupAppStoreIcon(
  query: string,
  options: AppStoreLookupOptions = {},
): Promise<AppStoreLookupResult> {
  const trimmed = query.trim();
  if (trimmed === '') return { ok: false, reason: 'empty app_store query' };

  const doFetch = options.fetch ?? fetch;
  const country = options.country ?? DEFAULT_APP_STORE_COUNTRY;
  const timeoutMs = options.timeoutMs ?? APP_STORE_TIMEOUT_MS;
  const signal = AbortSignal.timeout(timeoutMs);

  const searchUrl = new URL(`https://apps.apple.com/${country}/iphone/search`);
  searchUrl.searchParams.set('term', trimmed);

  const searchRes = await fetchAppleBytes(
    searchUrl,
    MAX_APP_STORE_SEARCH_BYTES,
    doFetch,
    signal,
    'text/html',
  );
  if (!searchRes.ok) return { ok: false, reason: `search failed (${searchRes.reason})` };

  const results = parseSearchPage(new TextDecoder().decode(searchRes.bytes));
  if (!results) return { ok: false, reason: 'search failed (unreadable page)' };
  const nameOf = (r: SearchLockup | null) => (typeof r?.title === 'string' ? r.title.trim() : '');
  // Plan names ("YouTube Premium") often rank another app first, so look a few results down.
  const wanted = tokenize(trimmed).join('');
  const match =
    results.find((r) => wanted !== '' && tokenize(primaryTitle(nameOf(r))).join('') === wanted) ??
    results.find((r) => nameOf(r) !== '' && matchesAppStoreResult(trimmed, nameOf(r)));
  if (!match) {
    const top = nameOf(results[0] ?? null);
    return {
      ok: false,
      reason: top === '' ? 'no matching app found' : `first result '${top}' did not match '${trimmed}'`,
    };
  }
  const trackName = nameOf(match);

  const template = match.icon?.template;
  if (typeof template !== 'string') {
    return { ok: false, reason: 'matching result had no artwork URL' };
  }

  const artworkUrl = rewriteArtworkUrl180(template.replace('{w}x{h}{c}.{f}', '180x180bb.jpg'));
  if (!artworkUrl) {
    return { ok: false, reason: 'artwork URL host or format is not allowed' };
  }

  const imageRes = await fetchAppleBytes(
    artworkUrl,
    MAX_SUBSCRIPTION_IMAGE_BYTES,
    doFetch,
    signal,
    'image/jpeg',
  );
  if (!imageRes.ok) return { ok: false, reason: `artwork download failed (${imageRes.reason})` };

  if (!isJpegBytes(imageRes.bytes)) {
    return { ok: false, reason: 'downloaded artwork is not a JPEG' };
  }

  const imageBase64 = bytesToBase64(imageRes.bytes);
  if (imageBase64.length > MAX_SUBSCRIPTION_IMAGE_BASE64 || !isValidSubscriptionImageBase64(imageBase64)) {
    return { ok: false, reason: `artwork exceeds ${MAX_SUBSCRIPTION_IMAGE_BASE64}-character base64 limit` };
  }

  return { ok: true, imageBase64, matchedName: trackName };
}

/**
 * Resolves a batch of optional `app_store` queries: deduplicates names (case-insensitively after
 * trimming) and caps distinct network lookups at `maxLookups` (default 5). Queries beyond the cap
 * fail gracefully without issuing network requests.
 */
export async function lookupAppStoreIconsBatch(
  queries: readonly (string | undefined)[],
  options: AppStoreLookupOptions & { maxLookups?: number } = {},
): Promise<Array<AppStoreLookupResult | undefined>> {
  const maxLookups = options.maxLookups ?? MAX_APP_STORE_LOOKUPS_PER_BATCH;
  const uniqueOrder: string[] = [];
  const canonicalQuery = new Map<string, string>();

  for (const q of queries) {
    if (q === undefined) continue;
    const key = q.trim().toLowerCase();
    if (!canonicalQuery.has(key)) {
      canonicalQuery.set(key, q.trim());
      uniqueOrder.push(key);
    }
  }

  const toFetch = uniqueOrder.slice(0, maxLookups);
  const fetchedEntries = await Promise.all(
    toFetch.map(async (key) => [key, await lookupAppStoreIcon(canonicalQuery.get(key)!, options)] as const),
  );
  const byKey = new Map<string, AppStoreLookupResult>(fetchedEntries);

  for (const key of uniqueOrder.slice(maxLookups)) {
    byKey.set(key, {
      ok: false,
      reason: `batch App Store lookup cap (${maxLookups} unique apps) exceeded`,
    });
  }

  return queries.map((q) => (q === undefined ? undefined : byKey.get(q.trim().toLowerCase())));
}

export function formatIconLookupNote(query: string, reason: string, preservedExisting: boolean): string {
  const outcome = preservedExisting ? 'existing icon preserved' : 'saved without icon';
  return `App Store icon lookup for '${query}' skipped/failed (${reason}); ${outcome}.`;
}
