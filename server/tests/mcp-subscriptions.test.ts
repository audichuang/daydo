import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import {
  isSubscriptionStopped,
  MAX_SUBSCRIPTION_IMAGE_BYTES,
  nextSubscriptionBillingDay,
  parseMcpSubscriptionInput,
  subscriptionBillingDays,
  subscriptionMonthSummary,
  sumDecimalAmounts,
} from '../src/domain/subscription';
import {
  isAllowedAppleUrl,
  isJpegBytes,
  lookupAppStoreIcon,
  lookupAppStoreIconsBatch,
  matchesAppStoreResult,
  MAX_APP_STORE_LOOKUPS_PER_BATCH,
  rewriteArtworkUrl180,
} from '../src/mcp/appStoreIcon';
import { HINTS, OPEN_WORLD, TOOL_DEFS } from '../src/mcp/registry';
import { FIX_NOW } from './helpers/appFixture';
import {
  call,
  createServerHarness,
  deviceOp,
  projectRow,
  pulled,
  seedBasic,
  taskRow,
} from './helpers/serverHarness';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const vectorsPath = path.resolve(__dirname, '../../spec/fixtures/subscription-schedule.json');

interface SharedScheduleVectors {
  billingDaysCases: Array<{
    name: string;
    start: string;
    rrule: string;
    from: string;
    to: string;
    expected: string[];
  }>;
  nextBillingDayCases: Array<{
    name: string;
    start: string;
    rrule: string;
    today: string;
    expectedNext: string | null;
    expectedStopped: boolean;
  }>;
  monthSummaryCases: Array<{
    name: string;
    month: string;
    today: string;
    tasks: Array<{
      id: string;
      sortKey: string;
      start: string;
      rrule: string;
      amount: string;
      currency: string;
    }>;
    expectedOccurrences: Array<{
      taskId: string;
      date: string;
      billed: boolean;
      isToday: boolean;
    }>;
    expectedTotals: Array<{
      currency: string;
      total: string;
      remaining: string;
      billed: string;
    }>;
  }>;
}

const SAMPLE_JPEG = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46, 0x00, 0x01, 0xff, 0xd9]);
const SAMPLE_JPEG_B64 = Buffer.from(SAMPLE_JPEG).toString('base64');
const SAMPLE_JPEG_2 = new Uint8Array([0xff, 0xd8, 0xff, 0xdb, 0x00, 0x43, 0x00, 0x08, 0x06, 0x06, 0x07, 0x06, 0xff, 0xd9]);
const SAMPLE_JPEG_2_B64 = Buffer.from(SAMPLE_JPEG_2).toString('base64');
const PNG_BYTES = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00]);

function searchPage(apps: { trackName: string; artworkUrl100: string }[]): string {
  const items = apps.map((app) => ({
    lockup: { title: app.trackName, icon: { template: app.artworkUrl100.replace('100x100bb.jpg', '{w}x{h}{c}.{f}') } },
  }));
  const data = { data: [{ data: { shelves: [{ items }] } }] };
  return `<html><script type="application/json" id="serialized-server-data">${JSON.stringify(data)}</script></html>`;
}

function makeAppStoreFetch(
  catalog: Record<string, { trackName: string; artworkUrl100: string; bytes?: Uint8Array } | null>,
  recorded: string[] = [],
): typeof fetch {
  return (async (input: RequestInfo | URL) => {
    const urlStr = typeof input === 'string' ? input : input instanceof URL ? input.toString() : input.url;
    recorded.push(urlStr);
    const url = new URL(urlStr);
    if (url.hostname === 'apps.apple.com' && url.pathname === '/tw/iphone/search') {
      const term = (url.searchParams.get('term') ?? '').toLowerCase();
      const entry = catalog[term];
      return new Response(searchPage(entry ? [entry] : []), { headers: { 'Content-Type': 'text/html' } });
    }
    for (const entry of Object.values(catalog)) {
      if (!entry) continue;
      const expected = rewriteArtworkUrl180(entry.artworkUrl100)?.toString();
      if (expected === urlStr) {
        return new Response(Buffer.from(entry.bytes ?? SAMPLE_JPEG), {
          status: 200,
          headers: { 'Content-Type': 'image/jpeg' },
        });
      }
    }
    return new Response('not found', { status: 404 });
  }) as typeof fetch;
}

