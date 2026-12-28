import { describe, expect, it } from 'vitest';
import { ensureScopeSchema } from '../src/scope/schema';
import { ENTITY_FIELDS, ENTITY_NAMES, NON_SYNCED_FIELDS } from '../src/sync/entities';
import { createTestDoState } from './sqliteD1';

/**
 * Tables as first deployed (da4b9da). Never edit: live Durable Objects started from these, and
 * CREATE TABLE IF NOT EXISTS does not add a later column to them, only an ALTER TABLE does.
 */
const FIRST_DEPLOYED: Record<string, string> = {
  member: 'id, name, initial, color, createdAt, updatedAt, deletedAt, clocks, serverSeq, purgedAt',
  folder: 'id, name, sortKey, createdAt, updatedAt, deletedAt, clocks, serverSeq, purgedAt',
  project: 'id, name, color, icon, folderId, viewMode, kind, isInbox, ownerId, sortKey, showInSmart, notifyMode, archivedAt, createdAt, updatedAt, deletedAt, clocks, serverSeq, purgedAt',
  projectMember: 'projectId, memberId, role, createdAt, updatedAt, deletedAt, clocks, serverSeq, purgedAt',
  projectInvite: 'id, projectId, email, role, status, createdAt, updatedAt, deletedAt, clocks, serverSeq, purgedAt',
  task: 'id, projectId, title, content, priority, status, startDay, startMinute, endDay, endMinute, timeZone, reminders, repeatRule, tags, assigneeId, sortKey, completedAt, sourceRaw, importNote, createdAt, updatedAt, deletedAt, clocks, serverSeq, purgedAt',
  checklistItem: 'id, taskId, projectId, title, status, sortKey, createdAt, updatedAt, deletedAt, clocks, serverSeq, purgedAt',
  tag: 'name, label, color, sortKey, createdAt, updatedAt, deletedAt, clocks, serverSeq, purgedAt',
  attachment: 'id, taskId, projectId, fileName, size, mimeType, createdAt, updatedAt, deletedAt, clocks, serverSeq, purgedAt',
  comment: 'id, taskId, projectId, authorId, body, createdAt, updatedAt, deletedAt, clocks, serverSeq, purgedAt',
};
const BOOKKEEPING = ['clocks', 'serverSeq', 'purgedAt'];

describe('Scope DO tables hold every synced field', () => {
  it.each(['new', 'already deployed'])('%s Durable Object', (kind) => {
    const { sqlite, ctx } = createTestDoState();
    if (kind === 'already deployed') {
      for (const [table, columns] of Object.entries(FIRST_DEPLOYED)) sqlite.exec(`CREATE TABLE ${table} (${columns})`);
    }
    ensureScopeSchema(ctx.storage.sql);
    for (const entity of ENTITY_NAMES) {
      const columns = sqlite.prepare(`PRAGMA table_info(${entity})`).all().map((c) => String(c.name));
      const stored = Object.keys(ENTITY_FIELDS[entity]).filter((f) => !NON_SYNCED_FIELDS[entity]?.has(f));
      const missing = [...stored, ...BOOKKEEPING].filter((f) => !columns.includes(f));
      expect(missing, `${entity} needs an ALTER TABLE in src/scope/schema.ts`).toEqual([]);
    }
  });
});
