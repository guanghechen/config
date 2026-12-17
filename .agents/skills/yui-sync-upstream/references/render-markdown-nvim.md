# render-markdown.nvim

## 镜像取材

- 分支：[nvim@render-markdown.nvim](https://github.com/guanghechen/mirror/tree/nvim%40render-markdown.nvim)。
- 完整 ref：`refs/heads/nvim@render-markdown.nvim`；2026-12-17 已确认远端存在，使用前重新解析固定 SHA。
- 本文的上游代码、文档和测试均从该镜像分支取材，文件路径相对分支根目录。

## 来源与本地范围

- 原始项目（仅归属说明）：`MeanderingProgrammer/render-markdown.nvim`。
- 本地：[lua/era/plugin/render-markdown.lua](../../../../lua/era/plugin/render-markdown.lua)。
- 关系：插件的本地适配层，没有移植上游源码，但依赖两个非公开模块：
  - `render-markdown.request.context`：markdown 的自定义 handler 在上游表格 handler 之前，把 hipattern 色块的 inline 文本
    登记进 request context，表格才按加宽后的单元格补齐与折行；
  - `render-markdown.core.manager`：`User EraPasteSettled` 之后用 `attached(bufnr)` 判断是否刷新。
- 本地设置 `concealcursor`（`rendered = "nvc"`），image 对它的处理见 [Image](../../../../spec/design/feat/image.md)。
- 实际插件版本以 `lazy-lock.json` 为准。

## 如何更新

1. 固定实际安装版本与目标 SHA，先核对两个非公开模块的路径、函数与调用时机：handler 的执行顺序、
   context 登记 inline 文本的方式、manager 的 attach 状态。
2. 核对本地用到的配置项在目标版本中的名称与默认值；上游移除或改名时调整 adapter，不复制上游实现。
3. 插件升级（更新 `lazy-lock.json`）与 adapter 调整是不同的变更，分别说明影响；保留 hipattern 集成、
   粘贴后的刷新与 `concealcursor` 设置。
4. 记录验证过的 API 假设与目标 SHA。

## 验证

```sh
nvim -l __test__/run.lua __test__/specs/era/plugin/render-markdown_spec.lua
```

涉及表格与色块时，在真实会话中用含颜色值的 Markdown 表格检查对齐与折行。

## 最近检查（2026-12-17）

- 当前锁定版本即镜像 tip `d0eec75532054052517b493f70d9e804fb40a35c`，适配层 spec 在该版本上通过。
- 本次只建立适配层盘点，未逐项核对上游 API 的历史变化。
