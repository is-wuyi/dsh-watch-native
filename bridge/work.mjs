import { randomUUID } from 'node:crypto'

const ROUTE_PATH = '/plugins/dsh-watch-work/v1'
const MAX_BODY = 64 * 1024
const MAX_QUEUE_TEXT = 4000
const READ_TIMEOUT_MS = 10000
const PROMPT_TIMEOUT_MS = 15000
const OPS = ['read', 'goal.create', 'goal.pause', 'goal.resume', 'task.priority', 'task.pause', 'task.resume', 'queue.edit', 'queue.remove', 'session.fork', 'retry']
const PRIORITIES = new Set(['P0', 'P1', 'P2', 'P3'])
const PAUSE_REQUEST = 'At a safe checkpoint, pause active and pending tasks in this scope and record why. Keep saved progress and existing blockers. Continue other requested work if any, or finish the turn.'
const RESUME_REQUEST = 'Continue the selected work, preserving progress. Check blocked dependencies and activate an eligible leaf before working.'
const CONTROL_REPLY_REQUEST = 'Record any task state changes. Use the reply reference with timeline_reply to report the outcome or blocker.'

class HttpError extends Error {
  constructor(status, code, message) {
    super(message)
    this.status = status
    this.code = code
  }
}
function fail(status, code, message) { throw new HttpError(status, code, message) }
function isObject(value) { return typeof value === 'object' && value !== null && !Array.isArray(value) }
function service(ctx, name) {
  try {
    if (typeof ctx?.get === 'function') {
      const value = ctx.get(name)
      if (value !== undefined) return value
    }
  } catch {}
  try { return ctx?.[name] } catch { return undefined }
}
function header(req, name) {
  const headers = req?.headers
  if (!headers) return undefined
  if (typeof headers.get === 'function') {
    const value = headers.get(name)
    return typeof value === 'string' ? value : undefined
  }
  let value = headers[name]
  if (value === undefined) {
    const key = Object.keys(headers).find(candidate => candidate.toLowerCase() === name)
    if (key !== undefined) value = headers[key]
  }
  if (Array.isArray(value)) value = value[0]
  return typeof value === 'string' ? value : undefined
}
function trustedSource(req) {
  const site = header(req, 'sec-fetch-site')
  if (site !== undefined && !['same-origin', 'none'].includes(site.trim().toLowerCase())) return false
  const origin = header(req, 'origin')
  if (origin === undefined) return true
  const host = header(req, 'host')
  if (host === undefined || host.trim() === '') return false
  try {
    const parsed = new URL(origin.trim())
    const scheme = req.socket?.encrypted ? 'https:' : 'http:'
    if (parsed.protocol !== scheme || parsed.username || parsed.password) return false
    const target = new URL(`${parsed.protocol}//${host.trim()}`)
    return parsed.host === target.host
  } catch { return false }
}
function send(res, status, payload, extraHeaders) {
  try {
    res.statusCode = status
    res.setHeader('content-type', 'application/json; charset=utf-8')
    res.setHeader('cache-control', 'no-store')
    if (extraHeaders) for (const [name, value] of Object.entries(extraHeaders)) res.setHeader(name, value)
    res.end(JSON.stringify(payload))
  } catch {}
}
async function readBody(req) {
  const chunks = []
  let size = 0
  for await (const chunk of req) {
    const buffer = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk)
    size += buffer.byteLength
    if (size > MAX_BODY) {
      try { req.resume?.() } catch {}
      return null
    }
    chunks.push(buffer)
  }
  return Buffer.concat(chunks, size).toString('utf8')
}
function translateError(error) {
  if (error instanceof HttpError) return error
  const code = typeof error?.code === 'string' ? error.code : ''
  switch (code) {
    case 'session/not-found': return new HttpError(404, 'not-found', 'session not found')
    case 'session/queue-item-not-found': return new HttpError(409, 'stale', 'queue item is no longer pending')
    case 'session/fork-unavailable': return new HttpError(409, 'stale', 'session fork is unavailable')
    case 'session/migration-required': return new HttpError(409, 'stale', 'session requires migration')
    case 'session/agent-busy': return new HttpError(409, 'conflict', 'session is not ready for this operation')
    case 'session/writer-held': return new HttpError(409, 'conflict', 'session is busy')
    case 'session/steer-unavailable': return new HttpError(409, 'conflict', 'queue item cannot be steered')
    case 'gateway/bad-request': return new HttpError(400, 'bad-request', 'invalid request')
    case 'session/attachment-invalid': return new HttpError(400, 'bad-request', 'queue edit accepts text only')
    case 'GOAL_STALE_REVISION': return new HttpError(409, 'stale', 'goal revision is stale')
    case 'GOAL_NOT_FOUND': return new HttpError(409, 'stale', 'goal is not current')
    case 'GOAL_ALREADY_EXISTS': return new HttpError(409, 'conflict', 'a goal is already in progress')
    case 'GOAL_INVALID_TRANSITION': return new HttpError(409, 'conflict', 'goal transition is not allowed')
    case 'GOAL_AGENT_NOT_LIVE': return new HttpError(409, 'not-active', 'session is not active')
    case 'GOAL_INVALID_OBJECTIVE':
    case 'GOAL_INVALID_MAX_ROUNDS':
    case 'GOAL_INVALID_EDIT':
    case 'GOAL_INVALID_BLOCK_REASON': return new HttpError(400, 'bad-request', 'invalid goal request')
    case 'TIMELINE_PERSISTENCE': return new HttpError(503, 'unavailable', 'timeline storage is unavailable')
    default: break
  }
  const message = typeof error?.message === 'string' ? error.message : ''
  if (message.includes('Unknown available Timeline task')) return new HttpError(409, 'stale', 'timeline task is no longer available')
  if (message.includes('Open the conversation before editing Timeline') || message.includes('Timeline requires a live session') || message.includes('Timeline requires durable session persistence') || message.includes('No Session persistence listener')) return new HttpError(409, 'not-active', 'session is not active for timeline edits')
  if (message.includes('Timeline could not save the Session')) return new HttpError(503, 'unavailable', 'timeline storage is unavailable')
  if (message.includes('A request identity cannot be reused') || message.includes('An annotation identity cannot be reused')) return new HttpError(409, 'conflict', 'timeline request conflict')
  return new HttpError(500, 'internal', 'internal error')
}
function requireSessionId(body) {
  if (typeof body.sessionId !== 'string' || body.sessionId.length < 1 || body.sessionId.length > 256) fail(400, 'bad-request', 'sessionId must be a non-empty string')
  return body.sessionId
}
function requireId(value, name) {
  if (typeof value !== 'string' || value.length < 1 || value.length > 256) fail(400, 'bad-request', `${name} must be a non-empty string`)
  return value
}
function isSeq(value) { return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0 }

