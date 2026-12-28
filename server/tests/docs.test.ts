// Guards for the repo's docs, agent rules (AGENTS.md, skills, spec) and shell scripts: the repo is
// public, and a moved file must not leave a dead pointer behind.
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const tracked = execFileSync('git', ['ls-files', '-z'], { cwd: repoRoot, encoding: 'utf8' })
  .split('\0')
  .filter((rel) => rel && existsSync(path.join(repoRoot, rel)));
const read = (rel: string): string => readFileSync(path.join(repoRoot, rel), 'utf8');

const PERSONAL_EMAIL = /[\w.+-]+@(?:gmail|googlemail|icloud|me|outlook|hotmail|live|yahoo|privaterelay\.appleid)\.com\b/i;
/** Test code and the Debug stub server use made-up addresses. */
const FAKE_DATA = /^(?:server\/tests\/|DayDoCore\/Tests\/|ios\/DayDo(?:UI)?Tests\/|ios\/DayDo\/App\/Debug\/)/;

/** Repo file paths a markdown text points at: `dir/file.ext` in backticks and relative links. */
function filePointers(text: string): string[] {
  const code = [...text.matchAll(/`([\w.@-]+(?:\/[\w.@-]+)+\.(?:md|swift|ts|mjs|sh|py|ya?ml|json|plist|entitlements))`/g)];
  const links = [...text.matchAll(/\]\(([^)#:\s]+)\)/g)];
  return [...code, ...links].map((m) => m[1]);
}

/** Docs shorten paths to the package they describe, so a pointer may start at any of these. */
const BASES = ['', 'ios', 'ios/DayDo', 'server', 'server/src', 'DayDoCore', 'DayDoCore/Sources/DayDoCore'];
/** Files of the ticktick-mcp reference repo, and paths that git ignores. */
const NOT_IN_REPO = /^(?:src\/(?:tools|mcp)\.ts$|\.agent-work\/|\.memory\/|\.void\/|dist\/|\.cloudflare\/|\.claude\/settings\.local\.json$)/;

function deadPointers(rel: string, text: string): string[] {
  const dir = path.dirname(rel);
  const bases = [...BASES, dir, path.dirname(dir)];
  return filePointers(text).filter(
    (p) => !NOT_IN_REPO.test(p) && !bases.some((base) => existsSync(path.join(repoRoot, base, p))),
  );
}

describe('docs guards', () => {
  it('no personal email address outside test data (the repo is public)', () => {
    expect(PERSONAL_EMAIL.test('test account `someone@gmail.com`')).toBe(true);
    expect(PERSONAL_EMAIL.test('no-reply@daydoapp.com')).toBe(false);
    const hits = tracked.filter((rel) => !FAKE_DATA.test(rel) && PERSONAL_EMAIL.test(read(rel)));
    expect(hits, 'move the address to 1Password').toEqual([]);
  });

  it('shell scripts write ${VAR} before non-ASCII text (bash 3.2 reads the bytes as part of the name)', () => {
    const unbraced = /\$[A-Za-z_]\w*[\u0080-\uFFFF]/;
    expect(unbraced.test('echo "（$lock）"')).toBe(true);
    const scripts = tracked.filter((rel) => rel.endsWith('.sh'));
    expect(scripts).toContain('ios/scripts/uitest.sh');
    expect(scripts.filter((rel) => unbraced.test(read(rel)))).toEqual([]);
  });

  it('files named in markdown docs exist', () => {
    expect(deadPointers('AGENTS.md', 'see `ios/GONE.md` and [x](gone.md)')).toEqual(['ios/GONE.md', 'gone.md']);
    const docs = tracked.filter((rel) => rel.endsWith('.md'));
    expect(docs).toContain('AGENTS.md');
    expect(docs.flatMap((rel) => deadPointers(rel, read(rel)).map((p) => `${rel} -> ${p}`))).toEqual([]);
  });
});