describe('shared subscription schedule vectors (spec/fixtures/subscription-schedule.json)', () => {
  const vectors = JSON.parse(readFileSync(vectorsPath, 'utf8')) as SharedScheduleVectors;

  it('matches all billingDaysCases', () => {
    expect(vectors.billingDaysCases.length).toBeGreaterThan(0);
    for (const c of vectors.billingDaysCases) {
      expect(subscriptionBillingDays(c.start, c.rrule, c.from, c.to), c.name).toEqual(c.expected);
    }
  });

  it('matches all nextBillingDayCases', () => {
    expect(vectors.nextBillingDayCases.length).toBeGreaterThan(0);
    for (const c of vectors.nextBillingDayCases) {
      expect(nextSubscriptionBillingDay(c.start, c.rrule, c.today), c.name).toBe(c.expectedNext);
      expect(isSubscriptionStopped(c.rrule, c.today), c.name).toBe(c.expectedStopped);
    }
  });

  it('matches all monthSummaryCases with exact decimal totals', () => {
    expect(vectors.monthSummaryCases.length).toBeGreaterThan(0);
    for (const c of vectors.monthSummaryCases) {
      const summary = subscriptionMonthSummary(
        c.tasks.map((t) => ({
          taskId: t.id,
          projectId: 'p1',
          title: t.id,
          sortKey: t.sortKey,
          startDay: t.start,
          repeatRule: t.rrule,
          subscription: { amount: t.amount, currency: t.currency },
        })),
        c.month,
        c.today,
      );
      expect(
        summary.charges.map((ch) => ({
          taskId: ch.taskId,
          date: ch.date,
          billed: ch.billed,
          isToday: ch.isToday,
        })),
        c.name,
      ).toEqual(c.expectedOccurrences);
      expect(summary.totals, c.name).toEqual(c.expectedTotals);
    }
  });

  it('sums arbitrary decimal amounts without floating-point drift', () => {
    expect(sumDecimalAmounts([])).toBe('0');
    expect(sumDecimalAmounts(['0.1', '0.2'])).toBe('0.3');
    expect(sumDecimalAmounts(['19.99', '0.01'])).toBe('20');
    expect(sumDecimalAmounts(['0.00', '0'])).toBe('0');
    expect(sumDecimalAmounts(['123456789012.3456', '0.0004'])).toBe('123456789012.346');
  });
});

describe('MCP hints, annotations, and descriptions for T1b', () => {
  it('sets readOnlyHint and openWorldHint accurately and documents stop/resume/price-change', () => {
    const byName = Object.fromEntries(TOOL_DEFS.map((t) => [t.name, t]));
    expect(HINTS.list_subscriptions).toBe('read');
    expect(OPEN_WORLD.has('list_subscriptions')).toBe(false);
    expect(byName.list_subscriptions!.annotations).toEqual({
      readOnlyHint: true,
      openWorldHint: false,
    });

    for (const tool of ['create_task', 'batch_add_tasks', 'update_task']) {
      expect(OPEN_WORLD.has(tool), tool).toBe(true);
      expect(byName[tool]!.annotations.openWorldHint, tool).toBe(true);
      expect(byName[tool]!.annotations.readOnlyHint, tool).toBe(false);
    }

    expect(byName.list_subscriptions!.description).toContain('update_task');
    expect(byName.list_subscriptions!.description).toContain('UNTIL');
    expect(byName.update_task!.description).toContain('UNTIL');
    expect(byName.update_task!.description).toContain('app_store');
    expect(byName.create_task!.description).toContain('app_store');
    expect(byName.batch_add_tasks!.description).toContain('app_store');
  });
});

