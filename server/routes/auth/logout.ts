import { defineHandler } from 'void';
import { revokeSessionByRefreshToken } from '../../src/auth/session';
import { productionAppDeps } from '../../src/deps';
import { nonEmptyString, readJsonObject } from '../../src/http';

export const POST = defineHandler(async (c) => {
  const body = await readJsonObject(c);
  if (!body) {
    return c.json({ error: 'Invalid JSON body' }, 400);
  }
  const refreshToken = nonEmptyString(body.refreshToken);
  if (!refreshToken) {
    return c.json({ error: 'refreshToken is required' }, 400);
  }

  const deps = productionAppDeps(c.env);
  await revokeSessionByRefreshToken(deps.db, {
    refreshToken,
    now: deps.getNow(),
  });
  return new Response(null, { status: 204 });
});
