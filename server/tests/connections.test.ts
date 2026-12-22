import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from 'jose';
import type { CloudContext } from 'void';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import * as schema from '../db/schema';
import { listConnections, revokeConnection } from '../src/auth/connections';
import { sha256Hex, verifyAccessToken } from '../src/auth/crypto';
import { startEmailCode } from '../src/auth/email';
import {
  createSessionForIdentity,
  revokeSessionByRefreshToken,
  rotateRefreshToken,
  sanitizeDeviceName,
  type DatabaseClient,
  type SignupsMode,
} from '../src/auth/session';
import { systemNow } from '../src/clock';
import { authenticateMcp } from '../src/mcp/auth';
import { createAuthorizationCode } from '../src/oauth/codes';
import { REFRESH_TTL_MS as MCP_REFRESH_TTL_MS, issueRefreshToken } from '../src/oauth/refresh';
import { handleToken } from '../src/oauth/token';
import { signMcpAccessToken, verifyMcpAccessToken } from '../src/oauth/tokens';
import { createServerHarness, type ServerHarness } from './helpers/serverHarness';

const SECRET = 'connections-test-jwt-secret-at-least-32-bytes';
const MCP_ORIGIN = 'https://mcp.daydoapp.com';
const APPLE_AUD = 'com.audichuang.daydo';
const GOOGLE_AUD = 'google-ios-client-id';

const testEnv: {
  JWT_SECRET: string;
  APPLE_AUDIENCE: string;
  APPLE_JWKS_URL: string;
  GOOGLE_AUDIENCE: string;
  GOOGLE_JWKS_URL: string;
  SIGNUPS: SignupsMode;
} = {
  JWT_SECRET: SECRET,
  APPLE_AUDIENCE: APPLE_AUD,
  APPLE_JWKS_URL: 'https://appleid.apple.com/auth/keys',
  GOOGLE_AUDIENCE: GOOGLE_AUD,
  GOOGLE_JWKS_URL: 'https://www.googleapis.com/oauth2/v3/certs',
  SIGNUPS: 'open',
};

let activeHarness: ServerHarness | null = null;

vi.mock('void', () => ({
  defineHandler: (handler: unknown) => handler,
  defineMiddleware: (mw: unknown) => mw,
}));

vi.mock('void/env', () => ({
  env: testEnv,
}));

vi.mock('../src/deps', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../src/deps')>();
  return {
    ...actual,
    productionAppDeps: () => {
      if (!activeHarness) throw new Error('activeHarness not initialized');
      return activeHarness.world.deps;
    },
  };
});

const appleKeys = await (async () => {
  const { publicKey, privateKey } = await generateKeyPair('RS256');
  const jwk = await exportJWK(publicKey);
  jwk.kid = 'apple-k1';
  jwk.alg = 'RS256';
  jwk.use = 'sig';
  return { privateKey, jwks: createLocalJWKSet({ keys: [jwk] }) };
})();

const googleKeys = await (async () => {
  const { publicKey, privateKey } = await generateKeyPair('ES256');
  const jwk = await exportJWK(publicKey);
  jwk.kid = 'google-k1';
  jwk.alg = 'ES256';
  jwk.use = 'sig';
  return { privateKey, jwks: createLocalJWKSet({ keys: [jwk] }) };
})();

vi.mock('../src/auth/providers', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../src/auth/providers')>();
  return {
    ...actual,
    verifyAppleToken: (params: Parameters<typeof actual.verifyAppleToken>[0]) =>
      actual.verifyAppleToken({ ...params, keySource: appleKeys.jwks }),
    verifyGoogleToken: (params: Parameters<typeof actual.verifyGoogleToken>[0]) =>
      actual.verifyGoogleToken({ ...params, keySource: googleKeys.jwks }),
  };
});

const { GET: getConnectionsRoute } = await import('../routes/me/connections/index');
const { DELETE: deleteConnectionRoute } = await import('../routes/me/connections/[id]');
const { POST: postLogoutRoute } = await import('../routes/auth/logout');
const { POST: postAppleRoute } = await import('../routes/auth/apple');
const { POST: postGoogleRoute } = await import('../routes/auth/google');
const { POST: postEmailVerifyRoute } = await import('../routes/auth/email/verify');
const { POST: postRefreshRoute } = await import('../routes/auth/refresh');
const { POST: postLinkRoute } = await import('../routes/auth/link');
const { GET: getIdentitiesRoute } = await import('../routes/me/identities');
const { POST: postMcpRoute } = await import('../routes/index');

