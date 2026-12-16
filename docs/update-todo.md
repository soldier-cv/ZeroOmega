# 扩展更新待办

基于 `6c1a8b2` 的静态核查，并在本轮限制跨浏览器选包、移除失效的 Gitee 应急源。设置页已有手动检查，后台已有定时检查。

## 优先限制跨浏览器选包

- [x] [更新检查模块](../omega-target-chromium-extension/src/module/update_check.coffee)的 `pickAsset` 只接受当前浏览器对应的正式附件（优先按 manifest `gecko` 判定，其次 UA）。缺包与不可信地址标为 `fatal` 禁止被 `tryGithubPage` 降级绕过，页面回退亦以 `HEAD` 核验附件存在性；检查失败时 `getStatus` 强制清空 `command` 与 `available`，并在「关于」页展示可点击的 GitHub 发布页外链。
- [x] Chromium / Firefox 双包齐全、只剩另一端、仅有源码 ZIP / 校验文件、附件为空、不可信地址不降级、API 403 页面回退 + HEAD 200/404、脏缓存失败态清空：见 [`tools/test-pick-asset.mjs`](../omega-target-chromium-extension/tools/test-pick-asset.mjs)（直接加载真实 `update_check.coffee` 执行 11 项端到端回归）。

## 统一更新源说明

- [x] 对照 R28、AGENTS、中英文 `.po`、发版 workflow 与代码：Gitee API 对 `huaxudong/ZeroOmega` 返回 404 Not Found Project，已彻底移除代码、i18n 与 Release 说明模板里的 Gitee 应急回退描述，并补充 `release.yml` 对 `## Unreleased` 说明的回退提取。
- [x] GitHub API 限流/不可达时仍走发布页 + HEAD 核验；两条均不可用时显示检查失败。

## 已是最新态与 HEAD 容错

- [x] 无新版本时 `update.latest` 写入当前版本；页面回退 HEAD 仅将 404/410 视为缺包。
- [x] 回归：`tools/test-pick-asset.mjs` 增加 HEAD 403 仍给命令、已是最新写入当前版本。

### 本轮验收记录

| 项 | 结果 |
|---|---|
| `node .../test-pick-asset.mjs`（真实 `update_check.coffee`） | 通过（11 passed） |
| `coffeelint update_check.coffee` + `omega-build` 构建 | 通过 |
| `release.yml` 从 `CHANGELOG.md` 提取 `Unreleased` 说明 | 已核验匹配 |
| 真实浏览器替换扩展并重载、核对配置 | **未测**：当前环境无 Chromium/Firefox 宿主 |
