# 扩展更新待办

基于 `6c1a8b2` 的静态核查，尚未实施。设置页已有手动检查，后台已有定时检查。

## 优先限制跨浏览器选包

- [ ] [更新检查模块](../omega-target-chromium-extension/src/module/update_check.coffee)的 `pickAsset` 在目标附件缺失时会尝试另一浏览器的包，再尝试任意 ZIP。限制为当前浏览器对应的正式附件。缺包时提示用户并提供发布页，不生成指向错误包的更新命令。
- [ ] Chromium 与 Firefox 分别测试双包齐全、只剩另一端、仅有源码 ZIP 或校验文件、附件为空。复核 API 和页面回退路径，缓存的旧命令不得覆盖当前失败结果。成功替换并重载后核对 Manifest 版本和原有配置。

## 统一更新源说明

- [ ] 对照 [R28 记录](requirements-log.md)、[项目约定](../AGENTS.md)与当前代码。现有顺序为 GitHub API、GitHub Releases 页面、Gitee 应急回退。Gitee Release 同步已停用，核实应急源是否仍有可用附件，再决定保留或移除。同步修正仍写着 Gitee 优先的索引和相关提示。
- [ ] 验证 GitHub API 限流时可走发布页，所有来源不可用时显示检查失败，旧镜像结果不覆盖 GitHub 的有效结论。