async function readProjections(sc, sessionId) {
  if (!sc || typeof sc.projections !== 'function') fail(503, 'unavailable', 'session service is unavailable')
  let result
  try { result = await sc.projections({ sessionId }, AbortSignal.timeout(READ_TIMEOUT_MS)) } catch (error) { throw translateError(error) }
  if (result === null) fail(404, 'not-found', 'session not found')
  if (result?.kind === 'migration-required') fail(409, 'stale', 'session requires migration')
  if (result?.kind !== 'sequenced' || !isObject(result.values)) fail(503, 'unavailable', 'session projections are unavailable')
  return result
}
async function readSessionState(sc, sessionId) {
  if (!sc || typeof sc.state !== 'function') fail(503, 'unavailable', 'session state is unavailable')
  let state
  try { state = await sc.state({ sessionId }, AbortSignal.timeout(READ_TIMEOUT_MS)) } catch (error) { throw translateError(error) }
  if (!isObject(state)) fail(503, 'unavailable', 'session state is unavailable')
  return state
}
async function safeState(sc, sessionId) {
  try {
    if (!sc || typeof sc.state !== 'function') return undefined
    const state = await sc.state({ sessionId }, AbortSignal.timeout(READ_TIMEOUT_MS))
    return isObject(state) ? state : undefined
  } catch { return undefined }
}
function queueFrom(values, state) {
  if (Array.isArray(state?.queue)) {
    const items = []
    for (const item of state.queue) {
      if (!isObject(item) || typeof item.id !== 'string' || item.id.length === 0) continue
      items.push({ id: item.id, placement: typeof item.placement === 'string' ? item.placement : 'queued', content: item.content })
    }
    return items
  }
  const inbox = values?.inbox
  if (!isObject(inbox)) return []
  const items = []
  for (const message of Array.isArray(inbox['next-turn']) ? inbox['next-turn'] : []) {
    if (!isObject(message) || typeof message.id !== 'string') continue
    items.push({ id: message.id, placement: 'queued', content: message.content })
  }
  for (const message of Array.isArray(inbox['next-step']) ? inbox['next-step'] : []) {
    if (!isObject(message) || typeof message.id !== 'string') continue
    items.push({ id: message.id, placement: message.source?.kind === 'user' ? 'steering' : 'context', content: message.content })
  }
  return items
}
function describeContent(content) {
  if (!Array.isArray(content)) return { text: '', editable: false }
  let pureText = true
  const parts = []
  for (const block of content) {
    if (!isObject(block) || block.type !== 'text' || typeof block.text !== 'string') {
      pureText = false
      continue
    }
    parts.push(block.text)
  }
  const full = parts.join('')
  const editable = pureText && content.length > 0 && full.trim().length > 0 && full.length <= MAX_QUEUE_TEXT
  const text = full.length <= MAX_QUEUE_TEXT ? full : `${full.slice(0, MAX_QUEUE_TEXT)}…`
  return { text, editable }
}
function liveAgent(ctx, sessionId) {
  const agents = service(ctx, 'agents')
  if (!agents || typeof agents.get !== 'function') return undefined
  try { return agents.get(sessionId) } catch { return undefined }
}
function readLiveGoal(ctx, agent) {
  if (!agent) return undefined
  const goals = service(ctx, 'goals')
  if (!goals || typeof goals.get !== 'function') return undefined
  try { return goals.get(agent) } catch { return undefined }
}
function reportSummary(summary) {
  if (typeof summary === 'string') return summary
  if (!isObject(summary)) return ''
  const parts = []
  for (const key of ['progress', 'uncertainties', 'userActions']) {
    const list = summary[key]
    if (!Array.isArray(list)) continue
    for (const item of list) if (typeof item === 'string' && item.trim() !== '') parts.push(item)
  }
  return parts.join('\n')
}
function compactGoal(values, liveView) {
  const projection = values.goal
  if (!isObject(projection) || !isObject(projection.goal)) return null
  const goal = projection.goal
  if (typeof goal.id !== 'string' || goal.id.length === 0) return null
  const live = isObject(liveView) && liveView.id === goal.id && (liveView.activation === 'armed' || liveView.activation === 'disarmed') ? liveView : null
  const result = {
    id: goal.id,
    revision: typeof goal.revision === 'number' && Number.isFinite(goal.revision) ? goal.revision : 0,
    objective: typeof goal.objective === 'string' ? goal.objective : '',
    phase: typeof goal.phase === 'string' ? goal.phase : '',
    roundsStarted: typeof projection.roundsStarted === 'number' && Number.isFinite(projection.roundsStarted) ? projection.roundsStarted : (live && typeof live.roundsStarted === 'number' ? live.roundsStarted : 0),
    maxGoalRounds: typeof goal.maxGoalRounds === 'number' && Number.isFinite(goal.maxGoalRounds) ? goal.maxGoalRounds : 0,
  }
  if (live) result.activation = live.activation
  const blocked = isObject(goal.blockedReason) ? goal.blockedReason : (live && isObject(live.blockedReason) ? live.blockedReason : undefined)
  if (blocked) {
    if (typeof blocked.message === 'string' && blocked.message.trim() !== '') result.reason = blocked.message.trim()
    else if (typeof blocked.code === 'string' && blocked.code.trim() !== '') result.reason = blocked.code.trim()
  }
  return result
}
function capabilitiesFor(ctx, sc, values, live, liveGoal) {
  const available = new Set(['read'])
  const timeline = service(ctx, 'timeline')
  const timelineEdit = !!timeline && typeof timeline.edit === 'function'
  const prompt = typeof sc?.prompt === 'function'
  const goals = service(ctx, 'goals')
  const goalLive = isObject(liveGoal) && (liveGoal.activation === 'armed' || liveGoal.activation === 'disarmed')
  if (timelineEdit) available.add('task.priority')
  if (timelineEdit && prompt) {
    available.add('task.pause')
    available.add('task.resume')
  }
  if (goals && live) {
    const get = typeof goals.get === 'function'
    if (get && typeof goals.create === 'function') available.add('goal.create')
    if (goalLive && get && typeof goals.pause === 'function') available.add('goal.pause')
    if (goalLive && get && typeof goals.resume === 'function') available.add('goal.resume')
  }
  if (typeof sc?.updateQueue === 'function') {
    available.add('queue.edit')
    available.add('queue.remove')
  }
  if (typeof sc?.fork === 'function') available.add('session.fork')
  if (prompt && Object.prototype.hasOwnProperty.call(values, 'conversationContinuation')) available.add('retry')
  return OPS.filter(op => available.has(op))
}

