#!/usr/bin/env bash
# noview 交叉编译 —— 6 平台矩阵（对齐 notools / noui）：
#   darwin/arm64   macOS 原生（brew SDL3 动态库 + GPU shim/MSL）
#   darwin/amd64   Apple clang -arch x86_64 + 源码静态库（Metal framework）
#   linux/amd64    zig 交叉 + 源码静态库（dummy/offscreen，走 SDL_Render 回退）
#   linux/arm64    同上
#   windows/amd64  zig 交叉 + SDL3/ttf 官方 mingw 预编译包
#   windows/arm64  zig 交叉 + SDL3/ttf 官方 VC.zip arm64 库（MSVC COFF）
#
# 背景：noview 链接 noui 的两个 C shim 静态库（libnoui-shim /
# libnoui-gpu-shim，依赖 SDL3 + SDL3_ttf）与 noimg。GPU 后端是 macOS/MSL
# 专属，只有 darwin/arm64 带 GPU shim，其余平台用临时 package.noml 去掉
# noui-gpu-shim 链接。构建目标包是 noview（不是 demo），临时副本放在
# $REPO_ROOT/dist/.cross-noview/<target>/pkg，向上仍能找到 workspace.noml
# 的 noui/noimg 覆写。
#
# 用法:
#   noview/scripts/build-cross.sh <version> <target>
#     version  写入文件名的版本（如 0.1.0）
#     target   all | darwin-arm64 | darwin-amd64 | linux-amd64 | linux-arm64 |
#              windows-amd64 | windows-arm64
# 环境变量:
#   NOUI_SRC   noui 包目录（含 src/shim/*.c、build-shims.sh、ccwrap.sh）
#              默认 REPO_ROOT/../noui/noui；CI 传 _deps/nolang/noui
#   REPO_ROOT noview 仓库根（workspace.noml 所在），默认脚本上两级
#   PKG       noview 包目录，默认 REPO_ROOT/noview
#   CROSS_WORK_DIR  中间产物目录，默认 REPO_ROOT/dist/.cross-noview
#
# 关键坑（继承自 noui/scripts/build-cross.sh，均实测过）：
#   - Nolang 的 -cc 必须是可执行 wrapper；zig cc 不认 "-x ir"，需过滤。
#   - zig ar 只认 rcs；ranlib 不认 --target。
#   - harfbuzz 是 C++，CMake 需 CMAKE_CXX_COMPILER。
#   - SDL3 CMake 交叉要关 HIDAPI/X11/Wayland；SDL_ttf vendored 需要 submodule。
#   - windows/amd64 mingw 包含 i686/x86_64 两套，按 x86_64 过滤；
#     libSDL3.dll.a → libSDL3.a 别名；zlibstatic → libz.a。
set -euo pipefail

# 有些环境把 https://github.com/ 用 insteadOf 重写成 ssh（无交互时会卡在 host key 确认）。
export GIT_CONFIG_COUNT=1
export GIT_CONFIG_KEY_0=url.https://github.com/.insteadOf
export GIT_CONFIG_VALUE_0=https://github.com/

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT="${REPO_ROOT:-$(cd "$SCRIPT_DIR/../.." && pwd)}"
PKG="${PKG:-$REPO_ROOT/noview}"
NOUI_SRC="${NOUI_SRC:-$REPO_ROOT/../noui/noui}"

VER="${1:?用法: build-cross.sh <version> <target>}"
WHAT="${2:-all}"
WORK="${CROSS_WORK_DIR:-$REPO_ROOT/dist/cross}"
DIST="$PKG/dist"
ZIG="${ZIG:-$(command -v zig)}"

SDL3_TAG="release-3.4.20"
SDLTTF_TAG="release-3.2.2"
ZLIB_TAG="v1.3.1"

# SDL3 静态链接 macOS 所需 frameworks（取自 sdl3.pc 的 Libs.private）
MAC_FRAMEWORKS="-Wl,-framework,CoreMedia -Wl,-framework,CoreVideo -Wl,-framework,Cocoa \
-Wl,-weak_framework,UniformTypeIdentifiers -Wl,-framework,IOKit -Wl,-framework,ForceFeedback \
-Wl,-framework,Carbon -Wl,-framework,CoreAudio -Wl,-framework,AudioToolbox \
-Wl,-framework,AVFoundation -Wl,-framework,Foundation -Wl,-framework,GameController \
-Wl,-framework,Metal -Wl,-framework,QuartzCore -Wl,-weak_framework,CoreHaptics -lpthread -lm"

