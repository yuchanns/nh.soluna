import { createHash } from 'node:crypto'
import { access, copyFile, mkdir, readdir, readFile, rm, writeFile } from 'node:fs/promises'
import path from 'node:path'
import process from 'node:process'
import { fileURLToPath } from 'node:url'

const websiteDir = fileURLToPath(new URL('..', import.meta.url))
const repoRoot = path.resolve(websiteDir, '..')

const runtimeOut = path.join(websiteDir, 'public/runtime')
const gameOut = path.join(websiteDir, 'public/game')
const nhdataOut = path.join(websiteDir, 'public/asset/nhdata')
const worldOut = path.join(websiteDir, 'public/asset/world')
const langOut = path.join(websiteDir, 'public/asset/lang')
const fontsOut = path.join(websiteDir, 'public/fonts')

const NHDATA_FILES = ['nhdat', 'symbols', 'sysconf', 'license']
const WORLD_FILES = [
  ['tod.dl', 'asset/world/tod.dl'],
  ['jianxiu.dl', 'asset/char/jianxiu.dl'],
  ['jianxiu.png', 'asset/char/jianxiu.png'],
  ['jianxiu_n.png', 'asset/char/jianxiu_n.png'],
  ['stages.dl', 'asset/stage/stages.dl'],
  ['mountain_gate.dl', 'asset/stage/mountain_gate.dl'],
  ['mountain_gate.png', 'asset/stage/mountain_gate.png'],
]
const SLICE_DIRS = [
  ['world_slices', 'asset/world/slices'],
]
const BOOT_DL_FILES = [
  'localization/setting.dl',
  'localization/english.dl',
]
const LANGUAGE_PACKS = {
  schinese: [
    ['schinese.dl', 'localization/schinese.dl'],
    ['encyclopedia_schinese.dl', 'localization/encyclopedia_schinese.dl'],
    ['quest_schinese.dl', 'localization/quest_schinese.dl'],
    ['messages_schinese.dl', 'localization/messages_schinese.dl'],
    ['FusionPixel12px-ZhHans.ttf', 'asset/font/FusionPixel12px-ZhHans.ttf'],
  ],
  japanese: [
    ['japanese.dl', 'localization/japanese.dl'],
    ['encyclopedia_japanese.dl', 'localization/encyclopedia_japanese.dl'],
    ['quest_japanese.dl', 'localization/quest_japanese.dl'],
    ['messages_japanese.dl', 'localization/messages_japanese.dl'],
    ['FusionPixel12px-Ja.ttf', 'asset/font/FusionPixel12px-Ja.ttf'],
  ],
}

async function exists(target) {
  try {
    await access(target)
    return true
  }
  catch {
    return false
  }
}

async function collectFiles(directory) {
  const out = []
  const entries = await readdir(directory, { withFileTypes: true })
  entries.sort((a, b) => a.name.localeCompare(b.name))
  for (const entry of entries) {
    const full = path.join(directory, entry.name)
    if (entry.isDirectory()) {
      out.push(...await collectFiles(full))
    }
    else if (entry.isFile()) {
      out.push(full)
    }
  }
  return out
}

function hashPrefix(buf) {
  return createHash('sha256').update(buf).digest('hex').slice(0, 12)
}

async function stageHashedList(outDir, urlPrefix, list) {
  const manifest = []
  for (const [name, relPath] of list) {
    const srcPath = path.join(repoRoot, relPath)
    const data = await readFile(srcPath)
    const ext = path.extname(name)
    const base = ext ? name.slice(0, -ext.length) : name
    const hashed = `${base}.${hashPrefix(data)}${ext}`
    await writeFile(path.join(outDir, hashed), data)
    manifest.push({
      name,
      memfs: `/${relPath}`,
      url: `${urlPrefix}/${hashed}`,
      size: data.length,
    })
  }
  return manifest
}

