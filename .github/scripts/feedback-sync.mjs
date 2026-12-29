import { createHash, randomBytes } from 'node:crypto';
import { readFile } from 'node:fs/promises';

const repository = 'OsmiumRemote/Osmium';
const api = 'https://api.github.com/repos/' + repository;
const website = 'https://feedback.osmium.org.cn/feedback/github/workflow';
const author = 'github-actions[bot]';
const areas = new Map([
    ['windows','area-Win'], ['macos','area-Mac'], ['linux','area-Linux'], ['android','area-Android'],
    ['ios','area-iOS'], ['harmony','area-Harmony'], ['web','area-Web']
]);
const events = ['issues', 'issue_comment'];
const deadline = Date.now() + 230000;

class Unavailable extends Error {
    constructor(code = 'unavailable') {
        super(code);
        this.code = code;
    }
}

function requireValue(value, reason = 'mismatch') {
    if (!value) throw new Unavailable(reason);
}

async function request(url, options = {}) {
    if (Date.now() >= deadline) throw new Unavailable();
    return fetch(url, { redirect: 'error', signal: AbortSignal.timeout(16000), ...options });
}

async function bridge(message) {
    const payload = Buffer.from(JSON.stringify({ ...message, nonce: randomBytes(16).toString('hex') })).toString('base64url');
    requireValue(payload.length <= 40000, 'large');
    const audience = 'urn:osmium:feedback:' + createHash('sha256').update(payload).digest('hex');
    const tokenUrl = new URL(process.env.ACTIONS_ID_TOKEN_REQUEST_URL);
    requireValue(tokenUrl.protocol === 'https:');
    tokenUrl.searchParams.set('audience', audience);
    const tokenResponse = await request(tokenUrl, {
        headers: { authorization: 'Bearer ' + process.env.ACTIONS_ID_TOKEN_REQUEST_TOKEN }
    });
    requireValue(tokenResponse.ok, 'unavailable');
    const { value } = await tokenResponse.json();
    requireValue(typeof value === 'string' && value.length < 8192, 'unavailable');
    const response = await request(website, {
        method: 'POST', headers: { 'content-type': 'application/json', accept: 'application/json' },
        body: JSON.stringify({ identity: value, payload })
    });
    if (!response.ok) {
        console.error('Feedback service returned HTTP %d during %s', response.status, message.op);
        throw new Unavailable();
    }
    requireValue(response.headers.get('content-type')?.includes('application/json'), 'unavailable');
    return response.json();
}

async function github(path, body, method = body ? 'POST' : 'GET') {
    const response = await request(api + path, {
        method,
        headers: {
            accept: 'application/vnd.github+json', 'user-agent': 'Osmium-Feedback',
            authorization: 'Bearer ' + process.env.GITHUB_TOKEN, 'content-type': 'application/json'
        },
        body: body ? JSON.stringify(body) : undefined
    });
    if (response.status === 404 || response.status === 410) throw new Unavailable('missing');
    if (response.status === 429 || response.headers.has('retry-after') ||
        (!response.ok && response.headers.get('x-ratelimit-remaining') === '0')) throw new Unavailable('throttled');
    if ([403, 422, 423].includes(response.status)) throw new Unavailable('restricted');
    if (!response.ok) throw new Unavailable();
    return response.status === 204 ? null : response.json();
}

async function* list(path) {
    for (let page = 1; page <= 50; page++) {
        const batch = await github(path + (path.includes('?') ? '&' : '?') + 'per_page=100&page=' + page);
        requireValue(Array.isArray(batch), 'unavailable');
        for (const item of batch) yield item;
        if (batch.length < 100) return;
    }
    throw new Unavailable('large');
}

function seconds(date) {
    const stamp = Math.floor(Date.parse(date) / 1000);
    requireValue(Number.isSafeInteger(stamp) && stamp > 0);
    return stamp;
}

function target(item, kind, number) {
    const root = kind === 'pull' ? '/pull/' : '/issues/';
    requireValue(Number.isInteger(item.number) && item.number > 0 && (!number || number === item.number));
    requireValue(item.html_url === 'https://github.com/' + repository + root + item.number);
    requireValue(Number.isSafeInteger(item.id) && item.id > 0);
    if (kind === 'pull') requireValue(item.base?.repo?.full_name === repository);
    else requireValue(!item.pull_request && item.repository_url === api);
    return item;
}

function authored(item) {
    return item.user?.login === author && item.user?.type === 'Bot' && item.user?.id === 41898282;
}

