import { createHash } from 'node:crypto'
import { access, copyFile, mkdir, readdir, readFile, rm, stat, writeFile } from 'node:fs/promises'
import path from 'node:path'
import process from 'node:process'
import { fileURLToPath } from 'node:url'

const websiteDir = fileURLToPath(new URL('..', import.meta.url))
const repoRoot = path.resolve(websiteDir, '..')

const runtimeOut = path.join(websiteDir, 'public/runtime')
const gameOut = path.join(websiteDir, 'public/game')
const nhdataOut = path.join(websiteDir, 'public/nhdata')
const fontsOut = path.join(websiteDir, 'public/fonts')

const NHDATA_FILES = ['nhdat', 'symbols', 'sysconf', 'license']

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

async function resolveNhdataDir() {
  const candidates = [
    process.env.NHDATA_DIR,
    path.join(repoRoot, 'bin/linux/release/nhdata'),
    path.join(repoRoot, 'bin/macos/release/nhdata'),
    path.join(repoRoot, 'bin/msvc/release/nhdata'),
    path.join(repoRoot, 'bin/mingw/release/nhdata'),
  ].filter(Boolean)

  for (const dir of candidates) {
    if (await exists(path.join(dir, 'nhdat')) && await exists(path.join(dir, 'sysconf'))) {
      return dir
    }
  }
  throw new Error(`Could not locate NetHack nhdata directory. Checked: ${candidates.join(', ')}`)
}

function hashPrefix(buf) {
  return createHash('sha256').update(buf).digest('hex').slice(0, 12)
}

await Promise.all([
  rm(runtimeOut, { recursive: true, force: true }),
  rm(gameOut, { recursive: true, force: true }),
  rm(nhdataOut, { recursive: true, force: true }),
  rm(fontsOut, { recursive: true, force: true }),
])
await Promise.all([
  mkdir(runtimeOut, { recursive: true }),
  mkdir(gameOut, { recursive: true }),
  mkdir(nhdataOut, { recursive: true }),
  mkdir(fontsOut, { recursive: true }),
])

// 1. Copy Soluna WASM runtime + extlua_nh.wasm side module (no .zip archives).
const engineDir = path.join(repoRoot, '3rd/soluna/bin/emcc/release')
const runtimeSources = [
  ['soluna.js', process.env.SOLUNA_JS_PATH || path.join(engineDir, 'soluna.js')],
  ['soluna.wasm', process.env.SOLUNA_WASM_PATH || path.join(engineDir, 'soluna.wasm')],
  ['extlua_nh.wasm', process.env.EXTLUA_NH_WASM_PATH || path.join(repoRoot, 'bin/emcc/release/extlua_nh.wasm')],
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

// 2. Stage individual boot files (main.game, localization/*.dl, src/**/*.lua, boot mono font).
const bootManifest = []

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

for (const dirName of ['localization', 'src']) {
  const files = await collectFiles(path.join(repoRoot, dirName))
  for (const absPath of files) {
    const rel = path.relative(repoRoot, absPath).split(path.sep).join('/')
    if (rel.endsWith('.lua') || rel.endsWith('.dl')) {
      await stageBootFile(rel)
    }
  }
}

// Boot monospace font (JetBrains Mono) ensures immediate crisp UI & loading screen rendering.
await stageBootFile('asset/font/JetBrainsMono-Regular.ttf', true)

// 3. Stage in-game NetHack data tier (streamed after Soluna canvas enters frame 1).
const nhdataSrc = await resolveNhdataDir()
const nhdataManifest = []
for (const name of NHDATA_FILES) {
  const srcPath = path.join(nhdataSrc, name)
  const data = await readFile(srcPath)
  const hashed = `${name}.${hashPrefix(data)}`
  await writeFile(path.join(nhdataOut, hashed), data)
  nhdataManifest.push({
    name,
    memfs: `/nhdata/${name}`,
    url: `nhdata/${hashed}`,
    size: data.length,
  })
}

// 4. Stage deferred CJK font tier (streamed on demand or prefetched after nhdata).
const cjkRel = 'asset/font/SourceHanSansSC-Regular.ttf'
const cjkData = await readFile(path.join(repoRoot, cjkRel))
const cjkHashed = `SourceHanSansSC-Regular.${hashPrefix(cjkData)}.ttf`
await writeFile(path.join(fontsOut, cjkHashed), cjkData)

// Ship third-party notices and OFL-1.1 license text alongside redistributed Web fonts.
await Promise.all([
  copyFile(path.join(repoRoot, 'THIRD_PARTY_NOTICES.md'), path.join(websiteDir, 'public/THIRD_PARTY_NOTICES.md')),
  copyFile(path.join(repoRoot, 'asset/font/OFL-1.1.txt'), path.join(fontsOut, 'OFL-1.1.txt')),
])

const extluaPath = path.join(runtimeOut, 'extlua_nh.wasm')
const extluaSize = (await exists(extluaPath)) ? (await stat(extluaPath)).size : 0

const manifest = {
  extlua: {
    memfs: '/runtime/extlua_nh.wasm',
    url: 'runtime/extlua_nh.wasm',
    size: extluaSize,
  },
  boot: bootManifest,
  nhdata: nhdataManifest,
  font_cjk: {
    name: 'SourceHanSansSC-Regular.ttf',
    memfs: `/${cjkRel}`,
    url: `fonts/${cjkHashed}`,
    size: cjkData.length,
  },
}

await writeFile(
  path.join(websiteDir, 'src/asset-manifest.json'),
  `${JSON.stringify(manifest, null, 2)}\n`,
)

const bootBytes = bootManifest.reduce((sum, f) => sum + f.size, 0)
const nhBytes = nhdataManifest.reduce((sum, f) => sum + f.size, 0)
process.stdout.write(
  `Prepared nh.soluna web assets (zero .zip): ${bootManifest.length} boot files (${(bootBytes / 1024).toFixed(1)} KiB), `
  + `${nhdataManifest.length} nhdata files (${(nhBytes / 1024).toFixed(1)} KiB), `
  + `deferred CJK font (${(cjkData.length / 1048576).toFixed(2)} MiB).\n`,
)
