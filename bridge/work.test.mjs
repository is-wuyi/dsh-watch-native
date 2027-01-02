import test from 'node:test'
import assert from 'node:assert/strict'
import { registerWatchWork } from './work.mjs'

const SESSION = 'session-1'
const PATH = '/plugins/dsh-watch-work/v1'

function ownerPeer() {
  const controller = new AbortController()
  return { id: 'peer-1', principal: { kind: 'owner' }, signal: controller.signal }
}
function abortedOwner() {
  const controller = new AbortController()
  controller.abort()
  return { id: 'peer-2', principal: { kind: 'owner' }, signal: controller.signal }
}
function makeReq({ method = 'POST', headers = {}, body } = {}) {
  const merged = { host: '127.0.0.1:3080', origin: 'http://127.0.0.1:3080', 'content-type': 'application/json', ...headers }
  for (const key of Object.keys(merged)) if (merged[key] === undefined) delete merged[key]
  const payload = body === undefined ? '' : (typeof body === 'string' || Buffer.isBuffer(body) ? body : JSON.stringify(body))
  const buffer = Buffer.isBuffer(payload) ? payload : Buffer.from(payload)
  return {
    method, headers: merged, url: PATH,
    async *[Symbol.asyncIterator]() { if (buffer.length > 0) yield buffer },
  }
}
function makeRes() {
  return {
    statusCode: 200, headers: {}, body: '', writableEnded: false, destroyed: false,
    setHeader(name, value) { this.headers[String(name).toLowerCase()] = value },
    getHeader(name) { return this.headers[String(name).toLowerCase()] },
    end(chunk) {
      if (chunk !== undefined) this.body += Buffer.isBuffer(chunk) ? chunk.toString('utf8') : String(chunk)
      this.writableEnded = true
    },
  }
}
function mount(ctx) {
  let route
  let disposed = 0
  const full = { webServer: { register(candidate) { route = candidate; return () => { disposed += 1 } } }, ...ctx }
  const dispose = registerWatchWork(full)
  return { ctx: full, route, dispose, disposed: () => disposed }
}
async function call(route, { body, headers, method = 'POST', peer = ownerPeer() } = {}) {
  const res = makeRes()
  await route.handler(makeReq({ method, headers, body }), res, peer)
  return { status: res.statusCode, headers: res.headers, body: res.body ? JSON.parse(res.body) : null }
}
function makeSC(parts = {}) {
  const calls = []
  const sc = {
    calls,
    async projections(request, signal) {
      calls.push(['projections', request])
      if (parts.fail?.projections) throw parts.fail.projections
      const value = typeof parts.projections === 'function' ? parts.projections(request) : parts.projections
      return value === undefined ? { kind: 'sequenced', asOfSeq: 1, values: {} } : value
    },
    async state(request, signal) {
      calls.push(['state', request])
      if (parts.fail?.state) throw parts.fail.state
      const value = typeof parts.state === 'function' ? parts.state(request) : parts.state
      return value === undefined ? { running: false, active: false, queue: null, pendingInput: [] } : value
    },
    async prompt(request, signal) {
      calls.push(['prompt', request])
      if (parts.fail?.prompt) throw parts.fail.prompt
      return typeof parts.prompt === 'function' ? parts.prompt(request) : (parts.prompt ?? { accepted: true })
    },
    async updateQueue(request) {
      calls.push(['updateQueue', request])
      if (parts.fail?.updateQueue) throw parts.fail.updateQueue
      return typeof parts.updateQueue === 'function' ? parts.updateQueue(request) : (parts.updateQueue ?? { accepted: true })
    },
    async fork(request) {
      calls.push(['fork', request])
      if (parts.fail?.fork) throw parts.fail.fork
      return typeof parts.fork === 'function' ? parts.fork(request) : (parts.fork ?? { sessionId: 'child-1' })
    },
  }
  for (const name of parts.omit ?? []) delete sc[name]
  return sc
}
function makeGoals(parts = {}) {
  const calls = []
  const goals = {
    calls,
    get(agent) {
      calls.push(['get', agent])
      if (parts.fail?.get) throw parts.fail.get
      return typeof parts.current === 'function' ? parts.current(agent) : parts.current
    },
    create(agent, request) {
      calls.push(['create', agent, request])
      if (parts.fail?.create) throw parts.fail.create
      return { id: 'goal-new', revision: 1 }
    },
    pause(agent, ref) {
      calls.push(['pause', agent, ref])
      if (parts.fail?.pause) throw parts.fail.pause
      return { id: ref.id, revision: ref.revision + 1 }
    },
    resume(agent, ref) {
      calls.push(['resume', agent, ref])
      if (parts.fail?.resume) throw parts.fail.resume
      return { id: ref.id, revision: ref.revision + 1 }
    },
  }
  for (const name of parts.omit ?? []) delete goals[name]
  return { goals, parts }
}
function makeTimeline(parts = {}) {
  const calls = []
  return {
    calls, parts,
    async edit(input) {
      calls.push(input)
      if (parts.fail) throw parts.fail
      if (typeof parts.edit === 'function') return parts.edit(input)
      if (input.action === 'priority') return { action: 'priority' }
      if (input.action === 'control') return { action: 'control', annotation: { id: 'note-0123456789abcdef', text: input.text }, dispatch: parts.dispatch ?? true, context: { treeTitle: 'Plan', taskTitle: 'Task' } }
      if (input.action === 'delivery') return { action: 'delivery' }
      return {}
    },
  }
}
function makeAgents(agent) {
  const calls = []
  return { calls, get(id) { calls.push(id); return typeof agent === 'function' ? agent(id) : agent } }
}
const GOAL_PROJECTION = {
  goal: { id: 'goal-1', revision: 2, objective: 'Do it', phase: 'active', maxGoalRounds: 5 },
  roundsStarted: 1, createdAt: 10, updatedAt: 20,
}
const LIVE_GOAL = { id: 'goal-1', revision: 2, objective: 'Do it', phase: 'active', maxGoalRounds: 5, roundsStarted: 1, createdAt: 10, updatedAt: 20, activation: 'armed' }