mkdir -p "$WORK" "$DIST"

say() { echo "[cross] $*"; }

need() { command -v "$1" >/dev/null 2>&1 || { echo "[cross] 缺少工具: $1" >&2; exit 1; }; }
need curl
need git
need cmake
need unzip
need "$ZIG"
"$ZIG" version
[ -f "$NOUI_SRC/package.noml" ] || { echo "[cross] 找不到 noui 包: $NOUI_SRC" >&2; exit 1; }
[ -f "$PKG/package.noml" ]      || { echo "[cross] 找不到 noview 包: $PKG" >&2; exit 1; }

out_name() {
    case "$1" in
        windows-amd64|windows-arm64) echo "noview-$1-$VER.exe" ;;
        *)                           echo "noview-$1-$VER" ;;
    esac
}

# ─────────────────────────────────────────────────────────────────────────────
# 源码下载（codeload 对 tar 稳定；SDL_ttf 的 vendored 依赖需 git submodule）
# ─────────────────────────────────────────────────────────────────────────────
fetch_sdl3_src() {
    local dir="$WORK/sdl3-src"
    [ -f "$dir/CMakeLists.txt" ] && return
    say "下载 SDL3 源码 ($SDL3_TAG)"
    mkdir -p "$dir"
    curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 "https://codeload.github.com/libsdl-org/SDL/tar.gz/refs/tags/$SDL3_TAG" \
        | tar xzf - -C "$dir" --strip-components=1
}

fetch_sdlttf_src() {
    local dir="$WORK/sdlttf-src"
    [ -f "$dir/CMakeLists.txt" ] && [ -f "$dir/external/freetype/CMakeLists.txt" ] && return
    say "下载 SDL_ttf 源码 + vendored 依赖 ($SDLTTF_TAG)"
    rm -rf "$dir"
    git clone --depth 1 --branch "$SDLTTF_TAG" https://github.com/libsdl-org/SDL_ttf.git "$dir"
    git -C "$dir" submodule update --init external/freetype external/harfbuzz
}

fetch_zlib_src() {
    local dir="$WORK/zlib-src"
    [ -f "$dir/CMakeLists.txt" ] && return
    say "下载 zlib 源码 ($ZLIB_TAG)"
    mkdir -p "$dir"
    curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 "https://codeload.github.com/madler/zlib/tar.gz/refs/tags/$ZLIB_TAG" \
        | tar xzf - -C "$dir" --strip-components=1
}

# ─────────────────────────────────────────────────────────────────────────────
# zig 交叉工具链 wrapper（Linux/Windows 两架构共用）
# 用法: make_zig_wrappers <name> <target> <cmake_system> <cmake_processor>
# ─────────────────────────────────────────────────────────────────────────────
make_zig_wrappers() {
    local name="$1" target="$2" system="$3" processor="$4"
    local dir="$WORK/$name"
    mkdir -p "$dir/bin"
    cat > "$dir/bin/cc" <<EOF
#!/bin/sh
exec "$ZIG" cc --target=$target "\$@"
EOF
    cat > "$dir/bin/cxx" <<EOF
#!/bin/sh
exec "$ZIG" c++ --target=$target "\$@"
EOF
    # CMake 用 "ar qc lib.a objs..."，zig ar 只认 rcs
    cat > "$dir/bin/ar" <<EOF
#!/bin/sh
args=""
for a in "\$@"; do
  case "\$a" in
    qc|q|rc|c) args="\$args rcs";;
    *) args="\$args \"\$a\"";;
  esac
done
eval exec "$ZIG" ar \$args
EOF
    # zig ranlib 不接受 --target，直接转发
    cat > "$dir/bin/ranlib" <<EOF
#!/bin/sh
exec "$ZIG" ranlib "\$@"
EOF
    chmod +x "$dir/bin/cc" "$dir/bin/cxx" "$dir/bin/ar" "$dir/bin/ranlib"
    cat > "$dir/toolchain.cmake" <<EOF
set(CMAKE_SYSTEM_NAME $system)
set(CMAKE_SYSTEM_PROCESSOR $processor)
set(CMAKE_C_COMPILER "$dir/bin/cc")
set(CMAKE_CXX_COMPILER "$dir/bin/cxx")
set(CMAKE_AR "$dir/bin/ar")
set(CMAKE_RANLIB "$dir/bin/ranlib")
EOF
}

