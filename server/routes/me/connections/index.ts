import { defineHandler } from 'void';
import { listConnections } from '../../../src/auth/connections';
import { requireUser } from '../../../src/auth/middleware';
import { productionAppDeps } from '../../../src/deps';

export const GET = defineHandler(async (c) => {
  const userId = await requireUser(c);
  if (userId instanceof Response) return userId;

  const deps = productionAppDeps(c.env);
  const connections = await listConnections(deps.db, {
    userId,
    now: deps.getNow(),
  });
  return c.json(connections, 200);
});
