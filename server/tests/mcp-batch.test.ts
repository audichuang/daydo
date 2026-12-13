import { describe, expect, it } from 'vitest';
import { acceptInvite, createInvite } from '../src/sharing';
import { HINTS, TOOL_DEFS } from '../src/mcp/registry';
import { uuidv5 } from '../src/domain/uuid';
import {
  call,
  createServerHarness,
  deviceOp,
  NOW_ISH,
  projectRow,
  pulled,
  seedBasic,
  seedUser,
  taskRow,
} from './helpers/serverHarness';
import { FIX_NOW } from './helpers/appFixture';

type Harness = ReturnType<typeof createServerHarness>;

async function seedShared(h: Harness, role: 'viewer' | 'editor') {
  await seedBasic(h);
  await seedUser(h, 'u-b', 'm-b');
  const invite = await createInvite(h.db, { userId: 'u-a', projectId: 'p1', role, nowMs: NOW_ISH });
  await acceptInvite(h.db, {
    code: invite.code,
    userId: 'u-b',
    getScopeStub: (s) => h.deps('u-b').getScopeStub(s),
    nowMs: NOW_ISH + 1,
  });
}

const mcpCalls = (h: Harness) => h.calls.filter((c) => c.deviceId === 'mcp');
const mcpOps = (h: Harness) => mcpCalls(h).flatMap((c) => c.ops);

describe('S3 batch registry', () => {
  it('registers batch_add_tasks and complete_tasks with write hints', () => {
    for (const name of ['batch_add_tasks', 'complete_tasks']) {
      expect(TOOL_DEFS.find((t) => t.name === name), name).toBeDefined();
      expect(HINTS[name]).toBe('write');
    }
  });
});