await Promise.all([
  rm(runtimeOut, { recursive: true, force: true }),
  rm(gameOut, { recursive: true, force: true }),
  rm(nhdataOut, { recursive: true, force: true }),
  rm(worldOut, { recursive: true, force: true }),
  rm(langOut, { recursive: true, force: true }),
  rm(path.join(websiteDir, 'public/nhdata'), { recursive: true, force: true }),
  rm(fontsOut, { recursive: true, force: true }),
])
await Promise.all([
  mkdir(runtimeOut, { recursive: true }),
  mkdir(gameOut, { recursive: true }),
  mkdir(nhdataOut, { recursive: true }),
  mkdir(worldOut, { recursive: true }),
  mkdir(langOut, { recursive: true }),
  mkdir(fontsOut, { recursive: true }),
])

// 1. Copy Soluna WASM runtime (boot) and content-hashed extlua_nh.wasm side module (async tier).
const engineDir = path.join(repoRoot, '3rd/soluna/bin/emcc/release')
const runtimeSources = [
  ['soluna.js', process.env.SOLUNA_JS_PATH || path.join(engineDir, 'soluna.js')],
  ['soluna.wasm', process.env.SOLUNA_WASM_PATH || path.join(engineDir, 'soluna.wasm')],
]

const allowMissingWasm = process.env.ALLOW_MISSING_WASM === '1'
for (const [name, source] of runtimeSources) {
  if (await exists(source)) {
    await copyFile(source, path.join(runtimeOut, name))
  }
  else if (!allowMissingWasm) {
    throw new Error(`Missing required WebAssembly runtime artifact: ${source}`)
  }
}

const extluaSource = process.env.EXTLUA_NH_WASM_PATH || path.join(repoRoot, 'bin/emcc/release/extlua_nh.wasm')
let extluaUrl = 'runtime/extlua_nh.wasm'
let extluaSize = 0
if (await exists(extluaSource)) {
  const extluaData = await readFile(extluaSource)
  const extluaHashed = `extlua_nh.${hashPrefix(extluaData)}.wasm`
  await writeFile(path.join(runtimeOut, extluaHashed), extluaData)
  extluaUrl = `runtime/${extluaHashed}`
  extluaSize = extluaData.length
}
else if (!allowMissingWasm) {
  throw new Error(`Missing required WebAssembly runtime artifact: ${extluaSource}`)
}

// 2. Stage minimal English boot files only (extlua_lit.wasm, game entries, English .dl, src/**/*.lua, boot pixel font).
const bootManifest = []

const extluaLitSource = process.env.EXTLUA_LIT_WASM_PATH || path.join(repoRoot, 'bin/emcc/release/extlua_lit.wasm')
if (await exists(extluaLitSource)) {
  const litData = await readFile(extluaLitSource)
  const litHashed = `extlua_lit.${hashPrefix(litData)}.wasm`
  await writeFile(path.join(runtimeOut, litHashed), litData)
  bootManifest.push({
    memfs: '/runtime/extlua_lit.wasm',
    url: `runtime/${litHashed}`,
    size: litData.length,
  })
}
else if (!allowMissingWasm) {
  throw new Error(`Missing required WebAssembly runtime artifact: ${extluaLitSource}`)
}

async function stageBootFile(relPath, contentHashed = false) {
  const srcPath = path.join(repoRoot, relPath)
  const data = await readFile(srcPath)
  let outRel = relPath
  if (contentHashed) {
    const ext = path.extname(relPath)
    outRel = `${relPath.slice(0, -ext.length)}.${hashPrefix(data)}${ext}`
  }
  const dstPath = path.join(gameOut, outRel)
  await mkdir(path.dirname(dstPath), { recursive: true })
  await writeFile(dstPath, data)
  bootManifest.push({
    memfs: `/${relPath}`,
    url: `game/${outRel}`,
    size: data.length,
  })
}

await stageBootFile('main.game')
await stageBootFile('debug.game')
for (const rel of BOOT_DL_FILES) {
  await stageBootFile(rel)
}

const srcFiles = await collectFiles(path.join(repoRoot, 'src'))
for (const absPath of srcFiles) {
  const rel = path.relative(repoRoot, absPath).split(path.sep).join('/')
  if (rel.endsWith('.lua')) {
    await stageBootFile(rel)
  }
}

