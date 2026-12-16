import type { AssetEntry, AssetManifest, SolunaModule } from './types'
import { atomicWriteMemfs, type SaveStorage } from './storage'

interface ProgressPayload {
  current?: string
  done?: number
  total?: number
  state?: 'loading' | 'ready' | 'failed'
  error?: string
}

const RTLD_NOW = 2
const RTLD_LOCAL = 0

export function resolveSiteUrl(relPath: string): string {
  return new URL(relPath, document.baseURI).href
}

export async function fetchBytesWithProgress(
  entry: AssetEntry,
  onChunk: (deltaBytes: number) => void,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const response = await fetch(resolveSiteUrl(entry.url), { signal })
  if (!response.ok) {
    throw new Error(`HTTP ${response.status} fetching ${entry.url}`)
  }
  if (!response.body) {
    const buf = new Uint8Array(await response.arrayBuffer())
    onChunk(buf.length)
    return buf
  }
  const reader = response.body.getReader()
  const chunks: Uint8Array[] = []
  let received = 0
  for (;;) {
    const { value, done } = await reader.read()
    if (done) {
      break
    }
    if (value) {
      chunks.push(value)
      received += value.length
      onChunk(value.length)
    }
  }
  const out = new Uint8Array(received)
  let offset = 0
  for (const chunk of chunks) {
    out.set(chunk, offset)
    offset += chunk.length
  }
  return out
}

function createProgressReporter(module: SolunaModule, id: string, memfsPath: string) {
  let lastPublished = -Infinity
  let finished = false
  return function publish(payload: ProgressPayload, force = false): void {
    const now = performance.now()
    const state = payload.state ?? 'loading'
    if (finished || (!force && now - lastPublished < 80)) {
      return
    }
    lastPublished = now
    const fields = [
      id,
      payload.current ?? '',
      payload.done ?? 0,
      payload.total ?? 0,
      state,
      payload.error ?? '',
    ]
    const body = `${fields.map(v => String(v).replace(/[\r\n]/g, ' ')).join('\n')}\n`
    atomicWriteMemfs(module, memfsPath, body)
    finished = state === 'ready' || state === 'failed'
  }
}

export class AssetStreamer {
  private readonly module: SolunaModule
  private readonly manifest: AssetManifest
  private readonly storage: SaveStorage
  private extluaPromise: Promise<boolean> | null = null
  private nhdataPromise: Promise<boolean> | null = null
  private worldPromise: Promise<boolean> | null = null
  private cjkPromise: Promise<void> | null = null
  private cjkPrefetchQueued = false
  private cjkFinished = false

  constructor(module: SolunaModule, manifest: AssetManifest, storage: SaveStorage) {
    this.module = module
    this.manifest = manifest
    this.storage = storage
  }

  request(tier: string, urgent: boolean): void {
    if (tier === 'extlua') {
      void this.ensureExtlua()
    }
    else if (tier === 'nhdata') {
      void this.ensureNhdata()
    }
    else if (tier === 'world') {
      void this.ensureWorld()
    }
    else if (tier === 'font_cjk') {
      if (urgent) {
        void this.ensureCjkFont()
      }
      else {
        this.queueCjkPrefetch()
      }
    }
  }

  ensureExtlua(): Promise<boolean> {
    if (this.extluaPromise) {
      return this.extluaPromise
    }
    this.extluaPromise = this.downloadExtlua()
    return this.extluaPromise
  }

  ensureNhdata(): Promise<boolean> {
    if (this.nhdataPromise) {
      return this.nhdataPromise
    }
    this.nhdataPromise = this.downloadNhdata()
    return this.nhdataPromise
  }

  ensureWorld(): Promise<boolean> {
    if (this.worldPromise) {
      return this.worldPromise
    }
    this.worldPromise = this.downloadWorld()
    return this.worldPromise
  }

  ensureCjkFont(): Promise<void> {
    if (this.cjkPromise || this.cjkFinished) {
      return this.cjkPromise ?? Promise.resolve()
    }
    this.cjkPromise = this.downloadCjkFont()
    return this.cjkPromise
  }

  private queueCjkPrefetch(): void {
    if (this.cjkPromise || this.cjkPrefetchQueued) {
      return
    }
    this.cjkPrefetchQueued = true
    const afterCore = Promise.all([
      this.extluaPromise ?? Promise.resolve(true),
      this.nhdataPromise ?? Promise.resolve(true),
      this.worldPromise ?? Promise.resolve(true),
    ])
    void afterCore.then(([extluaOk, nhdataOk, worldOk]) => {
      if (this.cjkPromise) {
        return
      }
      if (!extluaOk || !nhdataOk || !worldOk) {
        this.finishCjkSkipped()
        return
      }
      void this.ensureCjkFont()
    })
  }

  private finishCjkSkipped(): void {
    if (this.cjkFinished) {
      return
    }
    this.cjkFinished = true
    const publish = createProgressReporter(this.module, 'font_cjk', '/progress_cjk')
    publish({ state: 'failed', error: 'skipped' }, true)
  }