function sourceMarker(job) {
    const match = /^https:\/\/feedback\.osmium\.org\.cn\/d\/([1-9]\d{0,11})#sync-([0-9a-f]{32})$/.exec(job.marker);
    requireValue(match && match[2] === job.id);
    return match[1];
}

function original(item, job) {
    return authored(item) && typeof item.body === 'string' &&
        ['原帖',' #' + sourceMarker(job),' #' + item.number].some(text =>
            item.body.startsWith('[反馈社区' + text + '](' + job.marker + ')\n\n'));
}

const reactions = ['+1','-1','laugh','hooray','confused','heart','rocket','eyes'];

function counts(item) {
    return Object.fromEntries(reactions.map(name => {
        const count = item.reactions?.[name] || 0;
        requireValue(Number.isSafeInteger(count) && count >= 0);
        return [name, count];
    }));
}

function issueLabels(issue) {
    requireValue(['issue','feature','improvement'].includes(issue?.category));
    const area = areas.get(issue.platform);
    requireValue(area || (issue.category !== 'issue' && issue.platform === 'general'));
    return [issue.category === 'issue' ? 'bug' : 'enhancement', 'triage', area].filter(Boolean);
}

async function confirmLabels(item, expected) {
    const missing = () => expected.filter(name => !item.labels.some(label => label.name === name));
    const additional = missing();
    if (additional.length) {
        item.labels = await github('/issues/' + item.number + '/labels', { labels: additional });
        requireValue(!missing().length, 'restricted');
    }
    return item;
}

async function findOrCreate(job, post) {
    requireValue(job.kind === 'issue' && job.automatic && job.issue?.body?.includes(job.marker));
    sourceMarker(job);
    const labels = issueLabels(job.issue);
    const since = new Date((job.created - 300) * 1000).toISOString();
    const path = '/issues?state=all&sort=updated&since=' + encodeURIComponent(since);
    for await (const item of list(path)) {
        if (!item.pull_request && original(item,job)) {
            return confirmLabels(target(item, 'issue'),labels);
        }
    }
    requireValue((await post('confirm')).send, 'unavailable');
    const result = await github('/issues', { title: job.issue.title, body: job.issue.body, labels });
    requireValue(original(result,job));
    return confirmLabels(target(result, 'issue'),labels);
}

function message(item, kind) {
    if (!Number.isSafeInteger(item.id) || item.id < 1) throw new Unavailable('mismatch');
    const login = item.user?.login || 'ghost';
    const author = /^[a-z0-9_-]{1,64}(?:\[bot\])?$/i.test(login) ? login : 'ghost';
    let body = item.body || '';
    if (kind === 'review') {
        if (!item.submitted_at || item.state === 'PENDING') return null;
        const state = { APPROVED: '已批准', CHANGES_REQUESTED: '要求修改', COMMENTED: '已评论', DISMISSED: '已撤销审核' }[item.state];
        body = [state || '代码审核', body].filter(Boolean).join('\n');
    }
    if (kind === 'line' && item.path) body = [item.path + (item.line ? ' L' + item.line : ''), body].join('\n');
    if (!body.trim()) return null;
    const created = seconds(item.submitted_at || item.created_at);
    const updated = item.updated_at ? Math.max(created, seconds(item.updated_at)) : created;
    if (Buffer.byteLength(JSON.stringify(body)) > 23400) {
        body = Array.from(body).slice(0, 3600).join('') + '\n请前往GitHub查看完整内容。';
    }
    return { id:item.id, author, userId:item.user?.id, body, kind, created, updated, reactions:counts(item) };
}

async function deliver(number, tasks, post) {
    if (!tasks.length) return;
    const since = new Date((Math.min(...tasks.map(task => task.created)) - 300) * 1000).toISOString();
    const delivered = new Map();
    for await (const entry of list('/issues/' + number + '/comments?since=' + encodeURIComponent(since))) {
        if (authored(entry)) {
            for (const task of tasks) {
                if (entry.body?.split('\n',1)[0].includes('](' + task.marker + ')')) delivered.set(task.id,entry.id);
            }
        }
    }
    for (const task of tasks) {
        sourceMarker(task);
        requireValue(typeof task.body === 'string' && task.body.startsWith('[反馈社区 #' + number + '](' + task.marker + ')'));
        if (!delivered.has(task.id)) {
            if (!(await post('confirm',{task:task.id})).send) continue;
            const entry = await github('/issues/' + number + '/comments', { body: task.body });
            requireValue(authored(entry) && entry.issue_url === api + '/issues/' + number && entry.body?.includes(task.marker));
            delivered.set(task.id, entry.id);
        }
        const comment = delivered.get(task.id);
        requireValue(Number.isSafeInteger(comment) && comment > 0);
        await post('sent', { task: task.id, comment });
    }
}