await stageBootFile('asset/font/FusionPixel12px-Latin.ttf', true)

// 3. Stage in-game NetHack data tier (streamed after Soluna canvas enters frame 1).
const nhdataSrc = process.env.NHDATA_DIR || path.join(repoRoot, 'asset/nhdata')
if (!(await exists(path.join(nhdataSrc, 'nhdat'))) || !(await exists(path.join(nhdataSrc, 'sysconf')))) {
  throw new Error(`Missing NetHack data directory: ${nhdataSrc} (run luamake nh_data first)`)
}
const nhdataManifest = []
for (const name of NHDATA_FILES) {
  const srcPath = path.join(nhdataSrc, name)
  const data = await readFile(srcPath)
  const hashed = `${name}.${hashPrefix(data)}`
  await writeFile(path.join(nhdataOut, hashed), data)
  nhdataManifest.push({
    name,
    memfs: `/asset/nhdata/${name}`,
    url: `asset/nhdata/${hashed}`,
    size: data.length,
  })
}

// 4. Stage world .dl manifests + 3D slice strips + stage/character PNGs (streamed after frame 1 alongside nhdata).
const worldEntries = [...WORLD_FILES]
for (const [prefix, relDir] of SLICE_DIRS) {
  const absFiles = await collectFiles(path.join(repoRoot, relDir))
  for (const absPath of absFiles) {
    const rel = path.relative(repoRoot, absPath).split(path.sep).join('/')
    const base = path.basename(absPath)
    if (base.endsWith('.dl') || base.endsWith('.png')) {
      worldEntries.push([`${prefix}_${base}`, rel])
    }
  }
}
const worldManifest = await stageHashedList(worldOut, 'asset/world', worldEntries)

// 5. Stage strictly on-demand language packs (catalog .dl + font; never prefetched on English boot).
const languagesManifest = {}
for (const [langName, entries] of Object.entries(LANGUAGE_PACKS)) {
  languagesManifest[langName] = await stageHashedList(langOut, 'asset/lang', entries)
}

// Ship third-party notices and OFL-1.1 license text alongside redistributed Web fonts.
await Promise.all([
  copyFile(path.join(repoRoot, 'THIRD_PARTY_NOTICES.md'), path.join(websiteDir, 'public/THIRD_PARTY_NOTICES.md')),
  copyFile(path.join(repoRoot, 'asset/font/OFL-1.1.txt'), path.join(fontsOut, 'OFL-1.1.txt')),
])

const manifest = {
  extlua: {
    name: 'extlua_nh.wasm',
    memfs: '/runtime/extlua_nh.wasm',
    url: extluaUrl,
    size: extluaSize,
  },
  boot: bootManifest,
  nhdata: nhdataManifest,
  world: worldManifest,
  languages: languagesManifest,
}

await writeFile(
  path.join(websiteDir, 'src/asset-manifest.json'),
  `${JSON.stringify(manifest, null, 2)}\n`,
)

const bootBytes = bootManifest.reduce((sum, f) => sum + f.size, 0)
const nhBytes = nhdataManifest.reduce((sum, f) => sum + f.size, 0)
const worldBytes = worldManifest.reduce((sum, f) => sum + f.size, 0)
const langSummary = Object.entries(languagesManifest)
  .map(([k, files]) => `${k} (${(files.reduce((sum, f) => sum + f.size, 0) / 1048576).toFixed(2)} MiB)`)
  .join(', ')
process.stdout.write(
  `Prepared nh.soluna web assets (zero .zip): ${bootManifest.length} boot files (${(bootBytes / 1024).toFixed(1)} KiB), `
  + `async extlua_nh.wasm (${(extluaSize / 1048576).toFixed(2)} MiB), `
  + `${nhdataManifest.length} nhdata files (${(nhBytes / 1024).toFixed(1)} KiB), `
  + `${worldManifest.length} world files (${(worldBytes / 1048576).toFixed(2)} MiB), `
  + `on-demand language packs: ${langSummary}.\n`,
)
