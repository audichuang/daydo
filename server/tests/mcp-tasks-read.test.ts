import { describe, expect, it } from 'vitest';
import { attachmentObjectKey } from '../src/attachments/r2';
import { acceptInvite, createInvite, removeProjectMember } from '../src/sharing';
import { formatTask } from '../src/mcp/format';
import {
  handleToolCall,
  HINTS,
  TOOL_DEFS,
} from '../src/mcp/registry';
import type { Snapshot, SnapshotRow } from '../src/serverops/snapshot';
import {
  call,
  createServerHarness,
  deviceOp,
  NOW_ISH,
  projectRow,
  seedBasic,
  seedUser,
  taskRow,
} from './helpers/serverHarness';

type Harness = ReturnType<typeof createServerHarness>;

/** u-a (owner of p1, with t1), u-b as `role` on p1. */
async function seedShared(h: Harness, role: 'viewer' | 'editor') {
  await seedBasic(h);
  await seedUser(h, 'u-b', 'm-b');
  const invite = await createInvite(h.db, { userId: 'u-a', projectId: 'p1', role, nowMs: Date.now() });
  await acceptInvite(h.db, {
    code: invite.code, userId: 'u-b', getScopeStub: (s) => h.deps('u-b').getScopeStub(s), nowMs: Date.now(),
  });
}

const READ_TOOLS = [
  'list_recent_tasks',
  'list_tasks',
  'search_tasks',
  'get_task',
  'get_completed_tasks',
  'get_user_profile',
];

describe('M11a registry', () => {
  it('registers the read tools as read-only with documented filters and profile pointers', () => {
    const names = TOOL_DEFS.map((t) => t.name);
    for (const n of READ_TOOLS) {
      expect(names).toContain(n);
      expect(HINTS[n]).toBe('read');
    }
    const listDef = TOOL_DEFS.find((t) => t.name === 'list_tasks')!;
    expect(listDef.description).toContain('when');
    expect(listDef.description).toContain('from');
    expect(listDef.description).toContain('tag');
    expect(listDef.description).toContain('include_completed');
    const profileDef = TOOL_DEFS.find((t) => t.name === 'get_user_profile')!;
    expect(profileDef.description).toContain('DEFAULT_TIMEZONE');
    const createDef = TOOL_DEFS.find((t) => t.name === 'create_task')!;
    expect(createDef.description).toContain('get_user_profile');
    expect(createDef.inputSchema.properties.start!.description).toContain('get_user_profile');
  });
});

describe('M11a list_recent_tasks', () => {
  it('orders by updatedAt desc, honours limit, active_only and tag', async () => {
    const h = createServerHarness();
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'task', taskRow('t2', 'p1', { updatedAt: NOW_ISH + 30, tags: ['work'] })),
      deviceOp(h, 'task', taskRow('t3', 'p1', { updatedAt: NOW_ISH + 20, status: 2, completedAt: NOW_ISH, tags: ['work'] })),
      deviceOp(h, 'task', taskRow('t4', 'p1', { updatedAt: NOW_ISH + 10 })),
    ]);
    const all = await call(h, 'u-a', 'list_recent_tasks', { project_id: 'p1' });
    expect(all.json.map((t: any) => t.id)).toEqual(['t2', 't3', 't4', 't1']);
    const two = await call(h, 'u-a', 'list_recent_tasks', { project_id: 'p1', limit: 2 });
    expect(two.json.map((t: any) => t.id)).toEqual(['t2', 't3']);
    const active = await call(h, 'u-a', 'list_recent_tasks', { project_id: 'p1', active_only: true });
    expect(active.json.map((t: any) => t.id)).toEqual(['t2', 't4', 't1']);
    const tagged = await call(h, 'u-a', 'list_recent_tasks', { project_id: 'p1', tag: '#Work' });
    expect(tagged.json.map((t: any) => t.id)).toEqual(['t2', 't3']);
  });

  it('rejects an unknown or archived project and a bad limit', async () => {
    const h = createServerHarness();
    await seedBasic(h);
    await h.devicePush('u-a', [deviceOp(h, 'project', projectRow('pa', { archivedAt: NOW_ISH }))]);
    expect((await call(h, 'u-a', 'list_recent_tasks', { project_id: 'nope' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'list_recent_tasks', { project_id: 'pa' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'list_recent_tasks', { project_id: 'p1', limit: 0 })).isError).toBe(true);
  });

  it('clamps limit above 200 to 200', async () => {
    const h = createServerHarness();
    await seedBasic(h);
    const ops = Array.from({ length: 205 }, (_, i) =>
      deviceOp(h, 'task', taskRow(`r${i}`, 'p1', { updatedAt: NOW_ISH + 10 + i })),
    );
    for (let i = 0; i < ops.length; i += 100) await h.devicePush('u-a', ops.slice(i, i + 100));
    const capped = await call(h, 'u-a', 'list_recent_tasks', { project_id: 'p1', limit: 500 });
    expect(capped.isError, capped.text).toBe(false);
    expect(capped.json).toHaveLength(200);
    expect(capped.json[0].id).toBe('r204');
  });
});

