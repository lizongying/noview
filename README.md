# noview

用 [Nolang](https://github.com/lizongying/nolang) 写的极简图片查看器：单窗口 GUI，渲染走 [noui](https://github.com/lizongying/nolang)（SDL3 shim），解码走 [noimg](https://github.com/lizongying/notools)。

工作区由 [nobootstrap](https://github.com/lizongying/nobootstrap) 生成，目录约定与 agent 路由见 `AGENTS.md`。

## 功能

- **格式**：PNG、JPG/JPEG、BMP、TIF/TIFF、WebP、GIF、PNM 系（PPM/PGM/PBM）、TGA、PAM
- **浏览**：←/→ 在目录内切换上一张 / 下一张（循环）；传入目录即浏览其中全部图片；也可以把图片文件拖进窗口打开
- **视图**：滚轮缩放（5%–2000%）、拖动平移、R 每次旋转 90°、F 水平翻转、0 / 空格复位视图
- **退出**：ESC / q，或直接关闭窗口
- 底部状态栏实时显示文件名、尺寸、缩放比例、当前序号与旋转角度

## 快速开始

安装 Nolang 编译器：

```sh
curl -fsSL https://raw.githubusercontent.com/lizongying/nolang/main/install.sh | sh
```

构建并运行：

```sh
no build noview
./noview/dist/noview path/to/image.png
```

开发调试也可以直接跑包入口（不带参数会打印用法 `usage: noview <image-file>`）：

```sh
no run noview
```

### 依赖说明

本地构建除了编译器，还需要 LLVM/clang 与 SDL3 + SDL3_ttf（macOS：`brew install llvm sdl3 sdl3_ttf`）。另外 `workspace.noml` 以同级目录覆写了 noui / noimg（上游尚未发齐 `-ast.zip`），构建前请确认 `../noui/noui` 与 `../notools/noimg` 存在；CI 里由 `.github/actions/setup-deps` 自动检出。

## 测试

```sh
no test noview/tests
```

覆盖扩展名识别、contain 布局几何（适配 / 缩放 / 旋转）、缩放夹取、noimg 编解码往返与目录列举。CI 另做无头冒烟：dummy 视频驱动下渲染两帧，校验装载成功并正常退出。

## 构建与发布

除 `no build` 外，`noview/scripts/build-cross.sh` 提供 6 平台交叉编译（GPU 后端仅 darwin/arm64 可用，其余平台走 SDL_Render 回退）：

```sh
noview/scripts/build-cross.sh <version> <target|all>
# target: darwin-arm64 | darwin-amd64 | linux-amd64 | linux-arm64 | windows-amd64 | windows-arm64
```

Windows 产物也是单文件 exe：SDL3 / SDL3_ttf / zlib 从源码静态编译并链进可执行文件，不再附带 DLL。推送 `v*` tag（或手动触发）会执行 `.github/workflows/release.yml`，发布带 SHA-256 校验和的 GitHub Release。

## 环境变量

- `NOVIEW_MAX_FRAMES`：主循环最多渲染的帧数，默认 `0` 表示不限（冒烟 / 性能测试用）
- `NOVIEW_VERBOSE=1`：打印每张图的装载信息（路径、纹理 id、尺寸、序号）

## 目录结构

```
noview/
├── AGENTS.md              # AI agent 指南（动手前必读）
├── workspace.noml         # 工作区定义：登记同名包与本地依赖覆写
├── .agents/               # rules / skills / plans / specs（唯一权威）
├── scripts/sync-agents.sh # 把 .agents 同步到各 AI 工具目录（幂等）
├── .github/               # CI：test.yml / release.yml 及 setup actions
└── noview/                # 同名包
    ├── main.no            # 入口：事件泵 + 渲染主循环
    ├── lib.no             # 对外纯逻辑 API 导出
    ├── src/core.no        # 格式分派 / 纹理装载 / 目录列举 / 布局几何
    ├── tests/             # 单元测试（fixtures/pixel.png 样张）
    ├── scripts/build-cross.sh
    ├── package.noml       # 包清单（noui / noimg 依赖与链接配置）
    └── dist/              # 构建产物
```

## Agent 约定

`.agents/` 是唯一权威来源，各工具目录（.cursor、.catpaw 等）都是指向它的软链接，不要直接改链接内容。更新 `.agents/` 后重新同步：

```sh
sh scripts/sync-agents.sh          # 创建 / 修复软链接
sh scripts/sync-agents.sh --check  # 只检查，不修改
```

## License

MIT（见 `noview/package.noml`）
