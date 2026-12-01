# noview

由 [nobootstrap](https://github.com/lizongying/nobootstrap) 生成的 Nolang 工作区。

## 结构

```
noview/
├── AGENTS.md          # AI agent 指南
├── workspace.noml     # 登记同名包
├── .agents/           # rules / skills / plans / specs（唯一权威）
├── scripts/
│   └── sync-agents.sh # 同步 .agents 到各工具目录
└── noview/   # 同名包
    ├── main.no
    ├── lib.no
    ├── package.noml
    ├── src/utils.no
    └── tests/test.no
```

## 快速开始

```sh
no run noview
# 输出: Hello, noview
```

若尚无 `no` 编译器：

```sh
curl -fsSL https://raw.githubusercontent.com/lizongying/nolang/main/install.sh | sh
```

## 同步 Agent 配置

```sh
sh scripts/sync-agents.sh        # 创建/修复工具目录中的软链接
sh scripts/sync-agents.sh --check # 只检查，不修改
```

更新 `.agents/` 内容后重新运行即可；详见 `AGENTS.md`。
