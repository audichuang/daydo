import { defineMiddleware, type CloudContext } from 'void';
import { env } from 'void/env';
import { productionAppDeps } from '../deps';
import { verifyAccessToken } from './crypto';
import { isSessionChainLive } from './session';

declare module 'void' {
  interface CloudContextVariables {
    userId: string;
  }
}

export async function requireUser(
  c: CloudContext,
  options?: { now?: number },
): Promise<string | Response> {
  const header = c.req.header('Authorization');
  if (!header) {
    return c.json({ error: 'Unauthorized' }, 401);
  }
  const match = /^Bearer\s+(\S+)$/i.exec(header.trim());
  if (!match) {
    return c.json({ error: 'Unauthorized' }, 401);
  }
  let verified: { userId: string; sid: string | null };
  try {
    verified = await verifyAccessToken(match[1], env.JWT_SECRET);
  } catch {
    return c.json({ error: 'Unauthorized' }, 401);
  }
  if (verified.sid !== null) {
    const deps = productionAppDeps(c.env);
    const live = await isSessionChainLive(deps.db, {
      userId: verified.userId,
      chainId: verified.sid,
      now: options?.now ?? deps.getNow(),
    });
    if (!live) {
      return c.json({ error: 'Unauthorized' }, 401);
    }
  }
  c.set('userId', verified.userId);
  return verified.userId;
}

export const requireUserMiddleware = defineMiddleware(async (c, next) => {
  const result = await requireUser(c);
  if (result instanceof Response) return result;
  await next();
});
