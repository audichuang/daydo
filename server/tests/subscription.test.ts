import { describe, expect, it } from 'vitest';
import {
  encodeSubscriptionJson,
  formatSubscriptionForMcp,
  parseMcpSubscriptionInput,
  validateSubscriptionJson,
  validateSubscriptionObject,
  validateSubscriptionTaskState,
} from '../src/domain/subscription';
import { REJECT_REASON } from '../src/sync/rejectReason';
import { FIX_NOW } from './helpers/appFixture';
import {
  call,
  createServerHarness,
  deviceOp,
  NOW_ISH,
  projectRow,
  pulled,
  seedBasic,
  taskRow,
} from './helpers/serverHarness';

const mcpCalls = (h: ReturnType<typeof createServerHarness>) => h.calls.filter((c) => c.deviceId === 'mcp');

describe('subscription domain validation (aligned with Swift)', () => {
  it('accepts valid amounts, currencies, emoji and base64 image icons', () => {
    for (const amount of ['0', '0.00', '19.99', '190', '123456789012.3456']) {
      expect(() => validateSubscriptionObject({ amount, currency: 'USD' })).not.toThrow();
    }
    expect(encodeSubscriptionJson({ amount: '19.99', currency: 'USD', icon: { image: '/9j/2w==' } })).toBe(
      '{"amount":"19.99","currency":"USD","icon":{"image":"/9j/2w=="}}',
    );
    expect(() =>
      validateSubscriptionObject({ amount: '10', currency: 'TWD', icon: { image: 'A'.repeat(40_000) } }),
    ).not.toThrow();
    expect(formatSubscriptionForMcp('{"amount":"19.99","currency":"USD","icon":{"image":"/9j/2w=="}}')).toEqual({
      amount: '19.99',
      currency: 'USD',
      icon: { image: true },
    });
    expect(formatSubscriptionForMcp('{"amount":"190","currency":"TWD","icon":{"emoji":"🎵"}}')).toEqual({
      amount: '190',
      currency: 'TWD',
      icon: { emoji: '🎵' },
    });
    expect(formatSubscriptionForMcp(null)).toBeNull();
  });

  it('rejects invalid amounts, currencies, icons, and task invariants', () => {
    for (const badAmount of ['', '-1', '+1', '00', '01.5', '.5', '5.', '1e5', '19.99 ', '9'.repeat(21)]) {
      expect(() => validateSubscriptionObject({ amount: badAmount, currency: 'USD' }), badAmount).toThrow();
    }
    for (const badCurrency of ['', 'US', 'usd', 'USDD', '123', 'TW$']) {
      expect(() => validateSubscriptionObject({ amount: '10', currency: badCurrency }), badCurrency).toThrow();
    }
    for (const badIcon of [
      { emoji: '' },
      { emoji: '   ' },
      { emoji: '\u200B' },
      { emoji: '\u0085' },
      { emoji: '\uFEFF' },
      { emoji: 'a'.repeat(65) },
      { image: '' },
      { image: 'not-base64!' },
      { image: 'AAA' },
      { image: 'A'.repeat(40_004) },
    ]) {
      expect(() => validateSubscriptionObject({ amount: '10', currency: 'USD', icon: badIcon })).toThrow();
    }
    expect(() => validateSubscriptionJson('{"amount":"10","currency":"USD","extra":1}')).toThrow();
    expect(() => parseMcpSubscriptionInput({ amount: '10', currency: 'USD', icon: { image: 'AAAA' } })).toThrow(
      /emoji/i,
    );

    // MCP input rejects non-ISO-4217 currencies with helpful alias hints; stored validation still accepts [A-Z]{3}.
    expect(() => validateSubscriptionObject({ amount: '10', currency: 'NTD' })).not.toThrow();
    expect(formatSubscriptionForMcp('{"amount":"10","currency":"NTD"}')).toEqual({ amount: '10', currency: 'NTD' });
    expect(() => parseMcpSubscriptionInput({ amount: '10', currency: 'NTD' })).toThrow(/TWD/);
    expect(() => parseMcpSubscriptionInput({ amount: '10', currency: 'RMB' })).toThrow(/CNY/);
    expect(() => parseMcpSubscriptionInput({ amount: '10', currency: 'ZZZ' })).toThrow(/ISO 4217/);

    // MCP emoji input requires a visible emoji (rejects U+200B, U+0085, U+FEFF, plain text).
    for (const badEmoji of ['', '   ', '\u200B', '\u0085', '\uFEFF', 'abc']) {
      expect(
        () => parseMcpSubscriptionInput({ amount: '10', currency: 'USD', icon: { emoji: badEmoji } }),
        JSON.stringify(badEmoji),
      ).toThrow(/emoji/i);
    }
    for (const goodEmoji of ['🎵', '☁️', '🇹🇼', '1️⃣']) {
      expect(() =>
        parseMcpSubscriptionInput({ amount: '10', currency: 'USD', icon: { emoji: goodEmoji } }),
      ).not.toThrow();
    }

    const sub = { amount: '10', currency: 'USD' };
    const singleAllDay = { startDay: '2026-11-15', startMinute: null, endDay: null, endMinute: null, timeZone: null };
    expect(() =>
      validateSubscriptionTaskState(sub, { schedule: null, repeatRule: 'RRULE:FREQ=MONTHLY', repeatFrom: null, isCompleted: false }),
    ).toThrow();
    expect(() =>
      validateSubscriptionTaskState(sub, {
        schedule: { ...singleAllDay, startMinute: 540 },
        repeatRule: 'RRULE:FREQ=MONTHLY',
        repeatFrom: null,
        isCompleted: false,
      }),
    ).toThrow();
    expect(() =>
      validateSubscriptionTaskState(sub, {
        schedule: { ...singleAllDay, endDay: '2026-11-16' },
        repeatRule: 'RRULE:FREQ=MONTHLY',
        repeatFrom: null,
        isCompleted: false,
      }),
    ).toThrow();
    for (const badRule of [null, 'RRULE:FREQ=DAILY', 'RRULE:FREQ=WEEKLY;BYDAY=MO', 'RRULE:FREQ=MONTHLY;BYMONTHDAY=15']) {
      expect(() =>
        validateSubscriptionTaskState(sub, { schedule: singleAllDay, repeatRule: badRule, repeatFrom: null, isCompleted: false }),
      ).toThrow();
    }
    expect(() =>
      validateSubscriptionTaskState(sub, {
        schedule: singleAllDay,
        repeatRule: 'RRULE:FREQ=MONTHLY',
        repeatFrom: 'completion',
        isCompleted: false,
      }),
    ).toThrow();
  });
});

