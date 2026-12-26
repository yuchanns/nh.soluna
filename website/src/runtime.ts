import manifestJson from './asset-manifest.json'
import { AssetStreamer, fetchBytesWithProgress, resolveSiteUrl } from './assets'
import { atomicWriteMemfs, SaveStorage } from './storage'
import type { AssetEntry, AssetManifest, SolunaFactory, SolunaModule } from './types'

const manifest = manifestJson as AssetManifest

interface BootUi {
  canvas: HTMLCanvasElement
  overlay: HTMLElement
  title: HTMLElement | null
  status: HTMLElement
  fill: HTMLElement
}

function setBootProgress(ui: BootUi, text: string, fraction: number, isError = false): void {
  ui.status.textContent = text
  ui.status.classList.toggle('error', isError)
  ui.fill.style.width = `${Math.max(0, Math.min(100, Math.round(fraction * 100)))}%`
}

type LangId = 'english' | 'schinese' | 'japanese'

const LOCALIZED_TITLES: Record<LangId, string> = {
  english: 'NetHack Renewal',
  schinese: '更始道',
  japanese: '更始道',
}

function detectBrowserLang(): LangId {
  const langs = Array.isArray(navigator.languages) && navigator.languages.length > 0
    ? navigator.languages
    : (navigator.language ? [navigator.language] : [])
  for (const raw of langs) {
    const sub = raw.trim().toLowerCase().split(/[-_]/, 1)[0]
    if (sub === 'zh') {
      return 'schinese'
    }
    if (sub === 'ja') {
      return 'japanese'
    }
    if (sub === 'en') {
      return 'english'
    }
  }
  return 'english'
}

const DESKTOP_ACTIVE_FPS = 60
const MOBILE_ACTIVE_FPS = 30
const DEFAULT_IDLE_FPS = 12
const MIN_FPS = 15