async function mirrorVote(vote,item) {
    requireValue(reactions.includes(vote.emoji) && typeof vote.active === 'boolean');
    requireValue(Number.isSafeInteger(vote.remoteId) && vote.remoteId>0);
    let path;
    if (vote.kind === 'description') {
        requireValue(item.id === vote.remoteId);
        path = '/issues/' + item.number + '/reactions';
    } else {
        requireValue(vote.kind === 'comment');
        const target = await github('/issues/comments/' + vote.remoteId);
        requireValue(target.issue_url === api + '/issues/' + item.number && target.id === vote.remoteId);
        path = '/issues/comments/' + vote.remoteId + '/reactions';
    }
    let owned;
    for await (const entry of list(path + '?content=' + encodeURIComponent(vote.emoji))) {
        if (authored(entry) && entry.content===vote.emoji) {
            owned = entry;
            break;
        }
    }
    if (vote.active && !owned) owned = await github(path,{ content:vote.emoji });
    if (!owned) return null;
    requireValue(authored(owned) && owned.content===vote.emoji && Number.isSafeInteger(owned.id) && owned.id>0);
    if (vote.active) return owned.id;
    if (!vote.reaction) return null;
    requireValue(owned.id===vote.reaction);
    await github(path + '/' + owned.id, undefined, 'DELETE');
    return null;
}

async function fixNumber(job, number, entry, kind) {
    if (!job.automatic || !authored(entry) || !entry.body || !['description','comment'].includes(kind)) return;
    const before = '[反馈社区 #' + sourceMarker(job) + ']';
    const after = '[反馈社区 #' + number + ']';
    if (before===after || !entry.body.startsWith(before + '(https://feedback.osmium.org.cn/d/' + sourceMarker(job) + '#sync-')) return;
    if (kind==='description') requireValue(original(entry,job));
    else requireValue(entry.issue_url === api + '/issues/' + number);
    const path = kind==='description' ? '/issues/' + number : '/issues/comments/' + entry.id;
    try {
        const current = await github(path);
        if (current.id===entry.id && authored(current) && current.body===entry.body) {
            await github(path, { body:after+current.body.slice(before.length) },'PATCH');
        }
    } catch {
        console.warn('Legacy issue reference retained for a later retry.');
    }
}

async function synchronize(job) {
    const post = (op, data = {}) => bridge({ op, id: job.id, lease: job.lease, ...data });
    requireValue(['issue', 'pull'].includes(job.kind));
    requireValue(job.number === null || (Number.isInteger(job.number) && job.number > 0));
    const pull = job.kind === 'pull';
    const item = job.number
        ? target(await github((pull ? '/pulls/' : '/issues/') + job.number), job.kind, job.number)
        : await findOrCreate(job,post);
    requireValue(!job.remoteId || job.remoteId === item.id);
    const number = item.number;
    const stamp = seconds(item.updated_at);
    const state = pull && item.merged_at ? 'merged' : item.state === 'closed' ? 'closed' : item.draft ? 'draft' : 'open';
    const labels = item.labels.slice(0,100).map(({ name, color }) => ({ name, color }));
    const parent = pull ? await github('/issues/' + number) : item;
    const { tasks, votes } = await post('resolve', { number, kind: job.kind, remoteId: item.id, state,
        title: item.title, labels, reactions:counts(parent) });
    await deliver(number,tasks,post);
    if (job.automatic && process.env.GITHUB_EVENT_NAME==='push') {
        const permission = await graphql('query($id:ID!){node(id:$id){... on Issue{viewerCanDelete}}}',
            {id:item.node_id},process.env.GITHUB_TOKEN).catch(() => null);
        console.log('Automatic issue deletion permission: %s',permission?.node?.viewerCanDelete ?? 'unknown');
    }
    const full = job.full || job.updated !== stamp || tasks.length > 0 || votes.length>0;
    if (full) {
        let batch = [];
        let size = 0;
        async function flush() {
            if (batch.length) await post('messages', { items: batch });
            batch = [];
            size = 0;
        }
        async function add(remote, kind) {
            if (authored(remote) && /https:\/\/feedback\.osmium\.org\.cn\/d\/\d+#sync-[0-9a-f]{32}/.test(remote.body || '')) {
                await fixNumber(job,number,remote,kind);
                if (kind !== 'comment') return;
                remote = { ...remote, body:remote.body.split('\n',1)[0] };
            }
            const entry = message(remote, kind);
            if (!entry) return;
            const length = Buffer.byteLength(JSON.stringify(entry)) + 1;
            if (size + length > 27000 || batch.length >= 50) await flush();
            batch.push(entry);
            size += length;
        }
        if (!job.automatic || !authored(item)) await add(item, 'description');
        else await fixNumber(job,number,item,'description');
        for await (const entry of list('/issues/' + number + '/comments')) await add(entry, 'comment');
        if (pull) {
            for await (const entry of list('/pulls/' + number + '/reviews')) await add(entry, 'review');
            for await (const entry of list('/pulls/' + number + '/comments')) await add(entry, 'line');
        }
        await flush();
    }
    for (const vote of votes) {
        let reaction;
        try {
            reaction = await mirrorVote(vote,item);
        } catch {
            await post('voted', { ...vote, failed:true });
            console.warn('Reaction retained for a later retry.');
            continue;
        }
        await post('voted', { ...vote, reaction });
    }
    return post('done', { full, updated: stamp, version:2 });
}

