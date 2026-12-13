// spec/fixtures/sync-ops.json, written by the App (DAYDO_WRITE_FIXTURE=1 swift test). Its UUIDv7 ids
// change on every regeneration, so tests look the fixture rows up by role instead of hardcoding ids.
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { uuidv5 } from '../../src/domain/uuid';

const fixturePath = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../spec/fixtures/sync-ops.json');
export const FIXTURE_TEXT = readFileSync(fixturePath, 'utf8');
export const FIXTURE = JSON.parse(FIXTURE_TEXT) as { ops: Array<Record<string, any>> };
export const FIX_NOW = 1794715200000; // 2026-11-15 12:00 Asia/Taipei, the App's clock when it wrote the fixture

function firstId(entity: string, match: (row: Record<string, any>) => boolean): string {
  const op = FIXTURE.ops.find((o) => o.entity === entity && match(o.row));
  if (!op) throw new Error(`fixture has no ${entity} for this role`);
  return op.entityId;
}

// Roles come from generateSyncOpsFixture in SyncFoundationTests.swift.
export const FIX_MEMBER_ID = firstId('member', () => true);
export const FIX_PROJECT_ID = firstId('project', (r) => r.name === '旅行計畫');
export const FIX_TASK_ID = firstId('task', (r) => r.title === '每週讀書會');
export const FIX_ITEM_ID = firstId('checklistItem', (r) => r.taskId === FIX_TASK_ID);
// The completed 2026-11-15 19:00 occurrence and its checklist copy, as the App derives them.
export const FIX_COPY_ID = await uuidv5(`${FIX_TASK_ID}|2026-11-15|1140`);
export const FIX_ITEM_COPY_ID = await uuidv5(`${FIX_COPY_ID}|${FIX_ITEM_ID}`);

/** The fixture op that writes `entityId`, the n-th one when it is written several times. */
export function fixtureOp(entityId: string, nth = 0): Record<string, any> {
  const op = FIXTURE.ops.filter((o) => o.entityId === entityId)[nth];
  if (!op) throw new Error(`fixture has no op #${nth} for ${entityId}`);
  return op;
}