  private prelinkExtlua(memfsPath: string): void {
    const handle = this.module.ccall(
      'dlopen',
      'number',
      ['string', 'number'],
      [memfsPath, RTLD_NOW | RTLD_LOCAL],
    ) as number
    if (!handle) {
      const dlerr = this.module.ccall('dlerror', 'string', [], []) as string
      throw new Error(dlerr || `dlopen failed for ${memfsPath}`)
    }
    const sym = this.module.ccall(
      'dlsym',
      'number',
      ['number', 'string'],
      [handle, 'extlua_init'],
    ) as number
    if (!sym) {
      const dlerr = this.module.ccall('dlerror', 'string', [], []) as string
      throw new Error(dlerr || `dlsym(extlua_init) failed for ${memfsPath}`)
    }
  }

  private async downloadExtlua(): Promise<boolean> {
    const entry = this.manifest.extlua
    const total = entry.size
    let done = 0
    const publish = createProgressReporter(this.module, 'extlua', '/progress_extlua')

    try {
      publish({ current: entry.name, done: 0, total }, true)
      const bytes = await fetchBytesWithProgress(entry, (delta) => {
        done += delta
        publish({
          current: entry.name,
          done,
          total: Math.max(total, done),
        })
      })
      if (bytes.length === 0) {
        throw new Error(`Empty WebAssembly module: ${entry.url}`)
      }
      atomicWriteMemfs(this.module, entry.memfs, bytes)
      // Perform initial dlopen + dlsym on the browser main thread before notifying Lua so
      // Lua's package.loadlib + soluna.extlua.load runs without extra main-thread handoffs.
      this.prelinkExtlua(entry.memfs)
      publish({ current: entry.name, done: bytes.length, total: bytes.length, state: 'ready' }, true)
      return true
    }
    catch (error) {
      const msg = error instanceof Error ? error.message : String(error)
      publish({ current: entry.name, done, total, state: 'failed', error: msg }, true)
      console.error('[nh.soluna] Failed loading extlua_nh.wasm:', error)
      return false
    }
  }

  private async downloadNhdata(): Promise<boolean> {
    const files = this.manifest.nhdata
    const total = files.reduce((sum, item) => sum + item.size, 0)
    let done = 0
    const publish = createProgressReporter(this.module, 'nhdata', '/progress_nhdata')
    const controller = new AbortController()

    try {
      publish({ done: 0, total }, true)

      const hydrateTask = this.storage.hydrate()

      await Promise.all(files.map(async (entry) => {
        const bytes = await fetchBytesWithProgress(
          entry,
          (delta) => {
            done += delta
            publish({
              current: entry.name,
              done,
              total,
            })
          },
          controller.signal,
        )
        if (bytes.length === 0) {
          throw new Error(`Empty asset: ${entry.url}`)
        }
        atomicWriteMemfs(this.module, entry.memfs, bytes)
      }))

      await hydrateTask
      publish({ done: total, total, state: 'ready' }, true)
      return true
    }
    catch (error) {
      controller.abort()
      const msg = error instanceof Error ? error.message : String(error)
      publish({ done, total, state: 'failed', error: msg }, true)
      console.error('[nh.soluna] Failed downloading nhdata tier:', error)
      return false
    }
  }

  private async downloadWorld(): Promise<boolean> {
    const files = this.manifest.world
    const total = files.reduce((sum, item) => sum + item.size, 0)
    let done = 0
    const publish = createProgressReporter(this.module, 'world', '/progress_world')
    const controller = new AbortController()

    try {
      publish({ done: 0, total }, true)

      await Promise.all(files.map(async (entry) => {
        const bytes = await fetchBytesWithProgress(
          entry,
          (delta) => {
            done += delta
            publish({
              current: entry.name,
              done,
              total,
            })
          },
          controller.signal,
        )
        if (bytes.length === 0) {
          throw new Error(`Empty asset: ${entry.url}`)
        }
        atomicWriteMemfs(this.module, entry.memfs, bytes)
      }))

      publish({ done: total, total, state: 'ready' }, true)
      return true
    }
    catch (error) {
      controller.abort()
      const msg = error instanceof Error ? error.message : String(error)
      publish({ done, total, state: 'failed', error: msg }, true)
      console.error('[nh.soluna] Failed downloading world assets:', error)
      return false
    }
  }

  private async downloadCjkFont(): Promise<void> {
    const entry = this.manifest.font_cjk
    const publish = createProgressReporter(this.module, 'font_cjk', '/progress_cjk')
    try {
      const bytes = await fetchBytesWithProgress(entry, () => {})
      atomicWriteMemfs(this.module, entry.memfs, bytes)
      this.cjkFinished = true
      publish({ current: entry.name, done: bytes.length, total: bytes.length, state: 'ready' }, true)
    }
    catch (error) {
      const msg = error instanceof Error ? error.message : String(error)
      this.cjkFinished = true
      publish({ current: entry.name, state: 'failed', error: msg }, true)
      console.warn('[nh.soluna] Deferred CJK font download failed:', error)
    }
  }
}
