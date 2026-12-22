import { device, oauthClient, oauthCode, oauthPending, oauthRefresh, session } from '@schema';
import { and, eq, gt, isNull, sql } from 'void/db';
import { systemNow } from '../clock';
import type { DatabaseClient } from './session';

export interface ConnectionInfo {
  id: string;
  kind: 'device' | 'mcp';
  name: string | null;
  lastUsedAt: number;
}

export async function listConnections(
  database: DatabaseClient,
  params: { userId: string; now?: number },
): Promise<ConnectionInfo[]> {
  const now = params.now ?? systemNow();
  const [deviceRows, mcpRows] = await database.batch([
    database
      .select({
        id: session.deviceId,
        name: device.name,
        lastUsedAt: sql<number>`max(${session.createdAt})`,
      })
      .from(session)
      .leftJoin(device, and(eq(device.id, session.deviceId), eq(device.userId, session.userId)))
      .where(
        and(eq(session.userId, params.userId), isNull(session.revokedAt), gt(session.expiresAt, now)),
      )
      .groupBy(session.deviceId, device.name),
    database
      .select({
        id: oauthRefresh.clientId,
        name: oauthClient.clientName,
        lastUsedAt: sql<number>`max(${oauthRefresh.createdAt})`,
      })
      .from(oauthRefresh)
      .leftJoin(oauthClient, eq(oauthClient.clientId, oauthRefresh.clientId))
      .where(
        and(
          eq(oauthRefresh.userId, params.userId),
          isNull(oauthRefresh.revokedAt),
          gt(oauthRefresh.expiresAt, now),
        ),
      )
      .groupBy(oauthRefresh.clientId, oauthClient.clientName),
  ]);

  const connections: ConnectionInfo[] = [
    ...deviceRows.map((row) => ({
      id: row.id,
      kind: 'device' as const,
      name: row.name ?? null,
      lastUsedAt: Number(row.lastUsedAt),
    })),
    ...mcpRows.map((row) => ({
      id: row.id,
      kind: 'mcp' as const,
      name: row.name ?? null,
      lastUsedAt: Number(row.lastUsedAt),
    })),
  ];

  connections.sort(
    (a, b) => b.lastUsedAt - a.lastUsedAt || a.kind.localeCompare(b.kind) || a.id.localeCompare(b.id),
  );
  return connections;
}

export async function revokeConnection(
  database: DatabaseClient,
  params: { userId: string; id: string; now?: number },
): Promise<void> {
  const now = params.now ?? systemNow();
  await database.batch([
    database
      .update(session)
      .set({ revokedAt: now })
      .where(
        and(
          eq(session.userId, params.userId),
          eq(session.deviceId, params.id),
          isNull(session.revokedAt),
        ),
      ),
    database
      .update(oauthRefresh)
      .set({ revokedAt: now })
      .where(
        and(
          eq(oauthRefresh.userId, params.userId),
          eq(oauthRefresh.clientId, params.id),
          isNull(oauthRefresh.revokedAt),
        ),
      ),
    database
      .update(oauthCode)
      .set({ usedAt: now })
      .where(
        and(
          eq(oauthCode.userId, params.userId),
          eq(oauthCode.clientId, params.id),
          isNull(oauthCode.usedAt),
        ),
      ),
    // A consent page left open must not reconnect the client after the revoke.
    database
      .update(oauthPending)
      .set({ consumedAt: now })
      .where(
        and(
          eq(oauthPending.userId, params.userId),
          eq(oauthPending.clientId, params.id),
          isNull(oauthPending.consumedAt),
        ),
      ),
  ]);
}
