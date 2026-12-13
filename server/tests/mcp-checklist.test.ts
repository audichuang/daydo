import { describe, expect, it } from 'vitest';
import type { GetNow } from '../src/clock';
import { HINTS, TOOL_DEFS } from '../src/mcp/registry';
import { acceptInvite, createInvite } from '../src/sharing';
import { advancingNow } from './helpers/advancingClock';
import {
  call,
  createServerHarness,
  deviceOp,
  NOW_ISH,
  pulled,
  seedBasic,
  seedUser,
  taskRow,
} from './helpers/serverHarness';

function createHarness(options: { getNow?: GetNow } = {}) {
  const hooks: { beforeMcpPush?: () => Promise<unknown> } = {};
  const world = createServerHarness({
    ...options,
    onPush: async (input, proceed) => {
      if (input.deviceId === 'mcp' && hooks.beforeMcpPush) {
        const hook = hooks.beforeMcpPush;
        hooks.beforeMcpPush = undefined;
        await hook();
      }
      return proceed(input);
    },
  });
  return { ...world, hooks };
}

type Harness = ReturnType<typeof createHarness>;

async function seedShared(h: Harness, role: 'viewer' | 'editor') {
  await seedBasic(h);
  await seedUser(h, 'u-b', 'm-b');
  const invite = await createInvite(h.db, { userId: 'u-a', projectId: 'p1', role, nowMs: Date.now() });
  await acceptInvite(h.db, {
    code: invite.code,
    userId: 'u-b',
    getScopeStub: (s) => h.deps('u-b').getScopeStub(s),
    nowMs: Date.now(),
  });
}

const CHECKLIST_TOOLS: Record<string, string> = {
  add_checklist_item: 'write',
  update_checklist_item: 'idempotent-overwrite',
  delete_checklist_item: 'destructive',
};

describe('checklist registry', () => {
  it('registers the three single-item checklist tools with expected hints and clean descriptions', () => {
    for (const [name, hint] of Object.entries(CHECKLIST_TOOLS)) {
      const def = TOOL_DEFS.find((t) => t.name === name);
      expect(def, name).toBeDefined();
      expect(HINTS[name]).toBe(hint);
      expect(def!.description).not.toMatch(/ticktick|habit/i);
    }
    expect(TOOL_DEFS.find((t) => t.name === 'add_checklist_item')!.inputSchema.required).toEqual([
      'project_id',
      'task_id',
      'title',
    ]);
    expect(TOOL_DEFS.find((t) => t.name === 'update_checklist_item')!.inputSchema.required).toEqual([
      'project_id',
      'task_id',
      'item_id',
    ]);
    expect(TOOL_DEFS.find((t) => t.name === 'delete_checklist_item')!.inputSchema.required).toEqual([
      'project_id',
      'task_id',
      'item_id',
    ]);
  });
});