function projectionValues(extra = {}) {
  return {
    timeline: {
      trees: [
        {
          id: 'tree-1', title: 'First', description: 'secret desc', createdAt: 1,
          tasks: [
            { id: 't1', parent: null, title: 'Root', description: 'd', status: 'active', done: [1, 2], timeShare: 1, remaining: 3, mode: 'serial', note: 'n', details: 'secret details', priority: 'P1', createdAt: 1, updatedAt: 2, history: [{ at: 1 }] },
            { id: 't2', parent: 't1', title: 'Child', description: '', status: 'pending', done: [0, 1], timeShare: 1, remaining: null, mode: 'serial', note: '', details: '', priority: null, createdAt: 1, updatedAt: 2, history: [] },
          ],
          lastTaskUpdate: 5,
        },
        {
          id: 'tree-2', title: 'Second', description: '', createdAt: 2,
          tasks: [{ id: 't3', parent: null, title: 'Other', description: '', status: 'done', done: [1, 1], timeShare: 1, remaining: 0, mode: 'serial', note: '', details: '', priority: null, createdAt: 2, updatedAt: 3, history: [] }],
        },
      ],
      activeTreeId: 'tree-1',
      annotations: [{ id: 'note-1', target: { kind: 'tree', tree: 'tree-1' }, text: 'x', createdAt: 1, reply: null }],
      reports: [
        { id: 'r1', level: 0, start: 1, end: 10, policy: 'p', children: [], source: 'model', toolCount: 0, covered: 0, contextSeq: 0, summary: { progress: ['p1'], uncertainties: ['u1'], userActions: ['a1'] } },
        { id: 'r2', level: 0, start: 1, end: 30, policy: 'p', children: [], source: 'model', toolCount: 0, covered: 0, contextSeq: 0, summary: { progress: ['p2'], uncertainties: [], userActions: [] } },
        { id: 'r3', level: 0, start: 1, end: 20, policy: 'p', children: [], source: 'model', toolCount: 0, covered: 0, contextSeq: 0, summary: { progress: ['p3'], uncertainties: [], userActions: [] } },
        { id: 'r4', level: 0, start: 1, end: 5, policy: 'p', children: [], source: 'model', toolCount: 0, covered: 0, contextSeq: 0, summary: { progress: ['p4'], uncertainties: [], userActions: [] } },
      ],
      error: null,
      privateState: 'secret',
    },
    conversationContinuation: 42,
    ...extra,
  }
}

test('registerWatchWork registers the exact owner route and returns a disposer', () => {
  const h = mount({})
  assert.equal(h.route.kind, 'exact')
  assert.equal(h.route.path, PATH)
  assert.equal(h.route.auth, 'required')
  assert.equal(typeof h.route.handler, 'function')
  h.dispose()
  assert.equal(h.disposed(), 1)
  assert.throws(() => registerWatchWork({}), TypeError)
})

test('owner admission, method, media type, body bound and unknown ops reject before services', async () => {
  const sc = makeSC({})
  const h = mount({ sessionController: sc })
  const guest = { id: 'peer-g', principal: { kind: 'guest' }, signal: ownerPeer().signal }
  const cases = [
    [{ peer: null, body: { op: 'read', sessionId: SESSION } }, 403],
    [{ peer: guest, body: { op: 'read', sessionId: SESSION } }, 403],
    [{ peer: guest, headers: { 'x-principal': 'owner', 'x-user': 'owner' }, body: { op: 'read', sessionId: SESSION } }, 403],
    [{ peer: abortedOwner(), body: { op: 'read', sessionId: SESSION } }, 403],
    [{ method: 'GET', body: { op: 'read', sessionId: SESSION } }, 405],
    [{ headers: { 'sec-fetch-site': 'cross-site' }, body: { op: 'read', sessionId: SESSION } }, 403],
    [{ headers: { origin: 'http://evil.example' }, body: { op: 'read', sessionId: SESSION } }, 403],
    [{ headers: { origin: 'null' }, body: { op: 'read', sessionId: SESSION } }, 403],
    [{ headers: { 'content-type': 'text/plain' }, body: { op: 'read', sessionId: SESSION } }, 415],
    [{ headers: { 'content-type': undefined }, body: { op: 'read', sessionId: SESSION } }, 415],
    [{ body: '{' }, 400],
    [{ body: [] }, 400],
    [{ body: { op: 'nope', sessionId: SESSION } }, 400],
    [{ body: { op: 'read', sessionId: '' } }, 400],
    [{ body: { op: 'queue.remove', sessionId: SESSION, itemId: 'q1' } }, 400],
    [{ body: { op: 'queue.remove', sessionId: SESSION, itemId: 'q1', confirmed: 'true' } }, 400],
    [{ body: 'x'.repeat(64 * 1024 + 1) }, 413],
  ]
  for (const [options, expected] of cases) {
    const res = await call(h.route, options)
    assert.equal(res.status, expected, JSON.stringify(options.body).slice(0, 80))
    assert.equal(res.body.ok, false)
    assert.equal(typeof res.body.error.code, 'string')
    assert.equal(typeof res.body.error.message, 'string')
  }
  assert.equal(sc.calls.length, 0)
  const ok = await call(h.route, { body: { op: 'read', sessionId: SESSION } })
  assert.equal(ok.status, 200)
  assert.equal(ok.body.ok, true)
})

