import manifestJson from './asset-manifest.json'
import { AssetStreamer, fetchBytesWithProgress, resolveSiteUrl } from './assets'
import { atomicWriteMemfs, SaveStorage } from './storage'
import type { AssetEntry, AssetManifest, SolunaFactory, SolunaModule } from './types'

const manifest = manifestJson as AssetManifest

interface BootUi {
  canvas: HTMLCanvasElement
  overlay: HTMLElement
  status: HTMLElement
  fill: HTMLElement
}

function setBootProgress(ui: BootUi, text: string, fraction: number, isError = false): void {
  ui.status.textContent = text
  ui.status.classList.toggle('error', isError)
  ui.fill.style.width = `${Math.max(0, Math.min(100, Math.round(fraction * 100)))}%`
}

function detectBrowserLang(): 'english' | 'schinese' | 'japanese' {
  const langs = Array.isArray(navigator.languages) && navigator.languages.length > 0
    ? navigator.languages
    : (navigator.language ? [navigator.language] : [])
  for (const raw of langs) {
    const tag = raw.trim().toLowerCase()
    if (tag.startsWith('zh')) {
      return 'schinese'
    }
    if (tag.startsWith('ja')) {
      return 'japanese'
    }
    if (tag.startsWith('en')) {
      return 'english'
    }
  }
  return 'english'
}

function parseQueryArgs(): { entryGame: string, isDebug: boolean, extra: string[] } {
  const url = new URL(window.location.href)
  const params = url.searchParams
  const debugParam = params.get('debug')
  const isDebug = debugParam === '1' || debugParam === 'true'
  if (debugParam !== null) {
    if (isDebug) {
      params.set('debug', 'true')
    }
    else {
      params.delete('debug')
    }
    window.history.replaceState(null, '', url)
  }
  const entryGame = isDebug ? 'debug.game' : 'main.game'
  const extra: string[] = []
  const langParam = params.get('lang')
  const resolvedLang = langParam !== null
    ? ((langParam === 'english' || langParam === 'schinese' || langParam === 'japanese') ? langParam : 'english')
    : detectBrowserLang()
  if (resolvedLang !== 'english') {
    extra.push(`lang=${resolvedLang}`)
  }
  if (!isDebug) {
    const player = params.get('player')
    if (player && /^[A-Za-z0-9_-]{1,24}$/.test(player)) {
      extra.push(`player=${player}`)
    }
  }
  return { entryGame, isDebug, extra }
}

async function ensureCrossOriginIsolation(ui: BootUi): Promise<boolean> {
  if (window.crossOriginIsolated) {
    return true
  }
  if (!('serviceWorker' in navigator)) {
    setBootProgress(ui, 'Service worker unavailable for WebAssembly threads.', 0, true)
    return false
  }
  try {
    const swUrl = resolveSiteUrl('coi-serviceworker.min.js')
    const reg = await navigator.serviceWorker.register(swUrl)
    if (reg.installing) {
      await new Promise<void>((resolve) => {
        const sw = reg.installing!
        const onChange = () => {
          if (sw.state === 'activated' || sw.state === 'redundant') {
            sw.removeEventListener('statechange', onChange)
            resolve()
          }
        }
        sw.addEventListener('statechange', onChange)
      })
    }
    if (!navigator.serviceWorker.controller || !window.crossOriginIsolated) {
      window.location.reload()
      return false
    }
    return true
  }
  catch (error) {
    const msg = error instanceof Error ? error.message : String(error)
    setBootProgress(ui, `Service worker error: ${msg}`, 0, true)
    return false
  }
}

