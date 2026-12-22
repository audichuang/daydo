import { defineHandler } from 'void';
import { revokeConnection } from '../../../src/auth/connections';
import { requireUser } from '../../../src/auth/middleware';
import { productionAppDeps } from '../../../src/deps';

export const DELETE = defineHandler(async (c) => {
  const userId = await requireUser(c);
  if (userId instanceof Response) return userId;

  const id = c.req.param('id') ?? '';
  const deps = productionAppDeps(c.env);
  await revokeConnection(deps.db, {
    userId,
    id,
    now: deps.getNow(),
  });
  return new Response(null, { status: 204 });
});