async function graphql(query, variables, token) {
    const response = await request('https://api.github.com/graphql', {
        method:'POST',
        headers:{ 'user-agent':'Osmium-Feedback', 'content-type':'application/json', authorization:'Bearer ' + token },
        body:JSON.stringify({query,variables})
    });
    if ([401,403].includes(response.status)) throw new Unavailable('restricted');
    requireValue(response.ok,'unavailable');
    const data = await response.json();
    requireValue(data.data && !data.errors,'unavailable');
    return data.data;
}

async function deleteOriginal(job, item) {
    target(item,'issue',job.number);
    requireValue(original(item,job) && (!job.remoteId || job.remoteId === item.id));
    requireValue(typeof item.node_id==='string' && item.node_id.length<200);
    const token = process.env.FEEDBACK_DELETE_TOKEN || process.env.GITHUB_TOKEN;
    const { node } = await graphql('query($id:ID!){node(id:$id){... on Issue{id number url body author{__typename ... on Bot{databaseId}} viewerCanDelete}}}',
        {id:item.node_id},token);
    requireValue(node?.id===item.node_id && node.number===item.number && node.url===item.html_url &&
        node.author?.__typename==='Bot' && node.author.databaseId===41898282 && node.body===item.body);
    requireValue(node.viewerCanDelete===true,'restricted');
    const data = await graphql('mutation($id:ID!,$key:String!){deleteIssue(input:{issueId:$id,clientMutationId:$key}){clientMutationId}}',
        {id:item.node_id,key:job.id},token);
    requireValue(data.deleteIssue?.clientMutationId===job.id,'unavailable');
}

async function cleanup(job) {
    sourceMarker(job);
    requireValue(Number.isInteger(job.started) && Number.isInteger(job.removed) && job.started<=job.removed);
    requireValue(job.number===null || (Number.isInteger(job.number) && job.number>0 && Number.isSafeInteger(job.remoteId)));
    let item;
    let status;
    try {
        if (job.number) {
            try {
                item = await github('/issues/' + job.number);
            } catch (error) {
                if (error.code!=='missing') throw error;
                requireValue((await github('')).full_name===repository,'unavailable');
            }
        } else {
            const since = new Date((job.started-300)*1000).toISOString();
            for await (const entry of list('/issues?state=all&creator=github-actions%5Bbot%5D&since='+encodeURIComponent(since))) {
                if (entry.pull_request || !original(entry,job)) continue;
                const created = seconds(entry.created_at);
                requireValue(!item && created>=job.started-300 && created<=job.removed+600);
                item = target(entry,'issue');
            }
        }
        if (item) {
            await deleteOriginal(job,item);
            status = 'deleted';
        } else status = 'absent';
    } catch (error) {
        status = error instanceof Unavailable ? error.code : 'unavailable';
        if (status==='missing') status='unavailable';
        console.warn('Issue cleanup retained (%s)',status);
    }
    const found = item && status!=='mismatch' && original(item,job) ? {number:item.number,remoteId:item.id} : {};
    await bridge({op:'cleanup',id:job.id,lease:job.lease,status,...found});
}

