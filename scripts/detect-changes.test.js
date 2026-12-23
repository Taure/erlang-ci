const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { globToRegExp, hasCode, detect } = require('./detect-changes');

const DEFAULT = 'docs/**\n**.md\nguides/**\nLICENSE\n.gitignore';

describe('globToRegExp', () => {
  it('lets ** cross directories', () => {
    assert.ok(globToRegExp('docs/**').test('docs/a/b/c.png'));
    assert.ok(globToRegExp('**.md').test('README.md'));
    assert.ok(globToRegExp('**.md').test('guides/deep/x.md'));
  });

  it('keeps * inside one directory', () => {
    assert.ok(globToRegExp('*.md').test('README.md'));
    assert.ok(!globToRegExp('*.md').test('docs/README.md'));
  });

  it('matches **/ at any depth including the root', () => {
    assert.ok(globToRegExp('**/CHANGELOG').test('CHANGELOG'));
    assert.ok(globToRegExp('**/CHANGELOG').test('apps/a/CHANGELOG'));
  });

  it('matches literal names exactly', () => {
    assert.ok(globToRegExp('LICENSE').test('LICENSE'));
    assert.ok(!globToRegExp('LICENSE').test('LICENSE.erl'));
    assert.ok(!globToRegExp('.gitignore').test('xgitignore'));
    assert.ok(!globToRegExp('docs/**').test('docsx/a'));
  });
});

describe('hasCode', () => {
  it('is false when every path is docs', () => {
    assert.equal(hasCode(['README.md', 'docs/guide.md', 'guides/x.png', 'LICENSE', '.gitignore'], DEFAULT), false);
  });

  it('is true when one path is code', () => {
    assert.equal(hasCode(['README.md', 'src/foo.erl'], DEFAULT), true);
  });

  it('is true for an empty diff', () => {
    assert.equal(hasCode([], DEFAULT), true);
  });

  it('is true with no skip globs', () => {
    assert.equal(hasCode(['README.md'], ''), true);
    assert.equal(hasCode(['README.md'], '  \n '), true);
  });

  it('accepts space-separated globs', () => {
    assert.equal(hasCode(['README.md', 'LICENSE'], '**.md LICENSE'), false);
  });
});

describe('detect', () => {
  const docsOnly = () => ['README.md'];
  const mixed = () => ['README.md', 'src/foo.erl'];
  const unread = () => { throw new Error('diff read when it should not be'); };

  it('skips a docs-only pull request', () => {
    assert.equal(detect({ event: 'pull_request', skipPaths: DEFAULT, files: docsOnly }), false);
  });

  it('runs a mixed pull request', () => {
    assert.equal(detect({ event: 'pull_request', skipPaths: DEFAULT, files: mixed }), true);
  });

  it('runs every pull request when skip-paths is empty', () => {
    assert.equal(detect({ event: 'pull_request', skipPaths: '', files: unread }), true);
  });

  it('runs every other event without reading the diff', () => {
    for (const event of ['push', 'schedule', 'workflow_dispatch', 'merge_group']) {
      assert.equal(detect({ event, skipPaths: DEFAULT, files: unread }), true);
    }
  });
});

describe('detect on a real merge commit', () => {
  const git = (cwd, ...args) =>
    execFileSync('git', ['-c', 'user.name=t', '-c', 'user.email=t@t', '-c', 'init.defaultBranch=main', ...args], { cwd, encoding: 'utf8' });

  function repo(change) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'detect-changes-'));
    git(dir, 'init', '-q');
    fs.mkdirSync(path.join(dir, 'src'));
    fs.writeFileSync(path.join(dir, 'src', 'a.erl'), '-module(a).\n');
    fs.writeFileSync(path.join(dir, 'README.md'), 'x\n');
    git(dir, 'add', '.');
    git(dir, 'commit', '-qm', 'base');
    git(dir, 'checkout', '-qb', 'pr');
    change(dir);
    git(dir, 'add', '-A');
    git(dir, 'commit', '-qm', 'pr');
    git(dir, 'checkout', '-q', 'main');
    git(dir, 'merge', '-q', '--no-ff', '-m', 'merge', 'pr');
    return dir;
  }

  function inRepo(dir, fn) {
    const cwd = process.cwd();
    process.chdir(dir);
    try { return fn(); } finally { process.chdir(cwd); fs.rmSync(dir, { recursive: true, force: true }); }
  }

  it('skips a docs-only change', () => {
    const dir = repo(d => fs.writeFileSync(path.join(d, 'README.md'), 'y\n'));
    assert.equal(inRepo(dir, () => detect({ event: 'pull_request', skipPaths: DEFAULT })), false);
  });

  it('runs when source moves into docs', () => {
    const dir = repo(d => {
      fs.mkdirSync(path.join(d, 'docs'));
      fs.renameSync(path.join(d, 'src', 'a.erl'), path.join(d, 'docs', 'a.md'));
    });
    assert.equal(inRepo(dir, () => detect({ event: 'pull_request', skipPaths: DEFAULT })), true);
  });
});