test('cold read compacts projections alone, selects one tree and never activates the session', async () => {
  const sc = makeSC({
    projections: { kind: 'sequenced', asOfSeq: 9, values: projectionValues({ goal: GOAL_PROJECTION }) },
    state: { running: false, active: false, queue: null, pendingInput: [] },
  })
  sc.resolveAgent = () => { throw new Error('must not resolve') }
  const agents = makeAgents(undefined)
  const goalParts = { current: LIVE_GOAL }
  const { goals } = makeGoals(goalParts)
  const timeline = makeTimeline()
  const h = mount({ sessionController: sc, agents, goals, timeline })
  const res = await call(h.route, { body: { op: 'read', sessionId: SESSION } })
  assert.equal(res.status, 200)
  const work = res.body.work
  assert.equal(work.sessionId, SESSION)
  assert.deepEqual(work.trees, [{ id: 'tree-1', title: 'First' }, { id: 'tree-2', title: 'Second' }])
  assert.equal(work.treeId, 'tree-1')
  assert.deepEqual(work.tasks, [
    { id: 't1', title: 'Root', status: 'active', done: [1, 2], note: 'n', priority: 'P1' },
    { id: 't2', parent: 't1', title: 'Child', status: 'pending', done: [0, 1] },
  ])
  assert.equal(work.tasks[0].history, undefined)
  assert.equal(work.tasks[0].details, undefined)
  assert.equal(JSON.stringify(work).includes('secret'), false)
  assert.ok(work.reports.length <= 3)
  assert.deepEqual(work.reports.map(report => report.id), ['r2', 'r3', 'r1'])
  assert.deepEqual(work.reports[2], { id: 'r1', summary: 'p1\nu1\na1', at: 10 })
  assert.deepEqual(work.goal, { id: 'goal-1', revision: 2, objective: 'Do it', phase: 'active', roundsStarted: 1, maxGoalRounds: 5 })
  assert.equal(work.goal.activation, undefined)
  assert.equal(work.running, false)
  assert.equal(work.retrySeq, 42)
  assert.deepEqual(work.capabilities, ['read', 'task.priority', 'task.pause', 'task.resume', 'queue.edit', 'queue.remove', 'session.fork', 'retry'])
  assert.equal(agents.calls.length, 1)
  assert.equal(goals.calls.length, 0)
  assert.equal(timeline.calls.length, 0)
})

test('read treeId selection and cold inbox queue compaction keep editability honest', async () => {
  const long = 'a'.repeat(4001)
  const values = projectionValues({
    conversationContinuation: null,
    inbox: {
      'next-turn': [
        { id: 'q1', content: [{ type: 'text', text: 'queued text' }] },
        { id: 'q4', content: [{ type: 'text', text: long }] },
      ],
      'next-step': [
        { id: 'q2', source: { kind: 'user' }, content: [{ type: 'text', text: 'steer text' }] },
        { id: 'q3', source: { kind: 'other' }, content: [{ type: 'image', attachment: {} }] },
      ],
    },
  })
  const sc = makeSC({
    projections: { kind: 'sequenced', asOfSeq: 1, values },
    state: { running: true, active: true, queue: null, pendingInput: [] },
  })
  const h = mount({ sessionController: sc })
  const res = await call(h.route, { body: { op: 'read', sessionId: SESSION, treeId: 'tree-2' } })
  assert.equal(res.status, 200)
  const work = res.body.work
  assert.equal(work.treeId, 'tree-2')
  assert.deepEqual(work.tasks, [{ id: 't3', title: 'Other', status: 'done', done: [1, 1] }])
  assert.equal(work.running, true)
  assert.equal('retrySeq' in work, false)
  assert.deepEqual(work.queue, [
    { id: 'q1', placement: 'queued', text: 'queued text', editable: true },
    { id: 'q4', placement: 'queued', text: `${long.slice(0, 4000)}…`, editable: false },
    { id: 'q2', placement: 'steering', text: 'steer text', editable: true },
    { id: 'q3', placement: 'context', text: '', editable: false },
  ])
  const bad = await call(h.route, { body: { op: 'read', sessionId: SESSION, treeId: 'missing' } })
  assert.equal(bad.status, 404)
  assert.equal(bad.body.error.code, 'tree-not-found')
})

