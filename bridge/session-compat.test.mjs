import test from "node:test"
import assert from "node:assert/strict"
import { searchSessions, historyPage } from "./session-compat.mjs"

const signal = new AbortController().signal
const query = {query: "walk"}

test("streaming search only returns visible hit fields, joins batches, caps output and flags partial coverage", async () => {
  const sc = { async *searchStream(params, cancellation) {
    assert.deepEqual(params, {query: "walk", archived: "exclude"})
    assert.equal(cancellation, signal)
    yield {type: "matches", items: [{sessionId: "a", snippet: "first", data: "omit"}]}
    yield {type: "matches", items: [{sessionId: "a", snippet: "again"}, ...Array.from({length: 24}, (_, i) => ({sessionId: String(i)}))]}
    yield {type: "done", complete: false, available: true}
  }}
  const result = await searchSessions(sc, query, signal)
  assert.equal(result.items.length, 20)
  assert.deepEqual(result.items[0], {sessionId: "a", snippet: "first"})
  assert.equal(result.items[1].sessionId, "0")
  assert.equal(result.hasMore, true)
  assert.equal(result.complete, false)
})

test("disabled, interrupted and aborted search never masquerade as empty results", async () => {
  const unavailable = {async *searchStream() { yield {type: "done", available: false} }}
  await assert.rejects(searchSessions(unavailable, query, signal), /disabled/)
  await assert.rejects(searchSessions({async *searchStream() {}}, query, signal), /did not complete/)
  await assert.rejects(searchSessions(unavailable, query, AbortSignal.abort()), {name: "AbortError"})
})

test("history preserves the native cursor and limits on both versions", async () => {
  const request = {address: {kind: "session", sessionId: "s"}, beforeSeq: 23, maxMessages: 24}
  const result = {records: [{type:"event"}], hasMore: true}
  for (const method of ["events", "page"]) {
    const sc = {[method](args, sig) { assert.equal(sig, signal); assert.equal(args, request); return result }}
    assert.equal(await historyPage(sc, request, signal), result)
  }
  const sc = {search(options, sig) { assert.equal(sig, signal); assert.equal(options, query); return {items: []} }}
  assert.deepEqual(await searchSessions(sc, query, signal), {items: []})
})
