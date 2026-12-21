import type { SolunaModule } from './types'

export const PERSISTENT_MOUNT_PATH = '/persistent'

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
  private mounted = false
  private hydrated = false
  private hydrating: Promise<void> | null = null

  constructor(module: SolunaModule) {
    this.module = module
  }

  mount(): void {
    if (this.mounted) {
      return
    }
    this.module.FS_createPath('/', 'persistent', true, true)
    const idbfs = this.module.IDBFS ?? this.module.FS.filesystems?.IDBFS
    if (!idbfs) {
      console.warn('[nh.soluna] IDBFS unavailable; saves will be session-only.')
      return
    }
    try {
      this.module.FS.mount(idbfs, { autoPersist: true }, PERSISTENT_MOUNT_PATH)
      this.mounted = true
    }
    catch (error) {
      console.warn(`[nh.soluna] Failed to mount IDBFS at ${PERSISTENT_MOUNT_PATH}:`, error)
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
}