describe('add_checklist_item', () => {
  it('appends a trimmed unchecked item with sortKey after MAX (deleted rows included) and stamps one now', async () => {
    const STAMP = NOW_ISH + 30_000;
    const h = createHarness({ getNow: advancingNow(STAMP) });
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'checklistItem', {
        id: 'c-live',
        taskId: 't1',
        title: 'live',
        status: 0,
        sortKey: 'i',
        createdAt: NOW_ISH,
        updatedAt: NOW_ISH,
      }),
      deviceOp(h, 'checklistItem', {
        id: 'c-del',
        taskId: 't1',
        title: 'deleted',
        status: 0,
        sortKey: 'r',
        createdAt: NOW_ISH,
        updatedAt: NOW_ISH,
        deletedAt: NOW_ISH,
      }),
    ]);
    h.calls.length = 0;

    const r = await call(h, 'u-a', 'add_checklist_item', {
      project_id: 'p1',
      task_id: 't1',
      title: '  Buy milk  ',
    });
    expect(r.isError, r.text).toBe(false);
    expect(r.json).toEqual({
      id: expect.any(String),
      title: 'Buy milk',
      status: 0,
      sort_key: 'v', // after('r'), respecting the deleted row's MAX sortKey
      completed_at: null,
    });

    const row = pulled(await h.pull('u-a'), 'checklistItem', r.json.id)!;
    expect(row).toMatchObject({ taskId: 't1', title: 'Buy milk', status: 0, sortKey: 'v' });
    expect(row.createdAt).toBe(row.updatedAt);
    expect(row.completedAt).toBeUndefined();

    const got = await call(h, 'u-a', 'get_task', { project_id: 'p1', task_id: 't1' });
    expect(got.json.items.map((i: any) => i.title)).toEqual(['live', 'Buy milk']);
  });

  it('lets an editor add an item on a shared list that the owner then pulls', async () => {
    const h = createHarness();
    await seedShared(h, 'editor');
    const r = await call(h, 'u-b', 'add_checklist_item', {
      project_id: 'p1',
      task_id: 't1',
      title: 'Editor step',
    });
    expect(r.isError, r.text).toBe(false);
    expect(pulled(await h.pull('u-a'), 'checklistItem', r.json.id)).toMatchObject({
      taskId: 't1',
      title: 'Editor step',
      status: 0,
    });
  });

  it('rejects blank/non-string title, wrong project, unknown task, archived list, viewer, and no-data account without pushing', async () => {
    const h = createHarness();
    await seedShared(h, 'viewer');
    await seedUser(h, 'u-empty', null, false);
    h.calls.length = 0;

    for (const [user, args, hint] of [
      ['u-a', { project_id: 'p1', task_id: 't1', title: '   ' }, 'title'],
      ['u-a', { project_id: 'p1', task_id: 't1', title: 123 }, 'title'],
      ['u-a', { project_id: 'inbox-u-a', task_id: 't1', title: 'x' }, 'not in project'],
      ['u-a', { project_id: 'p1', task_id: 'nope', title: 'x' }, 'Unknown task_id'],
      ['u-b', { project_id: 'p1', task_id: 't1', title: 'x' }, 'read-only'],
      ['u-empty', { project_id: 'p1', task_id: 't1', title: 'x' }, '請先在 DayDo App 登入並同步一次'],
    ] as const) {
      const r = await call(h, user, 'add_checklist_item', args);
      expect(r.isError, JSON.stringify(args)).toBe(true);
      expect(r.text, JSON.stringify(args)).toContain(hint);
    }
    expect(h.calls).toEqual([]);
  });
});