describe('M11a visibility', () => {
  it('hides trashed tasks and tasks of trashed or archived projects in every read tool', async () => {
    const h = createServerHarness();
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'project', projectRow('p-arch', { archivedAt: NOW_ISH })),
      deviceOp(h, 'project', projectRow('p-trash', { deletedAt: NOW_ISH })),
      deviceOp(h, 'task', taskRow('ghost-arch', 'p-arch', { title: 'needle arch' })),
      deviceOp(h, 'task', taskRow('ghost-proj', 'p-trash', { title: 'needle proj' })),
      deviceOp(h, 'task', taskRow('ghost-del', 'p1', { title: 'needle del', deletedAt: NOW_ISH })),
      deviceOp(h, 'task', taskRow('ghost-done', 'p-arch', { title: 'needle done', status: 2, completedAt: NOW_ISH })),
      deviceOp(h, 'task', taskRow('seen', 'p1', { title: 'needle seen', sortKey: 'b' })),
    ]);
    const search = await call(h, 'u-a', 'search_tasks', { query: 'needle' });
    expect(search.json.map((t: any) => t.id)).toEqual(['seen']);
    const list = await call(h, 'u-a', 'list_tasks');
    expect(list.json.map((t: any) => t.id)).toEqual(['t1', 'seen']);
    expect((await call(h, 'u-a', 'get_completed_tasks')).json).toEqual([]);
    expect((await call(h, 'u-a', 'get_task', { project_id: 'p1', task_id: 'ghost-del' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'get_task', { project_id: 'p-arch', task_id: 'ghost-arch' })).isError).toBe(true);
  });

  it('shows tasks of a shared list to the member', async () => {
    const h = createServerHarness();
    await seedShared(h, 'viewer');
    const list = await call(h, 'u-b', 'list_tasks');
    expect(list.json.map((t: any) => t.id)).toEqual(['t1']);
    const recent = await call(h, 'u-b', 'list_recent_tasks', { project_id: 'p1' });
    expect(recent.json.map((t: any) => t.id)).toEqual(['t1']);
    expect((await call(h, 'u-b', 'get_task', { project_id: 'p1', task_id: 't1' })).json.id).toBe('t1');
  });
});

describe('M11a list_tasks / get_completed_tasks', () => {
  it('list_tasks returns open tasks by sortKey, optionally for one project', async () => {
    const h = createServerHarness();
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'project', projectRow('p2', { sortKey: 'b' })),
      deviceOp(h, 'task', taskRow('t2', 'p1', { sortKey: '9' })),
      deviceOp(h, 'task', taskRow('t3', 'p2', { sortKey: 'a' })),
      deviceOp(h, 'task', taskRow('t4', 'p1', { status: 2, completedAt: NOW_ISH })),
    ]);
    const all = await call(h, 'u-a', 'list_tasks');
    expect(all.json.map((t: any) => t.id)).toEqual(['t2', 't3', 't1']);
    const one = await call(h, 'u-a', 'list_tasks', { project_id: 'p2' });
    expect(one.json.map((t: any) => t.id)).toEqual(['t3']);
    expect((await call(h, 'u-a', 'list_tasks', { project_id: 'nope' })).isError).toBe(true);
  });

  it('get_completed_tasks orders by completedAt desc and filters by project', async () => {
    const h = createServerHarness();
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'project', projectRow('p2')),
      deviceOp(h, 'task', taskRow('c1', 'p1', { status: 2, completedAt: NOW_ISH + 1 })),
      deviceOp(h, 'task', taskRow('c2', 'p1', { status: 2, completedAt: NOW_ISH + 3 })),
      deviceOp(h, 'task', taskRow('c3', 'p2', { status: 2, completedAt: NOW_ISH + 2 })),
    ]);
    const all = await call(h, 'u-a', 'get_completed_tasks');
    expect(all.json.map((t: any) => t.id)).toEqual(['c2', 'c3', 'c1']);
    const one = await call(h, 'u-a', 'get_completed_tasks', { project_id: 'p1' });
    expect(one.json.map((t: any) => t.id)).toEqual(['c2', 'c1']);
  });
});

