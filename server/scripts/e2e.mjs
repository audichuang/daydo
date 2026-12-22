import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import http from 'node:http';
import net from 'node:net';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { exportJWK, generateKeyPair, SignJWT } from 'jose';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const serverDir = path.resolve(__dirname, '..');

function sha256Hex(input) {
  return createHash('sha256').update(input, 'utf8').digest('hex');
}

function getFreePort() {
  return new Promise((resolve, reject) => {
    const srv = net.createServer();
    srv.unref();
    srv.on('error', reject);
    srv.listen(0, '127.0.0.1', () => {
      const addr = srv.address();
      if (!addr || typeof addr === 'string') {
        srv.close(() => reject(new Error('Failed to resolve free port')));
        return;
      }
      const port = addr.port;
      srv.close((err) => (err ? reject(err) : resolve(port)));
    });
  });
}

async function startJwksServer() {
  const applePair = await generateKeyPair('RS256');
  const appleJwk = await exportJWK(applePair.publicKey);
  appleJwk.kid = 'apple-e2e-1';
  appleJwk.alg = 'RS256';
  appleJwk.use = 'sig';

  const googlePair = await generateKeyPair('ES256');
  const googleJwk = await exportJWK(googlePair.publicKey);
  googleJwk.kid = 'google-e2e-1';
  googleJwk.alg = 'ES256';
  googleJwk.use = 'sig';

  const server = http.createServer((req, res) => {
    res.setHeader('Content-Type', 'application/json');
    if (req.url === '/apple/keys') {
      res.end(JSON.stringify({ keys: [appleJwk] }));
      return;
    }
    if (req.url === '/google/keys') {
      res.end(JSON.stringify({ keys: [googleJwk] }));
      return;
    }
    res.statusCode = 404;
    res.end(JSON.stringify({ error: 'Not found' }));
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const addr = server.address();
  assert(addr && typeof addr !== 'string', 'JWKS server failed to bind');

  return {
    baseUrl: `http://127.0.0.1:${addr.port}`,
    applePrivateKey: applePair.privateKey,
    googlePrivateKey: googlePair.privateKey,
    close: () => new Promise((resolve) => server.close(() => resolve())),
  };
}

function killProcessTree(child) {
  if (!child || child.exitCode !== null || child.signalCode !== null) return;
  try {
    process.kill(-child.pid, 'SIGTERM');
  } catch {
    try {
      child.kill('SIGTERM');
    } catch {
      return;
    }
  }
  setTimeout(() => {
    if (child.exitCode === null && child.signalCode === null) {
      try {
        process.kill(-child.pid, 'SIGKILL');
      } catch {
        try {
          child.kill('SIGKILL');
        } catch {
          // ignore
        }
      }
    }
  }, 1500).unref();
}

async function waitForHealth(baseUrl, child, getLogs) {
  const deadline = Date.now() + 30_000;
  while (Date.now() < deadline) {
    if (child.exitCode !== null) {
      throw new Error(`Dev server exited early (${child.exitCode}):\n${getLogs()}`);
    }
    try {
      const res = await fetch(`${baseUrl}/health`);
      if (res.ok) {
        const body = await res.json();
        if (body && body.ok === true) return;
      }
    } catch {
      // Server not listening yet
    }
    await new Promise((r) => setTimeout(r, 200));
  }
  throw new Error(`Timed out waiting for dev server at ${baseUrl}:\n${getLogs()}`);
}

async function postJson(baseUrl, routePath, body) {
  const res = await fetch(`${baseUrl}${routePath}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  const data = await res.json().catch(() => null);
  return { status: res.status, data };
}

async function main() {
  const jwks = await startJwksServer();
  const devPort = await getFreePort();
  const baseUrl = `http://127.0.0.1:${devPort}`;

  const env = {
    ...process.env,
    JWT_SECRET: 'e2e-test-jwt-secret-must-be-at-least-32-bytes',
    APPLE_AUDIENCE: 'com.audichuang.daydo',
    APPLE_JWKS_URL: `${jwks.baseUrl}/apple/keys`,
    GOOGLE_AUDIENCE: 'daydo-ios-e2e-client-id',
    GOOGLE_JWKS_URL: `${jwks.baseUrl}/google/keys`,
    SIGNUPS: 'open',
  };

  let devChild = null;
  const logs = [];
  const appendLog = (chunk) => {
    logs.push(chunk.toString());
    if (logs.length > 200) logs.shift();
  };

  const cleanup = () => {
    killProcessTree(devChild);
  };
  process.on('SIGINT', cleanup);
  process.on('SIGTERM', cleanup);

  try {
    // Ensure local D1 migrations are applied before booting the Worker.
    const migrateRes = spawnSync(
      path.join(serverDir, 'node_modules/.bin/void'),
      ['db', 'migrate'],
      { cwd: serverDir, env, encoding: 'utf8' },
    );
    assert.equal(
      migrateRes.status,
      0,
      `void db migrate failed:\n${migrateRes.stdout}\n${migrateRes.stderr}`,
    );

    devChild = spawn(
      path.join(serverDir, 'node_modules/.bin/vite'),
      ['--port', String(devPort), '--host', '127.0.0.1', '--strictPort'],
      {
        cwd: serverDir,
        env,
        detached: true,
        stdio: ['ignore', 'pipe', 'pipe'],
      },
    );
    devChild.stdout.on('data', appendLog);
    devChild.stderr.on('data', appendLog);

    await waitForHealth(baseUrl, devChild, () => logs.join(''));

    const sharedEmail = `user-${randomUUID()}@example.com`;
    const appleSub = `apple-${randomUUID()}`;
    const googleSub = `google-${randomUUID()}`;
    const deviceId = `device-${randomUUID()}`;

    const signApple = async (rawNonce) =>
      new SignJWT({
        nonce: sha256Hex(rawNonce),
        email: sharedEmail,
      })
        .setProtectedHeader({ alg: 'RS256', kid: 'apple-e2e-1' })
        .setIssuer('https://appleid.apple.com')
        .setAudience(env.APPLE_AUDIENCE)
        .setSubject(appleSub)
        .setIssuedAt()
        .setExpirationTime('10m')
        .sign(jwks.applePrivateKey);

    // 1. Apple login creates user (isNewAccount true)
    const rawNonce1 = `nonce-1-${randomUUID()}`;
    const appleToken1 = await signApple(rawNonce1);
    const appleLogin1 = await postJson(baseUrl, '/auth/apple', {
      identityToken: appleToken1,
      nonce: rawNonce1,
      deviceId,
    });
    assert.equal(appleLogin1.status, 200, `Expected 200, got ${appleLogin1.status}`);
    assert.equal(appleLogin1.data.isNewAccount, true);
    assert.equal(appleLogin1.data.hasData, false);
    assert.equal(appleLogin1.data.meMemberId, null);
    assert.equal(appleLogin1.data.inboxProjectId, null);
    assert.equal(typeof appleLogin1.data.accessToken, 'string');
    assert.equal(typeof appleLogin1.data.refreshToken, 'string');
    assert.equal(typeof appleLogin1.data.user?.id, 'string');

    // 2. Second login same sub returns same user (isNewAccount false)
    const rawNonce2 = `nonce-2-${randomUUID()}`;
    const appleToken2 = await signApple(rawNonce2);
    const appleLogin2 = await postJson(baseUrl, '/auth/apple', {
      identityToken: appleToken2,
      nonce: rawNonce2,
      deviceId,
    });
    assert.equal(appleLogin2.status, 200);
    assert.equal(appleLogin2.data.isNewAccount, false);
    assert.equal(appleLogin2.data.user.id, appleLogin1.data.user.id);

    // 3. Google login (different provider, even same email) makes a different user
    const googleToken = await new SignJWT({ email: sharedEmail })
      .setProtectedHeader({ alg: 'ES256', kid: 'google-e2e-1' })
      .setIssuer('https://accounts.google.com')
      .setAudience(env.GOOGLE_AUDIENCE)
      .setSubject(googleSub)
      .setIssuedAt()
      .setExpirationTime('10m')
      .sign(jwks.googlePrivateKey);

    const googleLogin = await postJson(baseUrl, '/auth/google', {
      idToken: googleToken,
      deviceId,
    });
    assert.equal(googleLogin.status, 200);
    assert.equal(googleLogin.data.isNewAccount, true);
    assert.notEqual(googleLogin.data.user.id, appleLogin1.data.user.id);

    // 4. Bad nonce returns 401
    const badNonce = await postJson(baseUrl, '/auth/apple', {
      identityToken: appleToken1,
      nonce: 'wrong-nonce',
      deviceId,
    });
    assert.equal(badNonce.status, 401);

    // 5. Refresh rotation works
    const refreshed = await postJson(baseUrl, '/auth/refresh', {
      refreshToken: appleLogin1.data.refreshToken,
    });
    assert.equal(refreshed.status, 200);
    assert.equal(typeof refreshed.data.accessToken, 'string');
    assert.equal(typeof refreshed.data.refreshToken, 'string');
    assert.notEqual(refreshed.data.refreshToken, appleLogin1.data.refreshToken);
    assert.equal(refreshed.data.hasData, false);
    assert.equal(refreshed.data.meMemberId, null);
    assert.equal(refreshed.data.inboxProjectId, null);

    // 6. Grace retries within 10 minutes revoke the unused successor; reusing a revoked token returns 401 and revokes that session chain
    const graceRefreshed = await postJson(baseUrl, '/auth/refresh', {
      refreshToken: appleLogin1.data.refreshToken,
    });
    assert.equal(graceRefreshed.status, 200);
    assert.equal(typeof graceRefreshed.data.accessToken, 'string');
    assert.equal(typeof graceRefreshed.data.refreshToken, 'string');
    assert.notEqual(graceRefreshed.data.refreshToken, refreshed.data.refreshToken);

    const graceRefreshed2 = await postJson(baseUrl, '/auth/refresh', {
      refreshToken: appleLogin1.data.refreshToken,
    });
    assert.equal(graceRefreshed2.status, 200);
    assert.equal(typeof graceRefreshed2.data.accessToken, 'string');
    assert.equal(typeof graceRefreshed2.data.refreshToken, 'string');
    assert.notEqual(graceRefreshed2.data.refreshToken, refreshed.data.refreshToken);
    assert.notEqual(graceRefreshed2.data.refreshToken, graceRefreshed.data.refreshToken);

    const replayUnusedSuccessor = await postJson(baseUrl, '/auth/refresh', {
      refreshToken: refreshed.data.refreshToken,
    });
    assert.equal(replayUnusedSuccessor.status, 401);

    const useRevokedChain = await postJson(baseUrl, '/auth/refresh', {
      refreshToken: graceRefreshed2.data.refreshToken,
    });
    assert.equal(useRevokedChain.status, 401);

    // Separate login session chain on the same user/device remains valid.
    const otherChainRefresh = await postJson(baseUrl, '/auth/refresh', {
      refreshToken: appleLogin2.data.refreshToken,
    });
    assert.equal(otherChainRefresh.status, 200);

    // 7. Protected test route returns 401 without bearer, 401 for revoked chain, and 200 with live chain
    const unauthRes = await fetch(`${baseUrl}/test/protected`);
    assert.equal(unauthRes.status, 401);

    const revokedChainRes = await fetch(`${baseUrl}/test/protected`, {
      headers: { Authorization: `Bearer ${refreshed.data.accessToken}` },
    });
    assert.equal(revokedChainRes.status, 401);

    const authRes = await fetch(`${baseUrl}/test/protected`, {
      headers: { Authorization: `Bearer ${otherChainRefresh.data.accessToken}` },
    });
    assert.equal(authRes.status, 200);
    const authData = await authRes.json();
    assert.equal(authData.userId, appleLogin1.data.user.id);

    // 8. Dev mailer: a message sent in one request is readable from the next (single isolate)
    const mailTo = `e2e-${randomUUID()}@example.com`;
    const sentMail = await postJson(baseUrl, '/test/mail', { to: mailTo, code: '135790' });
    assert.equal(sentMail.status, 200);
    assert.deepEqual(sentMail.data, { ok: true });
    const readMail = await fetch(`${baseUrl}/test/mail?to=${encodeURIComponent(mailTo.toUpperCase())}`);
    assert.equal(readMail.status, 200);
    const mailBody = await readMail.json();
    assert.equal(mailBody.to, mailTo);
    assert.equal(mailBody.subject, '你的 DayDo 驗證碼');
    assert.equal(mailBody.code, '135790');
    assert.match(mailBody.html, /135790/);
    const noMail = await fetch(`${baseUrl}/test/mail?to=${encodeURIComponent(`none-${mailTo}`)}`);
    assert.equal(noMail.status, 404);

    // 9. Email sign-in code: sign-up, then login as the same user; the code is read through the
    // dev mail route. A random CF-Connecting-IP keeps reruns clear of the per-IP hourly limit.
    const emailIp = `198.51.100.${1 + Math.floor(Math.random() * 254)}-${randomUUID()}`;
    const postEmail = async (routePath, body) => {
      const res = await fetch(`${baseUrl}${routePath}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'CF-Connecting-IP': emailIp },
        body: JSON.stringify(body),
      });
      return { status: res.status, data: await res.json().catch(() => null) };
    };
    const readCode = async (address) => {
      const res = await fetch(`${baseUrl}/test/mail?to=${encodeURIComponent(address)}`);
      assert.equal(res.status, 200, `no mail for ${address}`);
      const { code } = await res.json();
      assert.match(code, /^\d{6}$/);
      return code;
    };
    // Same address as the Apple and Google identities above: email accounts are never merged.
    const emailAddress = sharedEmail;
    const badStart = await postEmail('/auth/email/start', { email: 'not-an-email', deviceId });
    assert.equal(badStart.status, 400);

    const emailStart1 = await postEmail('/auth/email/start', { email: `  ${emailAddress.toUpperCase()} `, deviceId });
    assert.equal(emailStart1.status, 202);
    assert.deepEqual(emailStart1.data, { sent: true });
    const emailCode1 = await readCode(emailAddress);
    const wrongCode = emailCode1 === '000000' ? '111111' : '000000';
    const emailWrong = await postEmail('/auth/email/verify', { email: emailAddress, code: wrongCode, deviceId });
    assert.equal(emailWrong.status, 401);

    const emailSignUp = await postEmail('/auth/email/verify', { email: emailAddress, code: emailCode1, deviceId });
    assert.equal(emailSignUp.status, 200, `email verify failed: ${JSON.stringify(emailSignUp.data)}`);
    assert.deepEqual(Object.keys(emailSignUp.data).sort(), Object.keys(googleLogin.data).sort());
    assert.equal(emailSignUp.data.isNewAccount, true);
    assert.equal(emailSignUp.data.hasData, false);
    assert.notEqual(emailSignUp.data.user.id, appleLogin1.data.user.id);
    assert.notEqual(emailSignUp.data.user.id, googleLogin.data.user.id);

    const emailReuse = await postEmail('/auth/email/verify', { email: emailAddress, code: emailCode1, deviceId });
    assert.equal(emailReuse.status, 401);
    assert.deepEqual(emailReuse.data, emailWrong.data);

    const emailStart2 = await postEmail('/auth/email/start', { email: emailAddress, deviceId });
    assert.equal(emailStart2.status, 202);
    const emailLogin = await postEmail('/auth/email/verify', { email: emailAddress, code: await readCode(emailAddress), deviceId });
    assert.equal(emailLogin.status, 200);
    assert.equal(emailLogin.data.isNewAccount, false);
    assert.equal(emailLogin.data.user.id, emailSignUp.data.user.id);

    const emailAuthed = await fetch(`${baseUrl}/test/protected`, {
      headers: { Authorization: `Bearer ${emailLogin.data.accessToken}` },
    });
    assert.equal(emailAuthed.status, 200);
    assert.equal((await emailAuthed.json()).userId, emailSignUp.data.user.id);
    const emailRefreshed = await postJson(baseUrl, '/auth/refresh', { refreshToken: emailLogin.data.refreshToken });
    assert.equal(emailRefreshed.status, 200);

    // 10. Account linking (/me/identities & /auth/link): list, link Google + Email, idempotent re-link, 409 conflict, sign in with linked provider
    const unauthIds = await fetch(`${baseUrl}/me/identities`);
    assert.equal(unauthIds.status, 401);

    const authHeaders = {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${appleLogin2.data.accessToken}`,
    };
    const idsBeforeRes = await fetch(`${baseUrl}/me/identities`, { headers: authHeaders });
    assert.equal(idsBeforeRes.status, 200);
    const idsBefore = await idsBeforeRes.json();
    assert.equal(idsBefore.length, 1);
    assert.equal(idsBefore[0].provider, 'apple');
    assert.equal(idsBefore[0].email, sharedEmail);
    assert.equal(typeof idsBefore[0].createdAt, 'number');

    // Linking a Google identity already owned by googleLogin -> 409 identity_in_use
    const conflictRes = await fetch(`${baseUrl}/auth/link`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({ provider: 'google', idToken: googleToken }),
    });
    assert.equal(conflictRes.status, 409);
    assert.deepEqual(await conflictRes.json(), { error: 'identity_in_use' });

    // Linking a fresh Google identity -> 200 with both identities
    const linkedGoogleSub = `google-linked-${randomUUID()}`;
    const linkedGoogleEmail = `linked-${randomUUID()}@gmail.com`;
    const linkedGoogleToken = await new SignJWT({ email: linkedGoogleEmail })
      .setProtectedHeader({ alg: 'ES256', kid: 'google-e2e-1' })
      .setIssuer('https://accounts.google.com')
      .setAudience(env.GOOGLE_AUDIENCE)
      .setSubject(linkedGoogleSub)
      .setIssuedAt()
      .setExpirationTime('10m')
      .sign(jwks.googlePrivateKey);

    const linkGoogleRes = await fetch(`${baseUrl}/auth/link`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({ provider: 'google', idToken: linkedGoogleToken }),
    });
    assert.equal(linkGoogleRes.status, 200);
    const afterGoogleLink = await linkGoogleRes.json();
    assert.deepEqual(
      afterGoogleLink.map((i) => ({ provider: i.provider, email: i.email })),
      [
        { provider: 'apple', email: sharedEmail },
        { provider: 'google', email: linkedGoogleEmail },
      ],
    );

    // Idempotent re-link -> 200 unchanged
    const relinkGoogleRes = await fetch(`${baseUrl}/auth/link`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({ provider: 'google', idToken: linkedGoogleToken }),
    });
    assert.equal(relinkGoogleRes.status, 200);
    assert.deepEqual(await relinkGoogleRes.json(), afterGoogleLink);

    // Link a fresh Email identity via /auth/email/start -> /auth/link
    const linkedEmail = `linked-${randomUUID()}@example.com`;
    const linkEmailStart = await postEmail('/auth/email/start', { email: linkedEmail, deviceId });
    assert.equal(linkEmailStart.status, 202);
    const linkEmailCode = await readCode(linkedEmail);
    const linkEmailRes = await fetch(`${baseUrl}/auth/link`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({ provider: 'email', email: linkedEmail, code: linkEmailCode }),
    });
    assert.equal(linkEmailRes.status, 200);
    const afterEmailLink = await linkEmailRes.json();
    assert.deepEqual(
      afterEmailLink.map((i) => i.provider),
      ['apple', 'google', 'email'],
    );

    // Signing in with the newly linked Google identity lands in the Apple user's account
    const loginViaLinkedGoogle = await postJson(baseUrl, '/auth/google', {
      idToken: linkedGoogleToken,
      deviceId,
      deviceName: '  Primary iPhone  ',
    });
    assert.equal(loginViaLinkedGoogle.status, 200);
    assert.equal(loginViaLinkedGoogle.data.isNewAccount, false);
    assert.equal(loginViaLinkedGoogle.data.user.id, appleLogin1.data.user.id);

    // 11. Connections: list -> revoke -> immediate 401, and POST /auth/logout
    const secondDeviceId = `dev 2:${randomUUID()}`;
    const secondDeviceLogin = await postJson(baseUrl, '/auth/google', {
      idToken: linkedGoogleToken,
      deviceId: secondDeviceId,
      deviceName: '  Work Mac  ',
    });
    assert.equal(secondDeviceLogin.status, 200);

    const listRes = await fetch(`${baseUrl}/me/connections`, { headers: authHeaders });
    assert.equal(listRes.status, 200);
    const connections = await listRes.json();
    assert.deepEqual(
      connections.map((c) => ({ id: c.id, kind: c.kind, name: c.name })),
      [
        { id: secondDeviceId, kind: 'device', name: 'Work Mac' },
        { id: deviceId, kind: 'device', name: 'Primary iPhone' },
      ],
    );

    const revokeRes = await fetch(
      `${baseUrl}/me/connections/${encodeURIComponent(secondDeviceId)}`,
      { method: 'DELETE', headers: authHeaders },
    );
    assert.equal(revokeRes.status, 204);

    // Revoked device's access token is rejected immediately (401) and its refresh fails (401).
    const afterRevokeProtected = await fetch(`${baseUrl}/test/protected`, {
      headers: { Authorization: `Bearer ${secondDeviceLogin.data.accessToken}` },
    });
    assert.equal(afterRevokeProtected.status, 401);
    const afterRevokeRefresh = await postJson(baseUrl, '/auth/refresh', {
      refreshToken: secondDeviceLogin.data.refreshToken,
    });
    assert.equal(afterRevokeRefresh.status, 401);

    const listAfterRevoke = await (await fetch(`${baseUrl}/me/connections`, { headers: authHeaders })).json();
    assert.deepEqual(
      listAfterRevoke.map((c) => c.id),
      [deviceId],
    );

    // POST /auth/logout: missing token -> 400, unknown -> 204, known -> 204 + immediate 401.
    assert.equal((await postJson(baseUrl, '/auth/logout', {})).status, 400);
    assert.equal((await postJson(baseUrl, '/auth/logout', { refreshToken: 'unknown-rt' })).status, 204);
    assert.equal(
      (await postJson(baseUrl, '/auth/logout', { refreshToken: loginViaLinkedGoogle.data.refreshToken })).status,
      204,
    );
    const afterLogoutProtected = await fetch(`${baseUrl}/test/protected`, {
      headers: { Authorization: `Bearer ${loginViaLinkedGoogle.data.accessToken}` },
    });
    assert.equal(afterLogoutProtected.status, 401);

    console.log('e2e: all 11 auth, session & connection assertions passed');
  } finally {
    process.off('SIGINT', cleanup);
    process.off('SIGTERM', cleanup);
    killProcessTree(devChild);
    await jwks.close();
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