function parseQueryArgs(): {
  entryGame: string
  isDebug: boolean
  resolvedLang: LangId
  activeFps: number
  idleFps: number
  extra: string[]
} {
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
  const rawDpr = Number(window.devicePixelRatio)
  if (Number.isFinite(rawDpr) && rawDpr > 0) {
    const clampedDpr = Math.max(0.5, Math.min(8, Math.round(rawDpr * 100) / 100))
    extra.push(`dpr=${clampedDpr}`)
  }
  const scaleParam = params.get('scale')
  if (scaleParam !== null) {
    const parsedScale = Number(scaleParam)
    if (Number.isFinite(parsedScale) && parsedScale >= 0.5 && parsedScale <= 1) {
      extra.push(`world_scale=${Math.round(parsedScale * 1000) / 1000}`)
    }
  }
  const isCoarsePointer = typeof window.matchMedia === 'function'
    && window.matchMedia('(pointer: coarse)').matches
  let activeFps = isCoarsePointer ? MOBILE_ACTIVE_FPS : DESKTOP_ACTIVE_FPS
  const fpsParam = params.get('fps')
  if (fpsParam !== null) {
    const parsedFps = Number(fpsParam)
    if (Number.isFinite(parsedFps) && parsedFps >= MIN_FPS && parsedFps <= DESKTOP_ACTIVE_FPS) {
      activeFps = Math.round(parsedFps)
    }
  }
  const idleFps = Math.min(activeFps, DEFAULT_IDLE_FPS)
  return { entryGame, isDebug, resolvedLang, activeFps, idleFps, extra }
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

const PINCH_ZOOM_STEP = Math.log(1.06)
const TRACKPAD_WHEEL_STEP = 30
const ZOOM_STEP_EPS = 1e-9
const FRAME_JITTER_MS = 2.5
const INPUT_HOLD_MS = 400
const HOVER_HOLD_MS = 200
const BOOT_HOLD_MS = 2000

interface FramePacer {
  setLuaActive: (active: boolean) => void
  bump: (durationMs?: number) => void
}

// Emscripten/Web ignores sokol_app swap_interval; cap active rendering (60 FPS
// desktop / 30 FPS coarse-pointer touch, overridable via ?fps=) and drop to
// 12 FPS when idle/reading while waking immediately on input or Lua animations.
function installFramePacer(activeFps: number, idleFps: number): FramePacer {
  const activeFrameMs = 1000 / activeFps
  const idleFrameMs = 1000 / idleFps
  const rawRaf = window.requestAnimationFrame.bind(window)
  const rawCancel = window.cancelAnimationFrame.bind(window)
  let luaActive = true
  let holdUntilMs = performance.now() + BOOT_HOLD_MS
  let lastRenderMs = -Infinity
  let nextRenderMs = -Infinity
  let wasActive = true
  let nextId = 1
  const pending = new Map<number, { rawId: number }>()

  const bump = (durationMs = INPUT_HOLD_MS): void => {
    const until = performance.now() + durationMs
    if (until > holdUntilMs) {
      holdUntilMs = until
    }
  }

  const onActiveInput = (): void => bump(INPUT_HOLD_MS)
  const onPointerMove = (event: PointerEvent): void => {
    bump(event.buttons !== 0 ? INPUT_HOLD_MS : HOVER_HOLD_MS)
  }
  const onVisibility = (): void => {
    if (!document.hidden) {
      bump(INPUT_HOLD_MS)
    }
  }

  for (const type of [
    'pointerdown',
    'pointerup',
    'touchstart',
    'touchmove',
    'touchend',
    'touchcancel',
    'wheel',
    'keydown',
    'keyup',
    'input',
    'compositionstart',
    'compositionupdate',
    'compositionend',
    'resize',
    'focus',
  ] as const) {
    window.addEventListener(type, onActiveInput, { capture: true, passive: true })
  }
  window.addEventListener('pointermove', onPointerMove, { capture: true, passive: true })
  document.addEventListener('visibilitychange', onVisibility, { passive: true })

  window.requestAnimationFrame = (cb: FrameRequestCallback): number => {
    const id = nextId++
    const entry = { rawId: 0 }
    pending.set(id, entry)
    const tick = (ts: number): void => {
      if (!pending.has(id)) {
        return
      }
      if (ts === lastRenderMs) {
        pending.delete(id)
        cb(ts)
        return
      }
      const active = luaActive || performance.now() < holdUntilMs
      const minInterval = active ? activeFrameMs : idleFrameMs
      const targetMs = active === wasActive ? nextRenderMs : lastRenderMs + minInterval
      if (ts > lastRenderMs && ts + FRAME_JITTER_MS < targetMs) {
        entry.rawId = rawRaf(tick)
        return
      }
      pending.delete(id)
      lastRenderMs = ts
      if (active !== wasActive || !Number.isFinite(targetMs) || ts - targetMs > minInterval) {
        nextRenderMs = ts + minInterval
      }
      else {
        nextRenderMs = targetMs + minInterval
      }
      wasActive = active
      cb(ts)
    }
    entry.rawId = rawRaf(tick)
    return id
  }

  window.cancelAnimationFrame = (id: number): void => {
    const entry = pending.get(id)
    if (entry) {
      pending.delete(id)
      rawCancel(entry.rawId)
    }
    else {
      rawCancel(id)
    }
  }

  return {
    setLuaActive(active: boolean): void {
      luaActive = active
    },
    bump,
  }
}

function takeZoomSteps(acc: number, unit: number): [number, number] {
  const ratio = acc / unit
  const steps = Math.trunc(ratio + Math.sign(ratio) * ZOOM_STEP_EPS)
  if (steps === 0) {
    return [0, acc]
  }
  const rem = acc - steps * unit
  return [steps, Math.abs(rem) <= unit * ZOOM_STEP_EPS ? 0 : rem]
}

function touchDist(a: Touch, b: Touch): number {
  return Math.hypot(b.clientX - a.clientX, b.clientY - a.clientY)
}

function installViewportInputGuards(canvas: HTMLCanvasElement): void {
  let dispatchingSynthetic = false
  let pinchActive = false
  let pinchLastDist = 0
  let pinchAcc = 0
  let singleTouchForwarded = false
  let heldMouseMask = 0
  let wheelAcc = 0
  let lastWheelMs = 0

  const mouseButtonMask = (button: number): number => (
    button === 0 ? 1 : button === 2 ? 2 : button === 1 ? 4 : 0
  )

  const releaseCanvasButton = (button: number, buttons: number, clientX: number, clientY: number): void => {
    const mask = mouseButtonMask(button)
    if (mask === 0 || (heldMouseMask & mask) === 0) {
      return
    }
    heldMouseMask &= ~mask
    dispatchingSynthetic = true
    try {
      canvas.dispatchEvent(new MouseEvent('mouseup', {
        button,
        buttons,
        clientX,
        clientY,
        bubbles: false,
        cancelable: true,
      }))
    }
    finally {
      dispatchingSynthetic = false
    }
  }

  const syncReleasedButtons = (buttons: number, clientX: number, clientY: number): void => {
    if (heldMouseMask === 0) {
      return
    }
    if ((heldMouseMask & 1) !== 0 && (buttons & 1) === 0) {
      releaseCanvasButton(0, buttons, clientX, clientY)
    }
    if ((heldMouseMask & 2) !== 0 && (buttons & 2) === 0) {
      releaseCanvasButton(2, buttons, clientX, clientY)
    }
    if ((heldMouseMask & 4) !== 0 && (buttons & 4) === 0) {
      releaseCanvasButton(1, buttons, clientX, clientY)
    }
  }

  canvas.addEventListener('mousedown', (event: MouseEvent) => {
    heldMouseMask |= mouseButtonMask(event.button)
  }, { capture: true })

  window.addEventListener('mouseup', (event: MouseEvent) => {
    if (dispatchingSynthetic) {
      return
    }
    if (event.target === canvas) {
      heldMouseMask &= ~mouseButtonMask(event.button)
      return
    }
    releaseCanvasButton(event.button, event.buttons, event.clientX, event.clientY)
  }, { capture: true })

  window.addEventListener('mousemove', (event: MouseEvent) => {
    syncReleasedButtons(event.buttons, event.clientX, event.clientY)
  }, { capture: true })

  canvas.addEventListener('lostpointercapture', (event: PointerEvent) => {
    if (event.pointerType === 'mouse') {
      syncReleasedButtons(event.buttons, event.clientX, event.clientY)
    }
  })

  window.addEventListener('blur', () => {
    heldMouseMask = 0
  })

  const dispatchCanvasWheel = (steps: number, clientX: number, clientY: number): void => {
    const clamped = Math.max(-6, Math.min(6, Math.trunc(steps)))
    if (clamped === 0) {
      return
    }
    // sokol_app multiplies DOM_DELTA_PIXEL deltaY by -0.01f and Soluna casts scroll_y to int;
    // -clamped * 105 guarantees exact integer steps surviving to Lua callback.mouse_scroll(dy).
    dispatchingSynthetic = true
    try {
      canvas.dispatchEvent(new WheelEvent('wheel', {
        deltaMode: WheelEvent.DOM_DELTA_PIXEL,
        deltaY: -clamped * 105,
        deltaX: 0,
        clientX,
        clientY,
        bubbles: false,
        cancelable: true,
      }))
    }
    finally {
      dispatchingSynthetic = false
    }
  }

  const cancelForwardedTouch = (touch?: Touch): void => {
    if (!singleTouchForwarded) {
      return
    }
    singleTouchForwarded = false
    if (typeof TouchEvent !== 'function') {
      return
    }
    dispatchingSynthetic = true
    try {
      canvas.dispatchEvent(new TouchEvent('touchcancel', {
        cancelable: true,
        bubbles: false,
        touches: [],
        targetTouches: [],
        changedTouches: touch ? [touch] : [],
      }))
    }
    catch {
      // Fall back to suppressing trailing touchend while pinchActive remains true.
    }
    finally {
      dispatchingSynthetic = false
    }
  }

  // Block Safari/iOS trackpad & touchscreen page-pinch gestures globally.
  const blockGesture = (event: Event): void => {
    event.preventDefault()
  }
  window.addEventListener('gesturestart', blockGesture, { capture: true, passive: false })
  window.addEventListener('gesturechange', blockGesture, { capture: true, passive: false })
  window.addEventListener('gestureend', blockGesture, { capture: true, passive: false })

  // Capture phase on window runs before Emscripten's capture listener on canvas:
  // prevents browser Ctrl+wheel / trackpad pinch zoom and preserves sub-100px deltas
  // that Soluna's integer scroll_y cast would otherwise drop to 0.
  window.addEventListener('wheel', (event: WheelEvent) => {
    if (dispatchingSynthetic) {
      return
    }
    if (event.ctrlKey) {
      event.preventDefault()
    }
    if (event.target !== canvas) {
      return
    }
    event.preventDefault()
    event.stopImmediatePropagation()

    let px = event.deltaY
    if (event.deltaMode === WheelEvent.DOM_DELTA_LINE) {
      px *= 40
    }
    else if (event.deltaMode === WheelEvent.DOM_DELTA_PAGE) {
      px *= 120
    }
    else if (event.ctrlKey) {
      px *= 4.5
    }
    if (px === 0) {
      return
    }

    const dir = -px
    const now = performance.now()
    if (now - lastWheelMs > 250 || wheelAcc * dir < 0) {
      wheelAcc = 0
    }
    lastWheelMs = now

    if (Math.abs(px) >= 60) {
      const count = Math.max(2, Math.min(6, Math.round(Math.abs(px) / 60)))
      dispatchCanvasWheel(dir > 0 ? count : -count, event.clientX, event.clientY)
      return
    }

    wheelAcc += dir
    const [steps, nextWheelAcc] = takeZoomSteps(wheelAcc, TRACKPAD_WHEEL_STEP)
    if (steps !== 0) {
      wheelAcc = nextWheelAcc
      dispatchCanvasWheel(steps, event.clientX, event.clientY)
    }
  }, { capture: true, passive: false })

  // Two-finger pinch handler: prevents browser zoom, cancels any single-finger press that
  // started milliseconds earlier, suppresses trailing touchend so pinching never triggers
  // accidental tap-to-walk, and translates finger spread/pinch into canvas zoom steps.
  window.addEventListener('touchstart', (event: TouchEvent) => {
    if (dispatchingSynthetic) {
      return
    }
    if (event.touches.length >= 2) {
      event.preventDefault()
      event.stopImmediatePropagation()
      cancelForwardedTouch(event.touches[0])
      pinchActive = true
      pinchLastDist = touchDist(event.touches[0], event.touches[1])
      pinchAcc = 0
      return
    }
    if (pinchActive) {
      event.preventDefault()
      event.stopImmediatePropagation()
      return
    }
    if (event.target === canvas && event.touches.length === 1) {
      singleTouchForwarded = true
    }
  }, { capture: true, passive: false })

  window.addEventListener('touchmove', (event: TouchEvent) => {
    if (dispatchingSynthetic) {
      return
    }
    if (event.touches.length >= 2) {
      event.preventDefault()
      event.stopImmediatePropagation()
      const dist = touchDist(event.touches[0], event.touches[1])
      if (!pinchActive) {
        cancelForwardedTouch(event.touches[0])
        pinchActive = true
        pinchLastDist = dist
        pinchAcc = 0
        return
      }
      if (pinchLastDist > 1 && dist > 1) {
        const dLog = Math.log(dist / pinchLastDist)
        if (pinchAcc * dLog < 0) {
          pinchAcc = 0
        }
        pinchAcc += dLog
        const [rawSteps, nextPinchAcc] = takeZoomSteps(pinchAcc, PINCH_ZOOM_STEP)
        if (rawSteps !== 0) {
          pinchAcc = nextPinchAcc
          const midX = (event.touches[0].clientX + event.touches[1].clientX) * 0.5
          const midY = (event.touches[0].clientY + event.touches[1].clientY) * 0.5
          let rem = Math.max(-48, Math.min(48, rawSteps))
          while (rem !== 0) {
            const chunk = Math.max(-6, Math.min(6, rem))
            dispatchCanvasWheel(chunk, midX, midY)
            rem -= chunk
          }
        }
      }
      pinchLastDist = dist
      return
    }
    if (pinchActive) {
      event.preventDefault()
      event.stopImmediatePropagation()
    }
  }, { capture: true, passive: false })

  const handleTouchFinish = (event: TouchEvent): void => {
    if (dispatchingSynthetic) {
      return
    }
    if (pinchActive) {
      event.preventDefault()
      event.stopImmediatePropagation()
      if (event.touches.length === 0) {
        pinchActive = false
        pinchLastDist = 0
        pinchAcc = 0
        singleTouchForwarded = false
      }
      else if (event.touches.length < 2) {
        pinchLastDist = 0
        pinchAcc = 0
      }
      return
    }
    if (event.touches.length === 0) {
      singleTouchForwarded = false
    }
  }
  window.addEventListener('touchend', handleTouchFinish, { capture: true, passive: false })
  window.addEventListener('touchcancel', handleTouchFinish, { capture: true, passive: false })
}

export async function bootRuntime(ui: BootUi): Promise<void> {
  const { entryGame, isDebug, resolvedLang, activeFps, idleFps, extra } = parseQueryArgs()
  const localizedTitle = LOCALIZED_TITLES[resolvedLang]
  document.title = isDebug ? `${localizedTitle} [DEBUG]` : localizedTitle
  ui.canvas.setAttribute('aria-label', localizedTitle)
  if (ui.title) {
    ui.title.textContent = localizedTitle
  }

  // Register the frame pacer before viewport input guards so passive capture listeners
  // always wake on wheel/pinch events before stopImmediatePropagation() runs.
  const framePacer = installFramePacer(activeFps, idleFps)
  installViewportInputGuards(ui.canvas)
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

  ui.canvas.addEventListener('pointerdown', (event: PointerEvent) => {
    if (event.pointerType === 'mouse') {
      try {
        ui.canvas.setPointerCapture(event.pointerId)
      }
      catch {
        // Ignore synthetic PointerEvents without an active pointer ID.
      }
    }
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
      const paceMatch = /\[RENDER-PACE\]\s+(active|idle)/.exec(line)
      if (paceMatch) {
        framePacer.setLuaActive(paceMatch[1] === 'active')
        return
      }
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
      const titleMatch = /\[APP-TITLE\]\s+(.+)$/.exec(line)
      if (titleMatch) {
        const nextTitle = titleMatch[1]
        document.title = isDebug ? `${nextTitle} [DEBUG]` : nextTitle
        ui.canvas.setAttribute('aria-label', nextTitle)
        return
      }
      console.log(line)
    }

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
          storage = new SaveStorage(runtimeModule)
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
      storage = new SaveStorage(mod)
      storage.mount()
    }
    streamer = new AssetStreamer(mod, manifest, storage)

    // Hide HTML shell overlay immediately — Soluna renders the in-game loading view from frame 1.
    framePacer.bump(BOOT_HOLD_MS)
    ui.overlay.hidden = true
    ui.canvas.focus()

    for (const tier of pendingTiers.splice(0)) {
      streamer.request(tier)
    }
  }
  catch (error) {
    const msg = error instanceof Error ? error.message : String(error)
    ui.overlay.hidden = false
    setBootProgress(ui, `Startup failed: ${msg}`, 0, true)
    console.error('[nh.soluna] Boot failed:', error)
  }
}
