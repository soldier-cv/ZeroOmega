# 扩展更新待办

基于 `6c1a8b2` 的静态核查，并在本轮限制跨浏览器选包、移除失效的 Gitee 应急源。设置页已有手动检查，后台已有定时检查。

## 优先限制跨浏览器选包

- [x] [更新检查模块](../omega-target-chromium-extension/src/module/update_check.coffee)的 `pickAsset` 只接受当前浏览器对应的正式附件。缺包时提示并提供 GitHub 发布页，不生成错误更新命令；检查失败时 `getStatus` 不再回填兜底命令盖住失败态。
- [x] Chromium / Firefox 双包齐全、只剩另一端、仅有源码 ZIP / 校验文件、附件为空：见 [`tools/test-pick-asset.mjs`](../omega-target-chromium-extension/tools/test-pick-asset.mjs)（7 passed）。API 与页面回退路径保留；失败清空缓存命令。

## 统一更新源说明

- [x] 对照 R28、AGENTS 与代码：Gitee API 对 `huaxudong/ZeroOmega` 返回 404 Not Found Project，应急源无可用附件，已移除 Gitee 回退与相关常量。索引与 D33 已改为 GitHub API → Releases 页面。
- [x] GitHub API 失败仍走发布页；两条均不可用时显示检查失败。旧镜像结果不再参与。

### 本轮验收记录

| 项 | 结果 |
|---|---|
| `node .../test-pick-asset.mjs` | 通过（7） |
| `coffeelint update_check.coffee` | 通过 |
| 真实浏览器替换扩展并重载、核对配置 | **未测**：当前环境无 Chromium/Firefox 宿主 |