test('read handles cold service gaps, missing sessions and safe failures', async () => {
  let h = mount({ sessionController: makeSC({ projections: null }) })
  let res = await call(h.route, { body: { op: 'read', sessionId: SESSION } })
  assert.equal(res.status, 404)
  h = mount({ sessionController: makeSC({ projections: { kind: 'migration-required', values: {} } }) })
  res = await call(h.route, { body: { op: 'read', sessionId: SESSION } })
  assert.equal(res.status, 409)
  assert.equal(res.body.error.code, 'stale')
  h = mount({ sessionController: makeSC({ fail: { projections: Object.assign(new Error('secret-token'), { code: 'session/writer-held' }) } }) })
  res = await call(h.route, { body: { op: 'read', sessionId: SESSION } })
  assert.equal(res.status, 409)
  assert.equal(JSON.stringify(res.body).includes('secret-token'), false)
  h = mount({ sessionController: makeSC({ fail: { projections: new Error('secret-token') } }) })
  res = await call(h.route, { body: { op: 'read', sessionId: SESSION } })
  assert.equal(res.status, 500)
  assert.equal(JSON.stringify(res.body).includes('secret-token'), false)
  h = mount({})
  res = await call(h.route, { body: { op: 'read', sessionId: SESSION } })
  assert.equal(res.status, 503)
})

test('read reports only available capabilities and missing services return 503', async () => {
  const sc = makeSC({
    projections: { kind: 'sequenced', asOfSeq: 1, values: { timeline: null } },
    state: { running: false, active: false, queue: null, pendingInput: [] },
    omit: ['prompt', 'updateQueue', 'fork'],
  })
  const h = mount({ sessionController: sc })
  const res = await call(h.route, { body: { op: 'read', sessionId: SESSION } })
  assert.equal(res.status, 200)
  assert.deepEqual(res.body.work.capabilities, ['read'])
  assert.deepEqual(res.body.work.trees, [])
  assert.equal(res.body.work.treeId, null)
  assert.deepEqual(res.body.work.tasks, [])
  assert.deepEqual(res.body.work.reports, [])
  assert.equal(res.body.work.goal, null)
  assert.deepEqual(res.body.work.queue, [])
  const writes = [
    { op: 'task.priority', sessionId: SESSION, treeId: 't', taskId: 'k', priority: 'P0', confirmed: true },
    { op: 'task.pause', sessionId: SESSION, treeId: 't', taskId: 'k', confirmed: true },
    { op: 'task.resume', sessionId: SESSION, treeId: 't', taskId: 'k', confirmed: true },
    { op: 'goal.create', sessionId: SESSION, objective: 'x', maxGoalRounds: 1, confirmed: true },
    { op: 'goal.pause', sessionId: SESSION, goalId: 'g', revision: 1, confirmed: true },
    { op: 'goal.resume', sessionId: SESSION, goalId: 'g', revision: 1, confirmed: true },
    { op: 'queue.edit', sessionId: SESSION, itemId: 'q', text: 'x', confirmed: true },
    { op: 'queue.remove', sessionId: SESSION, itemId: 'q', confirmed: true },
    { op: 'session.fork', sessionId: SESSION, confirmed: true },
    { op: 'retry', sessionId: SESSION, failureSeq: 42, confirmed: true },
  ]
  for (const body of writes) {
    const blocked = await call(h.route, { body })
    assert.equal(blocked.status, 503, JSON.stringify(body))
    assert.equal(blocked.body.ok, false)
  }
})

test('goal operations need a live goal, exact latest ref and explicit activation; cold sessions stay read-only', async () => {
  const sc = makeSC({
    projections: { kind: 'sequenced', asOfSeq: 1, values: projectionValues({ goal: GOAL_PROJECTION }) },
    state: { running: false, active: false, queue: null, pendingInput: [] },
  })
  const goalParts = { current: LIVE_GOAL }
  const { goals } = makeGoals(goalParts)
  let h = mount({ sessionController: sc, goals })
  let res = await call(h.route, { body: { op: 'read', sessionId: SESSION } })
  assert.equal(res.body.work.goal.activation, undefined)
  assert.deepEqual(res.body.work.capabilities.filter(op => op.startsWith('goal.')), [])
  for (const body of [
    { op: 'goal.pause', sessionId: SESSION, goalId: 'goal-1', revision: 2, confirmed: true },
    { op: 'goal.resume', sessionId: SESSION, goalId: 'goal-1', revision: 2, confirmed: true },
    { op: 'goal.create', sessionId: SESSION, objective: 'Next', maxGoalRounds: 3, confirmed: true },
  ]) {
    res = await call(h.route, { body })
    assert.equal(res.status, 409)
    assert.equal(res.body.error.code, 'not-active')
  }
  assert.equal(goals.calls.length, 0)
  const agents = makeAgents({ id: 'agent-1' })
  h = mount({ sessionController: sc, agents, goals })
  res = await call(h.route, { body: { op: 'read', sessionId: SESSION } })
  assert.equal(res.body.work.goal.activation, 'armed')
  assert.deepEqual(res.body.work.capabilities.filter(op => op.startsWith('goal.')), ['read', 'goal.create', 'goal.pause', 'goal.resume'].filter(op => op.startsWith('goal.')))
  res = await call(h.route, { body: { op: 'goal.pause', sessionId: SESSION, goalId: 'goal-1', revision: 1, confirmed: true } })
  assert.equal(res.status, 409)
  assert.equal(res.body.error.code, 'stale')
  assert.equal(goals.calls.filter(entry => entry[0] === 'pause').length, 0)
  res = await call(h.route, { body: { op: 'goal.pause', sessionId: SESSION, goalId: 'goal-1', revision: 2 } })
  assert.equal(res.status, 400)
  assert.equal(res.body.error.code, 'confirmation-required')
  res = await call(h.route, { body: { op: 'goal.pause', sessionId: SESSION, goalId: 'goal-1', revision: 2, confirmed: true } })
  assert.deepEqual(res.body, { ok: true, outcome: 'updated' })
  assert.deepEqual(goals.calls.at(-1), ['pause', { id: 'agent-1' }, { id: 'goal-1', revision: 2 }])
  goalParts.current = { ...LIVE_GOAL, phase: 'paused', activation: 'disarmed' }
  goals.calls.length = 0
  res = await call(h.route, { body: { op: 'goal.resume', sessionId: SESSION, goalId: 'goal-1', revision: 2, confirmed: true } })
  assert.deepEqual(res.body, { ok: true, outcome: 'updated' })
  assert.deepEqual(goals.calls.at(-1), ['resume', { id: 'agent-1' }, { id: 'goal-1', revision: 2 }])
  const noActivation = { ...goalParts.current }
  delete noActivation.activation
  goalParts.current = noActivation
  goals.calls.length = 0
  res = await call(h.route, { body: { op: 'goal.pause', sessionId: SESSION, goalId: 'goal-1', revision: 2, confirmed: true } })
  assert.equal(res.status, 409)
  assert.equal(res.body.error.code, 'not-active')
  assert.equal(goals.calls.filter(entry => entry[0] === 'pause').length, 0)
})

