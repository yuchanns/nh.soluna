# nh.soluna

A [NetHack](https://github.com/NetHack/NetHack) frontend written with [Soluna](https://github.com/cloudwu/soluna).

## Clone

```sh
git clone --recurse-submodules https://github.com/yuchanns/nh.soluna.git
cd nh.soluna
```

## Build

Build with the `luamake` binary bundled in `3rd/soluna`:

```sh
# macOS (Apple Silicon)
./3rd/soluna/bin/luamake-bin/bin/osx_arm64/luamake

# macOS (Intel)
./3rd/soluna/bin/luamake-bin/bin/osx/luamake

# Linux (x86_64)
./3rd/soluna/bin/luamake-bin/bin/linux/luamake

# Linux (ARM64)
./3rd/soluna/bin/luamake-bin/bin/linux_arm64/luamake

# Windows
.\3rd\soluna\bin\luamake-bin\bin\win32\luamake.exe
```