describe('M11a search_tasks', () => {
  it('matches title, content, tags and checklist titles case-insensitively; open before done, newest first', async () => {
    const h = createServerHarness();
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'task', taskRow('s-title', 'p1', { title: 'Buy MILK', updatedAt: NOW_ISH + 1 })),
      deviceOp(h, 'task', taskRow('s-content', 'p1', { content: 'ask about milk', updatedAt: NOW_ISH + 5 })),
      deviceOp(h, 'task', taskRow('s-tag', 'p1', { tags: ['milkrun'], updatedAt: NOW_ISH + 3 })),
      deviceOp(h, 'task', taskRow('s-item', 'p1', { updatedAt: NOW_ISH + 2 })),
      deviceOp(h, 'checklistItem', { id: 'ci1', taskId: 's-item', title: 'oat Milk', status: 0, sortKey: 'a', createdAt: NOW_ISH, updatedAt: NOW_ISH }),
      deviceOp(h, 'task', taskRow('s-done', 'p1', { title: 'milk old', status: 2, completedAt: NOW_ISH, updatedAt: NOW_ISH + 99 })),
      deviceOp(h, 'task', taskRow('s-none', 'p1', { title: 'bread' })),
    ]);
    const r = await call(h, 'u-a', 'search_tasks', { query: 'MiLk' });
    expect(r.json.map((t: any) => t.id)).toEqual(['s-content', 's-tag', 's-item', 's-title', 's-done']);
    const active = await call(h, 'u-a', 'search_tasks', { query: 'milk', active_only: true });
    expect(active.json.map((t: any) => t.id)).toEqual(['s-content', 's-tag', 's-item', 's-title']);
  });

  it('include_deleted returns trashed tasks (including in deleted or archived lists) marked deleted:true, hiding purged and non-member lists', async () => {
    const h = createServerHarness({ getNow: () => NOW_ISH + 25 });
    await seedBasic(h);
    await seedUser(h, 'u-other', 'm-other');
    await h.devicePush('u-other', [
      deviceOp(h, 'project', projectRow('p-other', { ownerId: 'm-other' })),
      deviceOp(h, 'task', taskRow('other-del', 'p-other', { title: 'needle other', deletedAt: NOW_ISH })),
    ]);
    await h.devicePush('u-a', [
      deviceOp(h, 'project', projectRow('p-trash', { deletedAt: NOW_ISH })),
      deviceOp(h, 'project', projectRow('p-arch')),
      deviceOp(h, 'task', taskRow('live', 'p1', { title: 'needle live', updatedAt: NOW_ISH + 30 })),
      deviceOp(h, 'task', taskRow('del-open', 'p1', { title: 'needle del open', deletedAt: NOW_ISH, updatedAt: NOW_ISH + 20 })),
      deviceOp(h, 'task', taskRow('del-done', 'p1', { title: 'needle del done', status: 2, completedAt: NOW_ISH, deletedAt: NOW_ISH, updatedAt: NOW_ISH + 40 })),
      deviceOp(h, 'task', taskRow('del-proj', 'p-trash', { title: 'needle del proj', deletedAt: NOW_ISH, updatedAt: NOW_ISH + 10 })),
      deviceOp(h, 'task', taskRow('arch-live', 'p-arch', { title: 'needle arch live', updatedAt: NOW_ISH + 60 })),
      deviceOp(h, 'task', taskRow('arch', 'p-arch', { title: 'needle arch', updatedAt: NOW_ISH + 15 })),
      deviceOp(h, 'task', taskRow('purged', 'p1', { title: 'needle purged', deletedAt: NOW_ISH })),
    ]);
    // Delete task first, then archive the list.
    expect((await call(h, 'u-a', 'delete_task', { project_id: 'p-arch', task_id: 'arch' })).isError).toBe(false);
    await h.devicePush('u-a', [
      { ...deviceOp(h, 'project', { id: 'p-arch', archivedAt: NOW_ISH }), fields: ['archivedAt'] },
      { opId: 'purge-1', hlc: h.deviceHlc(), entity: 'task', entityId: 'purged', op: 'delete', fields: [], row: {} },
    ]);

    const def = await call(h, 'u-a', 'search_tasks', { query: 'needle' });
    expect(def.json.map((t: any) => t.id)).toEqual(['live']);
    expect(def.json[0].deleted).toBeUndefined();

    const withDel = await call(h, 'u-a', 'search_tasks', { query: 'needle', include_deleted: true });
    expect(withDel.json.map((t: any) => [t.id, t.deleted ?? false])).toEqual([
      ['live', false],
      ['arch', true],
      ['del-open', true],
      ['del-proj', true],
      ['del-done', true],
    ]);

    const activeDel = await call(h, 'u-a', 'search_tasks', { query: 'needle', include_deleted: true, active_only: true });
    expect(activeDel.json.map((t: any) => t.id)).toEqual(['live', 'arch', 'del-open', 'del-proj']);

    // Restoring the trashed task from the archived list restores it in place (stays in p-arch).
    const restored = await call(h, 'u-a', 'restore_task', { task_id: 'arch' });
    expect(restored.isError, restored.text).toBe(false);
    expect(restored.json).toMatchObject({ id: 'arch', project_id: 'p-arch' });
    const afterPull = await h.pull('u-a');
    const archRow = afterPull.scopes.flatMap((s) => s.rows).find((r) => r.entity === 'task' && !('gone' in r) && r.row.id === 'arch');
    expect(archRow && !('gone' in archRow) && archRow.row.projectId).toBe('p-arch');
    expect(archRow && !('gone' in archRow) && archRow.row.deletedAt).toBeUndefined();
  });

  it('caps results at 200', async () => {
    const h = createServerHarness();
    await seedBasic(h);
    const ops = Array.from({ length: 205 }, (_, i) => deviceOp(h, 'task', taskRow(`m${i}`, 'p1', { title: 'zzz', updatedAt: NOW_ISH + i })));
    for (let i = 0; i < ops.length; i += 100) await h.devicePush('u-a', ops.slice(i, i + 100));
    const r = await call(h, 'u-a', 'search_tasks', { query: 'zzz' });
    expect(r.json).toHaveLength(200);
    expect(r.json[0].id).toBe('m204');
  });
});

