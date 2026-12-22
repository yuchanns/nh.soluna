# 更始道 (NetHack Renewal)

A [NetHack 5.0](https://github.com/NetHack/NetHack) frontend written with [Soluna](https://github.com/cloudwu/soluna).

- **Real `libnh` engine**: runs upstream NetHack 5.0 directly via `shim_graphics` without modifying `3rd/nh` or `3rd/soluna`.
- **Always-on 2 Hz real-time cadence**: the world ticks every `0.5s` during exploration (`Space` toggles Pause / Resume; every player action resets the tick timer immediately).
- **Unified bundled pixel fonts & Day-0 i18n**: renders identically across macOS, Linux, Windows, and Web with bundled Fusion Pixel 12px subsets (`F2` or top bar cycles English / 简体中文 / 日本語).
- **Zero-zip WebAssembly delivery**: streams individual boot scripts first for instant entry into Soluna, then downloads NetHack data and deferred CJK fonts in-game with atomic MEMFS swaps and `IDBFS` save persistence (`/persistent/games/gengshidao`).

## Clone

```sh
git clone --recurse-submodules https://github.com/yuchanns/nh.soluna.git
cd nh.soluna
```

## Native Build & Run

Build with the `luamake` binary bundled in `3rd/soluna`:

```sh
# macOS (Apple Silicon)
./3rd/soluna/bin/luamake-bin/bin/osx_arm64/luamake
./3rd/soluna/bin/macos/release/soluna main.game cpath=bin/macos/release/?.so
# Debug (Wizard -D) mode:
./3rd/soluna/bin/macos/release/soluna debug.game cpath=bin/macos/release/?.so

# macOS (Intel)
./3rd/soluna/bin/luamake-bin/bin/osx/luamake
./3rd/soluna/bin/macos/release/soluna main.game cpath=bin/macos/release/?.so

# Linux (x86_64)
./3rd/soluna/bin/luamake-bin/bin/linux/luamake
./3rd/soluna/bin/linux/release/soluna main.game cpath=bin/linux/release/?.so

# Linux (ARM64)
./3rd/soluna/bin/luamake-bin/bin/linux_arm64/luamake
./3rd/soluna/bin/linux/release/soluna main.game cpath=bin/linux/release/?.so

# Windows
.\3rd\soluna\bin\luamake-bin\bin\win32\luamake.exe
.\3rd\soluna\bin\msvc\release\soluna.exe main.game cpath=bin/msvc/release/?.dll
```

## Controls

- `Space`: Pause / Resume real-time 2 Hz world tick
- Arrow keys / `hjkl` / `yubn` / Mouse click: Move / interact
- `i`: Inventory · `#`: Extended commands · `S`: Save & quit · `?`: Help
- `F2`: Switch UI language (English / 简体中文 / 日本語)

## Licenses

- NetHack 5.0: NetHack General Public License (`LICENSE`)
- Bundled fonts and third-party components: `THIRD_PARTY_NOTICES.md`