describe('S3 batch_add_tasks', () => {
  it('creates multiple tasks in one write with distinct ascending sortKeys per list and deduplicated tags', async () => {
    const h = createServerHarness();
    await seedShared(h, 'editor');
    await h.devicePush('u-a', [deviceOp(h, 'project', projectRow('p2'))]);
    h.calls.length = 0;

    const r = await call(h, 'u-a', 'batch_add_tasks', {
      tasks: [
        {
          project_id: 'p1',
          title: 'First',
          tags: ['#SharedTag', 'One'],
          subtasks: ['step 1'],
          assignee_id: 'm-b',
        },
        {
          project_id: 'p1',
          title: 'Second',
          tags: ['sharedtag', 'Two'],
          start: '2026-12-01',
          repeat: 'FREQ=DAILY;INTERVAL=2',
          repeat_from: 'completion',
        },
        {
          project_id: 'p1',
          title: 'Third',
          tags: ['SHAREDTAG'],
        },
        {
          project_id: 'p2',
          title: 'Other list 1',
        },
        {
          project_id: 'p2',
          title: 'Other list 2',
        },
      ],
    });
    expect(r.isError, r.text).toBe(false);
    expect(r.json).toHaveLength(5);
    expect(r.json.map((t: any) => t.title)).toEqual(['First', 'Second', 'Third', 'Other list 1', 'Other list 2']);
    expect(r.json[0]).toMatchObject({ assignee_id: 'm-b', owner_id: 'm-b', tags: ['sharedtag', 'one'] });
    expect(r.json[0].items.map((i: any) => i.title)).toEqual(['step 1']);
    expect(r.json[1]).toMatchObject({ repeat: 'RRULE:FREQ=DAILY;INTERVAL=2', repeat_from: 'completion', tags: ['sharedtag', 'two'] });

    // Single session.write -> single Scope push for u-a's scope.
    expect(mcpCalls(h)).toHaveLength(1);
    const tagOps = mcpOps(h).filter((o) => o.entity === 'tag');
    expect(tagOps.map((o) => o.entityId)).toEqual(['sharedtag', 'one', 'two']);

    // Check chained distinct ascending sortKeys per list (and before existing t1's 'a0').
    const pull = await h.pull('u-a');
    const p1Keys = r.json.slice(0, 3).map((t: any) => String(pulled(pull, 'task', t.id)!.sortKey));
    expect(p1Keys[0]! < p1Keys[1]!).toBe(true);
    expect(p1Keys[1]! < p1Keys[2]!).toBe(true);
    expect(p1Keys[2]! < 'a0').toBe(true);

    const p2Keys = r.json.slice(3, 5).map((t: any) => String(pulled(pull, 'task', t.id)!.sortKey));
    expect(p2Keys[0]! < p2Keys[1]!).toBe(true);

    // list_tasks returns the batch in input order before t1.
    const listedP1 = await call(h, 'u-a', 'list_tasks', { project_id: 'p1' });
    expect(listedP1.json.map((t: any) => t.title)).toEqual(['First', 'Second', 'Third', 't1']);
  });

  it('validates all items before writing, rejects unknown fields, and reports tasks[i].field errors', async () => {
    const h = createServerHarness();
    await seedShared(h, 'viewer');
    h.calls.length = 0;

    // Bounds & container shape.
    expect((await call(h, 'u-a', 'batch_add_tasks', { tasks: [] })).isError).toBe(true);
    expect((await call(h, 'u-a', 'batch_add_tasks', { tasks: 'not-array' })).isError).toBe(true);
    const tooMany = Array.from({ length: 21 }, (_, i) => ({ project_id: 'p1', title: `t${i}` }));
    expect((await call(h, 'u-a', 'batch_add_tasks', { tasks: tooMany })).isError).toBe(true);

    // Unknown field on tasks[1] -> tasks[1].kind, nothing written for tasks[0].
    const unknown = await call(h, 'u-a', 'batch_add_tasks', {
      tasks: [
        { project_id: 'p1', title: 'Valid' },
        { project_id: 'p1', title: 'Bad', kind: 'TEXT' },
      ],
    });
    expect(unknown.isError).toBe(true);
    expect(unknown.text).toContain('tasks[1].kind');

    // Missing required / bad reminder / bad repeat / bad repeat_from / bad assignee / read-only list.
    const badCases: Array<[string, unknown[], string]> = [
      ['u-a', [{ project_id: 'p1', title: 'ok' }, null], 'tasks[1]'],
      ['u-a', [{ project_id: 'p1', title: 'ok' }, { project_id: 'p1', title: '  ' }], 'tasks[1].title'],
      ['u-a', [{ project_id: 'p1', title: 'ok' }, { project_id: 'p1', title: 'x', start: 'tomorrow' }], 'tasks[1].start'],
      ['u-a', [{ project_id: 'p1', title: 'ok' }, { project_id: 'p1', title: 'x', start: '2026-12-01T10:00', due: '2026-12-01T09:00' }], 'tasks[1].due'],
      ['u-a', [{ project_id: 'p1', title: 'ok' }, { project_id: 'p1', title: 'x', start: '2026-12-01T10:00', timezone: 'Mars/Base' }], 'tasks[1].timezone'],
      ['u-a', [{ project_id: 'p1', title: 'ok' }, { project_id: 'p1', title: 'x', reminder: 'TRIGGER:-PT5M' }], 'tasks[1].reminder'],
      ['u-a', [{ project_id: 'p1', title: 'ok' }, { project_id: 'p1', title: 'x', start: '2026-12-01', repeat: 'FREQ=HOURLY' }], 'tasks[1].repeat'],
      ['u-a', [{ project_id: 'p1', title: 'ok' }, { project_id: 'p1', title: 'x', start: '2026-12-01', repeat: 'FREQ=DAILY', repeat_from: 'due' }], 'tasks[1].repeat_from'],
      ['u-a', [{ project_id: 'p1', title: 'ok' }, { project_id: 'p1', title: 'x', assignee_id: 'm-stranger' }], 'tasks[1].assignee_id'],
      ['u-a', [{ project_id: 'p1', title: 'ok' }, { project_id: 'nope', title: 'x' }], 'tasks[1].project_id'],
      ['u-b', [{ project_id: 'inbox-u-b', title: 'ok' }, { project_id: 'p1', title: 'readonly' }], 'tasks[1].project_id'],
    ];
    for (const [userId, tasks, expected] of badCases) {
      const r = await call(h, userId, 'batch_add_tasks', { tasks });
      expect(r.isError, expected).toBe(true);
      expect(r.text, expected).toContain(expected);
    }

    // Nothing was written by any failed batch call.
    expect(mcpCalls(h)).toEqual([]);
  });
});