# 生成 no build 的 cc wrapper（注入 -L 库路径 + 过滤 "-x ir"）
make_no_ccwrap_zig() {
    local out="$1" target="$2"; shift 2
    local ldflags=""
    for d in "$@"; do ldflags="$ldflags -L\"$d\""; done
    cat > "$out" <<EOF
#!/bin/sh
args=""; prev=""
for a in "\$@"; do
  if [ "\$prev" = "-x" ] && [ "\$a" = "ir" ]; then prev=""; continue; fi
  if [ "\$a" = "-x" ]; then prev="-x"; continue; fi
  prev=""; args="\$args \"\$a\""
done
eval exec "$ZIG" cc --target=$target $ldflags \$args
EOF
    chmod +x "$out"
}

# GPU stub：非 darwin/arm64 目标运行期不会进 GPU 分支（app-use-gpu 才切），
# 但 noui app.no 里所有 noui_gpu_* FFI 引用都会被编译进模块，链接期需要符号。
# 签名按 app.no 的 FFI 声明写；返回 0/NULL 即可，这些平台永远不会调用它们。
write_gpu_stub() {
    local B="$1"
    cat > "$B/gpu_stub.c" <<'EOF'
int noui_gpu_init(void) { return -1; }
int noui_gpu_active(void) { return 0; }
void noui_gpu_set_clear(int r, int g, int b, int a) { (void)r;(void)g;(void)b;(void)a; }
long long noui_gpu_window_create(const char *title, int w, int h) { (void)title;(void)w;(void)h; return 0; }
long long noui_gpu_window_get_size(void) { return 0; }
void noui_gpu_draw_rect(double x, double y, double w, double h, int r, int g, int b, int a) {}
void noui_gpu_frame(void) {}
void noui_gpu_delay(int ms) { (void)ms; }
int noui_gpu_font_init(const char *path, double size) { (void)path;(void)size; return -1; }
const char *noui_gpu_font_path(void) { return 0; }
double noui_gpu_font_size(void) { return 0; }
int noui_gpu_font_reopen(double scale1000) { (void)scale1000; return -1; }
void noui_gpu_font_close(void) {}
void noui_gpu_font_cands_clear(void) {}
int noui_gpu_font_cands_add(const char *path) { (void)path; return -1; }
long long noui_gpu_font_cands_count(void) { return 0; }
const char *noui_gpu_font_cands_at(long long i) { (void)i; return 0; }
long long noui_gpu_font_defaults_count(void) { return 0; }
const char *noui_gpu_font_defaults_at(long long i) { (void)i; return 0; }
int noui_gpu_font_active(void) { return 0; }
long long noui_gpu_img_load(const char *path) { (void)path; return 0; }
long long noui_gpu_text_load(const char *text) { (void)text; return 0; }
long long noui_gpu_tex_size(long long id) { (void)id; return 0; }
void noui_gpu_draw_tex(double x, double y, double w, double h, long long id, int r, int g, int b, int a) {}
void noui_gpu_draw_tex_rot(double x, double y, double w, double h, long long id, double angle, int flip) {}
void noui_gpu_draw_round(double x, double y, double w, double h, double rad, int r, int g, int b, int a) {}
void noui_gpu_draw_shadow(double x, double y, double w, double h, double rad, double dy, int r, int g, int b, int a) {}
long long noui_gpu_display_scale1000(void) { return 1000; }
void noui_gpu_quit(void) {}
EOF
}

# 临时 package.noml：去掉 GPU shim 链接（GPU 仅 darwin/arm64 可用）
make_pkg_no_gpu() {
    local src="$1" dst="$2"
    rm -rf "$dst"; cp -R "$src" "$dst"
    python3 - "$dst/package.noml" <<'PY'
import sys
p=sys.argv[1]; s=open(p).read()
s=s.replace("'noui-gpu-shim', ", "")
open(p,'w').write(s)
PY
}