describe('subscription sync compatibility', () => {
  it('accepts legacy ops without subscription and round-trips setting and clearing subscription', async () => {
    const h = createServerHarness({ getNow: () => FIX_NOW });
    await seedBasic(h);

    // 1. Legacy App op without subscription field
    const legacy = await h.devicePush('u-a', [
      deviceOp(h, 'task', taskRow('t-legacy', 'p1', { title: 'Legacy task' })),
    ]);
    expect(legacy.results[0]!.status).toBe('applied');
    expect(pulled(await h.pull('u-a'), 'task', 't-legacy')?.subscription).toBeUndefined();

    // 2. App op setting subscription with tiny placeholder image
    const subJson = '{"amount":"19.99","currency":"USD","icon":{"image":"/9j/2w=="}}';
    const setRes = await h.devicePush('u-a', [
      deviceOp(
        h,
        'task',
        taskRow('t-sub', 'p1', {
          title: 'Cloud Storage',
          startDay: '2026-11-15',
          repeatRule: 'RRULE:FREQ=MONTHLY',
          subscription: subJson,
        }),
      ),
    ]);
    expect(setRes.results[0]!.status).toBe('applied');
    expect(pulled(await h.pull('u-a'), 'task', 't-sub')?.subscription).toBe(subJson);

    // 3. App op clearing subscription (field in `fields`, absent from `row`)
    const clearOp = {
      opId: 'op-clear-sub',
      hlc: h.deviceHlc(),
      entity: 'task',
      entityId: 't-sub',
      op: 'upsert',
      fields: ['subscription', 'updatedAt'],
      row: { id: 't-sub', updatedAt: NOW_ISH + 50 },
    };
    const clearRes = await h.devicePush('u-a', [clearOp]);
    expect(clearRes.results[0]!.status).toBe('applied');
    expect(pulled(await h.pull('u-a'), 'task', 't-sub')?.subscription).toBeUndefined();
  });

  it('guards existing subscriptions against old-client postpone/complete and stale offline date clears, while allowing safe and subscription-aware edits', async () => {
    const h = createServerHarness({ getNow: () => FIX_NOW });
    await seedBasic(h);

    const subJson = '{"amount":"19.99","currency":"USD","icon":{"image":"/9j/2w=="}}';
    await h.devicePush('u-a', [
      deviceOp(
        h,
        'task',
        taskRow('t-sub', 'p1', {
          title: 'Monthly Music',
          startDay: '2026-01-31',
          repeatRule: 'RRULE:FREQ=MONTHLY',
          subscription: subJson,
        }),
      ),
    ]);

    // 1. Old-client postpone (rewrites startDay without `subscription` in fields) -> rejected with current row
    const oldPostpone = await h.devicePush('u-a', [
      {
        opId: 'op-old-postpone',
        hlc: h.deviceHlc(),
        entity: 'task',
        entityId: 't-sub',
        op: 'upsert',
        fields: ['startDay', 'updatedAt'],
        row: { id: 't-sub', startDay: '2026-02-12', updatedAt: NOW_ISH + 10 },
      },
    ]);
    expect(oldPostpone.results[0]).toMatchObject({
      status: 'rejected',
      reason: REJECT_REASON.SUBSCRIPTION_FIELD_REQUIRED,
    });
    expect(oldPostpone.results[0]!.row).toMatchObject({
      id: 't-sub',
      startDay: '2026-01-31',
      subscription: subJson,
    });

    // 2. Old-client complete (stray completed copy + advancing original without `subscription` in fields)
    //    -> original op is rejected and keeps its original billing date.
    const oldComplete = await h.devicePush('u-a', [
      deviceOp(
        h,
        'task',
        taskRow('t-sub-copy', 'p1', {
          title: 'Monthly Music',
          startDay: '2026-01-31',
          status: 2,
          completedAt: NOW_ISH + 20,
        }),
      ),
      {
        opId: 'op-old-complete-advance',
        hlc: h.deviceHlc(),
        entity: 'task',
        entityId: 't-sub',
        op: 'upsert',
        fields: ['startDay', 'updatedAt'],
        row: { id: 't-sub', startDay: '2026-02-28', updatedAt: NOW_ISH + 20 },
      },
    ]);
    expect(oldComplete.results[1]).toMatchObject({
      status: 'rejected',
      reason: REJECT_REASON.SUBSCRIPTION_FIELD_REQUIRED,
    });
    expect(pulled(await h.pull('u-a'), 'task', 't-sub')).toMatchObject({
      startDay: '2026-01-31',
      status: 0,
      subscription: subJson,
    });

    // 3. Offline clear-date arriving after conversion on another device -> rejected with current subscription row
    await h.devicePush('u-a', [
      deviceOp(
        h,
        'task',
        taskRow('t-conv', 'p1', {
          title: 'Normal turned sub',
          startDay: '2026-05-01',
          repeatRule: 'RRULE:FREQ=MONTHLY',
        }),
      ),
    ]);
    // Device B converts t-conv to a subscription
    const convertRes = await h.devicePush('u-a', [
      {
        opId: 'op-convert',
        hlc: h.deviceHlc(),
        entity: 'task',
        entityId: 't-conv',
        op: 'upsert',
        fields: ['subscription', 'updatedAt'],
        row: { id: 't-conv', subscription: subJson, updatedAt: NOW_ISH + 30 },
      },
    ]);
    expect(convertRes.results[0]!.status).toBe('applied');
    // Device A comes online with a stale clear-date op (no `subscription` in fields)
    const offlineClear = await h.devicePush('u-a', [
      {
        opId: 'op-offline-clear',
        hlc: h.deviceHlc(),
        entity: 'task',
        entityId: 't-conv',
        op: 'upsert',
        fields: ['startDay', 'repeatRule', 'updatedAt'],
        row: { id: 't-conv', updatedAt: NOW_ISH + 40 },
      },
    ]);
    expect(offlineClear.results[0]).toMatchObject({
      status: 'rejected',
      reason: REJECT_REASON.SUBSCRIPTION_FIELD_REQUIRED,
    });
    expect(offlineClear.results[0]!.row).toMatchObject({
      startDay: '2026-05-01',
      repeatRule: 'RRULE:FREQ=MONTHLY',
      subscription: subJson,
    });

    // 4. Title edit from an old client (no guarded fields touched, no `subscription`) -> accepted
    const oldTitle = await h.devicePush('u-a', [
      {
        opId: 'op-old-title',
        hlc: h.deviceHlc(),
        entity: 'task',
        entityId: 't-sub',
        op: 'upsert',
        fields: ['title', 'updatedAt'],
        row: { id: 't-sub', title: 'Monthly Music Renamed', updatedAt: NOW_ISH + 50 },
      },
    ]);
    expect(oldTitle.results[0]!.status).toBe('applied');
    expect(pulled(await h.pull('u-a'), 'task', 't-sub')?.title).toBe('Monthly Music Renamed');

    // 5. New-client date edit carrying `subscription` in fields -> accepted
    const newDate = await h.devicePush('u-a', [
      {
        opId: 'op-new-date',
        hlc: h.deviceHlc(),
        entity: 'task',
        entityId: 't-sub',
        op: 'upsert',
        fields: ['startDay', 'subscription', 'updatedAt'],
        row: { id: 't-sub', startDay: '2026-01-25', subscription: subJson, updatedAt: NOW_ISH + 60 },
      },
    ]);
    expect(newDate.results[0]!.status).toBe('applied');
    expect(pulled(await h.pull('u-a'), 'task', 't-sub')).toMatchObject({
      startDay: '2026-01-25',
      subscription: subJson,
    });

    // 6. Clearing subscription together with the date -> accepted
    const clearBoth = await h.devicePush('u-a', [
      {
        opId: 'op-clear-both',
        hlc: h.deviceHlc(),
        entity: 'task',
        entityId: 't-conv',
        op: 'upsert',
        fields: ['startDay', 'repeatRule', 'subscription', 'updatedAt'],
        row: { id: 't-conv', updatedAt: NOW_ISH + 70 },
      },
    ]);
    expect(clearBoth.results[0]!.status).toBe('applied');
    const afterClearBoth = pulled(await h.pull('u-a'), 'task', 't-conv');
    expect(afterClearBoth?.subscription).toBeUndefined();
    expect(afterClearBoth?.startDay).toBeUndefined();
    expect(afterClearBoth?.repeatRule).toBeUndefined();
  });
});