describe('S3 complete_tasks', () => {
  it('completes plain tasks in one write, dedupes ids, keeps done tasks as-is, and advances repeating tasks (including past UNTIL)', async () => {
    const h = createServerHarness({ getNow: () => FIX_NOW });
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'project', projectRow('p2')),
      deviceOp(h, 'task', taskRow('t2', 'p2', { title: 'Plain 2' })),
      deviceOp(h, 'task', taskRow('t-done', 'p1', { title: 'Already done', status: 2, completedAt: 123, completedBy: 'm-a' })),
      deviceOp(h, 'task', taskRow('rep-active', 'p1', {
        title: 'Daily active',
        startDay: '2026-11-15',
        startMinute: 540,
        endDay: '2026-11-15',
        endMinute: 600,
        timeZone: 'Asia/Taipei',
        repeatRule: 'RRULE:FREQ=DAILY',
      })),
      deviceOp(h, 'task', taskRow('rep-until', 'p1', {
        title: 'Past UNTIL',
        startDay: '2026-11-15',
        endDay: '2026-11-15',
        timeZone: 'Asia/Taipei',
        repeatRule: 'RRULE:FREQ=DAILY;UNTIL=20261115',
      })),
    ]);
    h.calls.length = 0;

    const r = await call(h, 'u-a', 'complete_tasks', {
      task_ids: ['t1', 't-done', 't2', 't1', 'rep-active', 'rep-active', 'rep-until'],
    });
    expect(r.isError, r.text).toBe(false);
    // Deduped in first-seen order: 5 unique ids.
    expect(r.json.map((x: any) => x.task_id)).toEqual(['t1', 't-done', 't2', 'rep-active', 'rep-until']);

    // Plain tasks t1 & t2 completed with completed_by='m-a' in ONE batch push (first MCP call).
    expect(r.json[0].result).toMatchObject({ id: 't1', status: 2, completed_at: FIX_NOW, completed_by: 'm-a' });
    expect(r.json[2].result).toMatchObject({ id: 't2', status: 2, completed_at: FIX_NOW, completed_by: 'm-a' });
    expect(mcpCalls(h)[0]!.ops.map((o) => o.entityId)).toEqual(['t1', 't2']);

    // Already-done task returned as-is without rewrite.
    expect(r.json[1].result).toMatchObject({ id: 't-done', status: 2, completed_at: 123, completed_by: 'm-a' });
    expect(mcpOps(h).some((o) => o.entityId === 't-done')).toBe(false);

    // Repeating task advanced ONCE (deduped!) and returned its completed copy.
    const expectedCopyId = await uuidv5('rep-active|2026-11-15|540');
    expect(r.json[3].result).toMatchObject({ id: expectedCopyId, status: 2, completed_at: FIX_NOW, completed_by: 'm-a', repeat: null });
    const pull = await h.pull('u-a');
    expect(pulled(pull, 'task', 'rep-active')).toMatchObject({ startDay: '2026-11-16', status: 0 });

    // Repeating task past UNTIL fell back to completing the original task directly (no copy).
    expect(r.json[4].result).toMatchObject({ id: 'rep-until', status: 2, completed_at: FIX_NOW, completed_by: 'm-a' });
    expect(pulled(pull, 'task', 'rep-until')).toMatchObject({ status: 2, completedAt: FIX_NOW, completedBy: 'm-a' });
    expect(pulled(pull, 'task', await uuidv5('rep-until|2026-11-15|'))).toBeUndefined();
  });

  it('validates all task_ids before writing anything (bounds, unknown/trashed, read-only)', async () => {
    const h = createServerHarness({ getNow: () => FIX_NOW });
    await seedShared(h, 'viewer');
    await h.devicePush('u-b', [deviceOp(h, 'task', taskRow('tb', 'inbox-u-b', { title: 'B own' }))]);
    await h.devicePush('u-a', [deviceOp(h, 'task', taskRow('t-del', 'p1', { deletedAt: NOW_ISH }))]);
    h.calls.length = 0;

    expect((await call(h, 'u-a', 'complete_tasks', { task_ids: [] })).isError).toBe(true);
    expect((await call(h, 'u-a', 'complete_tasks', { task_ids: Array.from({ length: 21 }, (_, i) => `x${i}`) })).isError).toBe(true);
    expect((await call(h, 'u-a', 'complete_tasks', { task_ids: [''] })).isError).toBe(true);

    // Valid task followed by unknown / trashed task -> nothing written!
    expect((await call(h, 'u-a', 'complete_tasks', { task_ids: ['t1', 'nope'] })).isError).toBe(true);
    expect((await call(h, 'u-a', 'complete_tasks', { task_ids: ['t1', 't-del'] })).isError).toBe(true);

    // Writable task followed by read-only shared task -> nothing written!
    const viewerAttempt = await call(h, 'u-b', 'complete_tasks', { task_ids: ['tb', 't1'] });
    expect(viewerAttempt.isError).toBe(true);
    expect(viewerAttempt.text).toContain('read-only');

    expect(mcpCalls(h)).toEqual([]);
  });
});
