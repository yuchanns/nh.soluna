export interface AssetEntry {
  memfs: string
  url: string
  size: number
}

export interface NamedAssetEntry extends AssetEntry {
  name: string
}

export interface AssetManifest {
  extlua: NamedAssetEntry
  boot: AssetEntry[]
  nhdata: NamedAssetEntry[]
  world: NamedAssetEntry[]
  languages: Record<string, NamedAssetEntry[]>
}

export interface EmscriptenFS {
  mkdir(path: string): void
  mount(type: unknown, opts: Record<string, unknown>, mountpoint: string): void
  syncfs(populate: boolean, callback: (err: unknown) => void): void
  writeFile(path: string, data: Uint8Array | string): void
  rename(oldPath: string, newPath: string): void
  unlink(path: string): void
  analyzePath(path: string): { exists: boolean }
  filesystems?: {
    IDBFS?: unknown
  }
}

export interface SolunaModule {
  FS: EmscriptenFS
  IDBFS?: unknown
  solunaIme?: {
    node?: HTMLTextAreaElement | null
  }
  FS_createPath(parent: string, path: string, canRead: boolean, canWrite: boolean): void
  ccall(
    ident: string,
    returnType: 'number' | 'string' | 'boolean' | null,
    argTypes: Array<'number' | 'string' | 'boolean'>,
    args: Array<number | string | boolean>,
  ): number | string | boolean | null
}

export interface SolunaCreateOptions {
  canvas: HTMLCanvasElement
  arguments: string[]
  locateFile: (path: string) => string
  print: (message: string) => void
  printErr: (message: string) => void
  preRun: Array<(module: SolunaModule) => void>
  onAbort: (reason: unknown) => void
}

export type SolunaFactory = (options: SolunaCreateOptions) => Promise<SolunaModule>
