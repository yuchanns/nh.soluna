import type { AssetEntry, AssetManifest, NamedAssetEntry, SolunaModule } from './types'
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
  private readonly langPromises = new Map<string, Promise<boolean>>()
  private readonly langReady = new Set<string>()

  constructor(module: SolunaModule, manifest: AssetManifest, storage: SaveStorage) {
    this.module = module
    this.manifest = manifest
    this.storage = storage
  }

  request(tier: string): void {
    if (tier === 'extlua') {
      void this.ensureExtlua()
    }
    else if (tier === 'nhdata') {
      void this.ensureNhdata()
    }
    else if (tier === 'world') {
      void this.ensureWorld()
    }
    else if (tier.startsWith('lang_')) {
      void this.ensureLanguage(tier.slice(5))
    }
  }

  ensureExtlua(): Promise<boolean> {
    if (!this.extluaPromise) {
      this.extluaPromise = this.downloadExtlua()
    }
    return this.extluaPromise
  }

  ensureNhdata(): Promise<boolean> {
    if (!this.nhdataPromise) {
      this.nhdataPromise = this.downloadFileTier(
        'nhdata',
        '/progress_nhdata',
        this.manifest.nhdata,
        () => this.storage.hydrate(),
      )
    }
    return this.nhdataPromise
  }

  ensureWorld(): Promise<boolean> {
    if (!this.worldPromise) {
      this.worldPromise = this.downloadFileTier(
        'world',
        '/progress_world',
        this.manifest.world,
      )
    }
    return this.worldPromise
  }

  invalidateLanguage(name: string): void {
    this.langReady.delete(name)
    this.langPromises.delete(name)
  }

  ensureLanguage(name: string): Promise<boolean> {
    if (this.langReady.has(name)) {
      return Promise.resolve(true)
    }
    const existing = this.langPromises.get(name)
    if (existing) {
      return existing
    }
    const id = `lang_${name}`
    const progressPath = `/progress_${id}`
    const files = this.manifest.languages[name]
    if (!files || files.length === 0) {
      const publish = createProgressReporter(this.module, id, progressPath)
      publish({ state: 'failed', error: `Unknown language pack: ${name}` }, true)
      return Promise.resolve(false)
    }
    const task = this.downloadFileTier(id, progressPath, files).then((ok) => {
      if (ok) {
        this.langReady.add(name)
      }
      else {
        // Clear in-flight handle on failure so subsequent retries can re-fetch cleanly.
        this.langPromises.delete(name)
      }
      return ok
    })
    this.langPromises.set(name, task)
    return task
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
      if (bytes.length === 0 || (entry.size > 0 && bytes.length !== entry.size)) {
        throw new Error(`Incomplete WebAssembly module: ${entry.url} (${bytes.length}/${entry.size})`)
      }
      atomicWriteMemfs(this.module, entry.memfs, bytes)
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

  private async downloadFileTier(
    id: string,
    progressPath: string,
    files: NamedAssetEntry[],
    startExtra?: () => Promise<void>,
  ): Promise<boolean> {
    const total = files.reduce((sum, item) => sum + item.size, 0)
    let done = 0
    const publish = createProgressReporter(this.module, id, progressPath)
    const controller = new AbortController()

    // Synchronously publish state=loading before the first await so retries immediately
    // overwrite any previous failed marker before Lua spawns its resource_loader watcher.
    publish({ done: 0, total, state: 'loading' }, true)

    try {
      const extraTask = startExtra ? startExtra() : null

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
        if (bytes.length === 0 || (entry.size > 0 && bytes.length !== entry.size)) {
          throw new Error(`Incomplete asset: ${entry.url} (${bytes.length}/${entry.size})`)
        }
        atomicWriteMemfs(this.module, entry.memfs, bytes)
      }))

      if (extraTask) {
        await extraTask
      }
      publish({ done: total, total, state: 'ready' }, true)
      return true
    }
    catch (error) {
      controller.abort()
      const msg = error instanceof Error ? error.message : String(error)
      publish({ done, total, state: 'failed', error: msg }, true)
      console.error(`[nh.soluna] Failed downloading ${id} tier:`, error)
      return false
    }
  }
}
