import { registerWatchWork } from './work.mjs'

export const name = 'watch-work'
export const inject = ['webServer', 'sessionController']

export function apply(ctx) {
  ctx.effect(() => registerWatchWork(ctx), 'watch-work: signed-in owner route')
}