# 从源码交叉编 SDL3 + zlib + SDL_ttf 全套静态库（Linux 两架构 / darwin-amd64 共用）
build_sdl_stack_from_source() {
    local B="$1"; shift
    local extra=("$@")
    say "交叉编 SDL3 静态库"
    cmake -S "$WORK/sdl3-src" -B "$B/sdl3-build" "${extra[@]}" \
        -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_HIDAPI=OFF \
        -DSDL_X11=OFF -DSDL_WAYLAND=OFF -DSDL_ALSA=OFF -DSDL_PULSEAUDIO=OFF \
        -DSDL_TEST=OFF -DSDL_EXAMPLES=OFF \
        -DCMAKE_BUILD_TYPE=RelWithDebInfo >/dev/null
    cmake --build "$B/sdl3-build" --target SDL3-static -j4 >/dev/null

    say "交叉编 zlib 静态库"
    cmake -S "$WORK/zlib-src" -B "$B/zlib-build" "${extra[@]}" \
        -DBUILD_SHARED_LIBS=OFF -DCMAKE_BUILD_TYPE=RelWithDebInfo >/dev/null
    cmake --build "$B/zlib-build" --target zlibstatic -j4 >/dev/null
    [ -f "$B/zlib-build/libzlibstatic.a" ] && cp "$B/zlib-build/libzlibstatic.a" "$B/zlib-build/libz.a"

    say "交叉编 SDL_ttf + vendored freetype/harfbuzz 静态库"
    cmake -S "$WORK/sdlttf-src" -B "$B/ttf-build" "${extra[@]}" \
        -DSDL3_DIR="$B/sdl3-build" \
        -DSDLTTF_VENDORED=ON -DSDLTTF_PLUTOSVG=OFF \
        -DBUILD_SHARED_LIBS=OFF -DSDLTTF_SAMPLES=OFF -DSDLTTF_INSTALL=OFF \
        -DCMAKE_BUILD_TYPE=RelWithDebInfo >/dev/null
    cmake --build "$B/ttf-build" --target SDL3_ttf-static -j4 >/dev/null
}

# 在指定包目录里跑 no build（临时副本或原包）。
# 注意：必须以仓库根为 cwd、把包目录作为参数传入；直接 `cd 包目录 && no build .`
# 会让 workspace.noml 的依赖覆写解析不到（noui/noimg 导入全丢），这是工具链
# 当前对 "." 参数的处理差异，绕开即可。
build_noview_pkg() {
    local dir="$1" ccwrap="$2" target_flag="${3:-}" out="$4"
    local args=(-cc "$ccwrap" -o "$out")
    if [ -n "$target_flag" ]; then args+=(-target "$target_flag"); fi
    ( cd "$REPO_ROOT" && no build "${args[@]}" "$dir" )
}

# ─────────────────────────────────────────────────────────────────────────────
# Linux（amd64 / arm64）
# ─────────────────────────────────────────────────────────────────────────────
build_linux() {
    local arch="$1"
    local target system processor
    case "$arch" in
        amd64) target=x86_64-linux-gnu;  system=Linux; processor=x86_64;;
        arm64) target=aarch64-linux-gnu; system=Linux; processor=aarch64;;
        *) echo "[cross] 未支持的 linux 架构: $arch" >&2; exit 1;;
    esac
    local what="linux-$arch"
    say "准备 $what 交叉工具链 ($target)"
    make_zig_wrappers "$what" "$target" "$system" "$processor"
    local B="$WORK/$what" TC="$WORK/$what/toolchain.cmake"

    fetch_sdl3_src; fetch_sdlttf_src; fetch_zlib_src
    build_sdl_stack_from_source "$B" -DCMAKE_TOOLCHAIN_FILE="$TC" -DSDL_UNIX_CONSOLE_BUILD=ON

    say "交叉编 noui shim ($what)"
    mkdir -p "$B/libs"
    "$ZIG" cc --target="$target" -c -O1 \
        -I"$WORK/sdl3-src/include" -I"$WORK/sdlttf-src/include" \
        "$NOUI_SRC/src/shim/shim.c" -o "$B/shim.o"
    "$ZIG" cc --target="$target" -c -O1 \
        -I"$WORK/zlib-src" -I"$B/zlib-build" \
        "$NOUI_SRC/src/shim/img_png.c" -o "$B/img_png.o"
    "$ZIG" ar rcs "$B/libs/libnoui-shim.a" "$B/shim.o" "$B/img_png.o"
    # noui 自己的 package.noml 声明了 link-libs（含 noui-gpu-shim），编译器会合并
    # 依赖包的 link-libs，所以非 macOS 目标也必须提供一个 -lnoui-gpu-shim。
    write_gpu_stub "$B"
    "$ZIG" cc --target="$target" -c -O1 "$B/gpu_stub.c" -o "$B/gpu_stub.o"
    "$ZIG" ar rcs "$B/libs/libnoui-gpu-shim.a" "$B/gpu_stub.o"

    make_no_ccwrap_zig "$B/ccwrap" "$target" \
        "$B/libs" "$B/sdl3-build" "$B/ttf-build" \
        "$B/ttf-build/external/freetype" "$B/ttf-build/external/harfbuzz" "$B/zlib-build"

    say "编 noview ${what}（临时去掉 GPU shim 链接）"
    local pkg="$B/pkg"
    make_pkg_no_gpu "$PKG" "$pkg"
    build_noview_pkg "$pkg" "$B/ccwrap" "$target" "$DIST/$(out_name "$what")"
    file "$DIST/$(out_name "$what")"
}

