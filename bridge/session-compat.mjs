/** Adapt only the two legacy read operations of the existing native watch service.
 * The caller retains its own access checks, session visibility and event compactor.
 * This helper neither binds a port nor registers a new endpoint. */
export async function searchSessions(controller, request, signal) {
  if (typeof controller.searchStream !== "function") {
    if (typeof controller.search !== "function") throw new Error("search is disabled")
    return controller.search(request, signal)
  }
  const items = []
  const seen = new Set()
  let overflow = false
  for await (const frame of controller.searchStream({ query: request.query, archived: "exclude" }, signal)) {
    signal.throwIfAborted()
    if (frame.type === "matches") {
      for (const item of frame.items ?? []) {
        if (!item?.sessionId || seen.has(item.sessionId)) continue
        if (items.length >= 20) { overflow = true; break }
        seen.add(item.sessionId)
        items.push({ sessionId: item.sessionId, snippet: String(item.snippet ?? "").slice(0, 480) })
      }
    } else if (frame.type === "done") {
      if (frame.available === false) throw new Error("search is disabled")
      return { items, hasMore: overflow || frame.hasMore === true, complete: frame.complete !== false }
    }
  }
  throw new Error("search did not complete")
}

export async function historyPage(controller, request, signal) {
  if (typeof controller.events === "function") return controller.events(request, signal)
  if (typeof controller.page === "function") return controller.page(request, signal)
  throw new Error("session history unavailable")
}
