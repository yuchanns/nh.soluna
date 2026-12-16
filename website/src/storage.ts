import type { SolunaModule } from './types'

export const SAVE_MOUNT_PATH = '/run/save'
export const DEBUG_SAVE_MOUNT_PATH = '/run_debug/save'

export function ensureMemfsDir(module: SolunaModule, filePath: string): void {
  const slash = filePath.lastIndexOf('/')
  if (slash <= 0) {
    return
  }
  const dir = filePath.slice(1, slash)
  if (dir.length > 0) {
    module.FS_createPath('/', dir, true, true)
  }
}

export function atomicWriteMemfs(module: SolunaModule, targetPath: string, data: Uint8Array | string): void {
  ensureMemfsDir(module, targetPath)
  const tmpPath = `${targetPath}.tmp`
  module.FS.writeFile(tmpPath, data)
  module.FS.rename(tmpPath, targetPath)
}

export class SaveStorage {
  private readonly module: SolunaModule
  private readonly mountPath: string
  private readonly mountRelDir: string
  private mounted = false
  private hydrated = false
  private hydrating: Promise<void> | null = null
  private flushing: Promise<void> | null = null
  private pendingFlush = false

  constructor(module: SolunaModule, debugMode = false) {
    this.module = module
    this.mountPath = debugMode ? DEBUG_SAVE_MOUNT_PATH : SAVE_MOUNT_PATH
    this.mountRelDir = debugMode ? 'run_debug/save' : 'run/save'
  }

  mount(): void {
    if (this.mounted) {
      return
    }
    this.module.FS_createPath('/', this.mountRelDir, true, true)
    const idbfs = this.module.IDBFS ?? this.module.FS.filesystems?.IDBFS
    if (!idbfs) {
      console.warn('[nh.soluna] IDBFS unavailable; saves will be session-only.')
      return
    }
    try {
      this.module.FS.mount(idbfs, {}, this.mountPath)
      this.mounted = true
    }
    catch (error) {
      console.warn(`[nh.soluna] Failed to mount IDBFS at ${this.mountPath}:`, error)
    }
  }

  hydrate(): Promise<void> {
    if (!this.mounted || this.hydrated) {
      return Promise.resolve()
    }
    if (!this.hydrating) {
      this.hydrating = new Promise<void>((resolve) => {
        this.module.FS.syncfs(true, (err) => {
          this.hydrating = null
          if (err) {
            console.warn('[nh.soluna] IDBFS hydrate failed; save persistence disabled for this session:', err)
          }
          else {
            this.hydrated = true
          }
          resolve()
        })
      })
    }
    return this.hydrating
  }

  flush(): Promise<void> {
    if (!this.mounted || !this.hydrated) {
      return Promise.resolve()
    }
    if (this.flushing) {
      this.pendingFlush = true
      return this.flushing
    }
    this.flushing = new Promise<void>((resolve) => {
      this.module.FS.syncfs(false, (err) => {
        if (err) {
          console.warn('[nh.soluna] IDBFS flush error:', err)
        }
        this.flushing = null
        if (this.pendingFlush) {
          this.pendingFlush = false
          void this.flush().then(resolve)
        }
        else {
          resolve()
        }
      })
    })
    return this.flushing
  }
}