describe('update_checklist_item', () => {
  it('toggles done (status 1/0 and completed_at now/null) and renames without clobbering omitted fields', async () => {
    const T1 = NOW_ISH + 40_000;
    const T2 = NOW_ISH + 80_000;
    const T3 = NOW_ISH + 120_000;
    let clock = T1;
    const h = createHarness({ getNow: () => clock });
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'checklistItem', {
        id: 'c1',
        taskId: 't1',
        title: 'Initial',
        status: 0,
        sortKey: 'i',
        createdAt: NOW_ISH,
        updatedAt: NOW_ISH,
      }),
    ]);

    // Check off (done: true) -> status 1, completed_at = T1.
    const checked = await call(h, 'u-a', 'update_checklist_item', {
      project_id: 'p1',
      task_id: 't1',
      item_id: 'c1',
      done: true,
    });
    expect(checked.isError, checked.text).toBe(false);
    expect(checked.json).toEqual({
      id: 'c1',
      title: 'Initial',
      status: 1,
      sort_key: 'i',
      completed_at: T1,
    });
    expect(pulled(await h.pull('u-a'), 'checklistItem', 'c1')).toMatchObject({
      title: 'Initial',
      status: 1,
      completedAt: T1,
      updatedAt: T1,
    });

    // Rename only -> keeps status 1 and completed_at T1.
    clock = T2;
    const renamed = await call(h, 'u-a', 'update_checklist_item', {
      project_id: 'p1',
      task_id: 't1',
      item_id: 'c1',
      title: '  Renamed  ',
    });
    expect(renamed.isError, renamed.text).toBe(false);
    expect(renamed.json).toEqual({
      id: 'c1',
      title: 'Renamed',
      status: 1,
      sort_key: 'i',
      completed_at: T1,
    });

    // Uncheck (done: false) + rename -> status 0, completed_at null.
    clock = T3;
    const reopened = await call(h, 'u-a', 'update_checklist_item', {
      project_id: 'p1',
      task_id: 't1',
      item_id: 'c1',
      title: 'Reopened',
      done: false,
    });
    expect(reopened.isError, reopened.text).toBe(false);
    expect(reopened.json).toEqual({
      id: 'c1',
      title: 'Reopened',
      status: 0,
      sort_key: 'i',
      completed_at: null,
    });
    const row = pulled(await h.pull('u-a'), 'checklistItem', 'c1')!;
    expect(row.status).toBe(0);
    expect(row.completedAt).toBeUndefined();
    expect(row.title).toBe('Reopened');
  });

  it('rejects omitted title+done, bad argument types, missing/deleted/purged/other-task items, wrong project, viewer, and no-data account without pushing', async () => {
    const h = createHarness();
    await seedShared(h, 'viewer');
    await seedUser(h, 'u-empty', null, false);
    await h.devicePush('u-a', [
      deviceOp(h, 'task', taskRow('t2', 'p1', { title: 'second', sortKey: 'b' })),
      deviceOp(h, 'checklistItem', { id: 'c1', taskId: 't1', title: 'a', status: 0, sortKey: 'i', createdAt: NOW_ISH, updatedAt: NOW_ISH }),
      deviceOp(h, 'checklistItem', { id: 'c-other', taskId: 't2', title: 'b', status: 0, sortKey: 'i', createdAt: NOW_ISH, updatedAt: NOW_ISH }),
      deviceOp(h, 'checklistItem', { id: 'c-del', taskId: 't1', title: 'c', status: 0, sortKey: 'r', createdAt: NOW_ISH, updatedAt: NOW_ISH, deletedAt: NOW_ISH }),
      deviceOp(h, 'checklistItem', { id: 'c-purged', taskId: 't1', title: 'd', status: 0, sortKey: 'v', createdAt: NOW_ISH, updatedAt: NOW_ISH }),
    ]);
    await h.devicePush('u-a', [
      { opId: 'purge-c', hlc: h.deviceHlc(), entity: 'checklistItem', entityId: 'c-purged', op: 'delete', fields: [], row: {} },
    ]);
    h.calls.length = 0;

    for (const [user, args, hint] of [
      ['u-a', { project_id: 'p1', task_id: 't1', item_id: 'c1' }, 'Nothing to update'],
      ['u-a', { project_id: 'p1', task_id: 't1', item_id: 'c1', title: '   ' }, 'title'],
      ['u-a', { project_id: 'p1', task_id: 't1', item_id: 'c1', title: 42 }, 'title'],
      ['u-a', { project_id: 'p1', task_id: 't1', item_id: 'c1', done: 'yes' }, 'done'],
      ['u-a', { project_id: 'p1', task_id: 't1', item_id: 'nope', done: true }, 'Unknown item_id'],
      ['u-a', { project_id: 'p1', task_id: 't1', item_id: 'c-del', done: true }, 'Unknown item_id'],
      ['u-a', { project_id: 'p1', task_id: 't1', item_id: 'c-purged', done: true }, 'Unknown item_id'],
      ['u-a', { project_id: 'p1', task_id: 't1', item_id: 'c-other', done: true }, 'does not belong to task'],
      ['u-a', { project_id: 'inbox-u-a', task_id: 't1', item_id: 'c1', done: true }, 'not in project'],
      ['u-b', { project_id: 'p1', task_id: 't1', item_id: 'c1', done: true }, 'read-only'],
      ['u-empty', { project_id: 'p1', task_id: 't1', item_id: 'c1', done: true }, '請先在 DayDo App 登入並同步一次'],
    ] as const) {
      const r = await call(h, user, 'update_checklist_item', args);
      expect(r.isError, JSON.stringify(args)).toBe(true);
      expect(r.text, JSON.stringify(args)).toContain(hint);
    }
    expect(h.calls).toEqual([]);
  });

  it('reports isError when a newer phone edit wins LWW in between', async () => {
    const h = createHarness();
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'checklistItem', { id: 'c1', taskId: 't1', title: 'old', status: 0, sortKey: 'i', createdAt: NOW_ISH, updatedAt: NOW_ISH }),
    ]);
    const lead = Date.now() + 3 * 60_000;
    h.hooks.beforeMcpPush = () =>
      h.devicePush('u-a', [
        { ...deviceOp(h, 'checklistItem', { id: 'c1', title: 'phone' }, `${lead}:0000:dev-a`), fields: ['title'] },
      ]);
    const r = await call(h, 'u-a', 'update_checklist_item', {
      project_id: 'p1',
      task_id: 't1',
      item_id: 'c1',
      title: 'mcp',
    });
    expect(r.isError).toBe(true);
    expect(r.text).toContain('title');
    expect(r.text).toContain('phone');
  });
});