describe('list_subscriptions MCP tool', () => {
  it('lists active subscriptions, monthly charges, per-currency totals, and respects include_stopped and timezone', async () => {
    // FIX_NOW is 2026-11-15T04:00:00Z -> 2026-11-15 in Asia/Taipei, 2026-11-14 in America/Los_Angeles.
    const h = createServerHarness({ getNow: () => FIX_NOW });
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'project', projectRow('p-archived', { archivedAt: FIX_NOW - 1000 })),
      deviceOp(
        h,
        'task',
        taskRow('sub-netflix', 'p1', {
          title: 'Netflix',
          sortKey: 'a0',
          startDay: '2026-01-15',
          repeatRule: 'RRULE:FREQ=MONTHLY',
          subscription: `{"amount":"390","currency":"TWD","icon":{"image":"${SAMPLE_JPEG_B64}"}}`,
        }),
      ),
      deviceOp(
        h,
        'task',
        taskRow('sub-cloud', 'p1', {
          title: 'Cloud Pro',
          sortKey: 'a1',
          startDay: '2026-01-31',
          repeatRule: 'RRULE:FREQ=MONTHLY',
          subscription: '{"amount":"19.99","currency":"USD","icon":{"emoji":"☁️"}}',
        }),
      ),
      deviceOp(
        h,
        'task',
        taskRow('sub-stopped', 'p1', {
          title: 'Old Music',
          sortKey: 'a2',
          startDay: '2026-01-05',
          repeatRule: 'RRULE:FREQ=MONTHLY;UNTIL=20261110',
          subscription: '{"amount":"190","currency":"TWD"}',
        }),
      ),
      deviceOp(
        h,
        'task',
        taskRow('sub-trashed', 'p1', {
          title: 'Deleted Sub',
          sortKey: 'a3',
          startDay: '2026-11-15',
          repeatRule: 'RRULE:FREQ=MONTHLY',
          deletedAt: FIX_NOW - 500,
          subscription: '{"amount":"999","currency":"TWD"}',
        }),
      ),
      deviceOp(
        h,
        'task',
        taskRow('sub-archived', 'p-archived', {
          title: 'Archived Sub',
          sortKey: 'a4',
          startDay: '2026-11-15',
          repeatRule: 'RRULE:FREQ=MONTHLY',
          subscription: '{"amount":"888","currency":"TWD"}',
        }),
      ),
    ]);

    // Default call: current month 2026-11 in Asia/Taipei (today = 2026-11-15), include_stopped = false
    const res = await call(h, 'u-a', 'list_subscriptions');
    expect(res.isError, res.text).toBe(false);
    expect(res.text).not.toContain(SAMPLE_JPEG_B64);
    expect(res.json).toEqual({
      month: '2026-11',
      today: '2026-11-15',
      timezone: 'Asia/Taipei',
      subscriptions: [
        {
          task_id: 'sub-netflix',
          project_id: 'p1',
          title: 'Netflix',
          amount: '390',
          currency: 'TWD',
          icon: { image: true },
          repeat: 'RRULE:FREQ=MONTHLY',
          first_billing_date: '2026-01-15',
          next_billing_date: '2026-11-15',
          stopped: false,
        },
        {
          task_id: 'sub-cloud',
          project_id: 'p1',
          title: 'Cloud Pro',
          amount: '19.99',
          currency: 'USD',
          icon: { emoji: '☁️' },
          repeat: 'RRULE:FREQ=MONTHLY',
          first_billing_date: '2026-01-31',
          next_billing_date: '2026-11-30',
          stopped: false,
        },
      ],
      charges: [
        {
          task_id: 'sub-stopped',
          project_id: 'p1',
          title: 'Old Music',
          date: '2026-11-05',
          amount: '190',
          currency: 'TWD',
          billed: true,
          is_today: false,
        },
        {
          task_id: 'sub-netflix',
          project_id: 'p1',
          title: 'Netflix',
          date: '2026-11-15',
          amount: '390',
          currency: 'TWD',
          billed: false,
          is_today: true,
        },
        {
          task_id: 'sub-cloud',
          project_id: 'p1',
          title: 'Cloud Pro',
          date: '2026-11-30',
          amount: '19.99',
          currency: 'USD',
          billed: false,
          is_today: false,
        },
      ],
      totals: [
        { currency: 'TWD', total: '580', remaining: '390', billed: '190' },
        { currency: 'USD', total: '19.99', remaining: '19.99', billed: '0' },
      ],
    });

    // include_stopped: true adds Old Music to subscriptions list
    const withStopped = await call(h, 'u-a', 'list_subscriptions', { include_stopped: true });
    expect(withStopped.isError, withStopped.text).toBe(false);
    expect(withStopped.json.subscriptions.map((s: any) => [s.task_id, s.stopped, s.next_billing_date])).toEqual([
      ['sub-netflix', false, '2026-11-15'],
      ['sub-cloud', false, '2026-11-30'],
      ['sub-stopped', true, null],
    ]);

    // Explicit future month (2027-02): Jan 31 clamps to 2027-02-28; stopped subscription has no charge
    const feb2027 = await call(h, 'u-a', 'list_subscriptions', { month: '2027-02' });
    expect(feb2027.isError, feb2027.text).toBe(false);
    expect(feb2027.json.charges.map((c: any) => [c.task_id, c.date, c.billed])).toEqual([
      ['sub-netflix', '2027-02-15', false],
      ['sub-cloud', '2027-02-28', false],
    ]);

    // Different timezone shifts `today`: in America/Los_Angeles it's 2026-11-14, so 2026-11-15 is NOT today
    const la = await call(h, 'u-a', 'list_subscriptions', { timezone: 'America/Los_Angeles' });
    expect(la.isError, la.text).toBe(false);
    expect(la.json.today).toBe('2026-11-14');
    const netflixCharge = la.json.charges.find((c: any) => c.task_id === 'sub-netflix');
    expect(netflixCharge.is_today).toBe(false);
    expect(netflixCharge.billed).toBe(false);

    // Invalid arguments rejected before hitting snapshot
    expect((await call(h, 'u-a', 'list_subscriptions', { month: '2026-13' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'list_subscriptions', { month: '2026-11-01' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'list_subscriptions', { timezone: 'Not/A_Zone' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'list_subscriptions', { include_stopped: 'yes' })).isError).toBe(true);
  });
});

