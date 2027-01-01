import { sign } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';

const repo = '/repos/CanMoqiu/Proxly';
const apiBase = 'https://api.github.com';
const context = 'Proxly PR / approval';
const writers = new Set(['admin', 'maintain', 'write']);

class ApiError extends Error {
  constructor(method, path, status) {
    super(method + ' ' + path.split('?')[0] + ': HTTP ' + status);
    this.status = status;
  }
}

function api(token) {
  return async (path, method = 'GET', body) => {
    const response = await fetch(apiBase + path, {
      method,
      headers: {
        Accept: 'application/vnd.github+json',
        Authorization: 'Bearer ' + token,
        'Content-Type': 'application/json',
      },
      body: body ? JSON.stringify(body) : undefined,
      redirect: 'error',
      signal: AbortSignal.timeout(20000),
    });
    if (!response.ok) throw new ApiError(method, path, response.status);
    return response.status === 204 ? null : response.json();
  };
}

async function allPages(request, path) {
  const separator = path.includes('?') ? '&' : '?';
  const result = [];
  for (let page = 1; ; page++) {
    const batch = await request(path + separator + 'per_page=100&page=' + page);
    if (!Array.isArray(batch)) throw new Error('Unexpected API page');
    result.push(...batch);
    if (batch.length < 100) return result;
  }
}

async function installationClient(appId, privateKey) {
  if (!/^[0-9]+$/.test(appId ?? '') || !privateKey) {
    throw new Error('The approval app credentials are missing');
  }
  const now = Math.floor(Date.now() / 1000);
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
  const unsigned = encode({ alg: 'RS256', typ: 'JWT' }) + '.' +
    encode({ iss: appId, iat: now - 30, exp: now + 480 });
  const signature = sign('RSA-SHA256', Buffer.from(unsigned), privateKey).toString('base64url');
  const app = api(unsigned + '.' + signature);
  const installation = await app(repo + '/installation');
  if (String(installation.app_id) !== appId || installation.repository_selection !== 'selected') {
    throw new Error('Install the approval app on selected repositories only');
  }
  const token = await app('/app/installations/' + installation.id + '/access_tokens', 'POST', {
    repositories: ['Proxly'],
    permissions: { metadata: 'read', pull_requests: 'read', statuses: 'write' },
  });
  return {
    request: api(token.token),
    login: installation.app_slug + '[bot]',
  };
}

function repositoryPermissions(request) {
  const resolved = new Map();
  return (login) => {
    const key = login.toLowerCase();
    if (!resolved.has(key)) {
      resolved.set(key, request(repo + '/collaborators/' +
        encodeURIComponent(login) + '/permission').then((entry) =>
          writers.has(entry.permission) || writers.has(entry.role_name)
        ).catch((error) => {
          if (error instanceof ApiError && error.status === 404) return false;
          throw error;
        }));
    }
    return resolved.get(key);
  };
}

export async function hasApproval({ author, head, reviews, canWrite }) {
  if (!author?.login) return false;
  if (author.type === 'User' && await canWrite(author.login)) return true;

  // GitHub returns reviews oldest first. Comments leave the last vote intact.
  const latest = new Map();
  for (const review of reviews) {
    if (review.user?.type !== 'User') continue;
    const login = review.user.login.toLowerCase();
    if (login === author.login.toLowerCase()) continue;
    if (['APPROVED', 'CHANGES_REQUESTED', 'DISMISSED'].includes(review.state)) {
      latest.set(login, review);
    }
  }
  for (const [login, review] of latest) {
    if (review.state === 'APPROVED' && review.commit_id === head && await canWrite(login)) {
      return true;
    }
  }
  return false;
}

export async function reconcile(request, login, retiredHead) {
  const open = await allPages(request, repo + '/pulls?state=open&base=main');
  const canWrite = repositoryPermissions(request);
  const checksByCommit = new Map();
  for (const entry of open) {
    const pr = await request(repo + '/pulls/' + entry.number);
    if (pr.state !== 'open' || pr.base.ref !== 'main') continue;
    const sha = pr.head?.sha;
    if (!sha) continue;
    const trusted = pr.user?.type === 'User' && await canWrite(pr.user.login);
    const reviews = trusted ? [] : await allPages(request, repo + '/pulls/' + pr.number + '/reviews');
    const approved = trusted || await hasApproval({
      author: pr.user,
      head: sha,
      reviews,
      canWrite,
    });
    const pending = checksByCommit.get(sha) ?? [];
    pending.push({ number: pr.number, approved });
    checksByCommit.set(sha, pending);
  }

  // Clear a prior pass after the last open PR moves away from this commit.
  if (retiredHead && !checksByCommit.has(retiredHead)) checksByCommit.set(retiredHead, []);

  for (const [sha, checks] of checksByCommit) {
    const state = checks.length && checks.every((check) => check.approved) ? 'success' : 'pending';
    const statuses = await request(repo + '/commits/' + sha + '/statuses?per_page=100');
    const previous = statuses.find((item) => item.context === context && item.creator?.login === login);
    if (previous?.state === state || (!checks.length && previous?.state !== 'success')) continue;
    let description = 'Repository writer, or approved by a writer for the current revision.';
    if (state === 'pending') {
      description = checks.length
        ? 'Waiting for a repository writer to approve the current revision.'
        : 'No open pull request uses this revision.';
    }
    await request(repo + '/statuses/' + sha, 'POST', { state, description, context });
    const subject = checks.length ? 'PR(s) ' + checks.map((check) => check.number).join(', ') : 'retired PR head';
    console.log(context + ': ' + state + ' for ' + subject);
  }
}

async function retiredHeadFromEvent() {
  if (process.env.GITHUB_EVENT_NAME !== 'pull_request_target') return undefined;
  const event = JSON.parse(await readFile(process.env.GITHUB_EVENT_PATH, 'utf8'));
  let sha;
  if (event.action === 'synchronize') sha = event.before;
  if (event.action === 'closed') sha = event.pull_request?.head?.sha;
  return /^[a-f0-9]{40}$/.test(sha ?? '') ? sha : undefined;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const { request, login } = await installationClient(process.env.PR_APPROVAL_APP_ID,
    process.env.PR_APPROVAL_APP_KEY);
  try {
    await reconcile(request, login, await retiredHeadFromEvent());
  } finally {
    await request('/installation/token', 'DELETE');
  }
}