describe('M11a get_task and summaries', () => {
  it('returns the full record including sorted non-deleted attachments, and errors when project_id does not match', async () => {
    const h = createServerHarness();
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'project', projectRow('p2')),
      deviceOp(h, 'task', taskRow('t5', 'p1', { content: 'x'.repeat(150) })),
      deviceOp(h, 'checklistItem', { id: 'c1', taskId: 't5', title: 'one', status: 0, sortKey: 'a', createdAt: NOW_ISH, updatedAt: NOW_ISH }),
      deviceOp(h, 'attachment', { id: 'a2', taskId: 't5', fileName: 'b.txt', size: 20, mimeType: 'text/plain', createdAt: NOW_ISH + 20, updatedAt: NOW_ISH + 20 }),
      deviceOp(h, 'attachment', { id: 'a1', taskId: 't5', fileName: 'a.png', size: 10, mimeType: 'image/png', createdAt: NOW_ISH + 10, updatedAt: NOW_ISH + 10 }),
      deviceOp(h, 'attachment', { id: 'a-del', taskId: 't5', fileName: 'gone.txt', size: 5, mimeType: 'text/plain', createdAt: NOW_ISH, updatedAt: NOW_ISH, deletedAt: NOW_ISH }),
    ]);
    const ok = await call(h, 'u-a', 'get_task', { project_id: 'p1', task_id: 't5' });
    expect(ok.json.content).toBe('x'.repeat(150));
    expect(ok.json.items).toEqual([expect.objectContaining({ id: 'c1', title: 'one' })]);
    expect(ok.json.attachments).toEqual([
      { id: 'a1', file_name: 'a.png', size: 10, mime_type: 'image/png', created_at: NOW_ISH + 10 },
      { id: 'a2', file_name: 'b.txt', size: 20, mime_type: 'text/plain', created_at: NOW_ISH + 20 },
    ]);
    const bad = await call(h, 'u-a', 'get_task', { project_id: 'p2', task_id: 't5' });
    expect(bad.isError).toBe(true);
    expect((await call(h, 'u-a', 'get_task', { project_id: 'p1', task_id: 'nope' })).isError).toBe(true);
  });

  it('list tools cut content to 100 characters and turn items and attachments into counts', async () => {
    const h = createServerHarness();
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'task', taskRow('t5', 'p1', { content: 'y'.repeat(150), updatedAt: NOW_ISH + 5 })),
      deviceOp(h, 'checklistItem', { id: 'c1', taskId: 't5', title: 'one', status: 0, sortKey: 'a', createdAt: NOW_ISH, updatedAt: NOW_ISH }),
      deviceOp(h, 'attachment', { id: 'a1', taskId: 't5', fileName: 'a.txt', size: 10, mimeType: 'text/plain', createdAt: NOW_ISH, updatedAt: NOW_ISH }),
      deviceOp(h, 'attachment', { id: 'a2', taskId: 't5', fileName: 'b.txt', size: 10, mimeType: 'text/plain', createdAt: NOW_ISH + 1, updatedAt: NOW_ISH + 1 }),
      deviceOp(h, 'attachment', { id: 'a-del', taskId: 't5', fileName: 'c.txt', size: 10, mimeType: 'text/plain', createdAt: NOW_ISH + 2, updatedAt: NOW_ISH + 2, deletedAt: NOW_ISH }),
    ]);
    for (const [name, args] of [
      ['list_recent_tasks', { project_id: 'p1' }],
      ['list_tasks', {}],
      ['search_tasks', { query: 't5' }],
      ['get_project_data', { project_id: 'p1' }],
    ] as const) {
      const r = await call(h, 'u-a', name, args);
      const list = name === 'get_project_data' ? r.json.tasks : r.json;
      const t5 = list.find((t: any) => t.id === 't5');
      expect(t5.content, name).toBe(`${'y'.repeat(100)}...`);
      expect(t5.items, name).toBe(1);
      expect(t5.attachments, name).toBe(2);
    }
  });

  it('get_task include_deleted reads trashed tasks and archived-list tasks for members, blocks removed members and purged tasks, and keeps default unchanged', async () => {
    const h = createServerHarness();
    await seedShared(h, 'viewer');

    // Share an archived list p-arch with viewer u-b as well.
    await h.devicePush('u-a', [deviceOp(h, 'project', projectRow('p-arch'))]);
    const invArch = await createInvite(h.db, { userId: 'u-a', projectId: 'p-arch', role: 'viewer', nowMs: NOW_ISH });
    await acceptInvite(h.db, {
      code: invArch.code,
      userId: 'u-b',
      getScopeStub: (s) => h.deps('u-b').getScopeStub(s),
      nowMs: NOW_ISH,
    });

    await h.devicePush('u-a', [
      deviceOp(h, 'project', projectRow('p-purged')),
      deviceOp(h, 'task', taskRow('t-trash', 'p1', { title: 'findme trash', deletedAt: NOW_ISH })),
      deviceOp(h, 'task', taskRow('t-arch-live', 'p-arch', { title: 'findme arch live' })),
      deviceOp(h, 'task', taskRow('t-arch-del', 'p-arch', { title: 'findme arch del', deletedAt: NOW_ISH })),
      deviceOp(h, 'task', taskRow('t-purged', 'p1', { title: 'findme purged', deletedAt: NOW_ISH })),
      deviceOp(h, 'task', taskRow('t-in-purged', 'p-purged', { title: 'findme in purged' })),
      deviceOp(h, 'attachment', {
        id: 'att-trash',
        taskId: 't-trash',
        fileName: 'trash.txt',
        size: 11,
        mimeType: 'text/plain',
        createdAt: NOW_ISH,
        updatedAt: NOW_ISH,
      }),
      deviceOp(h, 'attachment', {
        id: 'att-arch-live',
        taskId: 't-arch-live',
        fileName: 'arch-live.txt',
        size: 9,
        mimeType: 'text/plain',
        createdAt: NOW_ISH,
        updatedAt: NOW_ISH,
      }),
      deviceOp(h, 'attachment', {
        id: 'att-arch-del',
        taskId: 't-arch-del',
        fileName: 'arch-del.txt',
        size: 8,
        mimeType: 'text/plain',
        createdAt: NOW_ISH,
        updatedAt: NOW_ISH,
      }),
    ]);
    await h.storage.put(attachmentObjectKey('t-trash', 'att-trash'), new TextEncoder().encode('trash-bytes'));
    await h.storage.put(attachmentObjectKey('t-arch-live', 'att-arch-live'), new TextEncoder().encode('arch-live'));
    await h.storage.put(attachmentObjectKey('t-arch-del', 'att-arch-del'), new TextEncoder().encode('arch-del'));

    // Archive p-arch and purge t-purged / p-purged.
    await h.devicePush('u-a', [
      { ...deviceOp(h, 'project', { id: 'p-arch', archivedAt: NOW_ISH }), fields: ['archivedAt'] },
      { opId: 'purge-t', hlc: h.deviceHlc(), entity: 'task', entityId: 't-purged', op: 'delete', fields: [], row: {} },
      { opId: 'purge-p', hlc: h.deviceHlc(), entity: 'project', entityId: 'p-purged', op: 'delete', fields: [], row: {} },
    ]);

    // Default get_task (without include_deleted) still returns Unknown task for trashed and archived tasks.
    const defTrash = await call(h, 'u-b', 'get_task', { project_id: 'p1', task_id: 't-trash' });
    expect(defTrash.isError).toBe(true);
    expect(defTrash.text).toContain('Unknown task_id');
    const defArch = await call(h, 'u-b', 'get_task', { project_id: 'p-arch', task_id: 't-arch-live' });
    expect(defArch.isError).toBe(true);
    expect(defArch.text).toContain('Unknown task_id');

    // Flow 1 (viewer): search_tasks(include_deleted) -> get_task(include_deleted) -> get_attachment for trashed task.
    const found = await call(h, 'u-b', 'search_tasks', { query: 'findme', include_deleted: true });
    expect(found.json.map((t: any) => t.id)).toEqual(expect.arrayContaining(['t-trash', 't-arch-del']));

    const gotTrash = await call(h, 'u-b', 'get_task', { project_id: 'p1', task_id: 't-trash', include_deleted: true });
    expect(gotTrash.isError, gotTrash.text).toBe(false);
    expect(gotTrash.json).toMatchObject({ id: 't-trash', deleted: true });
    expect(gotTrash.json.archived).toBeUndefined();
    const trashAttId = gotTrash.json.attachments[0].id as string;

    const readTrashAtt = await call(h, 'u-b', 'get_attachment', {
      project_id: 'p1',
      task_id: 't-trash',
      attachment_id: trashAttId,
    });
    expect(readTrashAtt.isError, readTrashAtt.text).toBe(false);
    expect(readTrashAtt.json.content).toBe('trash-bytes');

    // Flow 2 (viewer): archived list (both deleted task via search_tasks and non-deleted task via get_task).
    const gotArchDel = await call(h, 'u-b', 'get_task', {
      project_id: 'p-arch',
      task_id: 't-arch-del',
      include_deleted: true,
    });
    expect(gotArchDel.isError, gotArchDel.text).toBe(false);
    expect(gotArchDel.json).toMatchObject({ id: 't-arch-del', deleted: true, archived: true });
    const readArchDelAtt = await call(h, 'u-b', 'get_attachment', {
      project_id: 'p-arch',
      task_id: 't-arch-del',
      attachment_id: gotArchDel.json.attachments[0].id,
    });
    expect(readArchDelAtt.isError, readArchDelAtt.text).toBe(false);
    expect(readArchDelAtt.json.content).toBe('arch-del');

    const gotArchLive = await call(h, 'u-b', 'get_task', {
      project_id: 'p-arch',
      task_id: 't-arch-live',
      include_deleted: true,
    });
    expect(gotArchLive.isError, gotArchLive.text).toBe(false);
    expect(gotArchLive.json).toMatchObject({ id: 't-arch-live', archived: true });
    expect(gotArchLive.json.deleted).toBeUndefined();
    const readArchLiveAtt = await call(h, 'u-b', 'get_attachment', {
      project_id: 'p-arch',
      task_id: 't-arch-live',
      attachment_id: gotArchLive.json.attachments[0].id,
    });
    expect(readArchLiveAtt.isError, readArchLiveAtt.text).toBe(false);
    expect(readArchLiveAtt.json.content).toBe('arch-live');

    // Purged task, purged list, and wrong project remain blocked even with include_deleted: true.
    expect((await call(h, 'u-a', 'get_task', { project_id: 'p1', task_id: 't-purged', include_deleted: true })).isError).toBe(true);
    expect((await call(h, 'u-a', 'get_task', { project_id: 'p-purged', task_id: 't-in-purged', include_deleted: true })).isError).toBe(true);
    expect((await call(h, 'u-a', 'get_task', { project_id: 'p-arch', task_id: 't-trash', include_deleted: true })).isError).toBe(true);

    // Removed member is blocked on all three steps (search_tasks, get_task, get_attachment) for both lists.
    await removeProjectMember(h.db, {
      projectId: 'p1',
      targetUserId: 'u-b',
      requesterUserId: 'u-a',
      getScopeStub: h.getScopeStub,
    });
    await removeProjectMember(h.db, {
      projectId: 'p-arch',
      targetUserId: 'u-b',
      requesterUserId: 'u-a',
      getScopeStub: h.getScopeStub,
    });

    const removedSearch = await call(h, 'u-b', 'search_tasks', { query: 'findme', include_deleted: true });
    expect(removedSearch.json).toEqual([]);
    expect((await call(h, 'u-b', 'get_task', { project_id: 'p1', task_id: 't-trash', include_deleted: true })).isError).toBe(true);
    expect((await call(h, 'u-b', 'get_attachment', { project_id: 'p1', task_id: 't-trash', attachment_id: 'att-trash' })).isError).toBe(true);
    expect((await call(h, 'u-b', 'get_task', { project_id: 'p-arch', task_id: 't-arch-del', include_deleted: true })).isError).toBe(true);
    expect((await call(h, 'u-b', 'get_attachment', { project_id: 'p-arch', task_id: 't-arch-del', attachment_id: 'att-arch-del' })).isError).toBe(true);
  });
});