async function readWork(ctx, body) {
  const sessionId = requireSessionId(body)
  const sc = service(ctx, 'sessionController')
  if (!sc || typeof sc.projections !== 'function' || typeof sc.state !== 'function') fail(503, 'unavailable', 'session service is unavailable')
  const projections = await readProjections(sc, sessionId)
  const state = await readSessionState(sc, sessionId)
  const values = projections.values
  const timeline = isObject(values.timeline) ? values.timeline : null
  const rawTrees = timeline && Array.isArray(timeline.trees) ? timeline.trees.filter(tree => isObject(tree) && typeof tree.id === 'string' && tree.id.length > 0) : []
  const trees = rawTrees.map(tree => ({ id: tree.id, title: typeof tree.title === 'string' ? tree.title : '' }))
  let selected = null
  if (body.treeId !== undefined && body.treeId !== null) {
    if (typeof body.treeId !== 'string' || body.treeId.length < 1 || body.treeId.length > 256) fail(400, 'bad-request', 'treeId must be a non-empty string')
    selected = rawTrees.find(tree => tree.id === body.treeId) ?? null
    if (selected === null) fail(404, 'tree-not-found', 'timeline tree not found')
  } else if (timeline && typeof timeline.activeTreeId === 'string') {
    selected = rawTrees.find(tree => tree.id === timeline.activeTreeId) ?? null
  }
  if (selected === null && rawTrees.length > 0) selected = rawTrees[0]
  const tasks = []
  if (selected && Array.isArray(selected.tasks)) {
    for (const task of selected.tasks) {
      if (!isObject(task) || typeof task.id !== 'string' || task.id.length === 0) continue
      const item = { id: task.id }
      if (typeof task.parent === 'string' && task.parent.length > 0) item.parent = task.parent
      item.title = typeof task.title === 'string' ? task.title : ''
      item.status = typeof task.status === 'string' ? task.status : ''
      if (Array.isArray(task.done) && task.done.length === 2 && task.done.every(value => typeof value === 'number' && Number.isFinite(value))) item.done = [task.done[0], task.done[1]]
      if (typeof task.note === 'string' && task.note.length > 0) item.note = task.note
      if (typeof task.priority === 'string' && PRIORITIES.has(task.priority)) item.priority = task.priority
      tasks.push(item)
    }
  }
  const reports = []
  if (timeline && Array.isArray(timeline.reports)) {
    for (const report of timeline.reports) {
      if (!isObject(report) || typeof report.id !== 'string' || report.id.length === 0) continue
      const at = typeof report.end === 'number' && Number.isFinite(report.end) ? report.end : (typeof report.createdAt === 'number' && Number.isFinite(report.createdAt) ? report.createdAt : 0)
      reports.push({ id: report.id, summary: reportSummary(report.summary), at })
    }
    reports.sort((a, b) => b.at - a.at)
  }
  const live = liveAgent(ctx, sessionId)
  const liveGoal = readLiveGoal(ctx, live)
  const work = {
    sessionId,
    capabilities: capabilitiesFor(ctx, sc, values, live !== undefined && live !== null, liveGoal),
    trees,
    treeId: selected ? selected.id : null,
    tasks,
    reports: reports.slice(0, 3),
    goal: compactGoal(values, liveGoal),
    queue: queueFrom(values, state).map(item => {
      const described = describeContent(item.content)
      return { id: item.id, placement: item.placement, text: described.text, editable: described.editable }
    }),
    running: state.running === true,
  }
  if (isSeq(values.conversationContinuation)) work.retrySeq = values.conversationContinuation
  return work
}

