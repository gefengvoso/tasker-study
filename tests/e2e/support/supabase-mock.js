// E2E stand-in for supabase-js: in-memory tables filled with a snapshot of the
// test database (see build-site.js). The 5 course screens talk to the real API
// server; the screens that still use supabase-js read this snapshot. Any e-mail
// and password sign in here; the real login check is the API's.
(function () {
  const DB = JSON.parse(document.getElementById('seed-data').textContent)
  const uq = s => String(s).trim().replace(/^"|"$/g, '')
  const parseList = v => Array.isArray(v) ? v : String(v).replace(/^\(|\)$/g, '').split(',').map(x => x.trim().replace(/^"|"$/g, ''))
  const same = (a, b) => a == null || b == null ? a === b || (a == null && b == null) : String(a) === String(b)
  const cmp = (a, b) => (a == null) - (b == null) || (a < b ? -1 : a > b ? 1 : 0)
  const test = (row, col, op, val) => {
    const v = row[uq(col)]
    switch (op) {
      case 'eq': return same(v, val)
      case 'neq': return !same(v, val)
      case 'gt': return v != null && v > val
      case 'gte': return v != null && v >= val
      case 'lt': return v != null && v < val
      case 'lte': return v != null && v <= val
      case 'in': return parseList(val).some(x => same(v, x))
      case 'is': return val === null || val === 'null' ? v == null : v === (val === true || val === 'true')
      case 'like': case 'ilike': {
        const re = new RegExp('^' + String(val).replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/%/g, '.*') + '$', op === 'ilike' ? 'i' : '')
        return v != null && re.test(String(v))
      }
      default: return true
    }
  }
  const keyOf = t => { const r = DB[t] && DB[t][0]; return r && ('ID' in r ? 'ID' : 'id' in r ? 'id' : null) }
  const nextId = t => { const k = keyOf(t) || 'ID'; return (DB[t] || []).reduce((m, r) => typeof r[k] === 'number' ? Math.max(m, r[k]) : m, 0) + 1 }

  class Q {
    constructor(t) { this.t = t; this.f = []; this.o = []; this.op = 'select'; this.cols = '*'; this.ret = false }
    select(c, opts) { if (this.op === 'select') this.cols = c || '*'; else this.ret = true; this.opts = opts || {}; return this }
    insert(v) { this.op = 'insert'; this.val = v; return this }
    upsert(v) { this.op = 'upsert'; this.val = v; return this }
    update(v) { this.op = 'update'; this.val = v; return this }
    delete() { this.op = 'delete'; return this }
    eq(c, v) { this.f.push(r => test(r, c, 'eq', v)); return this }
    neq(c, v) { this.f.push(r => test(r, c, 'neq', v)); return this }
    gt(c, v) { this.f.push(r => test(r, c, 'gt', v)); return this }
    gte(c, v) { this.f.push(r => test(r, c, 'gte', v)); return this }
    lt(c, v) { this.f.push(r => test(r, c, 'lt', v)); return this }
    lte(c, v) { this.f.push(r => test(r, c, 'lte', v)); return this }
    in(c, v) { this.f.push(r => test(r, c, 'in', v)); return this }
    is(c, v) { this.f.push(r => test(r, c, 'is', v)); return this }
    like(c, v) { this.f.push(r => test(r, c, 'like', v)); return this }
    ilike(c, v) { this.f.push(r => test(r, c, 'ilike', v)); return this }
    not(c, op, v) { this.f.push(r => !test(r, c, op, v)); return this }
    filter(c, op, v) { this.f.push(r => test(r, c, op, v)); return this }
    match(o) { for (const k in o) this.eq(k, o[k]); return this }
    or() { return this }
    order(c, o) { this.o.push([uq(c), !o || o.ascending !== false]); return this }
    limit(n) { this.lim = n; return this }
    range(a, b) { this.rng = [a, b]; return this }
    single() { this.one = 'single'; return this }
    maybeSingle() { this.one = 'maybe'; return this }
    pick(rows) {
      if (this.cols === '*' || !this.cols) return rows.map(r => ({ ...r }))
      const cs = this.cols.split(',').map(uq).filter(Boolean)
      return rows.map(r => Object.fromEntries(cs.map(c => [c, r[c]])))
    }
    run() {
      const T = DB[this.t] || (DB[this.t] = [])
      const hit = r => this.f.every(fn => fn(r))
      let rows
      if (this.op === 'select') {
        rows = T.filter(hit)
        for (const [c, asc] of [...this.o].reverse()) rows.sort((a, b) => asc ? cmp(a[c], b[c]) : cmp(b[c], a[c]))
        if (this.rng) rows = rows.slice(this.rng[0], this.rng[1] + 1)
        if (this.lim != null) rows = rows.slice(0, this.lim)
        rows = this.pick(rows)
      } else if (this.op === 'insert' || this.op === 'upsert') {
        const k = keyOf(this.t) || 'ID'
        rows = (Array.isArray(this.val) ? this.val : [this.val]).map(v => {
          const r = { ...v }
          const ex = r[k] != null && T.find(x => same(x[k], r[k]))
          if (ex && this.op === 'upsert') { Object.assign(ex, r); return { ...ex } }
          if (r[k] == null) r[k] = nextId(this.t)
          if ('created_at' in (T[0] || {}) && r.created_at == null) r.created_at = new Date().toISOString()
          T.push(r); return { ...r }
        })
      } else if (this.op === 'update') {
        rows = T.filter(hit).map(r => (Object.assign(r, this.val), { ...r }))
      } else {
        rows = T.filter(hit); DB[this.t] = T.filter(r => !hit(r))
      }
      let data = this.op === 'select' || this.ret ? rows : null
      if (this.opts && this.opts.head) data = null
      if (this.one) {
        if (this.one === 'single' && rows.length !== 1) return { data: null, error: { message: 'Row not found (e2e mock)' } }
        data = rows[0] || null
      }
      return { data, error: null, count: rows.length, status: 200 }
    }
    then(ok, bad) { return Promise.resolve().then(() => this.run()).then(ok, bad) }
  }

  const user = { id: 'preview-user', email: 'demo@studydemo.example' }
  let session = null
  const subs = []
  const emit = e => subs.forEach(cb => setTimeout(() => cb(e, session), 0))
  window.supabase = {
    createClient: () => ({
      from: t => new Q(t),
      rpc: async () => ({ data: null, error: null }),
      channel: () => ({ on() { return this }, subscribe() { return this } }),
      removeChannel() {},
      auth: {
        async signInWithPassword({ email }) { session = { user: { ...user, email: email || user.email } }; emit('SIGNED_IN'); return { data: { session }, error: null } },
        async signOut() { session = null; emit('SIGNED_OUT'); return { error: null } },
        async getSession() { return { data: { session }, error: null } },
        async getUser() { return { data: { user: session && session.user }, error: null } },
        onAuthStateChange(cb) { subs.push(cb); setTimeout(() => cb('INITIAL_SESSION', session), 0); return { data: { subscription: { unsubscribe() {} } } } },
      },
    }),
  }
})()