test('goal create validates rounds, never replaces unfinished goals and maps service errors safely', async () => {
  const sc = makeSC({
    projections: { kind: 'sequenced', asOfSeq: 1, values: projectionValues({ goal: GOAL_PROJECTION }) },
    state: { running: false, active: true, queue: null, pendingInput: [] },
  })
  const agents = makeAgents({ id: 'agent-1' })
  const goalParts = { current: LIVE_GOAL }
  const { goals } = makeGoals(goalParts)
  const h = mount({ sessionController: sc, agents, goals })
  for (const body of [
    { op: 'goal.create', sessionId: SESSION, objective: 'x', maxGoalRounds: 13, confirmed: true },
    { op: 'goal.create', sessionId: SESSION, objective: 'x', maxGoalRounds: 0, confirmed: true },
    { op: 'goal.create', sessionId: SESSION, objective: 'x', maxGoalRounds: 1.5, confirmed: true },
    { op: 'goal.create', sessionId: SESSION, objective: '   ', maxGoalRounds: 2, confirmed: true },
  ]) {
    const res = await call(h.route, { body })
    assert.equal(res.status, 400, JSON.stringify(body))
  }
  let res = await call(h.route, { body: { op: 'goal.create', sessionId: SESSION, objective: 'Finish', maxGoalRounds: 3, confirmed: true } })
  assert.equal(res.status, 409)
  assert.equal(res.body.error.code, 'conflict')
  assert.equal(goals.calls.filter(entry => entry[0] === 'create').length, 0)
  goalParts.current = { ...LIVE_GOAL, phase: 'complete' }
  res = await call(h.route, { body: { op: 'goal.create', sessionId: SESSION, objective: '  Finish  ', maxGoalRounds: 3, confirmed: true } })
  assert.deepEqual(res.body, { ok: true, outcome: 'updated' })
  assert.deepEqual(goals.calls.filter(entry => entry[0] === 'create').at(-1).slice(1), [{ id: 'agent-1' }, { objective: 'Finish', maxGoalRounds: 3 }])
  const failingParts = { current: LIVE_GOAL, fail: { pause: Object.assign(new Error('secret-goal'), { code: 'GOAL_STALE_REVISION' }) } }
  const failing = makeGoals(failingParts)
  const h2 = mount({ sessionController: sc, agents, goals: failing.goals })
  res = await call(h2.route, { body: { op: 'goal.pause', sessionId: SESSION, goalId: 'goal-1', revision: 2, confirmed: true } })
  assert.equal(res.status, 409)
  assert.equal(res.body.error.code, 'stale')
  assert.equal(JSON.stringify(res.body).includes('secret-goal'), false)
})

test('task priority maps to timeline priority and stale or private failures stay safe', async () => {
  const timeline = makeTimeline({})
  const sc = makeSC({})
  const h = mount({ sessionController: sc, timeline })
  let res = await call(h.route, { body: { op: 'task.priority', sessionId: SESSION, treeId: 'tree-1', taskId: 't1', priority: 'P0', confirmed: true } })
  assert.deepEqual(res.body, { ok: true, outcome: 'updated' })
  assert.deepEqual(timeline.calls[0], { action: 'priority', sessionId: SESSION, tree: 'tree-1', task: 't1', priority: 'P0' })
  timeline.calls.length = 0
  res = await call(h.route, { body: { op: 'task.priority', sessionId: SESSION, treeId: 'tree-1', taskId: 't1', priority: null, confirmed: true } })
  assert.equal(res.status, 200)
  assert.equal(timeline.calls[0].priority, null)
  timeline.calls.length = 0
  for (const body of [
    { op: 'task.priority', sessionId: SESSION, treeId: 'tree-1', taskId: 't1', priority: 'P4', confirmed: true },
    { op: 'task.priority', sessionId: SESSION, treeId: 'tree-1', taskId: 't1', confirmed: true },
  ]) {
    res = await call(h.route, { body })
    assert.equal(res.status, 400)
  }
  assert.equal(timeline.calls.length, 0)
  const stale = makeTimeline({ fail: new Error('Unknown available Timeline task secret') })
  const h2 = mount({ sessionController: sc, timeline: stale })
  res = await call(h2.route, { body: { op: 'task.priority', sessionId: SESSION, treeId: 'tree-1', taskId: 'gone', priority: 'P1', confirmed: true } })
  assert.equal(res.status, 409)
  assert.equal(res.body.error.code, 'stale')
  assert.equal(JSON.stringify(res.body).includes('secret'), false)
  const broken = makeTimeline({ fail: new Error('secret-password') })
  const h3 = mount({ sessionController: sc, timeline: broken })
  res = await call(h3.route, { body: { op: 'task.priority', sessionId: SESSION, treeId: 'tree-1', taskId: 't1', priority: 'P1', confirmed: true } })
  assert.equal(res.status, 500)
  assert.equal(JSON.stringify(res.body).includes('secret-password'), false)
})