type RouteFn = (c: CloudContext) => Promise<Response>;
const getConnections = getConnectionsRoute as unknown as RouteFn;
const deleteConnection = deleteConnectionRoute as unknown as RouteFn;
const postLogout = postLogoutRoute as unknown as RouteFn;
const postApple = postAppleRoute as unknown as RouteFn;
const postGoogle = postGoogleRoute as unknown as RouteFn;
const postEmailVerify = postEmailVerifyRoute as unknown as RouteFn;
const postRefresh = postRefreshRoute as unknown as RouteFn;
const postLink = postLinkRoute as unknown as RouteFn;
const getIdentities = getIdentitiesRoute as unknown as RouteFn;
const postMcp = postMcpRoute as unknown as RouteFn;

function makeContext(opts: {
  method?: string;
  url?: string;
  authorization?: string;
  jsonBody?: unknown;
  rawBody?: string;
  params?: Record<string, string>;
}): CloudContext {
  const method = opts.method ?? 'GET';
  const url = opts.url ?? 'https://api.daydoapp.com/';
  const headers = new Headers();
  if (opts.authorization !== undefined) {
    headers.set('Authorization', opts.authorization);
  }
  let body: string | undefined;
  if (opts.rawBody !== undefined) {
    body = opts.rawBody;
    headers.set('Content-Type', 'application/json');
  } else if (opts.jsonBody !== undefined) {
    body = JSON.stringify(opts.jsonBody);
    headers.set('Content-Type', 'application/json');
  }
  const raw = new Request(url, { method, headers, body: method === 'GET' || method === 'DELETE' ? undefined : body });
  const vars = new Map<string, unknown>();
  return {
    env: { DB: activeHarness?.world.d1 },
    req: {
      raw,
      url: raw.url,
      header: (name?: string) => (name ? raw.headers.get(name) ?? undefined : undefined),
      param: (name: string) => opts.params?.[name],
      json: async () => {
        if (opts.rawBody !== undefined) return JSON.parse(opts.rawBody);
        return opts.jsonBody;
      },
    },
    set: (k: string, v: unknown) => {
      vars.set(k, v);
    },
    get: (k: string) => vars.get(k),
    json: (data: unknown, status = 200) =>
      new Response(JSON.stringify(data), {
        status,
        headers: { 'Content-Type': 'application/json' },
      }),
  } as unknown as CloudContext;
}

async function signAppleIdToken(sub: string, nonce: string, email = `${sub}@example.com`) {
  return new SignJWT({ nonce: await sha256Hex(nonce), email })
    .setProtectedHeader({ alg: 'RS256', kid: 'apple-k1' })
    .setIssuer('https://appleid.apple.com')
    .setAudience(APPLE_AUD)
    .setSubject(sub)
    .setIssuedAt()
    .setExpirationTime('10m')
    .sign(appleKeys.privateKey);
}

async function signGoogleIdToken(sub: string, email = `${sub}@gmail.com`) {
  return new SignJWT({ email })
    .setProtectedHeader({ alg: 'ES256', kid: 'google-k1' })
    .setIssuer('https://accounts.google.com')
    .setAudience(GOOGLE_AUD)
    .setSubject(sub)
    .setIssuedAt()
    .setExpirationTime('10m')
    .sign(googleKeys.privateKey);
}

async function signLegacyAppToken(userId: string) {
  return new SignJWT({})
    .setProtectedHeader({ alg: 'HS256' })
    .setSubject(userId)
    .setIssuedAt()
    .setExpirationTime('1h')
    .sign(new TextEncoder().encode(SECRET));
}

async function createOpenUser(
  h: ServerHarness,
  params: {
    provider?: 'apple' | 'google' | 'email';
    sub: string;
    email?: string | null;
    deviceId: string;
    deviceName?: unknown;
    now: number;
  },
) {
  const res = await createSessionForIdentity(h.db as unknown as DatabaseClient, {
    provider: params.provider ?? 'apple',
    sub: params.sub,
    email: params.email ?? `${params.sub}@example.com`,
    deviceId: params.deviceId,
    deviceName: params.deviceName,
    jwtSecret: SECRET,
    signups: 'open',
    now: params.now,
    getScopeStub: h.getScopeStub,
  });
  expect(res.ok).toBe(true);
  if (!res.ok) throw new Error(res.error);
  return res.session;
}