describe('appStoreIcon security, rewriting, matching, and validation', () => {
  it('allows only https apps.apple.com and *.mzstatic.com', () => {
    expect(isAllowedAppleUrl('https://apps.apple.com/search?term=Netflix')?.hostname).toBe('apps.apple.com');
    expect(isAllowedAppleUrl('https://is1-ssl.mzstatic.com/image/thumb/x/100x100bb.jpg')?.hostname).toBe(
      'is1-ssl.mzstatic.com',
    );
    expect(isAllowedAppleUrl('https://a.b.mzstatic.com/x')?.hostname).toBe('a.b.mzstatic.com');

    for (const bad of [
      'http://apps.apple.com/search',
      'http://is1-ssl.mzstatic.com/image/100x100bb.jpg',
      'https://mzstatic.com/image/100x100bb.jpg',
      'https://evilmzstatic.com/100x100bb.jpg',
      'https://is1-ssl.mzstatic.com.evil.com/100x100bb.jpg',
      'https://apps.apple.com.evil.com/search',
      'https://127.0.0.1/100x100bb.jpg',
      'https://user:pass@apps.apple.com/search',
      'https://apps.apple.com:8443/search',
      'javascript:alert(1)',
    ]) {
      expect(isAllowedAppleUrl(bad), bad).toBeNull();
    }
  });

  it('rewrites .../100x100bb.jpg paths to .../180x180bb.jpg and rejects invalid hosts/paths', () => {
    expect(
      rewriteArtworkUrl180('https://is1-ssl.mzstatic.com/image/thumb/Purple/v4/aa/bb/AppIcon/100x100bb.jpg')?.toString(),
    ).toBe('https://is1-ssl.mzstatic.com/image/thumb/Purple/v4/aa/bb/AppIcon/180x180bb.jpg');
    expect(
      rewriteArtworkUrl180('https://is2-ssl.mzstatic.com/image/thumb/Purple/512x512bb.png')?.toString(),
    ).toBe('https://is2-ssl.mzstatic.com/image/thumb/Purple/180x180bb.jpg');
    expect(rewriteArtworkUrl180('https://apps.apple.com/image/100x100bb.jpg')).toBeNull();
    expect(rewriteArtworkUrl180('https://evil.example/image/100x100bb.jpg')).toBeNull();
    expect(rewriteArtworkUrl180('https://is1-ssl.mzstatic.com/image/not-sized.jpg')).toBeNull();
  });

  it('matches plausible App Store titles and rejects unrelated ones', () => {
    for (const [q, name] of [
      ['Netflix', 'Netflix'],
      ['Spotify', 'Spotify: Music and Podcasts'],
      ['YouTube Premium', 'YouTube'],
      ['Claude Pro', 'Claude by Anthropic'],
      ['iCloud+', 'iCloud'],
      ['Disney+', 'Disney+'],
      ['1Password', '1Password 8 - Password Manager'],
      ['Microsoft 365', 'Microsoft 365 Copilot'],
      ['X', 'X'],
      ['KKBOX', 'KKBOX - 音樂、Podcast'],
      ['LINE 貼圖超值方案', 'LINE'],
      ['動畫瘋', '巴哈姆特動畫瘋'],
      ['愛奇藝', '愛奇藝 - 陸劇、韓劇'],
    ]) {
      expect(matchesAppStoreResult(q, name), `${q} vs ${name}`).toBe(true);
    }

    for (const [q, name] of [
      ['SomeRandomServiceXYZ', 'Random Dice'],
      ['My Local Gym', 'Gymshark'],
      ['My Local Gym', 'MyFitnessPal'],
      ['Apple Music', 'Apple Podcasts'],
      ['CloudBox Pro', 'Dropbox'],
      ['X', 'Xbox'],
      ['Google Drive', 'Google'],
      ['Google 雲端硬碟', 'Google'],
      ['Notion Calendar', 'Notion：筆記、任務、AI'],
    ]) {
      expect(matchesAppStoreResult(q, name), `${q} vs ${name}`).toBe(false);
    }
  });

  it('prefers an exact name over an earlier partial match', async () => {
    const results = [
      { trackName: 'YouTube Music', artworkUrl100: 'https://is1-ssl.mzstatic.com/music/100x100bb.jpg' },
      { trackName: 'YouTube', artworkUrl100: 'https://is1-ssl.mzstatic.com/yt/100x100bb.jpg' },
    ];
    const fetchStub = (async (input: RequestInfo | URL) =>
      String(input).includes('apps.apple.com')
        ? new Response(searchPage(results))
        : new Response(SAMPLE_JPEG)) as typeof fetch;
    expect(await lookupAppStoreIcon('YouTube', { fetch: fetchStub })).toMatchObject({ matchedName: 'YouTube' });
  });

  it.each([302, 503])('reports a failed lookup when discarding a %i body rejects', async (status) => {
    const fetchStub = (async () =>
      new Response(
        new ReadableStream({
          cancel() {
            throw new Error('stream already failed');
          },
        }),
        { status, headers: { Location: 'https://evil.example/' } },
      )) as typeof fetch;
    expect(await lookupAppStoreIcon('Netflix', { fetch: fetchStub })).toMatchObject({ ok: false });
  });

  it.each(['<html></html>', '<script type="application/json" id="serialized-server-data">{"data":[{}]}</script>'])(
    'reports a search page it cannot read: %s',
    async (html) => {
      const fetchStub = (async () => new Response(html)) as typeof fetch;
      expect(await lookupAppStoreIcon('Netflix', { fetch: fetchStub })).toEqual({
        ok: false,
        reason: 'search failed (unreadable page)',
      });
    },
  );

  it('refuses a 206 partial image', async () => {
    const fetchStub = (async (input: RequestInfo | URL) =>
      String(input).includes('apps.apple.com')
        ? new Response(
            searchPage([{ trackName: 'Netflix', artworkUrl100: 'https://is1-ssl.mzstatic.com/a/100x100bb.jpg' }]),
          )
        : new Response(SAMPLE_JPEG, { status: 206 })) as typeof fetch;
    expect(await lookupAppStoreIcon('Netflix', { fetch: fetchStub })).toMatchObject({ ok: false });
  });

  it('uses a later search result when a different app ranks first', async () => {
    const results = [
      { trackName: 'Prime Video', artworkUrl100: 'https://is1-ssl.mzstatic.com/wrong/100x100bb.jpg' },
      { trackName: 'YouTube', artworkUrl100: 'https://is1-ssl.mzstatic.com/right/100x100bb.jpg' },
    ];
    const fetchStub = (async (input: RequestInfo | URL) => {
      const u = String(input);
      if (u.includes('apps.apple.com')) return new Response(searchPage(results), { status: 200 });
      return u.includes('/right/') ? new Response(SAMPLE_JPEG) : new Response(null, { status: 404 });
    }) as typeof fetch;
    expect(await lookupAppStoreIcon('YouTube Premium', { fetch: fetchStub })).toMatchObject({ ok: true, matchedName: 'YouTube' });
  });

  it('verifies JPEG magic bytes, rejects redirects elsewhere, oversize images, and timeouts', async () => {
    expect(isJpegBytes(SAMPLE_JPEG)).toBe(true);
    expect(isJpegBytes(PNG_BYTES)).toBe(false);
    expect(isJpegBytes(SAMPLE_JPEG.slice(0, -2)), 'truncated').toBe(false);
    expect(isJpegBytes(new Uint8Array([0xff, 0xd8]))).toBe(false);

    // 1. Success with country=tw default and 180x180bb.jpg request
    const calls: string[] = [];
    const okFetch = makeAppStoreFetch(
      {
        netflix: {
          trackName: 'Netflix',
          artworkUrl100: 'https://is1-ssl.mzstatic.com/image/thumb/AppIcon/100x100bb.jpg',
        },
      },
      calls,
    );
    const okRes = await lookupAppStoreIcon('Netflix', { fetch: okFetch });
    expect(okRes).toEqual({ ok: true, imageBase64: SAMPLE_JPEG_B64, matchedName: 'Netflix' });
    expect(calls).toEqual([
      'https://apps.apple.com/tw/iphone/search?term=Netflix',
      'https://is1-ssl.mzstatic.com/image/thumb/AppIcon/180x180bb.jpg',
    ]);

    // 2. Redirect to allowed *.mzstatic.com host succeeds; redirect to evil host is blocked without following
    const redirectCalls: string[] = [];
    const evilRedirectFetch = (async (input: RequestInfo | URL) => {
      const u = String(input);
      redirectCalls.push(u);
      if (u.includes('apps.apple.com')) {
        return new Response(
          searchPage([{ trackName: 'Netflix', artworkUrl100: 'https://is1-ssl.mzstatic.com/a/100x100bb.jpg' }]),
          { status: 200 },
        );
      }
      return new Response(null, { status: 302, headers: { Location: 'https://evil.example/steal.jpg' } });
    }) as typeof fetch;
    const redirFail = await lookupAppStoreIcon('Netflix', { fetch: evilRedirectFetch });
    expect(redirFail.ok).toBe(false);
    expect(redirectCalls).toHaveLength(2);
    expect(redirectCalls.some((u) => u.includes('evil.example'))).toBe(false);

    const appleRedirectCalls: string[] = [];
    const appleRedirectFetch = (async (input: RequestInfo | URL) => {
      const u = String(input);
      appleRedirectCalls.push(u);
      if (u.includes('apps.apple.com')) {
        return new Response(
          searchPage([{ trackName: 'Netflix', artworkUrl100: 'https://is1-ssl.mzstatic.com/a/100x100bb.jpg' }]),
          { status: 200 },
        );
      }
      if (u.includes('is1-ssl.mzstatic.com')) {
        return new Response(null, {
          status: 302,
          headers: { Location: 'https://is2-ssl.mzstatic.com/a/180x180bb.jpg' },
        });
      }
      return new Response(Buffer.from(SAMPLE_JPEG), { status: 200 });
    }) as typeof fetch;
    const redirOk = await lookupAppStoreIcon('Netflix', { fetch: appleRedirectFetch });
    expect(redirOk).toEqual({ ok: true, imageBase64: SAMPLE_JPEG_B64, matchedName: 'Netflix' });
    expect(appleRedirectCalls).toHaveLength(3);

    // 3. Non-JPEG bytes rejected
    const pngFetch = makeAppStoreFetch({
      netflix: {
        trackName: 'Netflix',
        artworkUrl100: 'https://is1-ssl.mzstatic.com/a/100x100bb.jpg',
        bytes: PNG_BYTES,
      },
    });
    const pngRes = await lookupAppStoreIcon('Netflix', { fetch: pngFetch });
    expect(pngRes.ok).toBe(false);
    if (!pngRes.ok) expect(pngRes.reason).toMatch(/JPEG/i);

    // 4. Oversize JPEG (> 30,000 raw bytes -> > 40,000 base64 chars) rejected without buffering unbounded data
    const tooBig = new Uint8Array(MAX_SUBSCRIPTION_IMAGE_BYTES + 1);
    tooBig.set(SAMPLE_JPEG, 0);
    const bigFetch = makeAppStoreFetch({
      netflix: {
        trackName: 'Netflix',
        artworkUrl100: 'https://is1-ssl.mzstatic.com/a/100x100bb.jpg',
        bytes: tooBig,
      },
    });
    const bigRes = await lookupAppStoreIcon('Netflix', { fetch: bigFetch });
    expect(bigRes.ok).toBe(false);
    if (!bigRes.ok) expect(bigRes.reason).toMatch(/size limit/i);

    // 5. Name mismatch skips artwork download altogether
    const mismatchCalls: string[] = [];
    const mismatchFetch = makeAppStoreFetch(
      {
        'my local gym': {
          trackName: 'Gymshark',
          artworkUrl100: 'https://is1-ssl.mzstatic.com/a/100x100bb.jpg',
        },
      },
      mismatchCalls,
    );
    const mismatchRes = await lookupAppStoreIcon('My Local Gym', { fetch: mismatchFetch });
    expect(mismatchRes.ok).toBe(false);
    expect(mismatchCalls).toHaveLength(1);

    // 6. Timeout fails gracefully
    const hangingFetch = ((_input: RequestInfo | URL, init?: RequestInit) =>
      new Promise<Response>((_resolve, reject) => {
        init?.signal?.addEventListener('abort', () => reject(new Error('aborted')));
      })) as typeof fetch;
    const timedOut = await lookupAppStoreIcon('Netflix', { fetch: hangingFetch, timeoutMs: 20 });
    expect(timedOut.ok).toBe(false);
    if (!timedOut.ok) expect(timedOut.reason).toMatch(/timed out/i);
  });

  it('deduplicates and caps batch lookups', async () => {
    const calls: string[] = [];
    const catalog: Record<string, { trackName: string; artworkUrl100: string }> = {};
    for (let i = 1; i <= 7; i += 1) {
      catalog[`app${i}`] = {
        trackName: `App${i}`,
        artworkUrl100: `https://is1-ssl.mzstatic.com/app${i}/100x100bb.jpg`,
      };
    }
    const results = await lookupAppStoreIconsBatch(
      ['App1', 'app1', ' App1 ', undefined, 'App2', 'App3', 'App4', 'App5', 'App6', 'App7'],
      { fetch: makeAppStoreFetch(catalog, calls) },
    );
    // Only 5 unique apps fetched (each = 1 search + 1 artwork = 10 calls total)
    expect(calls.filter((u) => u.includes('apps.apple.com'))).toHaveLength(MAX_APP_STORE_LOOKUPS_PER_BATCH);
    expect(results[0]?.ok).toBe(true);
    expect(results[1]).toEqual(results[0]);
    expect(results[2]).toEqual(results[0]);
    expect(results[3]).toBeUndefined();
    expect(results[4]?.ok).toBe(true);
    expect(results[7]?.ok).toBe(true);
    expect(results[8]?.ok).toBe(false);
    expect(results[9]?.ok).toBe(false);
  });

  it('validates app_store icon input syntax', () => {
    expect(parseMcpSubscriptionInput({ amount: '10', currency: 'USD', icon: { app_store: '  Netflix  ' } })).toEqual({
      subscription: { amount: '10', currency: 'USD' },
      appStoreQuery: 'Netflix',
    });
    expect(() => parseMcpSubscriptionInput({ amount: '10', currency: 'USD', icon: { app_store: '   ' } })).toThrow();
    expect(() =>
      parseMcpSubscriptionInput({ amount: '10', currency: 'USD', icon: { emoji: '🎵', app_store: 'Spotify' } }),
    ).toThrow();
  });
});