test('task pause and resume save a control request, deliver it and report unknown delivery once', async () => {
  const timeline = makeTimeline({ dispatch: true })
  const sc = makeSC({ state: { running: false, queue: null, pendingInput: [] } })
  const h = mount({ sessionController: sc, timeline })
  let res = await call(h.route, { body: { op: 'task.pause', sessionId: SESSION, treeId: 'tree-1', taskId: 't1', confirmed: true } })
  assert.deepEqual(res.body, { ok: true, outcome: 'requested' })
  assert.equal(timeline.calls[0].action, 'control')
  assert.equal(timeline.calls[0].intent, 'pause')
  assert.deepEqual(timeline.calls[0].target, { kind: 'task', tree: 'tree-1', task: 't1' })
  assert.equal(typeof timeline.calls[0].id, 'string')
  assert.equal(timeline.calls.some(call => call.action === 'priority'), false)
  const promptCall = sc.calls.find(entry => entry[0] === 'prompt')[1]
  assert.equal(promptCall.mode, 'queue')
  assert.equal(promptCall.content[0].type, 'text')
  assert.match(promptCall.content[0].text, /Timeline/)
  assert.match(promptCall.content[0].text, /Task: Task \(t1\)/)
  assert.match(promptCall.content[0].text, /Plan: Plan \(tree-1\)/)
  assert.match(promptCall.content[0].text, /Discussion ref: note-0123456789abcdef/)
  assert.match(promptCall.content[0].text, /timeline_reply/)
  assert.deepEqual(timeline.calls[1], { action: 'delivery', sessionId: SESSION, id: 'note-0123456789abcdef', delivery: 'accepted' })
  timeline.calls.length = 0
  sc.calls.length = 0
  sc.state = async () => ({ running: true, queue: null, pendingInput: [] })
  res = await call(h.route, { body: { op: 'task.resume', sessionId: SESSION, treeId: 'tree-1', taskId: 't1', confirmed: true } })
  assert.equal(res.status, 200)
  assert.equal(sc.calls.find(entry => entry[0] === 'prompt')[1].mode, 'steer')
  timeline.parts.dispatch = false
  timeline.calls.length = 0
  sc.calls.length = 0
  res = await call(h.route, { body: { op: 'task.pause', sessionId: SESSION, treeId: 'tree-1', taskId: 't1', confirmed: true } })
  assert.deepEqual(res.body, { ok: true, outcome: 'requested' })
  assert.equal(sc.calls.filter(entry => entry[0] === 'prompt').length, 0)
  assert.equal(timeline.calls.length, 1)
  timeline.parts.dispatch = true
  const failingSC = makeSC({ state: { running: false, queue: null, pendingInput: [] }, fail: { prompt: new Error('secret upstream') } })
  const hFail = mount({ sessionController: failingSC, timeline })
  timeline.calls.length = 0
  res = await call(hFail.route, { body: { op: 'task.resume', sessionId: SESSION, treeId: 'tree-1', taskId: 't1', confirmed: true } })
  assert.equal(res.status, 200)
  assert.deepEqual(res.body, { ok: true, outcome: 'unknown' })
  assert.equal(JSON.stringify(res.body).includes('secret upstream'), false)
  assert.deepEqual(timeline.calls[1], { action: 'delivery', sessionId: SESSION, id: 'note-0123456789abcdef', delivery: 'unknown' })
  const scNoPrompt = makeSC({ omit: ['prompt'] })
  const hNoPrompt = mount({ sessionController: scNoPrompt, timeline })
  timeline.calls.length = 0
  res = await call(hNoPrompt.route, { body: { op: 'task.pause', sessionId: SESSION, treeId: 'tree-1', taskId: 't1', confirmed: true } })
  assert.equal(res.status, 503)
  assert.equal(timeline.calls.length, 0)
})

