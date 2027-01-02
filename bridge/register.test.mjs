import test from 'node:test'
import assert from 'node:assert/strict'
import { apply, inject } from './index.mjs'

test('bundle registers one protected route and releases it with its scope', () => {
  assert.deepEqual(inject, ['webServer', 'sessionController'])
  const routes = new Map()
  const effects = []
  apply({
    effect(start) { effects.push(start()) },
    webServer: { register(route) {
      routes.set(route.path, route)
      return () => routes.delete(route.path)
    } },
  })
  assert.equal(routes.size, 1)
  const route = routes.get('/plugins/dsh-watch-work/v1')
  assert.equal(route.kind, 'exact')
  assert.equal(route.auth, 'required')
  effects.forEach(dispose => dispose())
  assert.equal(routes.size, 0)
})
