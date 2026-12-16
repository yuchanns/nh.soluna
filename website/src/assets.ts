import type { AssetEntry, AssetManifest, SolunaModule } from './types'
import { atomicWriteMemfs, type SaveStorage } from './storage'

interface ProgressPayload {
  label: string
  current?: string
  done?: number
  total?: number
  state?: 'loading' | 'ready' | 'failed'
  error?: string
}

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
      payload.label,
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
  private extluaPromise: Promise<void> | null = null
  private nhdataPromise: Promise<void> | null = null
  private cjkPromise: Promise<void> | null = null
  private cjkPrefetchQueued = false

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
    else if (tier === 'font_cjk') {
      if (urgent) {
        void this.ensureCjkFont()
      }
      else {
        this.queueCjkPrefetch()
      }
    }
  }

  ensureExtlua(): Promise<void> {
    if (this.extluaPromise) {
      return this.extluaPromise
    }
    this.extluaPromise = this.downloadExtlua()
    return this.extluaPromise
  }

  ensureNhdata(): Promise<void> {
    if (this.nhdataPromise) {
      return this.nhdataPromise
    }
    this.nhdataPromise = this.downloadNhdata()
    return this.nhdataPromise
  }

  ensureCjkFont(): Promise<void> {
    if (this.cjkPromise) {
      return this.cjkPromise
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
      this.extluaPromise ?? Promise.resolve(),
      this.nhdataPromise ?? Promise.resolve(),
    ])
    void afterCore.then(() => {
      if (!this.cjkPromise) {
        void this.ensureCjkFont()
      }
    })
  }

  private async downloadExtlua(): Promise<void> {
    const entry = this.manifest.extlua
    const total = entry.size
    let done = 0
    const publish = createProgressReporter(this.module, 'extlua', '/progress_extlua')

    try {
      publish({ label: 'Loading engine...', current: entry.name ?? 'extlua_nh.wasm', done: 0, total }, true)
      const bytes = await fetchBytesWithProgress(entry, (delta) => {
        done += delta
        publish({
          label: 'Loading engine...',
          current: entry.name ?? 'extlua_nh.wasm',
          done,
          total: Math.max(total, done),
        })
      })
      atomicWriteMemfs(this.module, entry.memfs, bytes)
      atomicWriteMemfs(this.module, '/runtime/.ready', 'ok\n')
      publish({ label: 'Ready', done: bytes.length, total: bytes.length, state: 'ready' }, true)
    }
    catch (error) {
      const msg = error instanceof Error ? error.message : String(error)
      atomicWriteMemfs(this.module, '/runtime/.failed', `${msg}\n`)
      publish({ label: 'Failed to load', done, total, state: 'failed', error: msg }, true)
      console.error('[nh.soluna] Failed downloading extlua_nh.wasm:', error)
    }
  }

  private async downloadNhdata(): Promise<void> {
    const files = this.manifest.nhdata
    const total = files.reduce((sum, item) => sum + item.size, 0)
    let done = 0
    const publish = createProgressReporter(this.module, 'nhdata', '/progress_nhdata')
    const controller = new AbortController()

    try {
      publish({ label: 'Loading data...', done: 0, total }, true)

      const hydrateTask = this.storage.hydrate()

      await Promise.all(files.map(async (entry) => {
        const bytes = await fetchBytesWithProgress(
          entry,
          (delta) => {
            done += delta
            publish({
              label: 'Loading data...',
              current: entry.name ?? entry.memfs,
              done,
              total,
            })
          },
          controller.signal,
        )
        atomicWriteMemfs(this.module, entry.memfs, bytes)
      }))

      await hydrateTask
      atomicWriteMemfs(this.module, '/asset/nhdata/.ready', 'ok\n')
      publish({ label: 'Ready', done: total, total, state: 'ready' }, true)
    }
    catch (error) {
      controller.abort()
      const msg = error instanceof Error ? error.message : String(error)
      publish({ label: 'Failed to load', done, total, state: 'failed', error: msg }, true)
      console.error('[nh.soluna] Failed downloading nhdata tier:', error)
    }
  }

  private async downloadCjkFont(): Promise<void> {
    const entry = this.manifest.font_cjk
    try {
      const bytes = await fetchBytesWithProgress(entry, () => {})
      atomicWriteMemfs(this.module, entry.memfs, bytes)
    }
    catch (error) {
      atomicWriteMemfs(this.module, '/asset/font/.failed', '1\n')
      console.warn('[nh.soluna] Deferred CJK font download failed:', error)
    }
  }
}