test('queue edit rebuilds only pending editable text and remove maps to updateQueue', async () => {
  const long = 'z'.repeat(4001)
  const state = {
    running: false, active: true, pendingInput: [],
    queue: [
      { id: 'q1', placement: 'queued', content: [{ type: 'text', text: 'hello' }] },
      { id: 'q2', placement: 'queued', content: [{ type: 'image', attachment: {} }] },
      { id: 'q3', placement: 'queued', content: [{ type: 'text', text: long }] },
      { id: 'q4', placement: 'steering', content: [{ type: 'text', text: 'hello ' }, { type: 'text', text: 'world' }] },
    ],
  }
  const values = projectionValues({ conversationContinuation: null })
  const sc = makeSC({ projections: { kind: 'sequenced', asOfSeq: 1, values }, state })
  const h = mount({ sessionController: sc })
  let res = await call(h.route, { body: { op: 'read', sessionId: SESSION } })
  assert.equal(res.status, 200)
  assert.deepEqual(res.body.work.queue, [
    { id: 'q1', placement: 'queued', text: 'hello', editable: true },
    { id: 'q2', placement: 'queued', text: '', editable: false },
    { id: 'q3', placement: 'queued', text: `${long.slice(0, 4000)}…`, editable: false },
    { id: 'q4', placement: 'steering', text: 'hello world', editable: true },
  ])
  res = await call(h.route, { body: { op: 'queue.edit', sessionId: SESSION, itemId: 'q1', text: 'updated', confirmed: true } })
  assert.deepEqual(res.body, { ok: true, outcome: 'updated' })
  assert.deepEqual(sc.calls.filter(entry => entry[0] === 'updateQueue').at(-1)[1], {
    sessionId: SESSION, itemId: 'q1', action: { kind: 'edit', content: [{ type: 'text', text: 'updated' }] },
  })
  const updatesBefore = sc.calls.filter(entry => entry[0] === 'updateQueue').length
  for (const body of [
    { op: 'queue.edit', sessionId: SESSION, itemId: 'q2', text: 'x', confirmed: true },
    { op: 'queue.edit', sessionId: SESSION, itemId: 'q3', text: 'x', confirmed: true },
    { op: 'queue.edit', sessionId: SESSION, itemId: 'missing', text: 'x', confirmed: true },
  ]) {
    const rejected = await call(h.route, { body })
    assert.equal(rejected.status, 409, JSON.stringify(body))
    assert.equal(rejected.body.ok, false)
  }
  for (const body of [
    { op: 'queue.edit', sessionId: SESSION, itemId: 'q1', text: '   ', confirmed: true },
    { op: 'queue.edit', sessionId: SESSION, itemId: 'q1', text: 'y'.repeat(4001), confirmed: true },
    { op: 'queue.edit', sessionId: SESSION, itemId: 'q1', text: 'x' },
  ]) {
    const rejected = await call(h.route, { body })
    assert.equal(rejected.status, 400)
  }
  assert.equal(sc.calls.filter(entry => entry[0] === 'updateQueue').length, updatesBefore)
  res = await call(h.route, { body: { op: 'queue.remove', sessionId: SESSION, itemId: 'q2', confirmed: true } })
  assert.deepEqual(res.body, { ok: true, outcome: 'updated' })
  assert.deepEqual(sc.calls.filter(entry => entry[0] === 'updateQueue').at(-1)[1], {
    sessionId: SESSION, itemId: 'q2', action: { kind: 'remove' },
  })
  const staleSC = makeSC({
    projections: { kind: 'sequenced', asOfSeq: 1, values },
    state,
    fail: { updateQueue: Object.assign(new Error('secret-queue'), { code: 'session/queue-item-not-found' }) },
  })
  const hStale = mount({ sessionController: staleSC })
  res = await call(hStale.route, { body: { op: 'queue.edit', sessionId: SESSION, itemId: 'q1', text: 'new', confirmed: true } })
  assert.equal(res.status, 409)
  assert.equal(res.body.error.code, 'stale')
  assert.equal(JSON.stringify(res.body).includes('secret-queue'), false)
  res = await call(hStale.route, { body: { op: 'queue.remove', sessionId: SESSION, itemId: 'q1', confirmed: true } })
  assert.equal(res.status, 409)
  const leakSC = makeSC({
    projections: { kind: 'sequenced', asOfSeq: 1, values },
    state,
    fail: { updateQueue: new Error('secret-token') },
  })
  const hLeak = mount({ sessionController: leakSC })
  res = await call(hLeak.route, { body: { op: 'queue.remove', sessionId: SESSION, itemId: 'q1', confirmed: true } })
  assert.equal(res.status, 500)
  assert.equal(JSON.stringify(res.body).includes('secret-token'), false)
})

test('session fork defaults to completed turn, validates atSeq and returns only childId', async () => {
  const sc = makeSC({})
  const h = mount({ sessionController: sc })
  let res = await call(h.route, { body: { op: 'session.fork', sessionId: SESSION, confirmed: true } })
  assert.deepEqual(res.body, { ok: true, outcome: 'forked', childId: 'child-1' })
  assert.deepEqual(sc.calls.find(entry => entry[0] === 'fork')[1], { sessionId: SESSION })
  res = await call(h.route, { body: { op: 'session.fork', sessionId: SESSION, atSeq: 12, confirmed: true } })
  assert.equal(res.status, 200)
  assert.deepEqual(sc.calls.filter(entry => entry[0] === 'fork').at(-1)[1], { sessionId: SESSION, atSeq: 12 })
  for (const atSeq of [-1, 1.5, '12', null]) {
    res = await call(h.route, { body: { op: 'session.fork', sessionId: SESSION, atSeq, confirmed: true } })
    assert.equal(res.status, 400, String(atSeq))
  }
  res = await call(h.route, { body: { op: 'session.fork', sessionId: SESSION } })
  assert.equal(res.status, 400)
  const staleSC = makeSC({ fail: { fork: Object.assign(new Error('secret-fork'), { code: 'session/fork-unavailable' }) } })
  const hStale = mount({ sessionController: staleSC })
  res = await call(hStale.route, { body: { op: 'session.fork', sessionId: SESSION, confirmed: true } })
  assert.equal(res.status, 409)
  assert.equal(res.body.error.code, 'stale')
  assert.equal(JSON.stringify(res.body).includes('secret-fork'), false)
  const leakSC = makeSC({ fail: { fork: new Error('secret-token') } })
  const hLeak = mount({ sessionController: leakSC })
  res = await call(hLeak.route, { body: { op: 'session.fork', sessionId: SESSION, confirmed: true } })
  assert.equal(res.status, 500)
  assert.equal(JSON.stringify(res.body).includes('secret-token'), false)
})