async function seedMcpClientAndRefresh(
  h: ServerHarness,
  params: {
    userId: string;
    clientId: string;
    clientName: string;
    familyId: string;
    now: number;
    revokedAt?: number | null;
    expiresAt?: number;
  },
) {
  await h.db
    .insert(schema.oauthClient)
    .values({
      clientId: params.clientId,
      clientName: params.clientName,
      redirectUris: JSON.stringify(['https://example.com/cb']),
      ipHash: 'ip-hash',
      createdAt: params.now,
    })
    .onConflictDoNothing();
  const refreshToken = await issueRefreshToken(h.db as unknown as DatabaseClient, {
    familyId: params.familyId,
    userId: params.userId,
    clientId: params.clientId,
    scope: 'mcp',
    resource: MCP_ORIGIN,
    now: params.now,
  });
  if (params.revokedAt !== undefined || params.expiresAt !== undefined) {
    const hash = await sha256Hex(refreshToken);
    if (params.revokedAt !== undefined) {
      h.world.sqlite
        .prepare('UPDATE oauthRefresh SET revokedAt = ? WHERE refreshHash = ?')
        .run(params.revokedAt, hash);
    }
    if (params.expiresAt !== undefined) {
      h.world.sqlite
        .prepare('UPDATE oauthRefresh SET expiresAt = ? WHERE refreshHash = ?')
        .run(params.expiresAt, hash);
    }
  }
  const accessToken = await signMcpAccessToken(SECRET, {
    origin: MCP_ORIGIN,
    userId: params.userId,
    scope: 'mcp',
    clientId: params.clientId,
    sid: params.familyId,
  });
  return { refreshToken, accessToken };
}

let now = systemNow();

beforeEach(() => {
  now = systemNow();
  testEnv.SIGNUPS = 'open';
  activeHarness = createServerHarness({ getNow: () => now });
});

describe('GET /me/connections — grouping, ordering, and liveness', () => {
  it('groups by deviceId and clientId, returns max createdAt of live rows newest-first, and excludes revoked/expired rows', async () => {
    const h = activeHarness!;
    const db = h.db as unknown as DatabaseClient;

    // User A: dev-1 has two live sessions (created at t0 and t0+3000) -> one entry with lastUsedAt = t0+3000.
    const aDev1First = await createOpenUser(h, {
      sub: 'alice',
      deviceId: 'dev-1',
      deviceName: 'Alice iPhone',
      now: now - 10_000,
    });
    await createOpenUser(h, {
      sub: 'alice',
      deviceId: 'dev-1',
      now: now - 7_000,
    });
    // dev-2 has no deviceName -> name is null.
    await createOpenUser(h, {
      sub: 'alice',
      deviceId: 'dev-2',
      now: now - 5_000,
    });
    // dev-revoked only has a revoked session -> excluded.
    const aDevRevoked = await createOpenUser(h, {
      sub: 'alice',
      deviceId: 'dev-revoked',
      deviceName: 'Lost iPad',
      now: now - 1_000,
    });
    await revokeSessionByRefreshToken(db, { refreshToken: aDevRevoked.refreshToken, now: now - 500 });

    // dev-expired only has an expired session (expiresAt === now is expired) -> excluded.
    await createOpenUser(h, {
      sub: 'alice',
      deviceId: 'dev-expired',
      deviceName: 'Old Mac',
      now: now - 2_000,
    });
    h.world.sqlite
      .prepare('UPDATE session SET expiresAt = ? WHERE deviceId = ?')
      .run(now, 'dev-expired');

    // MCP client-a has two live refresh families (t-6000 and t-2000) and one revoked newer row (t-100)
    // -> one entry with lastUsedAt = t-2000 (revoked row ignored).
    await seedMcpClientAndRefresh(h, {
      userId: aDev1First.user.id,
      clientId: 'mcp-claude',
      clientName: 'Claude',
      familyId: 'fam-c1',
      now: now - 6_000,
    });
    await seedMcpClientAndRefresh(h, {
      userId: aDev1First.user.id,
      clientId: 'mcp-claude',
      clientName: 'Claude',
      familyId: 'fam-c2',
      now: now - 2_000,
    });
    await seedMcpClientAndRefresh(h, {
      userId: aDev1First.user.id,
      clientId: 'mcp-claude',
      clientName: 'Claude',
      familyId: 'fam-c3',
      now: now - 100,
      revokedAt: now - 50,
    });
    // MCP client-expired only has expired refresh -> excluded.
    await seedMcpClientAndRefresh(h, {
      userId: aDev1First.user.id,
      clientId: 'mcp-expired',
      clientName: 'Expired Bot',
      familyId: 'fam-exp',
      now: now - 3_000,
      expiresAt: now,
    });

    // User B has a device and MCP client -> must not leak into Alice's list.
    const bob = await createOpenUser(h, {
      sub: 'bob',
      deviceId: 'dev-bob',
      deviceName: 'Bob Phone',
      now: now - 500,
    });
    await seedMcpClientAndRefresh(h, {
      userId: bob.user.id,
      clientId: 'mcp-bob',
      clientName: 'Bob Codex',
      familyId: 'fam-bob',
      now: now - 400,
    });

    const res = await getConnections(
      makeContext({ authorization: `Bearer ${aDev1First.accessToken}` }),
    );
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual([
      { id: 'mcp-claude', kind: 'mcp', name: 'Claude', lastUsedAt: now - 2_000 },
      { id: 'dev-2', kind: 'device', name: null, lastUsedAt: now - 5_000 },
      { id: 'dev-1', kind: 'device', name: 'Alice iPhone', lastUsedAt: now - 7_000 },
    ]);

    // Advancing clock past MCP_REFRESH_TTL_MS causes MCP connection to drop out of live list.
    const laterList = await listConnections(db, {
      userId: aDev1First.user.id,
      now: now + MCP_REFRESH_TTL_MS,
    });
    expect(laterList.map((c) => c.id)).toEqual(['dev-2', 'dev-1']);
  });
});

