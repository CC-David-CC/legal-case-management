/**
 * Storage backends. The store only talks to this interface:
 *
 *   loadMeta()                 -> { [collection]: version }
 *   loadCollection(name)       -> record[]
 *   loadSettings()             -> object | null
 *   putRecords(name, records)  -> void
 *   deleteRecords(name, ids)   -> void
 *   saveSettings(settings)     -> void
 *   bumpVersions(names)        -> { [collection]: version } (whole map)
 *   nextNumber(kind, atLeast)  -> integer, atomically increasing, >= atLeast
 *
 */

/**
 * In-memory backend for case projects and tests. Several stores can
 * share one instance to exercise concurrent changes during tests.
 */
export function createMemoryBackend(seed = {}) {
  const data = new Map();
  let settings = seed.settings ? structuredClone(seed.settings) : null;
  const meta = {};
  const seq = {};
  for (const [name, records] of Object.entries(seed.collections || {})) {
    const m = new Map();
    for (const r of records) m.set(r.id, structuredClone(r));
    data.set(name, m);
  }
  const coll = (name) => {
    if (!data.has(name)) data.set(name, new Map());
    return data.get(name);
  };
  let failing = false;
  const guard = () => {
    if (failing) throw Object.assign(new Error('offline'), { code: 'network' });
  };
  return {
    kind: 'memory',
    setFailing(v) {
      failing = v;
    },
    peek(name) {
      return [...coll(name).values()];
    },
    async loadMeta() {
      guard();
      return { ...meta };
    },
    async loadCollection(name) {
      guard();
      return [...coll(name).values()].map((r) => structuredClone(r));
    },
    async loadSettings() {
      guard();
      return settings ? structuredClone(settings) : null;
    },
    async putRecords(name, records) {
      guard();
      for (const r of records) coll(name).set(r.id, structuredClone(r));
    },
    async deleteRecords(name, ids) {
      guard();
      for (const id of ids) coll(name).delete(id);
    },
    async saveSettings(s) {
      guard();
      settings = structuredClone(s);
    },
    async bumpVersions(names) {
      guard();
      for (const n of names) meta[n] = (meta[n] || 0) + 1;
      return { ...meta };
    },
    async nextNumber(kind, atLeast = 1) {
      guard();
      seq[kind] = Math.max((seq[kind] || 0) + 1, atLeast);
      return seq[kind];
    },
  };
}
