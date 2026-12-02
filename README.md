# noview

一个用 [Nolang](https://github.com/lizongying/nolang) 写的极简图片查看器，基于 [noui](https://github.com/lizongying/noui)（macOS GPU 加速）与 [noimg](https://github.com/lizongying/notools)。

预览并浏览目录中的图片； macOS 走 Metal 渲染路径，其余平台回退到 SDL_Render，只用键盘操作，退出即写回打印进度日志。

## 安装

包主页（含版本与说明）：<https://lizongying.github.io/nohub/?package=noview:v0.1.1@github.com/lizongying/noview>

```sh
# 一键安装（自动选当前平台二进制，装到 ~/no/bin 并软链到 /usr/local/bin）
no install noview@github.com/lizongying/noview
# 指定版本
no install noview:v0.1.1@github.com/lizongying/noview

# 作为 Nolang 依赖引入（预编译 AST 包 noview-ast.zip）
no add noview:v0.1.1@github.com/lizongying/noview
```

也可以直接从 [Releases](https://github.com/lizongying/noview/releases) 下载对应平台的单个可执行文件（`noview-<os>-<arch>-v<版本>`，附 SHA-256 校验和）。所有平台都是单文件程序，不需要额外的 DLL / dylib。

## 使用

```sh
noview /path/to/image.png
noview /path/to/dir        # 进入后可用方向键浏览
noview -h | --help
```

| 按键 | 作用 |
| --- | --- |
| ← / A、→ / D | 上一张 / 下一张（循环） |
| 滚轮或 + / − | 缩放 |
| 空格 | 放大到 1:1，再按复原适应窗口 |
| Q / ESC | 退出 |

打开目录下的任意图片后，左右切换会遍历该目录内全部支持的图片。环境变量 `NOVIEW_VERBOSE=1` 可输出逐帧日志。

## 构建

源码构建（macOS 需要 brew 的 SDL3 开发库）：

```sh
git clone https://github.com/lizongying/noview && cd noview/noview
brew install sdl3 sdl3_ttf        # 仅 macOS 本地构建需要
no build -o dist/noview .
```

跨平台发布构建在 `.github/workflows/release.yml` 里：macOS runner 上跑 `scripts/build-cross.sh`，按 `darwin-arm64 → darwin-amd64 → linux-amd64 → linux-arm64 → windows-amd64 → windows-arm64` 顺序产出自包含的单文件二进制；Windows 的 SDL3 / SDL_ttf / zlib 由脚本从源码静态编译并链入 exe，因此不再附带运行时 DLL。发布时还会用 `no pack` 生成平台无关的 `noview-ast.zip`，供 `no add` 取用。

推送 `v*` tag（或在 Actions 页面手动触发并填 tag）即可发布带 SHA-256 校验和的 GitHub Release。

## 依赖说明

本地构建 / 调试依赖仓库根目录的 `workspace.noml`：

```sh
export NOLANG_SRC=/Users/lizongying/IdeaProjects/no/src
export NOLANG_STD_SRC=/Users/lizongying/IdeaProjects/no/src/std
ln -sfn /Users/lizongying/IdeaProjects/noui/noui deps/noui
ln -sfn /Users/lizongying/IdeaProjects/notools/noimg deps/noimg
```

CI 无需 checkout，由 `actions/setup-deps` 拉取固定 tag 的 noui / noimg 源码并覆写 `workspace.noml`（上游尚未发齐 `<tool>-ast.zip`）。macOS 还需要 `brew install llvm sdl3 sdl3_ttf zig cmake`。

## License

MIT，见 [LICENSE](LICENSE)。
