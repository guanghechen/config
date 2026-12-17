# mini.surround

## 镜像取材

- 分支：[nvim@mini.surround](https://github.com/guanghechen/mirror/tree/nvim%40mini.surround)。
- 完整 ref：`refs/heads/nvim@mini.surround`；2026-12-17 已确认远端存在，使用前重新解析固定 SHA。
- 本文的上游代码、文档和测试均从该镜像分支取材，文件路径相对分支根目录。

## 来源与本地范围

- 原始项目（仅归属说明）：`nvim-mini/mini.surround`，重点查看 `lua/mini/surround.lua`、文档和测试。
- 本地：[lua/era/keystroke/surrounds/](../../../../lua/era/keystroke/surrounds/)，按 `action`、`definition`、`search`、`keymap`、`buffer` 分层。
- 关系：参考 mini.surround 行为独立实现，替代该插件的运行时；按行为对照维护，不是逐文件 vendor copy，
  没有移植受许可约束的源码。
- 基线：当前没有记录可确认的 mini.surround commit。首次核对须固定一个参考 SHA，并记录行为差异，不能声明它是历史导入版本。
- 本地契约：[Surrounds](../../../../spec/design/feat/surrounds.md)。

## 如何更新

1. 对照上游 add、delete、replace、find、highlight，identifier 输入，composed pattern 与 span 搜索，count、dot-repeat
   和 selection 类型处理的相关改动。
2. 用上游修复的最小输入在本地复现，再按分层修改：搜索对应 `search.lua`，identifier 与固定 input/output 对应
   `definition.lua`，动作、operator 与 dot-repeat 对应 `action.lua`。
3. 保留本地固定的 `gs*` buffer-local 映射、buffer 准入与映射归属，以及契约中的非目标与限制；不引入上游配置层。
4. 为采纳的行为增加本地回归；只有新增或移植了受许可约束的源码时，才在 `licenses/` 补许可并加来源注释。

## 验证

```sh
nvim -l __test__/run.lua era/keystroke/surrounds/
```

重点验证 Normal 与 Visual 添加、删除、替换的 count 和 dot-repeat，linewise 与 blockwise selection，`cover_or_next`
的 50 行搜索窗口，以及 `f`、`t`、`?` 等 identifier。

## 最近检查（2026-12-17）

- 建立来源盘点；尚未固定参考 SHA，也未做行为对照。
