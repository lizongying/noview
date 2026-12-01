# Agent 指南 — noview

本文件面向 AI 编码代理：说明本工作区的结构与约定。动手前先按下面的路由读取
`.agents/skills/` 中对应 skill，再开始写代码。

> 本工作区由 [nobootstrap](https://github.com/lizongying/nobootstrap) 生成。
> `.agents/` 是唯一权威来源；其余工具目录通过软链接指向它，不要直接修改链接里的内容。

## 1. 目录结构

| 路径 | 职责 |
| --- | --- |
| `workspace.noml` | 工作区根定义，登记各包路径 |
| `noview/` | 同名 Nolang 包：`main.no` 入口、`lib.no` 导出、`src/`、`tests/` |
| `.agents/rules/` | 项目红线与通用规则 |
| `.agents/skills/` | 语言 / 编译器深度知识（按需加载） |
| `.agents/plans/` `.agents/specs/` | AI 实施计划与需求 / 技术规格落盘 |
| `scripts/sync-agents.sh` | 把 `.agents/` 同步到各工具目录（幂等） |

## 2. 常用命令

```sh
no run noview              # 构建并运行同名包
no build noview            # 只构建
no test noview/tests       # 运行测试
no fmt -w noview           # 格式化 .no / .noml
sh scripts/sync-agents.sh           # 重新同步 .agents 软链接
```

未安装编译器时：`curl -fsSL https://raw.githubusercontent.com/lizongying/nolang/main/install.sh | sh`

## 3. Agent Skills 路由

| skill | 何时用 |
| --- | --- |
| `nolang-app` | 写 / 改 `noview/**/*.no` 业务代码、std API、包 / workspace、FFI、并发 |
| `nolang-core` | 语言语义 / 语法 / std 签名查询，以及代码评审；由角色 skill 依赖 |
| `nolang-compiler` | 仅当本工作区同时维护 `no` 编译器源码（`src/**/*.go`）时加载 |

优先级：实测 > `AGENTS.md` > `.agents/rules/` > 角色 skill > `nolang-core`。
单次加载正文上限 1200 行：先看 `SKILL.md` 路由，再按需读取子模块，不要整目录硬读。

## 4. 约定

- `;` 是**行注释**，不是语句分隔符；每条语句独占一行。
- Nolang 切片写作 `[]T`，数组写作 `[N]T`。
- `no fmt` 是 `.no` 与 `.noml` 风格的唯一权威；4 空格缩进。
- 新增 `.no` 文件放在 `noview/src/`；入口保持在 `noview/main.no`。