export async function bootRuntime(ui: BootUi): Promise<void> {
  let runtimeMod: SolunaModule | null = null
  const isSolunaImeTextarea = (el: EventTarget | null): boolean => {
    const imeNode = runtimeMod?.solunaIme?.node
    if (imeNode) {
      return el === imeNode
    }
    return el instanceof HTMLTextAreaElement && el.parentElement === document.body
  }

  // Filter ONLY internal canvas -> Soluna IME textarea focus transfer while the page
  // remains focused so Chromium does not trigger a spurious SAPP_EVENTTYPE_UNFOCUSED.
  // Genuine window blur, tab switch, or clicking external browser chrome still propagates.
  window.addEventListener('blur', (event: FocusEvent) => {
    if (event.target === ui.canvas && document.hasFocus() && isSolunaImeTextarea(event.relatedTarget)) {
      event.stopImmediatePropagation()
    }
  }, true)

  ui.canvas.addEventListener('pointerdown', () => {
    if (!isSolunaImeTextarea(document.activeElement)) {
      ui.canvas.focus()
    }
  })
  ui.canvas.addEventListener('contextmenu', event => event.preventDefault())

  if (!(await ensureCrossOriginIsolation(ui))) {
    return
  }

  if (!('gpu' in navigator) || !navigator.gpu) {
    setBootProgress(ui, 'WebGPU is not supported in this browser.', 0, true)
    return
  }

  try {
    setBootProgress(ui, 'Loading…', 0.05)

    // Load Soluna ES module + minimal English boot scripts only (extlua_nh, nhdata, world,
    // and non-English language packs stream asynchronously after frame 1).
    const bootItems: AssetEntry[] = manifest.boot
    const totalBootBytes = Math.max(1, bootItems.reduce((sum, item) => sum + item.size, 0))
    let loadedBootBytes = 0

    const solunaModuleUrl = resolveSiteUrl('runtime/soluna.js')
    const [solunaImport, bootBlobs] = await Promise.all([
      import(/* @vite-ignore */ solunaModuleUrl) as Promise<{ default: SolunaFactory }>,
      Promise.all(bootItems.map(async (entry) => {
        const data = await fetchBytesWithProgress(entry, (delta) => {
          loadedBootBytes += delta
          const frac = 0.08 + 0.84 * Math.min(1, loadedBootBytes / totalBootBytes)
          setBootProgress(
            ui,
            `Loading… ${Math.min(100, Math.round((loadedBootBytes / totalBootBytes) * 100))}%`,
            frac,
          )
        })
        return [entry.memfs, data] as const
      })),
    ])

    setBootProgress(ui, 'Starting…', 0.96)

    const createApp = solunaImport.default
    let storage: SaveStorage | null = null
    let streamer: AssetStreamer | null = null
    const pendingTiers: string[] = []

    const handleLogLine = (raw: string): void => {
      const line = String(raw)
      const needMatch = /\[ASSET-NEED\]\s+(\S+)/.exec(line)
      if (needMatch) {
        const tier = needMatch[1]
        if (streamer) {
          streamer.request(tier)
        }
        else {
          pendingTiers.push(tier)
        }
        return
      }
      const invMatch = /\[ASSET-INVALIDATE\]\s+lang_(\S+)/.exec(line)
      if (invMatch) {
        streamer?.invalidateLanguage(invMatch[1])
        return
      }
      if (line.includes('[NH-EXIT]') || line.includes('[NH-FLUSH]')) {
        void storage?.flush()
        return
      }
      console.log(line)
    }

    const { entryGame, isDebug, extra } = parseQueryArgs()
    const args = [entryGame, 'cpath=/runtime/?.wasm', ...extra]
    const mod: SolunaModule = await createApp({
      canvas: ui.canvas,
      arguments: args,
      locateFile: (file: string) => resolveSiteUrl(`runtime/${file}`),
      print: handleLogLine,
      printErr: (message: string) => console.error(message),
      preRun: [
        (runtimeModule: SolunaModule) => {
          runtimeMod = runtimeModule
          for (const [memfsPath, data] of bootBlobs) {
            atomicWriteMemfs(runtimeModule, memfsPath, data)
          }
          storage = new SaveStorage(runtimeModule, isDebug)
          storage.mount()
        },
      ],
      onAbort: (reason: unknown) => {
        ui.overlay.hidden = false
        setBootProgress(ui, `Soluna runtime aborted: ${String(reason)}`, 0, true)
      },
    })

    runtimeMod = mod
    if (!storage) {
      storage = new SaveStorage(mod, isDebug)
      storage.mount()
    }
    streamer = new AssetStreamer(mod, manifest, storage)

    // Hide HTML shell overlay immediately — Soluna renders the in-game loading view from frame 1.
    ui.overlay.hidden = true
    ui.canvas.focus()

    for (const tier of pendingTiers.splice(0)) {
      streamer.request(tier)
    }

    // Persist IDBFS /run/save on navigation, tab hide, and periodic checkpoints.
    const flushNow = () => {
      void storage?.flush()
    }
    window.addEventListener('pagehide', flushNow)
    document.addEventListener('visibilitychange', () => {
      if (document.visibilityState === 'hidden') {
        flushNow()
      }
    })
    window.setInterval(flushNow, 30_000)
  }
  catch (error) {
    const msg = error instanceof Error ? error.message : String(error)
    ui.overlay.hidden = false
    setBootProgress(ui, `Startup failed: ${msg}`, 0, true)
    console.error('[nh.soluna] Boot failed:', error)
  }
}
