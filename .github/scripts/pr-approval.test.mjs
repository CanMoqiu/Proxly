import assert from 'node:assert/strict';
import { test } from 'node:test';
import { hasApproval, reconcile } from './pr-approval.mjs';

const user = (login) => ({ login, type: 'User' });
const approval = (login, state = 'APPROVED', commit_id = 'current') =>
  ({ user: user(login), state, commit_id });
const canWrite = async (login) => login === 'owner' || login === 'collaborator';
const check = (author, reviews) =>
  hasApproval({ author: user(author), head: 'current', reviews, canWrite });

test('the owner and invited writers do not need approval', async () => {
  assert.equal(await check('owner', []), true);
  assert.equal(await check('collaborator', []), true);
});

test('external PRs require current approval by a different writer', async () => {
  assert.equal(await check('visitor', []), false);
  assert.equal(await check('visitor', [approval('visitor'), approval('other')]), false);
  assert.equal(await check('visitor', [approval('owner', 'APPROVED', 'previous')]), false);
  assert.equal(await check('visitor', [approval('owner')]), true);
});

test('withdrawn approval or change request blocks until approved again', async () => {
  assert.equal(await check('visitor', [approval('owner'), approval('owner', 'DISMISSED')]), false);
  assert.equal(await check('visitor', [approval('owner'), approval('owner', 'CHANGES_REQUESTED')]), false);
  assert.equal(await check('visitor', [approval('owner'), approval('owner', 'COMMENTED')]), true);
  assert.equal(await check('visitor', [approval('owner', 'DISMISSED'), approval('owner')]), true);
});

test('writes the result on the current PR head accepted by branch protection', async () => {
  const writes = [];
  let reviews = [];
  let head = 'current';
  const request = async (path, method, body) => {
    if (method === 'POST') { writes.push([path, body.state]); return {}; }
    if (path.includes('/pulls?')) return [{ number: 1 }];
    if (path.includes('/pulls/1/reviews')) return reviews;
    if (path.endsWith('/pulls/1')) {
      return { number: 1, state: 'open', user: user('visitor'),
        base: { ref: 'main' }, head: { sha: head }, merge_commit_sha: 'test-merge' };
    }
    if (path.endsWith('/collaborators/owner/permission')) return { permission: 'admin' };
    if (path.endsWith('/collaborators/visitor/permission')) return { permission: 'read' };
    if (path.includes('/commits/') && path.includes('/statuses?')) {
      const sha = path.split('/')[5];
      const status = writes.findLast(([endpoint]) => endpoint.endsWith('/' + sha));
      return status ? [{ context: 'Proxly PR / approval', creator: user('app[bot]'), state: status[1] }] : [];
    }
    throw new Error('Unexpected API request: ' + path);
  };

  await reconcile(request, 'app[bot]');
  reviews = [approval('owner')];
  await reconcile(request, 'app[bot]');
  head = 'updated';
  await reconcile(request, 'app[bot]', 'current');
  assert.deepEqual(writes, [
    ['/repos/CanMoqiu/Proxly/statuses/current', 'pending'],
    ['/repos/CanMoqiu/Proxly/statuses/current', 'success'],
    ['/repos/CanMoqiu/Proxly/statuses/updated', 'pending'],
    ['/repos/CanMoqiu/Proxly/statuses/current', 'pending'],
  ]);
});
