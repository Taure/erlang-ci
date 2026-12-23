// Decides whether a run has code to check. Only a pull request whose every
// changed path matches a skip glob is docs-only; anything else, including an
// empty diff or a push, runs the full pipeline.
const { execFileSync } = require('node:child_process');

function globToRegExp(glob) {
  let re = '';
  for (let i = 0; i < glob.length; i++) {
    const c = glob[i];
    if (c === '*' && glob[i + 1] === '*') {
      if (glob[i + 2] === '/') {
        re += '(?:.*/)?';
        i += 2;
      } else {
        re += '.*';
        i += 1;
      }
    } else if (c === '*') {
      re += '[^/]*';
    } else if (c === '?') {
      re += '[^/]';
    } else {
      re += c.replace(/[.+^${}()|[\]\\]/g, '\\$&');
    }
  }
  return new RegExp(`^${re}$`);
}

function parseGlobs(skipPaths) {
  return (skipPaths || '').split(/\s+/).filter(Boolean);
}

function hasCode(files, skipPaths) {
  const globs = parseGlobs(skipPaths).map(globToRegExp);
  if (globs.length === 0 || files.length === 0) return true;
  return files.some(file => !globs.some(re => re.test(file)));
}

// The pull_request checkout is the merge commit, so its first parent is the
// base it merges into. --no-renames lists both sides of a rename, so moving
// src/a.erl to docs/a.md is not mistaken for a docs-only change.
function changedFiles() {
  const out = execFileSync(
    'git',
    ['-c', 'core.quotepath=off', 'diff', '--name-only', '--no-renames', '-z', 'HEAD^1', 'HEAD'],
    { encoding: 'utf8' },
  );
  return out.split('\0').filter(Boolean);
}

function detect({ event, skipPaths, files = changedFiles }) {
  if (event !== 'pull_request' || parseGlobs(skipPaths).length === 0) return true;
  return hasCode(files(), skipPaths);
}

module.exports = { globToRegExp, hasCode, detect };