function requireTimeline(ctx) {
  const timeline = service(ctx, 'timeline')
  if (!timeline || typeof timeline.edit !== 'function') fail(503, 'unavailable', 'operation is unavailable')
  return timeline
}
function requireGoals(ctx, method) {
  const goals = service(ctx, 'goals')
  if (!goals || typeof goals.get !== 'function' || typeof goals[method] !== 'function') fail(503, 'unavailable', 'operation is unavailable')
  return goals
}
async function goalCreate(ctx, body, sessionId) {
  const goals = requireGoals(ctx, 'create')
  if (typeof body.objective !== 'string' || body.objective.trim().length === 0) fail(400, 'bad-request', 'objective must be a non-empty string')
  if (!Number.isSafeInteger(body.maxGoalRounds) || body.maxGoalRounds < 1 || body.maxGoalRounds > 12) fail(400, 'bad-request', 'maxGoalRounds must be an integer from 1 to 12')
  const agent = liveAgent(ctx, sessionId)
  if (agent === undefined || agent === null) fail(409, 'not-active', 'session is not active')
  let current
  try { current = goals.get(agent) } catch (error) { throw translateError(error) }
  if (current !== undefined && current !== null && (!isObject(current) || current.phase !== 'complete')) fail(409, 'conflict', 'a goal is already in progress')
  try { await goals.create(agent, { objective: body.objective.trim(), maxGoalRounds: body.maxGoalRounds }) } catch (error) { throw translateError(error) }
  return { ok: true, outcome: 'updated' }
}
async function goalPauseResume(ctx, body, sessionId, op) {
  const method = op === 'goal.pause' ? 'pause' : 'resume'
  const goals = requireGoals(ctx, method)
  const goalId = requireId(body.goalId, 'goalId')
  if (!Number.isSafeInteger(body.revision) || body.revision < 1) fail(400, 'bad-request', 'revision must be a positive integer')
  const agent = liveAgent(ctx, sessionId)
  if (agent === undefined || agent === null) fail(409, 'not-active', 'session is not active')
  let current
  try { current = goals.get(agent) } catch (error) { throw translateError(error) }
  if (!isObject(current)) fail(409, 'stale', 'goal is not current')
  if (current.activation !== 'armed' && current.activation !== 'disarmed') fail(409, 'not-active', 'goal activation is unavailable')
  if (current.id !== goalId || current.revision !== body.revision) fail(409, 'stale', 'goal revision is stale')
  try { await goals[method](agent, { id: goalId, revision: body.revision }) } catch (error) { throw translateError(error) }
  return { ok: true, outcome: 'updated' }
}
async function taskPriority(ctx, body, sessionId) {
  const timeline = requireTimeline(ctx)
  const treeId = requireId(body.treeId, 'treeId')
  const taskId = requireId(body.taskId, 'taskId')
  if (!Object.prototype.hasOwnProperty.call(body, 'priority')) fail(400, 'bad-request', 'priority is required')
  if (body.priority !== null && !PRIORITIES.has(body.priority)) fail(400, 'bad-request', 'priority must be P0, P1, P2, P3, or null')
  try { await timeline.edit({ action: 'priority', sessionId, tree: treeId, task: taskId, priority: body.priority }) } catch (error) { throw translateError(error) }
  return { ok: true, outcome: 'updated' }
}
async function taskControl(ctx, body, sessionId, intent) {
  const timeline = requireTimeline(ctx)
  const sc = service(ctx, 'sessionController')
  if (!sc || typeof sc.prompt !== 'function') fail(503, 'unavailable', 'operation is unavailable')
  const treeId = requireId(body.treeId, 'treeId')
  const taskId = requireId(body.taskId, 'taskId')
  const text = intent === 'pause' ? PAUSE_REQUEST : RESUME_REQUEST
  let result
  try {
    result = await timeline.edit({ action: 'control', sessionId, id: randomUUID(), intent, text, target: { kind: 'task', tree: treeId, task: taskId } })
  } catch (error) { throw translateError(error) }
  const annotation = isObject(result) && result.action === 'control' && isObject(result.annotation) ? result.annotation : null
  if (!annotation || typeof annotation.id !== 'string' || annotation.id.length === 0) fail(500, 'internal', 'internal error')
  if (result.dispatch !== true) return { ok: true, outcome: 'requested' }
  const state = await safeState(sc, sessionId)
  const running = state?.running === true
  const context = isObject(result.context) ? result.context : {}
  const treeTitle = typeof context.treeTitle === 'string' && context.treeTitle.length > 0 ? context.treeTitle : treeId
  const taskTitle = typeof context.taskTitle === 'string' && context.taskTitle.length > 0 ? context.taskTitle : taskId
  const promptText = [
    'Timeline · Work controls',
    '',
    `Task: ${taskTitle} (${taskId})`,
    `Plan: ${treeTitle} (${treeId})`,
    `Discussion ref: ${annotation.id}`,
    '',
    typeof annotation.text === 'string' ? annotation.text : text,
    CONTROL_REPLY_REQUEST,
  ].join('\n')
  let accepted = false
  try {
    const response = await sc.prompt({ requestId: randomUUID(), sessionId, mode: running ? 'steer' : 'queue', content: [{ type: 'text', text: promptText }] }, AbortSignal.timeout(PROMPT_TIMEOUT_MS))
    accepted = isObject(response) && response.accepted === true
  } catch { accepted = false }
  if (!accepted) {
    try { await timeline.edit({ action: 'delivery', sessionId, id: annotation.id, delivery: 'unknown' }) } catch {}
    return { ok: true, outcome: 'unknown' }
  }
  try { await timeline.edit({ action: 'delivery', sessionId, id: annotation.id, delivery: 'accepted' }) } catch {}
  return { ok: true, outcome: 'requested' }
}
async function queueEdit(ctx, body, sessionId) {
  const sc = service(ctx, 'sessionController')
  if (!sc || typeof sc.updateQueue !== 'function') fail(503, 'unavailable', 'operation is unavailable')
  const itemId = requireId(body.itemId, 'itemId')
  if (typeof body.text !== 'string' || body.text.trim().length === 0) fail(400, 'bad-request', 'text must be a non-empty string')
  if (body.text.length > MAX_QUEUE_TEXT) fail(400, 'bad-request', 'text is too long')
  const projections = await readProjections(sc, sessionId)
  const state = await readSessionState(sc, sessionId)
  const item = queueFrom(projections.values, state).find(candidate => candidate.id === itemId)
  if (!item) fail(409, 'stale', 'queue item is no longer pending')
  if (!describeContent(item.content).editable) fail(409, 'not-editable', 'queue item cannot be edited safely')
  let response
  try { response = await sc.updateQueue({ sessionId, itemId, action: { kind: 'edit', content: [{ type: 'text', text: body.text }] } }) } catch (error) { throw translateError(error) }
  if (!isObject(response) || response.accepted !== true) fail(500, 'internal', 'internal error')
  return { ok: true, outcome: 'updated' }
}
async function queueRemove(ctx, body, sessionId) {
  const sc = service(ctx, 'sessionController')
  if (!sc || typeof sc.updateQueue !== 'function') fail(503, 'unavailable', 'operation is unavailable')
  const itemId = requireId(body.itemId, 'itemId')
  let response
  try { response = await sc.updateQueue({ sessionId, itemId, action: { kind: 'remove' } }) } catch (error) { throw translateError(error) }
  if (!isObject(response) || response.accepted !== true) fail(500, 'internal', 'internal error')
  return { ok: true, outcome: 'updated' }
}
async function sessionFork(ctx, body, sessionId) {
  const sc = service(ctx, 'sessionController')
  if (!sc || typeof sc.fork !== 'function') fail(503, 'unavailable', 'operation is unavailable')
  const request = { sessionId }
  if (body.atSeq !== undefined) {
    if (!isSeq(body.atSeq)) fail(400, 'bad-request', 'atSeq must be a non-negative safe integer')
    request.atSeq = body.atSeq
  }
  let response
  try { response = await sc.fork(request) } catch (error) { throw translateError(error) }
  if (!isObject(response) || typeof response.sessionId !== 'string' || response.sessionId.length === 0) fail(500, 'internal', 'internal error')
  return { ok: true, outcome: 'forked', childId: response.sessionId }
}
async function retry(ctx, body, sessionId) {
  const sc = service(ctx, 'sessionController')
  if (!sc || typeof sc.prompt !== 'function') fail(503, 'unavailable', 'operation is unavailable')
  if (!isSeq(body.failureSeq)) fail(400, 'bad-request', 'failureSeq must be a non-negative safe integer')
  const projections = await readProjections(sc, sessionId)
  if (!Object.prototype.hasOwnProperty.call(projections.values, 'conversationContinuation')) fail(503, 'unavailable', 'operation is unavailable')
  const state = await readSessionState(sc, sessionId)
  if (projections.values.conversationContinuation !== body.failureSeq) fail(409, 'stale', 'failure is no longer retryable')
  if (state.running === true) fail(409, 'conflict', 'session is not idle')
  if (Array.isArray(state.pendingInput) && state.pendingInput.length > 0) fail(409, 'conflict', 'session is not idle')
  if (queueFrom(projections.values, state).length > 0) fail(409, 'conflict', 'queue must be empty to retry')
  let response
  try { response = await sc.prompt({ requestId: randomUUID(), sessionId, mode: 'queue', content: [] }, AbortSignal.timeout(PROMPT_TIMEOUT_MS)) } catch (error) { throw translateError(error) }
  if (!isObject(response) || response.accepted !== true) fail(500, 'internal', 'internal error')
  return { ok: true, outcome: 'requested' }
}
async function runWrite(ctx, body, op) {
  const sessionId = requireSessionId(body)
  switch (op) {
    case 'goal.create': return goalCreate(ctx, body, sessionId)
    case 'goal.pause': return goalPauseResume(ctx, body, sessionId, 'goal.pause')
    case 'goal.resume': return goalPauseResume(ctx, body, sessionId, 'goal.resume')
    case 'task.priority': return taskPriority(ctx, body, sessionId)
    case 'task.pause': return taskControl(ctx, body, sessionId, 'pause')
    case 'task.resume': return taskControl(ctx, body, sessionId, 'resume')
    case 'queue.edit': return queueEdit(ctx, body, sessionId)
    case 'queue.remove': return queueRemove(ctx, body, sessionId)
    case 'session.fork': return sessionFork(ctx, body, sessionId)
    case 'retry': return retry(ctx, body, sessionId)
    default: return fail(400, 'unknown-op', 'unknown operation')
  }
}
async function handle(ctx, req, res, peer) {
  try {
    if (!isObject(peer) || peer.principal?.kind !== 'owner' || !peer.signal || peer.signal.aborted !== false) {
      return send(res, 403, { ok: false, error: { code: 'forbidden', message: 'owner access required' } })
    }
    if (req?.method !== 'POST') return send(res, 405, { ok: false, error: { code: 'method-not-allowed', message: 'method not allowed' } }, { allow: 'POST' })
    if (!trustedSource(req)) return send(res, 403, { ok: false, error: { code: 'forbidden', message: 'cross-site request refused' } })
    const contentType = header(req, 'content-type')
    const essence = typeof contentType === 'string' ? contentType.split(';', 1)[0].trim().toLowerCase() : ''
    if (essence !== 'application/json') return send(res, 415, { ok: false, error: { code: 'unsupported-media-type', message: 'content-type must be application/json' } })
    let text
    try { text = await readBody(req) } catch { return send(res, 400, { ok: false, error: { code: 'bad-request', message: 'request body unreadable' } }) }
    if (text === null) return send(res, 413, { ok: false, error: { code: 'payload-too-large', message: 'request body is too large' } })
    let body
    try { body = JSON.parse(text) } catch { return send(res, 400, { ok: false, error: { code: 'bad-request', message: 'request body must be JSON' } }) }
    if (!isObject(body)) return send(res, 400, { ok: false, error: { code: 'bad-request', message: 'request body must be a JSON object' } })
    if (peer.signal.aborted) fail(403, 'forbidden', 'owner access required')
    const op = body.op
    if (typeof op !== 'string' || !OPS.includes(op)) return send(res, 400, { ok: false, error: { code: 'unknown-op', message: 'unknown operation' } })
    if (op === 'read') {
      const work = await readWork(ctx, body)
      return send(res, 200, { ok: true, work })
    }
    if (body.confirmed !== true) fail(400, 'confirmation-required', 'write operations require confirmed: true')
    const result = await runWrite(ctx, body, op)
    return send(res, 200, result)
  } catch (error) {
    const mapped = translateError(error)
    send(res, mapped.status, { ok: false, error: { code: mapped.code, message: mapped.message } })
  }
}

export function registerWatchWork(ctx) {
  const webServer = ctx?.webServer
  if (!webServer || typeof webServer.register !== 'function') throw new TypeError('registerWatchWork requires ctx.webServer.register')
  return webServer.register({
    kind: 'exact',
    path: ROUTE_PATH,
    auth: 'required',
    handler: (req, res, peer) => handle(ctx, req, res, peer),
  })
}