describe('MCP write tools with app_store icons', () => {
  it('create_task fetches before write session, stores JPEG, hides base64, and handles best-effort failure', async () => {
    const events: string[] = [];
    const baseFetch = makeAppStoreFetch({
      netflix: {
        trackName: 'Netflix',
        artworkUrl100: 'https://is1-ssl.mzstatic.com/netflix/100x100bb.jpg',
      },
      'random service': {
        trackName: 'Totally Unrelated App',
        artworkUrl100: 'https://is1-ssl.mzstatic.com/unrelated/100x100bb.jpg',
      },
    });
    const trackedFetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
      events.push(`fetch:${new URL(String(input)).hostname}`);
      return baseFetch(input, init);
    }) as typeof fetch;

    const h = createServerHarness({
      getNow: () => FIX_NOW,
      fetch: trackedFetch,
      onPush: async (input, proceed) => {
        if (input.deviceId === 'mcp') events.push('push');
        return proceed(input);
      },
    });
    await seedBasic(h);
    events.length = 0;

    // 1. Successful App Store lookup happens BEFORE push
    const created = await call(h, 'u-a', 'create_task', {
      project_id: 'p1',
      title: 'Netflix',
      start: '2026-11-15',
      repeat: 'RRULE:FREQ=MONTHLY',
      subscription: { amount: '390', currency: 'TWD', icon: { app_store: 'Netflix' } },
    });
    expect(created.isError, created.text).toBe(false);
    expect(created.json.subscription).toEqual({ amount: '390', currency: 'TWD', icon: { image: true } });
    expect(created.json.icon_note).toBeUndefined();
    expect(created.text).not.toContain(SAMPLE_JPEG_B64);
    expect(events).toEqual(['fetch:apps.apple.com', 'fetch:is1-ssl.mzstatic.com', 'push']);
    expect(pulled(await h.pull('u-a'), 'task', created.json.id)?.subscription).toBe(
      `{"amount":"390","currency":"TWD","icon":{"image":"${SAMPLE_JPEG_B64}"}}`,
    );

    // 2. Mismatched result still writes task without icon and attaches icon_note
    const fallback = await call(h, 'u-a', 'create_task', {
      project_id: 'p1',
      title: 'Random Service',
      start: '2026-11-15',
      repeat: 'RRULE:FREQ=MONTHLY',
      subscription: { amount: '100', currency: 'TWD', icon: { app_store: 'Random Service' } },
    });
    expect(fallback.isError, fallback.text).toBe(false);
    expect(fallback.json.subscription).toEqual({ amount: '100', currency: 'TWD' });
    expect(fallback.json.icon_note).toMatch(/Random Service/);
    expect(fallback.json.icon_note).toMatch(/saved without icon/);

    // 3. Invalid subscription schedule fails BEFORE any network lookup
    events.length = 0;
    const invalid = await call(h, 'u-a', 'create_task', {
      project_id: 'p1',
      title: 'Invalid',
      start: '2026-11-15',
      repeat: 'RRULE:FREQ=DAILY',
      subscription: { amount: '10', currency: 'USD', icon: { app_store: 'Netflix' } },
    });
    expect(invalid.isError).toBe(true);
    expect(events).toEqual([]);
  });

  it('update_task preserves existing icon when app_store lookup fails and replaces it on success', async () => {
    const h = createServerHarness({
      getNow: () => FIX_NOW,
      fetch: makeAppStoreFetch({
        spotify: {
          trackName: 'Spotify: Music and Podcasts',
          artworkUrl100: 'https://is1-ssl.mzstatic.com/spotify/100x100bb.jpg',
          bytes: SAMPLE_JPEG_2,
        },
      }),
    });
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(
        h,
        'task',
        taskRow('t-sub', 'p1', {
          title: 'Music',
          startDay: '2026-11-15',
          repeatRule: 'RRULE:FREQ=MONTHLY',
          subscription: `{"amount":"190","currency":"TWD","icon":{"image":"${SAMPLE_JPEG_B64}"}}`,
        }),
      ),
    ]);

    // 1. Failed lookup preserves original image icon and explains in icon_note
    const miss = await call(h, 'u-a', 'update_task', {
      project_id: 'p1',
      task_id: 't-sub',
      subscription: { amount: '220', currency: 'TWD', icon: { app_store: 'NoSuchAppAnywhere' } },
    });
    expect(miss.isError, miss.text).toBe(false);
    expect(miss.json.subscription).toEqual({ amount: '220', currency: 'TWD', icon: { image: true } });
    expect(miss.json.icon_note).toMatch(/existing icon preserved/);
    expect(pulled(await h.pull('u-a'), 'task', 't-sub')?.subscription).toBe(
      `{"amount":"220","currency":"TWD","icon":{"image":"${SAMPLE_JPEG_B64}"}}`,
    );

    // 2. Successful lookup replaces image icon with Spotify's JPEG
    const hit = await call(h, 'u-a', 'update_task', {
      project_id: 'p1',
      task_id: 't-sub',
      subscription: { amount: '220', currency: 'TWD', icon: { app_store: 'Spotify' } },
    });
    expect(hit.isError, hit.text).toBe(false);
    expect(hit.json.subscription).toEqual({ amount: '220', currency: 'TWD', icon: { image: true } });
    expect(hit.json.icon_note).toBeUndefined();
    expect(pulled(await h.pull('u-a'), 'task', 't-sub')?.subscription).toBe(
      `{"amount":"220","currency":"TWD","icon":{"image":"${SAMPLE_JPEG_2_B64}"}}`,
    );
  });

  it('batch_add_tasks deduplicates app_store names and caps unique lookups per call', async () => {
    const calls: string[] = [];
    const catalog: Record<string, { trackName: string; artworkUrl100: string }> = {};
    for (let i = 1; i <= 6; i += 1) {
      catalog[`svc${i}`] = {
        trackName: `Svc${i}`,
        artworkUrl100: `https://is1-ssl.mzstatic.com/svc${i}/100x100bb.jpg`,
      };
    }
    const h = createServerHarness({
      getNow: () => FIX_NOW,
      fetch: makeAppStoreFetch(catalog, calls),
    });
    await seedBasic(h);

    const res = await call(h, 'u-a', 'batch_add_tasks', {
      tasks: [
        { project_id: 'p1', title: 'S1a', start: '2026-11-15', repeat: 'RRULE:FREQ=MONTHLY', subscription: { amount: '10', currency: 'USD', icon: { app_store: 'Svc1' } } },
        { project_id: 'p1', title: 'S1b', start: '2026-11-15', repeat: 'RRULE:FREQ=MONTHLY', subscription: { amount: '20', currency: 'USD', icon: { app_store: 'svc1' } } },
        { project_id: 'p1', title: 'S2', start: '2026-11-15', repeat: 'RRULE:FREQ=MONTHLY', subscription: { amount: '10', currency: 'USD', icon: { app_store: 'Svc2' } } },
        { project_id: 'p1', title: 'S3', start: '2026-11-15', repeat: 'RRULE:FREQ=MONTHLY', subscription: { amount: '10', currency: 'USD', icon: { app_store: 'Svc3' } } },
        { project_id: 'p1', title: 'S4', start: '2026-11-15', repeat: 'RRULE:FREQ=MONTHLY', subscription: { amount: '10', currency: 'USD', icon: { app_store: 'Svc4' } } },
        { project_id: 'p1', title: 'S5', start: '2026-11-15', repeat: 'RRULE:FREQ=MONTHLY', subscription: { amount: '10', currency: 'USD', icon: { app_store: 'Svc5' } } },
        { project_id: 'p1', title: 'S6', start: '2026-11-15', repeat: 'RRULE:FREQ=MONTHLY', subscription: { amount: '10', currency: 'USD', icon: { app_store: 'Svc6' } } },
      ],
    });
    expect(res.isError, res.text).toBe(false);
    expect(calls.filter((u) => u.includes('apps.apple.com'))).toHaveLength(MAX_APP_STORE_LOOKUPS_PER_BATCH);

    // S1a and S1b share the deduplicated lookup; S2..S5 succeed; S6 exceeds cap and gets icon_note
    expect(res.json).toHaveLength(7);
    for (let i = 0; i < 6; i += 1) {
      expect(res.json[i].subscription.icon, `idx ${i}`).toEqual({ image: true });
      expect(res.json[i].icon_note, `idx ${i}`).toBeUndefined();
    }
    expect(res.json[6].subscription).toEqual({ amount: '10', currency: 'USD' });
    expect(res.json[6].icon_note).toMatch(/cap/i);
  });
});