describe('S2 list_tasks filters', () => {
  // 2026-11-20T16:30:00Z = 2026-11-21 00:30 in Asia/Taipei, 2026-11-20 16:30 in UTC.
  const FIXED_NOW = Date.UTC(2026, 10, 20, 16, 30, 0);

  async function seedDated(h: Harness) {
    await seedUser(h, 'u-a', 'm-a');
    await h.devicePush('u-a', [
      deviceOp(h, 'project', projectRow('p1', { sortKey: 'a', showInSmart: 'all' })),
      deviceOp(h, 'project', projectRow('p-hidden', { sortKey: 'b', showInSmart: 'none' })),
      // Overdue (Nov 19 in Taipei where today is Nov 21; also overdue in UTC where today is Nov 20).
      deviceOp(h, 'task', taskRow('overdue', 'p1', { sortKey: '01', startDay: '2026-11-19', tags: ['work'] })),
      // Nov 20 all-day: overdue in Asia/Taipei (today=Nov 21), scheduled today in UTC (today=Nov 20).
      deviceOp(h, 'task', taskRow('nov20', 'p1', { sortKey: '02', startDay: '2026-11-20' })),
      // Nov 20 23:00 -> Nov 21 00:00 (exact midnight end: lastDay is Nov 20, does NOT spill into Nov 21).
      deviceOp(
        h,
        'task',
        taskRow('ends-mid', 'p1', {
          sortKey: '03',
          startDay: '2026-11-20',
          startMinute: 1380,
          endDay: '2026-11-21',
          endMinute: 0,
        }),
      ),
      // Nov 20 23:30 -> Nov 21 00:30 (crosses midnight past 00:00: lastDay is Nov 21).
      deviceOp(
        h,
        'task',
        taskRow('cross-mid', 'p1', {
          sortKey: '04',
          startDay: '2026-11-20',
          startMinute: 1410,
          endDay: '2026-11-21',
          endMinute: 30,
        }),
      ),
      // Today in Taipei (Nov 21).
      deviceOp(h, 'task', taskRow('nov21', 'p1', { sortKey: '05', startDay: '2026-11-21', tags: ['work'] })),
      // Multi-day spanning Nov 21..Nov 23.
      deviceOp(h, 'task', taskRow('span', 'p1', { sortKey: '06', startDay: '2026-11-21', endDay: '2026-11-23' })),
      // Tomorrow in Taipei (Nov 22).
      deviceOp(h, 'task', taskRow('nov22', 'p1', { sortKey: '07', startDay: '2026-11-22' })),
      // Today + 6 in Taipei (Nov 27): inside next7 (Nov 21..Nov 27).
      deviceOp(h, 'task', taskRow('day6', 'p1', { sortKey: '08', startDay: '2026-11-27' })),
      // Today + 7 in Taipei (Nov 28): outside next7.
      deviceOp(h, 'task', taskRow('day7', 'p1', { sortKey: '09', startDay: '2026-11-28' })),
      // Undated task.
      deviceOp(h, 'task', taskRow('undated', 'p1', { sortKey: '10', tags: ['work'] })),
      // Task in a list with showInSmart='none' (scheduled today in Taipei).
      deviceOp(h, 'task', taskRow('hidden-today', 'p-hidden', { sortKey: '11', startDay: '2026-11-21', tags: ['work'] })),
      // Completed tasks: one scheduled today (Nov 21), one scheduled in the past (Nov 15).
      deviceOp(
        h,
        'task',
        taskRow('done-today', 'p1', { sortKey: '12', status: 2, completedAt: FIXED_NOW, startDay: '2026-11-21' }),
      ),
      deviceOp(
        h,
        'task',
        taskRow('done-old', 'p1', { sortKey: '13', status: 2, completedAt: FIXED_NOW - 86_400_000, startDay: '2026-11-15' }),
      ),
    ]);
  }

  it('filters by when (today, tomorrow, next7) matching App smart lists and excluding showInSmart=none and undated', async () => {
    const h = createServerHarness({ getNow: () => FIXED_NOW });
    await seedDated(h);

    // Default timezone Asia/Taipei -> today = 2026-11-21.
    const today = await call(h, 'u-a', 'list_tasks', { when: 'today' });
    expect(today.isError, today.text).toBe(false);
    expect(today.json.map((t: any) => t.id)).toEqual(['overdue', 'nov20', 'ends-mid', 'cross-mid', 'nov21', 'span']);

    // tomorrow = 2026-11-22: only tasks occurring on Nov 22 with lastDay >= Nov 21.
    const tomorrow = await call(h, 'u-a', 'list_tasks', { when: 'tomorrow' });
    expect(tomorrow.json.map((t: any) => t.id)).toEqual(['span', 'nov22']);

    // next7 = overdue + overlap with 2026-11-21..2026-11-27 (day7=Nov 28 excluded, undated & hidden-today excluded).
    const next7 = await call(h, 'u-a', 'list_tasks', { when: 'next7' });
    expect(next7.json.map((t: any) => t.id)).toEqual([
      'overdue',
      'nov20',
      'ends-mid',
      'cross-mid',
      'nov21',
      'span',
      'nov22',
      'day6',
    ]);

    // Passing timezone: 'UTC' shifts today to 2026-11-20!
    // Tomorrow becomes 2026-11-21: ends-mid (lastDay Nov 20) does NOT spill, cross-mid (lastDay Nov 21) DOES.
    const utcTomorrow = await call(h, 'u-a', 'list_tasks', { when: 'tomorrow', timezone: 'UTC' });
    expect(utcTomorrow.json.map((t: any) => t.id)).toEqual(['cross-mid', 'nov21', 'span']);
  });

  it('filters by from/to (inclusive overlap, to defaults to from) and ignores showInSmart', async () => {
    const h = createServerHarness({ getNow: () => FIXED_NOW });
    await seedDated(h);

    // Single day (to defaults to from): Nov 21 includes cross-mid, nov21, span, and hidden-today; excludes ends-mid.
    const single = await call(h, 'u-a', 'list_tasks', { from: '2026-11-21' });
    expect(single.isError, single.text).toBe(false);
    expect(single.json.map((t: any) => t.id)).toEqual(['cross-mid', 'nov21', 'span', 'hidden-today']);

    // Multi-day range: Nov 23..Nov 27 hits span (ends Nov 23) and day6 (Nov 27).
    const range = await call(h, 'u-a', 'list_tasks', { from: '2026-11-23', to: '2026-11-27' });
    expect(range.json.map((t: any) => t.id)).toEqual(['span', 'day6']);
  });

  it('filters by tag (ignoring showInSmart) and supports include_completed', async () => {
    const h = createServerHarness({ getNow: () => FIXED_NOW });
    await seedDated(h);

    const byTag = await call(h, 'u-a', 'list_tasks', { tag: '#Work' });
    expect(byTag.json.map((t: any) => t.id)).toEqual(['overdue', 'nov21', 'undated', 'hidden-today']);

    // tag combined with when still applies when's showInSmart & undated rules.
    const tagToday = await call(h, 'u-a', 'list_tasks', { when: 'today', tag: 'work' });
    expect(tagToday.json.map((t: any) => t.id)).toEqual(['overdue', 'nov21']);

    // include_completed with when='today' includes completed tasks occurring today, not old completed tasks as overdue.
    const withDoneToday = await call(h, 'u-a', 'list_tasks', { when: 'today', include_completed: true });
    expect(withDoneToday.json.map((t: any) => t.id)).toEqual([
      'overdue',
      'nov20',
      'ends-mid',
      'cross-mid',
      'nov21',
      'span',
      'done-today',
    ]);

    // include_completed with from/to includes completed tasks in that range.
    const withDoneRange = await call(h, 'u-a', 'list_tasks', { from: '2026-11-15', include_completed: true });
    expect(withDoneRange.json.map((t: any) => t.id)).toEqual(['done-old']);
  });

  it('rejects invalid combinations and malformed date/timezone/tag arguments', async () => {
    const h = createServerHarness({ getNow: () => FIXED_NOW });
    await seedDated(h);

    expect((await call(h, 'u-a', 'list_tasks', { when: 'today', from: '2026-11-21' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'list_tasks', { when: 'today', to: '2026-11-21' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'list_tasks', { to: '2026-11-21' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'list_tasks', { from: '2026-11-22', to: '2026-11-21' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'list_tasks', { from: '2026-02-29' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'list_tasks', { when: 'today', timezone: 'Nope/Zone' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'list_tasks', { tag: '###' })).isError).toBe(true);
  });
});

describe('S2 get_completed_tasks date filter and limits', () => {
  it('filters completedAt by from/to in timezone, defaults limit to 50 and clamps limit to 200', async () => {
    const h = createServerHarness();
    await seedBasic(h);
    // 2026-11-15T16:30:00Z is 2026-11-16 00:30 in Asia/Taipei and 2026-11-15 16:30 in UTC.
    const nov15Utc = Date.UTC(2026, 10, 15, 16, 30, 0);
    const nov14Taipei = Date.UTC(2026, 10, 14, 10, 0, 0);
    const nov17Taipei = Date.UTC(2026, 10, 17, 10, 0, 0);
    await h.devicePush('u-a', [
      deviceOp(h, 'task', taskRow('c-old', 'p1', { status: 2, completedAt: nov14Taipei })),
      deviceOp(h, 'task', taskRow('c-edge', 'p1', { status: 2, completedAt: nov15Utc })),
      deviceOp(h, 'task', taskRow('c-new', 'p1', { status: 2, completedAt: nov17Taipei })),
      deviceOp(h, 'task', taskRow('c-no-ts', 'p1', { status: 2 })),
    ]);

    // In default Asia/Taipei, c-edge falls on 2026-11-16.
    const taipei16 = await call(h, 'u-a', 'get_completed_tasks', { from: '2026-11-16', to: '2026-11-16' });
    expect(taipei16.isError, taipei16.text).toBe(false);
    expect(taipei16.json.map((t: any) => t.id)).toEqual(['c-edge']);

    // In UTC, c-edge falls on 2026-11-15.
    const utc15 = await call(h, 'u-a', 'get_completed_tasks', { from: '2026-11-15', to: '2026-11-15', timezone: 'UTC' });
    expect(utc15.json.map((t: any) => t.id)).toEqual(['c-edge']);

    // Open-ended bounds (from only / to only) and exclusion of missing completedAt.
    const since16 = await call(h, 'u-a', 'get_completed_tasks', { from: '2026-11-16' });
    expect(since16.json.map((t: any) => t.id)).toEqual(['c-new', 'c-edge']);
    const until16 = await call(h, 'u-a', 'get_completed_tasks', { to: '2026-11-16' });
    expect(until16.json.map((t: any) => t.id)).toEqual(['c-edge', 'c-old']);

    // Validation errors.
    expect((await call(h, 'u-a', 'get_completed_tasks', { from: '2026-11-17', to: '2026-11-16' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'get_completed_tasks', { from: 'not-a-date' })).isError).toBe(true);
    expect((await call(h, 'u-a', 'get_completed_tasks', { limit: 0 })).isError).toBe(true);

    // Default limit 50 and max clamp 200.
    const bulk = Array.from({ length: 205 }, (_, i) =>
      deviceOp(h, 'task', taskRow(`b${i}`, 'p1', { status: 2, completedAt: nov17Taipei + 1000 + i })),
    );
    for (let i = 0; i < bulk.length; i += 100) await h.devicePush('u-a', bulk.slice(i, i + 100));
    const def = await call(h, 'u-a', 'get_completed_tasks');
    expect(def.json).toHaveLength(50);
    expect(def.json[0].id).toBe('b204');
    const clamped = await call(h, 'u-a', 'get_completed_tasks', { limit: 999 });
    expect(clamped.json).toHaveLength(200);
    expect(clamped.json[0].id).toBe('b204');
  });
});

describe('S2 get_user_profile', () => {
  const FIXED_NOW = Date.UTC(2026, 10, 20, 16, 30, 0);

  it('returns name from member row, ids, clock, today and server default or explicit timezone', async () => {
    const h = createServerHarness({ getNow: () => FIXED_NOW });
    await seedBasic(h);
    await h.devicePush('u-a', [
      deviceOp(h, 'member', {
        id: 'm-a',
        name: 'Alice',
        initial: 'A',
        color: '#007AFF',
        createdAt: NOW_ISH,
        updatedAt: NOW_ISH,
      }),
    ]);

    const def = await call(h, 'u-a', 'get_user_profile');
    expect(def.isError, def.text).toBe(false);
    expect(def.json).toEqual({
      name: 'Alice',
      member_id: 'm-a',
      inbox_project_id: 'inbox-u-a',
      now: FIXED_NOW,
      today: '2026-11-21',
      timezone: 'Asia/Taipei',
    });

    // Respects configured services.defaultTimeZone when no timezone arg is passed.
    const baseCtx = h.toolContext('u-a');
    const customDefaultRes = await handleToolCall('get_user_profile', {}, {
      ...baseCtx,
      services: { ...baseCtx.services!, defaultTimeZone: 'America/Los_Angeles' },
    });
    expect(customDefaultRes.isError).toBeUndefined();
    expect(JSON.parse((customDefaultRes.content[0] as { text: string }).text)).toEqual({
      name: 'Alice',
      member_id: 'm-a',
      inbox_project_id: 'inbox-u-a',
      now: FIXED_NOW,
      today: '2026-11-20',
      timezone: 'America/Los_Angeles',
    });

    // Explicit timezone overrides the server default.
    const utc = await call(h, 'u-a', 'get_user_profile', { timezone: 'UTC' });
    expect(utc.isError, utc.text).toBe(false);
    expect(utc.json).toEqual({
      name: 'Alice',
      member_id: 'm-a',
      inbox_project_id: 'inbox-u-a',
      now: FIXED_NOW,
      today: '2026-11-20',
      timezone: 'UTC',
    });

    expect((await call(h, 'u-a', 'get_user_profile', { timezone: 'Bad/Zone' })).isError).toBe(true);
  });

  it('returns null name/member_id/inbox_project_id for an unsynced user', async () => {
    const h = createServerHarness({ getNow: () => FIXED_NOW });
    await seedUser(h, 'u-empty', null, false);
    const res = await call(h, 'u-empty', 'get_user_profile');
    expect(res.isError, res.text).toBe(false);
    expect(res.json).toEqual({
      name: null,
      member_id: null,
      inbox_project_id: null,
      now: FIXED_NOW,
      today: '2026-11-21',
      timezone: 'Asia/Taipei',
    });
  });
});

describe('S3 task output: assignee_id, owner_id, comment_count', () => {
  it('outputs assignee_id, owner_id (assignee -> live owner pm -> project.ownerId -> inbox me), and live comment_count', async () => {
    const h = createServerHarness();
    await seedShared(h, 'editor');
    await h.devicePush('u-a', [
      deviceOp(h, 'task', taskRow('t-inbox', 'inbox-u-a', { title: 'Inbox task' })),
      deviceOp(h, 'task', taskRow('t-assigned', 'p1', { title: 'Assigned to B', assigneeId: 'm-b', sortKey: 'b' })),
      deviceOp(h, 'comment', {
        id: 'cm1', taskId: 't1', authorId: 'm-a', body: 'first', createdAt: NOW_ISH, updatedAt: NOW_ISH,
      }),
      deviceOp(h, 'comment', {
        id: 'cm2', taskId: 't1', authorId: 'm-a', body: 'second', createdAt: NOW_ISH + 1, updatedAt: NOW_ISH + 1,
      }),
      deviceOp(h, 'comment', {
        id: 'cm-del', taskId: 't1', authorId: 'm-a', body: 'deleted', createdAt: NOW_ISH + 2, updatedAt: NOW_ISH + 2, deletedAt: NOW_ISH + 3,
      }),
      deviceOp(h, 'comment', {
        id: 'cm-other', taskId: 't-assigned', authorId: 'm-a', body: 'other task', createdAt: NOW_ISH, updatedAt: NOW_ISH,
      }),
    ]);

    // Unassigned shared task: owner_id is the list owner ('m-a') for both owner and editor; comment_count excludes deleted comments.
    const t1Owner = await call(h, 'u-a', 'get_task', { project_id: 'p1', task_id: 't1' });
    expect(t1Owner.json).toMatchObject({ assignee_id: null, owner_id: 'm-a', comment_count: 2 });
    const t1Editor = await call(h, 'u-b', 'get_task', { project_id: 'p1', task_id: 't1' });
    expect(t1Editor.json).toMatchObject({ assignee_id: null, owner_id: 'm-a', comment_count: 2 });

    // Assigned shared task: owner_id is the assignee ('m-b') for both owner and editor.
    const assignedA = await call(h, 'u-a', 'get_task', { project_id: 'p1', task_id: 't-assigned' });
    expect(assignedA.json).toMatchObject({ assignee_id: 'm-b', owner_id: 'm-b', comment_count: 1 });
    const assignedB = await call(h, 'u-b', 'get_task', { project_id: 'p1', task_id: 't-assigned' });
    expect(assignedB.json).toMatchObject({ assignee_id: 'm-b', owner_id: 'm-b', comment_count: 1 });

    // Inbox task: owner_id is snapshot.meMemberId even if project.ownerId were absent.
    const inboxTask = await call(h, 'u-a', 'get_task', { project_id: 'inbox-u-a', task_id: 't-inbox' });
    expect(inboxTask.json).toMatchObject({ assignee_id: null, owner_id: 'm-a', comment_count: 0 });

    // Summarized outputs (list_tasks) include the same three fields.
    const listed = await call(h, 'u-b', 'list_tasks', { project_id: 'p1' });
    const summaryT1 = listed.json.find((t: any) => t.id === 't1');
    const summaryAssigned = listed.json.find((t: any) => t.id === 't-assigned');
    expect(summaryT1).toMatchObject({ assignee_id: null, owner_id: 'm-a', comment_count: 2 });
    expect(summaryAssigned).toMatchObject({ assignee_id: 'm-b', owner_id: 'm-b', comment_count: 1 });
  });

  it('falls back owner_id from live owner projectMember to project.ownerId to meMemberId', () => {
    const rows: SnapshotRow[] = [
      { entity: 'project', scope: 'u:u-a', row: { id: 'p-pm', isInbox: false, ownerId: 'm-proj' }, clocks: {}, serverSeq: 0 },
      { entity: 'projectMember', scope: 'u:u-a', row: { projectId: 'p-pm', memberId: 'm-pm-owner', role: 'owner', createdAt: 1 }, clocks: {}, serverSeq: 0 },
      { entity: 'project', scope: 'u:u-a', row: { id: 'p-fallback', isInbox: false, ownerId: 'm-proj' }, clocks: {}, serverSeq: 0 },
      { entity: 'project', scope: 'u:u-a', row: { id: 'p-empty-owner', isInbox: false, ownerId: '' }, clocks: {}, serverSeq: 0 },
      { entity: 'project', scope: 'u:u-a', row: { id: 'p-inbox', isInbox: true, ownerId: 'm-other' }, clocks: {}, serverSeq: 0 },
    ];
    const snap: Snapshot = {
      userId: 'u-a',
      meMemberId: 'm-me',
      inboxProjectId: 'p-inbox',
      memberships: new Map(),
      rows: (e) => rows.filter((r) => r.entity === e),
      findRow: (e, id) => rows.find((r) => r.entity === e && String(r.row.id) === id),
      liveProjects: () => rows.filter((r) => r.entity === 'project'),
      liveTasks: () => [],
      canWrite: () => true,
    };
    const mkTask = (projectId: string, assigneeId?: string): SnapshotRow => ({
      entity: 'task',
      scope: 'u:u-a',
      row: { id: `t-${projectId}`, projectId, title: 'x', ...(assigneeId !== undefined && { assigneeId }) },
      clocks: {},
      serverSeq: 0,
    });
    expect(formatTask(snap, mkTask('p-pm', 'm-assignee')).owner_id).toBe('m-assignee');
    expect(formatTask(snap, mkTask('p-pm')).owner_id).toBe('m-pm-owner');
    expect(formatTask(snap, mkTask('p-fallback')).owner_id).toBe('m-proj');
    expect(formatTask(snap, mkTask('p-empty-owner')).owner_id).toBe('m-me');
    expect(formatTask(snap, mkTask('p-inbox')).owner_id).toBe('m-me');
  });
});