describe('delete_checklist_item', () => {
  it('soft-deletes a live item with matching deletedAt and updatedAt, returns {deleted: true, item_id}, and rejects deleting again', async () => {
    const h = createHarness({ getNow: advancingNow(Date.now() + 120_000) });
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'checklistItem', { id: 'c1', taskId: 't1', title: 'step', status: 0, sortKey: 'i', createdAt: NOW_ISH, updatedAt: NOW_ISH }),
    ]);

    const r = await call(h, 'u-a', 'delete_checklist_item', {
      project_id: 'p1',
      task_id: 't1',
      item_id: 'c1',
    });
    expect(r.isError, r.text).toBe(false);
    expect(r.json).toEqual({ deleted: true, item_id: 'c1' });

    const row = pulled(await h.pull('u-a'), 'checklistItem', 'c1')!;
    expect(row.deletedAt).toBeTypeOf('number');
    expect(row.updatedAt).toBe(row.deletedAt);
    expect(row.purgedAt ?? null).toBeNull();

    const task = await call(h, 'u-a', 'get_task', { project_id: 'p1', task_id: 't1' });
    expect(task.json.items).toEqual([]);

    h.calls.length = 0;
    const again = await call(h, 'u-a', 'delete_checklist_item', {
      project_id: 'p1',
      task_id: 't1',
      item_id: 'c1',
    });
    expect(again.isError).toBe(true);
    expect(again.text).toContain("Unknown item_id 'c1'");
    expect(h.calls).toEqual([]);
  });

  it('rejects unknown item, item on another task, wrong project, viewer, and no-data account without pushing', async () => {
    const h = createHarness();
    await seedShared(h, 'viewer');
    await seedUser(h, 'u-empty', null, false);
    await h.devicePush('u-a', [
      deviceOp(h, 'task', taskRow('t2', 'p1', { title: 'second', sortKey: 'b' })),
      deviceOp(h, 'checklistItem', { id: 'c1', taskId: 't1', title: 'a', status: 0, sortKey: 'i', createdAt: NOW_ISH, updatedAt: NOW_ISH }),
      deviceOp(h, 'checklistItem', { id: 'c-other', taskId: 't2', title: 'b', status: 0, sortKey: 'i', createdAt: NOW_ISH, updatedAt: NOW_ISH }),
    ]);
    h.calls.length = 0;

    for (const [user, args, hint] of [
      ['u-a', { project_id: 'p1', task_id: 't1', item_id: 'nope' }, 'Unknown item_id'],
      ['u-a', { project_id: 'p1', task_id: 't1', item_id: 'c-other' }, 'does not belong to task'],
      ['u-a', { project_id: 'inbox-u-a', task_id: 't1', item_id: 'c1' }, 'not in project'],
      ['u-b', { project_id: 'p1', task_id: 't1', item_id: 'c1' }, 'read-only'],
      ['u-empty', { project_id: 'p1', task_id: 't1', item_id: 'c1' }, '請先在 DayDo App 登入並同步一次'],
    ] as const) {
      const r = await call(h, user, 'delete_checklist_item', args);
      expect(r.isError, JSON.stringify(args)).toBe(true);
      expect(r.text, JSON.stringify(args)).toContain(hint);
    }
    expect(h.calls).toEqual([]);
  });
});