describe('DELETE /me/connections/:id — immediate cut-off, isolation, oauthCode invalidation', () => {
  it('revoking another user id does nothing, runs in one batch, and is idempotent 204', async () => {
    const h = activeHarness!;
    const alice = await createOpenUser(h, { sub: 'alice', deviceId: 'dev-a', deviceName: 'A', now });
    const bob = await createOpenUser(h, { sub: 'bob', deviceId: 'dev-b', deviceName: 'B', now });
    const bobMcp = await seedMcpClientAndRefresh(h, {
      userId: bob.user.id,
      clientId: 'mcp-b',
      clientName: 'Bob MCP',
      familyId: 'fam-b',
      now,
    });

    h.world.trace.reset();
    const res1 = await deleteConnection(
      makeContext({
        method: 'DELETE',
        authorization: `Bearer ${alice.accessToken}`,
        params: { id: 'dev-b' },
      }),
    );
    expect(res1.status).toBe(204);
    // Single batch for revoke (after requireUser's single direct liveness check).
    expect(h.world.trace.batches).toEqual([4]);

    const res2 = await deleteConnection(
      makeContext({
        method: 'DELETE',
        authorization: `Bearer ${alice.accessToken}`,
        params: { id: 'mcp-b' },
      }),
    );
    expect(res2.status).toBe(204);

    // Unknown id is also 204.
    const res3 = await deleteConnection(
      makeContext({
        method: 'DELETE',
        authorization: `Bearer ${alice.accessToken}`,
        params: { id: 'does-not-exist' },
      }),
    );
    expect(res3.status).toBe(204);

    // Bob's device token and MCP token still work.
    const bobCheck = await getIdentities(makeContext({ authorization: `Bearer ${bob.accessToken}` }));
    expect(bobCheck.status).toBe(200);
    const bobMcpCheck = await authenticateMcp(
      new Request(`${MCP_ORIGIN}/`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${bobMcp.accessToken}` },
      }),
      { database: h.db as unknown as DatabaseClient, secret: SECRET, now },
    );
    expect(bobMcpCheck).toEqual({ userId: bob.user.id, clientId: 'mcp-b' });
  });

  it('revoked device access token is rejected at once by a real route and refresh fails; revoking current device is allowed', async () => {
    const h = activeHarness!;
    const db = h.db as unknown as DatabaseClient;
    const phone = await createOpenUser(h, { sub: 'alice', deviceId: 'dev-phone', deviceName: 'Phone', now });
    const mac = await createOpenUser(h, { sub: 'alice', deviceId: 'dev-mac', deviceName: 'Mac', now: now + 100 });

    // Before revoke: phone access token works on real routes.
    expect((await getIdentities(makeContext({ authorization: `Bearer ${phone.accessToken}` }))).status).toBe(200);

    // Mac revokes phone.
    const revokePhone = await deleteConnection(
      makeContext({
        method: 'DELETE',
        authorization: `Bearer ${mac.accessToken}`,
        params: { id: 'dev-phone' },
      }),
    );
    expect(revokePhone.status).toBe(204);

    // Phone's access token is immediately 401 on a real route, and its refresh returns 401.
    expect((await getIdentities(makeContext({ authorization: `Bearer ${phone.accessToken}` }))).status).toBe(401);
    const refreshAfterRevoke = await postRefresh(
      makeContext({ method: 'POST', jsonBody: { refreshToken: phone.refreshToken } }),
    );
    expect(refreshAfterRevoke.status).toBe(401);

    // Mac still works, and can revoke itself (204) -> immediate 401 afterwards.
    const revokeSelf = await deleteConnection(
      makeContext({
        method: 'DELETE',
        authorization: `Bearer ${mac.accessToken}`,
        params: { id: 'dev-mac' },
      }),
    );
    expect(revokeSelf.status).toBe(204);
    expect((await getConnections(makeContext({ authorization: `Bearer ${mac.accessToken}` }))).status).toBe(401);

    // Direct call idempotency check.
    await revokeConnection(db, { userId: mac.user.id, id: 'dev-mac', now: now + 500 });
  });

  it('revoked MCP client access token gets 401 at once, pending oauthCode cannot be exchanged, and MCP auth uses one D1 query', async () => {
    const h = activeHarness!;
    const db = h.db as unknown as DatabaseClient;
    const alice = await createOpenUser(h, { sub: 'alice', deviceId: 'dev-1', now });
    const mcp = await seedMcpClientAndRefresh(h, {
      userId: alice.user.id,
      clientId: 'mcp-tool',
      clientName: 'ChatGPT',
      familyId: 'fam-1',
      now,
    });
    // A consent page still open for the same client, and one for another client that must survive.
    await db.insert(schema.oauthPending).values(
      ['mcp-tool', 'mcp-other'].map((clientId) => ({
        id: `pending-${clientId}`,
        clientId,
        redirectUri: 'https://example.com/cb',
        codeChallenge: 'c',
        scope: 'mcp',
        bindHash: 'b',
        provider: 'google',
        nonce: 'n',
        userId: alice.user.id,
        consentTokenHash: 't',
        createdAt: now,
        expiresAt: now + 600_000,
      })),
    );
    // Also create a fresh unused authorization code for the same client (approved seconds before revoke).
    const verifier = 'verifier-for-revoke-code-check-0123456789abcdef';
    const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier));
    const challenge = Buffer.from(digest).toString('base64url');
    const code = await createAuthorizationCode(db, {
      clientId: 'mcp-tool',
      redirectUri: 'https://example.com/cb',
      codeChallenge: challenge,
      scope: 'mcp',
      resource: MCP_ORIGIN,
      userId: alice.user.id,
      now,
    });

    // Before revoke: authenticateMcp succeeds in exactly ONE D1 query (no batch, 1 direct query).
    h.world.trace.reset();
    const okPrincipal = await authenticateMcp(
      new Request(`${MCP_ORIGIN}/`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${mcp.accessToken}` },
      }),
      { database: db, secret: SECRET, now },
    );
    expect(okPrincipal).toEqual({ userId: alice.user.id, clientId: 'mcp-tool' });
    expect(h.world.trace.direct).toBe(1);
    expect(h.world.trace.batches).toEqual([]);

    // Revoke MCP client via real route.
    const del = await deleteConnection(
      makeContext({
        method: 'DELETE',
        authorization: `Bearer ${alice.accessToken}`,
        params: { id: 'mcp-tool' },
      }),
    );
    expect(del.status).toBe(204);

    // MCP access token gets 401 at once on POST / (real MCP route) and authenticateMcp.
    const mcpRes = await postMcp(
      makeContext({
        method: 'POST',
        url: `${MCP_ORIGIN}/`,
        authorization: `Bearer ${mcp.accessToken}`,
        jsonBody: { jsonrpc: '2.0', id: 1, method: 'ping' },
      }),
    );
    expect(mcpRes.status).toBe(401);
    expect(mcpRes.headers.get('WWW-Authenticate')).toContain('error="invalid_token"');

    // MCP refresh token also fails.
    const refreshRes = await handleToken(
      new Request(`${MCP_ORIGIN}/token`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({
          grant_type: 'refresh_token',
          refresh_token: mcp.refreshToken,
          client_id: 'mcp-tool',
        }),
      }),
      { database: db, secret: SECRET, now: now + 1_000 },
    );
    expect(refreshRes.status).toBe(400);

    // Unused oauthCode approved just before revoke cannot be exchanged either.
    const codeRes = await handleToken(
      new Request(`${MCP_ORIGIN}/token`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({
          grant_type: 'authorization_code',
          code,
          code_verifier: verifier,
          redirect_uri: 'https://example.com/cb',
          client_id: 'mcp-tool',
        }),
      }),
      { database: db, secret: SECRET, now: now + 1_000 },
    );
    expect(codeRes.status).toBe(400);

    const pendings = await db.select().from(schema.oauthPending);
    expect(pendings.filter((row) => row.consumedAt === null).map((row) => row.clientId)).toEqual(['mcp-other']);
  });

  it('legacy tokens without sid keep working for both App routes and MCP until expiry', async () => {
    const h = activeHarness!;
    const db = h.db as unknown as DatabaseClient;
    const alice = await createOpenUser(h, { sub: 'alice', deviceId: 'dev-1', now });

    // Revoke Alice's device so no live session rows exist at all.
    await revokeConnection(db, { userId: alice.user.id, id: 'dev-1', now });

    // Legacy App token (no sid) still passes requireUser.
    const legacyApp = await signLegacyAppToken(alice.user.id);
    expect(await verifyAccessToken(legacyApp, SECRET)).toEqual({ userId: alice.user.id, sid: null });
    const appRes = await getIdentities(makeContext({ authorization: `Bearer ${legacyApp}` }));
    expect(appRes.status).toBe(200);

    // Legacy MCP token (no sid) still passes authenticateMcp as long as user exists.
    const mcpKeyBits = await crypto.subtle.deriveBits(
      {
        name: 'HKDF',
        hash: 'SHA-256',
        salt: new TextEncoder().encode('daydo-mcp'),
        info: new TextEncoder().encode('mcp-access-v1'),
      },
      await crypto.subtle.importKey('raw', new TextEncoder().encode(SECRET), 'HKDF', false, ['deriveBits']),
      256,
    );
    const legacyMcp = await new SignJWT({ scope: 'mcp', client_id: 'mcp-legacy' })
      .setProtectedHeader({ alg: 'HS256', typ: 'at+jwt' })
      .setIssuer(MCP_ORIGIN)
      .setAudience(MCP_ORIGIN)
      .setSubject(alice.user.id)
      .setIssuedAt()
      .setExpirationTime('1h')
      .sign(new Uint8Array(mcpKeyBits));
    expect(await verifyMcpAccessToken(legacyMcp, SECRET, MCP_ORIGIN)).toEqual({
      userId: alice.user.id,
      clientId: 'mcp-legacy',
      scope: 'mcp',
      sid: null,
    });
    const mcpOut = await authenticateMcp(
      new Request(`${MCP_ORIGIN}/`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${legacyMcp}` },
      }),
      { database: db, secret: SECRET, now },
    );
    expect(mcpOut).toEqual({ userId: alice.user.id, clientId: 'mcp-legacy' });
  });
});

describe('POST /auth/logout', () => {
  it('returns 400 when refreshToken is missing or body is invalid', async () => {
    for (const body of [{}, { refreshToken: '' }, { refreshToken: 123 }]) {
      const res = await postLogout(makeContext({ method: 'POST', jsonBody: body }));
      expect(res.status).toBe(400);
    }
    const badJson = await postLogout(makeContext({ method: 'POST', rawBody: '{invalid' }));
    expect(badJson.status).toBe(400);
  });

  it('returns 204 for unknown token, revokes active chain for known token, and revokes successor chain for already-rotated token', async () => {
    const h = activeHarness!;
    const db = h.db as unknown as DatabaseClient;

    // Unknown token -> 204 without auth header.
    const unknown = await postLogout(
      makeContext({ method: 'POST', jsonBody: { refreshToken: 'totally-unknown-token' } }),
    );
    expect(unknown.status).toBe(204);

    // Known active token -> 204, chain revoked, access token immediately 401, refresh fails, other chain stays live.
    const chain1 = await createOpenUser(h, { sub: 'alice', deviceId: 'dev-1', now });
    const chain2 = await createOpenUser(h, { sub: 'alice', deviceId: 'dev-1', now: now + 10 });

    const out1 = await postLogout(
      makeContext({ method: 'POST', jsonBody: { refreshToken: chain1.refreshToken } }),
    );
    expect(out1.status).toBe(204);
    expect((await getIdentities(makeContext({ authorization: `Bearer ${chain1.accessToken}` }))).status).toBe(401);
    expect(await rotateRefreshToken(db, { refreshToken: chain1.refreshToken, jwtSecret: SECRET, now: now + 20 })).toBeNull();
    // Separate chain on the same device is unaffected.
    expect((await getIdentities(makeContext({ authorization: `Bearer ${chain2.accessToken}` }))).status).toBe(200);

    // Already-rotated token -> 204 and revokes the whole chain (including the latest successor!).
    const rotated = await rotateRefreshToken(db, {
      refreshToken: chain2.refreshToken,
      jwtSecret: SECRET,
      now: now + 30,
    });
    expect(rotated).not.toBeNull();
    const outRotated = await postLogout(
      makeContext({ method: 'POST', jsonBody: { refreshToken: chain2.refreshToken } }),
    );
    expect(outRotated.status).toBe(204);
    expect((await getIdentities(makeContext({ authorization: `Bearer ${rotated!.accessToken}` }))).status).toBe(401);
    expect(await rotateRefreshToken(db, { refreshToken: rotated!.refreshToken, jwtSecret: SECRET, now: now + 40 })).toBeNull();
  });
});

describe('deviceName validation and persistence', () => {
  it('trims valid 1-64 char names, silently ignores invalid ones without 400, and never erases stored name when absent/invalid', async () => {
    const h = activeHarness!;
    const exact64 = 'a'.repeat(64);
    const over64 = 'a'.repeat(65);

    expect(sanitizeDeviceName('  My iPhone  ')).toBe('My iPhone');
    expect(sanitizeDeviceName(exact64)).toBe(exact64);
    expect(sanitizeDeviceName('')).toBeUndefined();
    expect(sanitizeDeviceName('   \t\n ')).toBeUndefined();
    expect(sanitizeDeviceName(over64)).toBeUndefined();
    expect(sanitizeDeviceName(42)).toBeUndefined();
    expect(sanitizeDeviceName(null)).toBeUndefined();
    expect(sanitizeDeviceName(undefined)).toBeUndefined();

    // Sign-in via /auth/apple with padded deviceName stores trimmed value.
    const nonce1 = 'nonce-dn-1';
    const loginRes = await postApple(
      makeContext({
        method: 'POST',
        jsonBody: {
          identityToken: await signAppleIdToken('dn-user', nonce1),
          nonce: nonce1,
          deviceId: 'dev-dn',
          deviceName: '  Audi iPhone 18  ',
        },
      }),
    );
    expect(loginRes.status).toBe(200);
    const login = (await loginRes.json()) as { accessToken: string; refreshToken: string };
    expect(
      h.world.sqlite.prepare('SELECT name FROM device WHERE id = ?').get('dev-dn'),
    ).toEqual({ name: 'Audi iPhone 18' });

    // Refresh with invalid deviceName (too long / non-string / blank) -> 200 (never 400) and preserves stored name.
    let rt = login.refreshToken;
    for (const bad of [over64, '   ', '', 123, { a: 1 }, undefined]) {
      const r = await postRefresh(
        makeContext({
          method: 'POST',
          jsonBody: bad === undefined ? { refreshToken: rt } : { refreshToken: rt, deviceName: bad },
        }),
      );
      expect(r.status).toBe(200);
      rt = ((await r.json()) as { refreshToken: string }).refreshToken;
      expect(
        h.world.sqlite.prepare('SELECT name FROM device WHERE id = ?').get('dev-dn'),
      ).toEqual({ name: 'Audi iPhone 18' });
    }

    // Refresh with a new valid 64-char name updates device.name.
    const rUpdate = await postRefresh(
      makeContext({
        method: 'POST',
        jsonBody: { refreshToken: rt, deviceName: ` ${exact64} ` },
      }),
    );
    expect(rUpdate.status).toBe(200);
    expect(
      h.world.sqlite.prepare('SELECT name FROM device WHERE id = ?').get('dev-dn'),
    ).toEqual({ name: exact64 });
  });
});

describe('SIGNUPS=closed', () => {
  it('rejects new accounts with 403 registration_closed for Apple, Google, and Email without writing user/identity/device/session rows', async () => {
    const h = activeHarness!;
    const db = h.db as unknown as DatabaseClient;
    testEnv.SIGNUPS = 'closed';

    // Apple
    const nonce = 'closed-apple-nonce';
    const appleRes = await postApple(
      makeContext({
        method: 'POST',
        jsonBody: {
          identityToken: await signAppleIdToken('stranger-apple', nonce),
          nonce,
          deviceId: 'dev-stranger-a',
          deviceName: 'Stranger iPhone',
        },
      }),
    );
    expect(appleRes.status).toBe(403);
    expect(await appleRes.json()).toEqual({ error: 'registration_closed' });

    // Google
    const googleRes = await postGoogle(
      makeContext({
        method: 'POST',
        jsonBody: {
          idToken: await signGoogleIdToken('stranger-google'),
          deviceId: 'dev-stranger-g',
          deviceName: 'Stranger Pixel',
        },
      }),
    );
    expect(googleRes.status).toBe(403);
    expect(await googleRes.json()).toEqual({ error: 'registration_closed' });

    // Email (start still sends code; verify returns 403 and creates no user/identity/device/session)
    await startEmailCode(db, {
      email: 'stranger@example.com',
      ip: '198.51.100.1',
      mailer: h.world.deps.mailer,
      now,
    });
    const code = /\b(\d{6})\b/.exec(h.world.sentMail.at(-1)!.text)![1];
    const emailRes = await postEmailVerify(
      makeContext({
        method: 'POST',
        jsonBody: {
          email: 'stranger@example.com',
          code,
          deviceId: 'dev-stranger-e',
          deviceName: 'Stranger Mac',
        },
      }),
    );
    expect(emailRes.status).toBe(403);
    expect(await emailRes.json()).toEqual({ error: 'registration_closed' });

    for (const table of ['user', 'identity', 'device', 'session']) {
      expect(
        h.world.sqlite.prepare(`SELECT COUNT(*) AS n FROM ${table}`).get(),
        `table ${table} must stay empty`,
      ).toEqual({ n: 0 });
    }
  });

  it('allows existing accounts to sign in (all three providers) and /auth/link to add new identities while SIGNUPS=closed', async () => {
    const h = activeHarness!;
    const db = h.db as unknown as DatabaseClient;

    // Seed an existing account while open.
    const existing = await createOpenUser(h, {
      provider: 'apple',
      sub: 'existing-apple',
      email: 'family@example.com',
      deviceId: 'dev-1',
      now,
    });

    // Now close sign-ups.
    testEnv.SIGNUPS = 'closed';

    // Existing Apple identity can still sign in.
    const nonce = 'existing-apple-nonce';
    const appleIn = await postApple(
      makeContext({
        method: 'POST',
        jsonBody: {
          identityToken: await signAppleIdToken('existing-apple', nonce),
          nonce,
          deviceId: 'dev-2',
          deviceName: 'Family iPad',
        },
      }),
    );
    expect(appleIn.status).toBe(200);
    expect((await appleIn.json()) as { user: { id: string } }).toMatchObject({
      isNewAccount: false,
      user: { id: existing.user.id },
    });

    // /auth/link still works when SIGNUPS=closed: link Google and Email to existing account.
    const linkGoogle = await postLink(
      makeContext({
        method: 'POST',
        authorization: `Bearer ${existing.accessToken}`,
        jsonBody: {
          provider: 'google',
          idToken: await signGoogleIdToken('existing-google', 'family@gmail.com'),
        },
      }),
    );
    expect(linkGoogle.status).toBe(200);

    await startEmailCode(db, {
      email: 'family@example.com',
      ip: '198.51.100.2',
      mailer: h.world.deps.mailer,
      now,
    });
    const linkCode = /\b(\d{6})\b/.exec(h.world.sentMail.at(-1)!.text)![1];
    const linkEmail = await postLink(
      makeContext({
        method: 'POST',
        authorization: `Bearer ${existing.accessToken}`,
        jsonBody: { provider: 'email', email: 'family@example.com', code: linkCode },
      }),
    );
    expect(linkEmail.status).toBe(200);

    // Now signing in with the linked Google and Email identities succeeds while SIGNUPS=closed.
    const googleIn = await postGoogle(
      makeContext({
        method: 'POST',
        jsonBody: {
          idToken: await signGoogleIdToken('existing-google', 'family@gmail.com'),
          deviceId: 'dev-3',
          deviceName: 'Family Mac',
        },
      }),
    );
    expect(googleIn.status).toBe(200);
    expect(await googleIn.json()).toMatchObject({ isNewAccount: false, user: { id: existing.user.id } });

    await startEmailCode(db, {
      email: 'family@example.com',
      ip: '198.51.100.3',
      mailer: h.world.deps.mailer,
      now: now + 1000,
    });
    const signInCode = /\b(\d{6})\b/.exec(h.world.sentMail.at(-1)!.text)![1];
    const emailIn = await postEmailVerify(
      makeContext({
        method: 'POST',
        jsonBody: {
          email: 'family@example.com',
          code: signInCode,
          deviceId: 'dev-4',
          deviceName: 'Family Mini',
        },
      }),
    );
    expect(emailIn.status).toBe(200);
    expect(await emailIn.json()).toMatchObject({ isNewAccount: false, user: { id: existing.user.id } });
  });
});
