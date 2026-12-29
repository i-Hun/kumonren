type Links = ReadonlyMap<string, readonly string[]>

export function reachable(links: Links, start: string) {
  const found = new Set<string>()
  const pending = [start]
  while (pending.length) {
    for (const id of links.get(pending.pop()!) ?? []) {
      if (found.has(id)) continue
      found.add(id)
      pending.push(id)
    }
  }
  return found
}

interface Dependency {
  id: string
  status: string
  waits_for: readonly string[]
}

/** The hub guarantees a DAG. Hidden prerequisites do not create phantom columns. */
export function boardGraph<T extends Dependency>(tasks: readonly T[], root = '') {
  const all = new Map(tasks.map((task) => [task.id, task]))
  const parents = new Map<string, string[]>()
  for (const task of tasks)
    parents.set(
      task.id,
      task.waits_for.filter((id) => all.has(id)),
    )
  if (root && all.has(root)) {
    const project = reachable(parents, root).add(root)
    for (const id of all.keys()) {
      if (!project.has(id)) {
        all.delete(id)
        parents.delete(id)
      }
    }
  }

  const children = new Map<string, string[]>()
  const blockers = new Map<string, number>()
  const remaining = new Map<string, number>()
  const ready: string[] = []
  for (const [id, waits] of parents) {
    remaining.set(id, waits.length)
    if (!waits.length) ready.push(id)
    const status = all.get(id)!.status
    for (const parent of waits) {
      const next = children.get(parent) ?? []
      next.push(id)
      children.set(parent, next)
      if (status !== 'cancelled' && status !== 'done' && all.get(parent)!.status !== 'done')
        blockers.set(parent, (blockers.get(parent) ?? 0) + 1)
    }
  }

  // Visit each edge once. A child enters the queue only after its longest path is known.
  const depth = new Map<string, number>()
  for (const id of ready) {
    const step = (depth.get(id) ?? 0) + 1
    for (const child of children.get(id) ?? []) {
      depth.set(child, Math.max(step, depth.get(child) ?? 0))
      const left = remaining.get(child)! - 1
      remaining.set(child, left)
      if (!left) ready.push(child)
    }
  }
  const columns: T[][] = []
  for (const task of all.values()) {
    const column = (columns[depth.get(task.id) ?? 0] ??= [])
    column.push(task)
  }
  return { cards: all, columns, children, parents, blockers }
}