function matchesReply(entry,job) {
    if (!authored(entry) || entry.issue_url!==api+'/issues/'+job.number || entry.id<1 ||
        (job.comment!==null && entry.id!==job.comment)) return false;
    const first = entry.body?.split('\n',1)[0] || '';
    const match = /^\[反馈社区 #(\d+)\]\(https:\/\/feedback\.osmium\.org\.cn\/d\/(\d+)#sync-([0-9a-f]{32})\) - \[查看留言\]\(https:\/\/feedback\.osmium\.org\.cn\/d\/(\d+)\?post=(\d+)\)/.exec(first);
    return Boolean(match && [job.topic,job.number].includes(Number(match[1])) &&
        Number(match[2])===job.topic && Number(match[4])===job.topic && Number(match[5])===job.post &&
        (job.id===match[3] || (job.legacy && job.comment===entry.id)));
}

async function removeComment(job) {
    requireValue(['issue','pull'].includes(job.kind) && /^[a-f0-9]{32}$/.test(job.id));
    for (const n of [job.topic,job.post,job.number,job.remoteId,job.created]) requireValue(Number.isSafeInteger(n) && n>0);
    requireValue(job.comment===null || (Number.isSafeInteger(job.comment) && job.comment>0));
    const result = {op:'removeComment',id:job.id,lease:job.lease};
    let entry;
    try {
        const path = (job.kind==='pull' ? '/pulls/' : '/issues/') + job.number;
        const parent = target(await github(path),job.kind,job.number);
        requireValue(parent.id===job.remoteId);
        if (job.comment) {
            entry = await github('/issues/comments/'+job.comment);
            requireValue(matchesReply(entry,job));
        } else {
            const since = new Date((job.created-300)*1000).toISOString();
            for await (const row of list('/issues/'+job.number+'/comments?since='+encodeURIComponent(since))) {
                if (!matchesReply(row,job)) continue;
                requireValue(!entry);
                entry = row;
            }
        }
        if (entry) {
            requireValue(Number.isSafeInteger(entry.id) && entry.id>0);
            await github('/issues/comments/'+entry.id,undefined,'DELETE');
            result.comment = entry.id;
            result.status = 'deleted';
        } else result.status = 'absent';
    } catch (error) {
        result.status = error instanceof Unavailable ? error.code : 'unavailable';
        if (result.status==='missing') {
            const repo = await github('').catch(() => null);
            result.status = repo?.full_name===repository ? 'absent' : 'unavailable';
        }
        if (result.status!=='absent') console.warn('Comment cleanup retained (%s)',result.status);
    }
    await bridge(result);
}

async function run() {
    requireValue(process.env.GITHUB_REPOSITORY === repository && process.env.GITHUB_REF === 'refs/heads/master');
    let focus = 0;
    if (events.includes(process.env.GITHUB_EVENT_NAME)) {
        const event = JSON.parse(await readFile(process.env.GITHUB_EVENT_PATH, 'utf8'));
        focus = event.issue?.number;
        requireValue(Number.isSafeInteger(focus) && focus > 0);
    }
    for (let pass=0; pass<4 && Date.now()<deadline-30000; pass++) {
        const { jobs,cleanup:removals=[],comments=[] } = await bridge({ op:'claim',focus:pass ? 0 : focus,version:2,comments:true });
        requireValue(Array.isArray(jobs) && jobs.length<=12 && Array.isArray(removals) && removals.length<=5);
        requireValue(Array.isArray(comments) && comments.length<=12);
        let completed = 0;
        let pending = false;
        for (const job of jobs) {
            try {
                const result = await synchronize(job);
                pending ||= result.pending;
                completed++;
            } catch (error) {
                const code = error instanceof Unavailable ? error.code : 'unavailable';
                await bridge({ op:'fail',id:job.id,lease:job.lease,error:code }).catch(() => {});
                console.warn('Delivery pending (%s)',code);
            }
        }
        for (const comment of comments) await removeComment(comment);
        for (const removal of removals) await cleanup(removal);
        console.log('Feedback bridge online. Completed %d of %d jobs. Cleanup tasks: %d.',completed,jobs.length,removals.length+comments.length);
        if (!pending && jobs.length<12 && removals.length<5 && comments.length<12) break;
    }
}

run().catch(() => {
    console.error('Cannot reach the authorized feedback bridge. Queued work is retained.');
    process.exitCode = 1;
});