# ─────────────────────────────────────────────────────────────────────────────
# Windows（amd64 / arm64）
# ─────────────────────────────────────────────────────────────────────────────
build_windows() {
    local arch="$1"
    local target system processor
    case "$arch" in
        amd64) target=x86_64-windows-gnu;  system=Windows; processor=x86_64;;
        arm64) target=aarch64-windows-gnu; system=Windows; processor=aarch64;;
        *) echo "[cross] 未支持的 windows 架构: $arch" >&2; exit 1;;
    esac
    local what="windows-$arch"
    say "准备 $what 交叉工具链 ($target)"
    make_zig_wrappers "$what" "$target" "$system" "$processor"
    local B="$WORK/$what" TC="$WORK/$what/toolchain.cmake"
    mkdir -p "$B/libs"

    local SDL3_INC SDL3_LIB TTF_INC TTF_LIB SDL3_A TTF_A
    if [ "$arch" = amd64 ]; then
        mkdir -p "$B/sdl3" "$B/ttf"
        say "下载 SDL3 / SDL_ttf mingw 预编译包"
        if [ ! -f "$B/sdl3/x86_64-w64-mingw32/include/SDL3/SDL.h" ]; then
            curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 -o "$B/sdl3.tar.gz" \
                "https://github.com/libsdl-org/SDL/releases/download/$SDL3_TAG/SDL3-devel-${SDL3_TAG#release-}-mingw.tar.gz"
            tar xzf "$B/sdl3.tar.gz" -C "$B/sdl3" --strip-components=1
        fi
        if [ ! -f "$B/ttf/x86_64-w64-mingw32/include/SDL3_ttf/SDL_ttf.h" ]; then
            curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 -o "$B/ttf.tar.gz" \
                "https://github.com/libsdl-org/SDL_ttf/releases/download/$SDLTTF_TAG/SDL3_ttf-devel-${SDLTTF_TAG#release-}-mingw.tar.gz"
            tar xzf "$B/ttf.tar.gz" -C "$B/ttf" --strip-components=1
        fi
        local SDL3_H TTF_H
        SDL3_H=$(find "$B/sdl3" -type f -name SDL.h -path '*x86_64*' | head -1)
        TTF_H=$(find "$B/ttf" -type f -name SDL_ttf.h -path '*x86_64*' | head -1)
        SDL3_A=$(find "$B/sdl3" -type f -name 'libSDL3.dll.a' -path '*x86_64*' | head -1)
        TTF_A=$(find "$B/ttf" -type f -name 'libSDL3_ttf.dll.a' -path '*x86_64*' | head -1)
        [ -n "$SDL3_H" ] && [ -n "$TTF_H" ] && [ -n "$SDL3_A" ] && [ -n "$TTF_A" ] \
            || { echo "[cross] 未找到 mingw 包 x86_64 的头/库" >&2; exit 1; }
        SDL3_INC=$(dirname "$(dirname "$SDL3_H")")
        TTF_INC=$(dirname "$(dirname "$TTF_H")")
        SDL3_LIB=$(dirname "$SDL3_A")
        TTF_LIB=$(dirname "$TTF_A")
    else
        mkdir -p "$B/sdl3" "$B/ttf"
        say "下载 SDL3 / SDL_ttf VC.zip（arm64）"
        if [ ! -f "$B/sdl3/SDL3-3.4.20/include/SDL3/SDL.h" ]; then
            curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 -o "$B/sdl3.zip" \
                "https://github.com/libsdl-org/SDL/releases/download/$SDL3_TAG/SDL3-devel-${SDL3_TAG#release-}-VC.zip"
            unzip -q -o "$B/sdl3.zip" -d "$B/sdl3"
        fi
        if [ ! -f "$B/ttf/SDL3_ttf-3.2.2/include/SDL3_ttf/SDL_ttf.h" ]; then
            curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 -o "$B/ttf.zip" \
                "https://github.com/libsdl-org/SDL_ttf/releases/download/$SDLTTF_TAG/SDL3_ttf-devel-${SDLTTF_TAG#release-}-VC.zip"
            unzip -q -o "$B/ttf.zip" -d "$B/ttf"
        fi
        SDL3_INC="$B/sdl3/SDL3-3.4.20/include"
        TTF_INC="$B/ttf/SDL3_ttf-3.2.2/include"
        SDL3_LIB="$B/sdl3/SDL3-3.4.20/lib/arm64"
        TTF_LIB="$B/ttf/SDL3_ttf-3.2.2/lib/arm64"
        SDL3_A="$SDL3_LIB/SDL3.lib"
        TTF_A="$TTF_LIB/SDL3_ttf.lib"
        [ -f "$SDL3_A" ] && [ -f "$TTF_A" ] \
            || { echo "[cross] 未找到 VC.zip arm64 库" >&2; exit 1; }
    fi
    say "SDL3 include=$SDL3_INC lib=$SDL3_LIB"
    say "SDL_ttf include=$TTF_INC lib=$TTF_LIB"
    cp "$SDL3_A" "$B/libs/libSDL3.a"
    cp "$TTF_A" "$B/libs/libSDL3_ttf.a"
    # 运行时 DLL 按架构命名随 Release 发布（用户放到 exe 旁）。
    cp "$SDL3_LIB/../bin/SDL3.dll" "$DIST/SDL3-windows-$arch.dll" 2>/dev/null \
        || cp "$SDL3_LIB/SDL3.dll" "$DIST/SDL3-windows-$arch.dll"
    cp "$TTF_LIB/../bin/SDL3_ttf.dll" "$DIST/SDL3_ttf-windows-$arch.dll" 2>/dev/null \
        || cp "$TTF_LIB/SDL3_ttf.dll" "$DIST/SDL3_ttf-windows-$arch.dll"

    fetch_zlib_src
    say "交叉编 zlib (${what}，只构建静态库绕开 windres)"
    cmake -S "$WORK/zlib-src" -B "$B/zlib-build" \
        -DCMAKE_TOOLCHAIN_FILE="$TC" -DBUILD_SHARED_LIBS=OFF \
        -DCMAKE_BUILD_TYPE=RelWithDebInfo >/dev/null
    cmake --build "$B/zlib-build" --target zlibstatic -j4 >/dev/null
    [ -f "$B/zlib-build/libzlibstatic.a" ] && cp "$B/zlib-build/libzlibstatic.a" "$B/zlib-build/libz.a"

    say "交叉编 noui shim ($what)"
    "$ZIG" cc --target="$target" -c -O1 -I"$SDL3_INC" -I"$TTF_INC" \
        "$NOUI_SRC/src/shim/shim.c" -o "$B/shim.o"
    "$ZIG" cc --target="$target" -c -O1 -I"$WORK/zlib-src" -I"$B/zlib-build" \
        "$NOUI_SRC/src/shim/img_png.c" -o "$B/img_png.o"
    "$ZIG" ar rcs "$B/libs/libnoui-shim.a" "$B/shim.o" "$B/img_png.o"
    write_gpu_stub "$B"
    "$ZIG" cc --target="$target" -c -O1 "$B/gpu_stub.c" -o "$B/gpu_stub.o"
    "$ZIG" ar rcs "$B/libs/libnoui-gpu-shim.a" "$B/gpu_stub.o"   # 非 macOS 目标的 GPU stub

    make_no_ccwrap_zig "$B/ccwrap" "$target" "$B/libs" "$B/zlib-build"

    say "编 noview ${what}（临时去掉 GPU shim 链接）"
    local pkg="$B/pkg"
    make_pkg_no_gpu "$PKG" "$pkg"
    build_noview_pkg "$pkg" "$B/ccwrap" "$target" "$DIST/$(out_name "$what")"
    # Windows 链接器会顺带产出 .pdb。对齐 nolang build-nolang action 的
    # windows-pdb 参数语义：默认 false = 不发布调试符号，置 true 才保留。
    if [ "${WINDOWS_PDB:-false}" != "true" ]; then
        rm -f "$DIST"/*.pdb
    fi
    file "$DIST/$(out_name "$what")"
}

# ─────────────────────────────────────────────────────────────────────────────
# macOS
# ─────────────────────────────────────────────────────────────────────────────
build_macos_arm64() {
    local what=darwin-arm64
    say "编 macOS/arm64 noview（原生，含 GPU shim）"
    export PATH="/opt/homebrew/bin:/opt/homebrew/opt/llvm/bin:$PATH"
    ( cd "$NOUI_SRC" && ./build-shims.sh )
    build_noview_pkg "$PKG" "$NOUI_SRC/ccwrap.sh" "" "$DIST/$(out_name "$what")"
    file "$DIST/$(out_name "$what")"
}

build_macos_amd64() {
    local what=darwin-amd64
    say "编 macOS/amd64 noview（Apple clang -arch x86_64 + 源码静态库）"
    local B="$WORK/$what"
    fetch_sdl3_src; fetch_sdlttf_src; fetch_zlib_src
    build_sdl_stack_from_source "$B" \
        -DCMAKE_OSX_ARCHITECTURES=x86_64 \
        -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++

    say "编 darwin/amd64 shim"
    mkdir -p "$B/libs"
    /usr/bin/clang -arch x86_64 -c -O1 \
        -I"$WORK/sdl3-src/include" -I"$WORK/sdlttf-src/include" \
        "$NOUI_SRC/src/shim/shim.c" -o "$B/shim.o"
    /usr/bin/clang -arch x86_64 -c -O1 \
        -I"$WORK/zlib-src" -I"$B/zlib-build" \
        "$NOUI_SRC/src/shim/img_png.c" -o "$B/img_png.o"
    /usr/bin/libtool -static -o "$B/libs/libnoui-shim.a" "$B/shim.o" "$B/img_png.o"
    write_gpu_stub "$B"
    /usr/bin/clang -arch x86_64 -c -O1 "$B/gpu_stub.c" -o "$B/gpu_stub.o"
    /usr/bin/ar rcs "$B/libs/libnoui-gpu-shim.a" "$B/gpu_stub.o"   # amd64 走 SDL_Render 回退

    cat > "$B/ccwrap" <<EOF
#!/bin/sh
exec /usr/bin/clang -arch x86_64 \
  -L"$B/libs" -L"$B/sdl3-build" -L"$B/ttf-build" \
  -L"$B/ttf-build/external/freetype" -L"$B/ttf-build/external/harfbuzz" \
  -L"$B/zlib-build" \
  "\$@" $MAC_FRAMEWORKS
EOF
    chmod +x "$B/ccwrap"

    say "编 noview darwin/amd64（临时去掉 GPU shim 链接）"
    local pkg="$B/pkg"
    make_pkg_no_gpu "$PKG" "$pkg"
    # runner 是 arm64，必须显式给 amd64 target：否则编译器按宿主 probe 出
    # arm64 的 emit triple，链接期 clang -arch x86_64 编 .o 时架构不匹配。
    build_noview_pkg "$pkg" "$B/ccwrap" "x86_64-apple-macos15.0" "$DIST/$(out_name "$what")"
    file "$DIST/$(out_name "$what")"
}

usage() {
    echo "用法: build-cross.sh <version> <target>"
    echo "  target: all | darwin-arm64 | darwin-amd64 | linux-amd64 | linux-arm64 | windows-amd64 | windows-arm64"
    exit 2
}

case "$WHAT" in
    all)
        build_macos_arm64; build_macos_amd64
        build_linux amd64; build_linux arm64
        build_windows amd64; build_windows arm64;;
    darwin-arm64)   build_macos_arm64;;
    darwin-amd64)   build_macos_amd64;;
    linux-amd64)    build_linux amd64;;
    linux-arm64)    build_linux arm64;;
    windows-amd64)  build_windows amd64;;
    windows-arm64)  build_windows arm64;;
    *)              usage;;
esac

say "完成，产物："
ls -lh "$DIST"/noview-* 2>/dev/null || true
