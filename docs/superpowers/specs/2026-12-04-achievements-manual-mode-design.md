# 研究生成果页手动模式设计

日期：2026-12-04
涉及仓库：modern-npu-thesis（本仓）、gb7714-bilingual fork（`D:\Users\yjy\Desktop\gb7714-bilingual`，vendored 于 `lib/3rdparty/gb7714-bilingual`）

## 意图

nwputhesis（LaTeX 版）PR #30 为研究生成果页新增了手动模式（`manualaccomplishments` 环境 + `\pubitem`）：专利、获奖、项目等不适合建 bib 条目的成果可以直接手写录入，编号 `[1][2][3]…` 自动连续，排版与 bib 模式视觉一致。本 Typst 模板目前成果页只有 bib 一条通道（`achievements-bibliography`，固定读 `template/graduate/achievements.bib`）。目标是在功能上对齐 #30：手动模式与 bib 模式**二选一、不混用**；实现上按 Typst 与本仓既有架构的自然形态做，不照搬 LaTeX 结构。

## 目标 / 非目标 / 反目标

- 目标：研究生成果页支持手动内容（content 数组）；编号、三种缩进（`ref-par-indent`）、label 命名空间全部复用现有文献表管线；包侧 API 通用（任何文档都能把预写条目渲染成文献表编号列表）。
- 非目标：bib + 手动混排成一张连续编号表；`achievements-bibliography` 自定义路径（现存「传入值被忽略」小问题保持原样）；anonymous 模式行为；本科模板。
- 反目标：模板从外部模仿包内部记录结构（方案 A 的隐性耦合脆点）；重构已验证的 bib 页渲染循环（方案 C 的回归风险）。

## 约束

- vendored 副本与 fork main 逐字一致（既有流程：fork main 提交 → 本仓同步提交）。
- fork CI 跑 tytanic（`tt run --font-path fonts`）与 typstyle 检查；本仓 CI 用 Typst 0.15.1 编译 graduate/bachelor 样例。
- 手动条目必须经过与 bib 条目相同的 full-control 分发（模板注册的 `gb7714-entries-renderer`），三分支缩进排版才自动一致。

## 方案（对话中已选定 B）

- **A 模板侧合成记录直调渲染器**：单仓约 10 行最快；但模板从外部模仿包内部记录字段形状，fork 将来改字段会静默破坏手动通道。
- **B（选定）做进 fork 包 API**：`gb7714-bibliography` 新增 `manual-items`，记录在包内构建、走既有 `_render-entry-list` 分发；记录结构契约留在包内，编号/label/排版零重复；代价是跨仓两步工序。
- **C 模板侧抽公共排版 helper**：不碰记录结构，但要动已验证的渲染循环，且排版单一来源被拆到包与模板两处。

选 B 的理由：手动条目复用的恰好是包已拥有的表级设施（独立表编号、full-control 分发、label 命名空间），这是包 API 的本职；fork 归本用户所有，无上游分叉顾虑。

## 设计

### Fork 侧（gb7714-bilingual）

1. `gb7714-bibliography` 新增参数 `manual-items: none`：content 数组；也接受单个 content（自动包成单元素数组）。与 `bib-content` 互斥：同时传入时 panic 并给出清晰报错。
2. 手动分支构建记录，形状与 `_build-entry-record` 同构：
   - `key: "manual-" + str(i)`、`order: i + 1`（整数，与独立表 `i + 1` 同型——渲染器对两种模式显示 `[n]` 的行为完全一致，已用编译实验确认 markup 裸方括号为字面字符）。
   - `entry-type` / `raw-entry-type: "manual"`：落入模板渲染器 else 分支（原样渲染），且 `is-other-entry` 为假；`fields` / `parsed-names` 为空。
   - `lang: "zh"`：手动条目原样渲染，lang 仅供 full-control 回调可能读取的 punct 使用（模板渲染器 else 分支不消费 punct）。此为 builder 决定，记录在此。
   - `ref-label: label(ns + "-manual-" + str(i))`；`labeled-rendered: [#item #ref-label]`（与 bib 记录同构，附隐形锚点）。
3. 记录交 `_render-entry-list(entries, title: resolved-title, style: current-style, full-control: resolved-control)`，分发与既有主表/独立表分支完全一致；`title` / `full-control` 取值优先级规则不变；`full` 参数对手动表忽略（与 `bib-content` 同）。
4. docstring 补参数说明与用法示例；CHANGELOG 记入 Unreleased 的 `### Added`。
5. 测试：新增 tytanic `tests/manual-items/`，assert-based 钉住契约（order 从 1 连续、记录字段形状、互斥 panic）；本地 tt 可用则补默认渲染的 snapshot。过 typstyle 格式化。

### 模板侧（modern-npu-thesis）

1. `nwpu-thesis` 新增参数 `achievements: none`（content 数组；也接受单个 content）。
2. 成果页分支改为：`achievements != none` 时渲染 `gb7714-bibliography(manual-items: <包装后的数组>, label: "achievements")`，否则维持现状 `bib-content: read(default-achievements-bibliography())`；页面骨架 `backmatter-page("academic-achievements", …)` 不变（标题、目录项、页眉照旧）。
3. 二选一语义：传入 `achievements` 即手动模式生效，`achievements-bibliography` 被忽略（其默认 `auto` 无法区分「显式传 auto」，故手动静默胜出，在参数注释中写明）。
4. `template/graduate/main.typ` 成果页注释处补手动模式示例（注释形态的双模式文档，默认 bib，与 PR #30 样例处理方式一致）。
5. vendored 同步：`src/`、`lib.typ`、`typst.toml` 逐字拷贝，chore 提交。

### 留给 builder 的决定

panic 报错文案；snapshot 测试取舍（视本地 tt 可用性）；样例注释措辞。

## 验证

- fork：`just test`（tytanic 全量）、`just typstyle-check`、编译 `example.typ` 确认既有输出不变。
- 模板：本地以 `ref-par-indent` 三值 × 两模式（bib / 手动）分别编译研究生样例，核对成果页编号 `[1]…` 连续、缩进与 bib 模式逐项一致；默认 bib 模式产物与改动前一致。
- 两仓 CI 绿。