test('retry requires idle session, empty queue and exact failure continuation seq', async () => {
  const values = projectionValues({ conversationContinuation: 42 })
  const idleState = { running: false, active: true, queue: [], pendingInput: [] }
  let sc = makeSC({ projections: { kind: 'sequenced', asOfSeq: 1, values }, state: idleState })
  let h = mount({ sessionController: sc })
  let res = await call(h.route, { body: { op: 'retry', sessionId: SESSION, failureSeq: 42, confirmed: true } })
  assert.deepEqual(res.body, { ok: true, outcome: 'requested' })
  const promptCall = sc.calls.find(entry => entry[0] === 'prompt')[1]
  assert.equal(promptCall.mode, 'queue')
  assert.deepEqual(promptCall.content, [])
  assert.equal(typeof promptCall.requestId, 'string')
  res = await call(h.route, { body: { op: 'retry', sessionId: SESSION, failureSeq: 41, confirmed: true } })
  assert.equal(res.status, 409)
  assert.equal(res.body.error.code, 'stale')
  for (const failureSeq of [-1, 1.5, '42']) {
    res = await call(h.route, { body: { op: 'retry', sessionId: SESSION, failureSeq, confirmed: true } })
    assert.equal(res.status, 400)
  }
  sc = makeSC({ projections: { kind: 'sequenced', asOfSeq: 1, values }, state: { ...idleState, running: true } })
  h = mount({ sessionController: sc })
  res = await call(h.route, { body: { op: 'retry', sessionId: SESSION, failureSeq: 42, confirmed: true } })
  assert.equal(res.status, 409)
  assert.equal(res.body.error.code, 'conflict')
  assert.equal(sc.calls.filter(entry => entry[0] === 'prompt').length, 0)
  sc = makeSC({ projections: { kind: 'sequenced', asOfSeq: 1, values }, state: { ...idleState, queue: [{ id: 'q1', placement: 'queued', content: [{ type: 'text', text: 'x' }] }] } })
  h = mount({ sessionController: sc })
  res = await call(h.route, { body: { op: 'retry', sessionId: SESSION, failureSeq: 42, confirmed: true } })
  assert.equal(res.status, 409)
  assert.equal(sc.calls.filter(entry => entry[0] === 'prompt').length, 0)
  sc = makeSC({ projections: { kind: 'sequenced', asOfSeq: 1, values }, state: { ...idleState, pendingInput: ['approval'] } })
  h = mount({ sessionController: sc })
  res = await call(h.route, { body: { op: 'retry', sessionId: SESSION, failureSeq: 42, confirmed: true } })
  assert.equal(res.status, 409)
  const inboxValues = projectionValues({
    conversationContinuation: 42,
    inbox: { 'next-turn': [{ id: 'q1', content: [{ type: 'text', text: 'x' }] }], 'next-step': [] },
  })
  sc = makeSC({ projections: { kind: 'sequenced', asOfSeq: 1, values: inboxValues }, state: { running: false, active: false, queue: null, pendingInput: [] } })
  h = mount({ sessionController: sc })
  res = await call(h.route, { body: { op: 'retry', sessionId: SESSION, failureSeq: 42, confirmed: true } })
  assert.equal(res.status, 409)
  assert.equal(sc.calls.filter(entry => entry[0] === 'prompt').length, 0)
  const noCont = projectionValues()
  delete noCont.conversationContinuation
  sc = makeSC({ projections: { kind: 'sequenced', asOfSeq: 1, values: noCont }, state: idleState })
  h = mount({ sessionController: sc })
  res = await call(h.route, { body: { op: 'retry', sessionId: SESSION, failureSeq: 42, confirmed: true } })
  assert.equal(res.status, 503)
  sc = makeSC({ projections: { kind: 'sequenced', asOfSeq: 1, values }, state: idleState, fail: { prompt: Object.assign(new Error('secret-retry'), { code: 'session/agent-busy' }) } })
  h = mount({ sessionController: sc })
  res = await call(h.route, { body: { op: 'retry', sessionId: SESSION, failureSeq: 42, confirmed: true } })
  assert.equal(res.status, 409)
  assert.equal(res.body.error.code, 'conflict')
  assert.equal(JSON.stringify(res.body).includes('secret-retry'), false)
})

test('a peer revoked while the body was in transit cannot submit a command', async () => {
  const controller = new AbortController()
  const peer = { principal: {kind: 'owner'}, signal: controller.signal }
  const sc = makeSC()
  const {route} = mount({sessionController: sc})
  const body = {op: 'session.fork', sessionId: SESSION, confirmed: true}
  const req = makeReq({body})
  const iterator = req[Symbol.asyncIterator].bind(req)
  req[Symbol.asyncIterator] = async function *() { yield* iterator(); controller.abort() }
  const res = makeRes()
  await route.handler(req, res, peer)
  assert.equal(res.statusCode, 403)
  for (const headers of [{'sec-fetch-site': 'same-site'}, {origin: 'https://127.0.0.1:3080'}]) {
    assert.equal((await call(route, {headers,body})).status, 403)
  }
  assert.equal(sc.calls.length, 0)
})