describe('subscription MCP tools', () => {
  it('create_task, format (hiding base64), update_task (preserving image icon), and clear', async () => {
    const h = createServerHarness({ getNow: () => FIX_NOW });
    await seedBasic(h);

    // Create via MCP with emoji
    const created = await call(h, 'u-a', 'create_task', {
      project_id: 'p1',
      title: 'Music',
      start: '2026-11-15',
      repeat: 'RRULE:FREQ=MONTHLY',
      tags: ['bills'],
      subscription: { amount: '190', currency: 'TWD', icon: { emoji: '🎵' } },
    });
    expect(created.isError, created.text).toBe(false);
    expect(created.json.subscription).toEqual({ amount: '190', currency: 'TWD', icon: { emoji: '🎵' } });

    // Reject image icon on MCP create_task
    const badImg = await call(h, 'u-a', 'create_task', {
      project_id: 'p1',
      title: 'Bad',
      start: '2026-11-15',
      repeat: 'RRULE:FREQ=MONTHLY',
      subscription: { amount: '10', currency: 'USD', icon: { image: '/9j/2w==' } },
    });
    expect(badImg.isError).toBe(true);
    expect(badImg.text).toMatch(/emoji/i);

    // Reject invalid schedule/repeat on MCP create_task
    for (const badArgs of [
      { title: 'No date', subscription: { amount: '10', currency: 'USD' } },
      { title: 'Timed', start: '2026-11-15T09:00:00+08:00', repeat: 'FREQ=MONTHLY', subscription: { amount: '10', currency: 'USD' } },
      { title: 'Daily', start: '2026-11-15', repeat: 'FREQ=DAILY', subscription: { amount: '10', currency: 'USD' } },
      { title: 'ByDay', start: '2026-11-15', repeat: 'FREQ=WEEKLY;BYDAY=MO', subscription: { amount: '10', currency: 'USD' } },
      { title: 'ByMonthDay', start: '2026-11-15', repeat: 'FREQ=MONTHLY;BYMONTHDAY=15', subscription: { amount: '10', currency: 'USD' } },
    ]) {
      const r = await call(h, 'u-a', 'create_task', { project_id: 'p1', ...badArgs });
      expect(r.isError, JSON.stringify(badArgs)).toBe(true);
    }

    // Seed an App-created subscription with a tiny placeholder image icon
    const imgSubJson = '{"amount":"19.99","currency":"USD","icon":{"image":"/9j/2w=="}}';
    await h.devicePush('u-a', [
      deviceOp(
        h,
        'task',
        taskRow('t-img', 'p1', {
          title: 'Pro Plan',
          startDay: '2026-11-15',
          repeatRule: 'RRULE:FREQ=MONTHLY',
          subscription: imgSubJson,
        }),
      ),
    ]);

    // MCP get_task returns { image: true }, NEVER base64
    const fetched = await call(h, 'u-a', 'get_task', { project_id: 'p1', task_id: 't-img' });
    expect(fetched.isError, fetched.text).toBe(false);
    expect(fetched.json.subscription).toEqual({ amount: '19.99', currency: 'USD', icon: { image: true } });
    expect(fetched.text).not.toContain('/9j/2w==');

    // MCP update_task omitting icon preserves stored base64 image
    const updated = await call(h, 'u-a', 'update_task', {
      project_id: 'p1',
      task_id: 't-img',
      subscription: { amount: '24.99', currency: 'USD' },
    });
    expect(updated.isError, updated.text).toBe(false);
    expect(updated.json.subscription).toEqual({ amount: '24.99', currency: 'USD', icon: { image: true } });
    expect(pulled(await h.pull('u-a'), 'task', 't-img')?.subscription).toBe(
      '{"amount":"24.99","currency":"USD","icon":{"image":"/9j/2w=="}}',
    );

    // MCP update_task rejecting invariant break while subscription stays set
    const badClearDate = await call(h, 'u-a', 'update_task', { project_id: 'p1', task_id: 't-img', start: '' });
    expect(badClearDate.isError).toBe(true);
    const badDaily = await call(h, 'u-a', 'update_task', { project_id: 'p1', task_id: 't-img', repeat: 'FREQ=DAILY' });
    expect(badDaily.isError).toBe(true);

    // Stop (set UNTIL) and resume (remove UNTIL) via update_task
    const stopped = await call(h, 'u-a', 'update_task', {
      project_id: 'p1',
      task_id: 't-img',
      repeat: 'RRULE:FREQ=MONTHLY;UNTIL=20261115',
    });
    expect(stopped.isError, stopped.text).toBe(false);
    expect(stopped.json.repeat).toBe('RRULE:FREQ=MONTHLY;UNTIL=20261115');

    // icon: null clears the stored image icon
    const clearedIcon = await call(h, 'u-a', 'update_task', {
      project_id: 'p1',
      task_id: 't-img',
      subscription: { amount: '24.99', currency: 'USD', icon: null },
    });
    expect(clearedIcon.isError, clearedIcon.text).toBe(false);
    expect(clearedIcon.json.subscription).toEqual({ amount: '24.99', currency: 'USD' });
    expect(pulled(await h.pull('u-a'), 'task', 't-img')?.subscription).toBe('{"amount":"24.99","currency":"USD"}');

    // subscription: null clears subscription and lets date be cleared
    const clearedSub = await call(h, 'u-a', 'update_task', {
      project_id: 'p1',
      task_id: 't-img',
      subscription: null,
      start: '',
    });
    expect(clearedSub.isError, clearedSub.text).toBe(false);
    expect(clearedSub.json.subscription).toBeNull();
    expect(clearedSub.json.start).toBeNull();
  });

  it('list_tasks excludes subscriptions on when filter, keeps them otherwise, and list_tags excludes them from active_count', async () => {
    const h = createServerHarness({ getNow: () => FIX_NOW });
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'project', projectRow('p2')),
      deviceOp(
        h,
        'task',
        taskRow('t-today', 'p1', {
          title: 'Today normal',
          startDay: '2026-11-15',
          tags: ['shared'],
        }),
      ),
      deviceOp(
        h,
        'task',
        taskRow('t-sub-today', 'p1', {
          title: 'Today sub',
          startDay: '2026-11-15',
          repeatRule: 'RRULE:FREQ=MONTHLY',
          tags: ['shared'],
          subscription: '{"amount":"100","currency":"TWD"}',
        }),
      ),
      deviceOp(
        h,
        'task',
        taskRow('t-sub-tomorrow', 'p1', {
          title: 'Tomorrow sub',
          startDay: '2026-11-16',
          repeatRule: 'RRULE:FREQ=MONTHLY',
          subscription: '{"amount":"200","currency":"TWD"}',
        }),
      ),
      {
        opId: 'op-tag-shared',
        hlc: h.deviceHlc(),
        entity: 'tag',
        entityId: 'shared',
        op: 'upsert',
        fields: ['name', 'label', 'sortKey', 'createdAt', 'updatedAt'],
        row: { name: 'shared', label: 'Shared', sortKey: 'a0', createdAt: FIX_NOW, updatedAt: FIX_NOW },
      },
    ]);

    for (const when of ['today', 'tomorrow', 'next7'] as const) {
      const r = await call(h, 'u-a', 'list_tasks', { when });
      expect(r.isError, r.text).toBe(false);
      const ids = r.json.map((t: any) => t.id);
      expect(ids).not.toContain('t-sub-today');
      expect(ids).not.toContain('t-sub-tomorrow');
    }

    // Without `when`, subscriptions ARE returned
    const all = await call(h, 'u-a', 'list_tasks', { project_id: 'p1' });
    expect(all.json.map((t: any) => t.id)).toContain('t-sub-today');
    expect(all.json.map((t: any) => t.id)).toContain('t-sub-tomorrow');

    // list_tags active_count excludes subscription tasks
    const tags = await call(h, 'u-a', 'list_tags');
    expect(tags.json).toEqual([{ name: 'shared', label: 'Shared', color: null, active_count: 1 }]);
  });

  it('rejects complete_task and complete_tasks (before any write) on subscription tasks, and supports batch_add_tasks', async () => {
    const h = createServerHarness({ getNow: () => FIX_NOW });
    await seedBasic(h);
    h.calls.length = 0;

    // batch_add_tasks creates valid subscription alongside normal task
    const added = await call(h, 'u-a', 'batch_add_tasks', {
      tasks: [
        { project_id: 'p1', title: 'Normal batch' },
        {
          project_id: 'p1',
          title: 'Sub batch',
          start: '2026-11-15',
          repeat: 'RRULE:FREQ=MONTHLY',
          subscription: { amount: '9.99', currency: 'USD', icon: { emoji: '☁️' } },
        },
      ],
    });
    expect(added.isError, added.text).toBe(false);
    const [normalTask, subTask] = added.json;
    expect(subTask.subscription).toEqual({ amount: '9.99', currency: 'USD', icon: { emoji: '☁️' } });

    // batch_add_tasks validates before writing
    h.calls.length = 0;
    const badBatch = await call(h, 'u-a', 'batch_add_tasks', {
      tasks: [
        { project_id: 'p1', title: 'Should not be written' },
        { project_id: 'p1', title: 'Bad sub', start: '2026-11-15', repeat: 'FREQ=DAILY', subscription: { amount: '5', currency: 'USD' } },
      ],
    });
    expect(badBatch.isError).toBe(true);
    expect(badBatch.text).toContain('tasks[1].subscription');
    expect(mcpCalls(h)).toEqual([]);

    // complete_task rejects subscription without pushing
    const compOne = await call(h, 'u-a', 'complete_task', { project_id: 'p1', task_id: subTask.id });
    expect(compOne.isError).toBe(true);
    expect(compOne.text).toMatch(/subscription/i);
    expect(mcpCalls(h)).toEqual([]);

    // complete_tasks rejects the whole batch BEFORE writing normalTask
    const compBatch = await call(h, 'u-a', 'complete_tasks', { task_ids: [normalTask.id, subTask.id] });
    expect(compBatch.isError).toBe(true);
    expect(compBatch.text).toMatch(/subscription/i);
    expect(mcpCalls(h)).toEqual([]);
    expect(pulled(await h.pull('u-a'), 'task', normalTask.id)?.status).toBe(0);
  });

  it('redacts subscription image base64 in MCP LWW conflict error text', async () => {
    let beforeMcpPush: (() => Promise<unknown>) | undefined;
    const h = createServerHarness({
      getNow: () => FIX_NOW,
      onPush: async (input, proceed) => {
        if (input.deviceId === 'mcp' && beforeMcpPush) {
          const hook = beforeMcpPush;
          beforeMcpPush = undefined;
          await hook();
        }
        return proceed(input);
      },
    });
    await seedBasic(h);
    const imgSubJson = '{"amount":"19.99","currency":"USD","icon":{"image":"/9j/2w=="}}';
    await h.devicePush('u-a', [
      deviceOp(
        h,
        'task',
        taskRow('t-img-conflict', 'p1', {
          title: 'Initial',
          startDay: '2026-11-15',
          repeatRule: 'RRULE:FREQ=MONTHLY',
          subscription: imgSubJson,
        }),
      ),
    ]);

    const lead = Date.now() + 3 * 60_000;
    beforeMcpPush = () =>
      h.devicePush('u-a', [
        {
          ...deviceOp(h, 'task', { id: 't-img-conflict', title: 'Phone Won' }, `${lead}:0000:dev-a`),
          fields: ['title'],
        },
      ]);

    const conflict = await call(h, 'u-a', 'update_task', {
      project_id: 'p1',
      task_id: 't-img-conflict',
      title: 'MCP Lost',
    });
    expect(conflict.isError).toBe(true);
    expect(conflict.text).toContain('title');
    expect(conflict.text).toContain('Phone Won');
    expect(conflict.text).toContain('"image":true');
    expect(conflict.text).not.toContain('/9j/2w==');
  });
});
