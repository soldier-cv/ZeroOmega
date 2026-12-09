### @module omega-target-chromium-extension/update_check ###
OmegaTarget = require('omega-target')
Promise = OmegaTarget.Promise

REPO_OWNER = 'soldier-cv'
REPO_NAME = 'ZeroOmega'
GITEE_OWNER = 'huaxudong'
GITEE_REPO = 'ZeroOmega'
GITEE_BASE = 'https://gitee.com/' + GITEE_OWNER + '/' + GITEE_REPO
GITEE_API_BASE = 'https://gitee.com/api/v5/repos/' + GITEE_OWNER +
  '/' + GITEE_REPO
GITHUB_BASE = 'https://github.com/' + REPO_OWNER + '/' + REPO_NAME
GITEE_LATEST_API = GITEE_API_BASE + '/releases/latest'
GITHUB_LATEST_API = 'https://api.github.com/repos/' + REPO_OWNER +
  '/' + REPO_NAME + '/releases/latest'
GITHUB_LATEST_PAGE = GITHUB_BASE + '/releases/latest'
# 按资产名解析当前最新，不需要 tag、不依赖 API，浏览器自己跟随 302。
GITHUB_LATEST_DOWNLOAD = GITHUB_BASE + '/releases/latest/download/'
GITEE_RELEASES_PAGE = GITEE_BASE + '/releases'
GITHUB_RELEASES_PAGE = GITHUB_BASE + '/releases'

CHROMIUM_ASSET = 'chromium-release.zip'
FIREFOX_ASSET = 'firefox-release.zip'
ALARM = 'omega.updateCheck'
CHECK_MINUTES = 6 * 60
STARTUP_RECHECK_MINUTES = 30
NOTIFICATION_ID = 'omega.updateAvailable'
API_TIMEOUT = 6000
# 下载地址完全来自远端 JSON，必须校验主机，否则被劫持的响应能让命令下载任意包。
ALLOWED_DOWNLOAD_HOSTS = [
  'gitee.com', 'github.com', 'objects.githubusercontent.com',
  'github-releases.githubusercontent.com'
]

versionParts = (version) ->
  match = String(version or '').trim().match(/\d+(?:\.\d+)*/)
  return null unless match
  parts = match[0].split('.').slice(0, 3).map(Number)
  parts.push(0) while parts.length < 3
  parts

# 版本由本项目自己打 tag，形式固定；解析失败一律 false，宁可不提示也不误报。
isNewer = (remote, local) ->
  a = versionParts(remote)
  b = versionParts(local)
  return false unless a and b
  for i in [0...3]
    return a[i] > b[i] if a[i] != b[i]
  false

currentVersion = -> chrome.runtime.getManifest().version

fetchJson = (url, timeoutMs, headers) ->
  controller = new AbortController()
  timer = setTimeout((-> controller.abort()), timeoutMs)
  options = {cache: 'no-store', signal: controller.signal, redirect: 'follow'}
  options.headers = headers if headers
  fetch(url, options).then((res) ->
    throw new Error('HTTP ' + res.status) unless res.ok
    res.json()
  ).then((data) ->
    clearTimeout(timer)
    data
  ).catch((e) ->
    clearTimeout(timer)
    throw e
  )

# Releases 页面兜底只关心跟随 302 后的落地 URL，不读页面内容。
fetchFinalUrl = (url, timeoutMs, headers) ->
  controller = new AbortController()
  timer = setTimeout((-> controller.abort()), timeoutMs)
  options = {cache: 'no-store', signal: controller.signal, redirect: 'follow'}
  options.headers = headers if headers
  fetch(url, options).then((res) ->
    clearTimeout(timer)
    throw new Error('HTTP ' + res.status) unless res.ok
    res.url or url
  ).catch((e) ->
    clearTimeout(timer)
    throw e
  )

preferredAssetName = ->
  ua = ''
  try
    ua = navigator?.userAgent or ''
  catch e
    ua = ''
  if /Firefox/i.test(ua) then FIREFOX_ASSET else CHROMIUM_ASSET

pickAsset = (assets) ->
  return null unless assets?.length
  preferred = preferredAssetName()
  fallback = if preferred == CHROMIUM_ASSET
    FIREFOX_ASSET
  else
    CHROMIUM_ASSET
  for name in [preferred, fallback]
    for asset in assets
      return asset if asset?.name and String(asset.name).toLowerCase() == name
  # 兜底只接受 .zip：源码包 / sha256 不能被当成扩展包。
  for asset in assets
    return asset if asset?.name and /\.zip$/i.test(asset.name)
  null

isTrustedUrl = (raw) ->
  return false unless raw
  try
    url = new URL(raw)
  catch e
    return false
  return false unless url.protocol == 'https:'
  host = url.hostname.toLowerCase()
  for allowed in ALLOWED_DOWNLOAD_HOSTS
    suffix = '.' + allowed
    return true if host == allowed or host.slice(-suffix.length) == suffix
  false

# 复制即用的安装命令：下载 → 解压 → 比对版本。三条约束缺一不可：
# 1. 先删旧包。iwr 失败只写一条错误、不会中断后面的语句，留着上一次的 zo.zip
#    就会被静默重装——表现就是「提示有新版本，装完还是旧版本」。
# 2. 主地址失败改拉 GitHub /releases/latest/download/。它按资产名解析当前最新，
#    不用 tag：镜像清了旧附件、或命令是从上一轮缓存里拿到指向已删 tag 的地址，
#    都还能装到最新的那个。
# 3. 装完比对版本。低于期望说明包是旧的或残缺，必须报错而不是当成成功。
buildCommand = (url, expected) ->
  latest = GITHUB_LATEST_DOWNLOAD + preferredAssetName()
  download =
    if url == latest
      'iwr \'' + url + '\' -OutFile $t'
    else
      'try { iwr \'' + url + '\' -OutFile $t } catch { ' +
        'iwr \'' + latest + '\' -OutFile $t }'
  check =
    if expected
      'if ([version]$v -lt [version]\'' + expected + '\') { ' +
        'throw "安装包版本 $v 低于期望的 ' + expected + '" }'
    else
      ''
  [
    '$d="$env:LOCALAPPDATA\\zeroomega"'
    '$t="$env:TEMP\\zo.zip"'
    'Remove-Item $t -Force -ErrorAction SilentlyContinue'
    download
    'Expand-Archive $t -DestinationPath $d -Force'
    '$v=(Get-Content "$d\\manifest.json" -Raw | ConvertFrom-Json).version'
    check
    '"已安装 $v，回到扩展点「重载扩展」"'
  ].filter((part) -> part).join('; ')

# API 全部不可达时没有具体版本可比，只装最新并报告装到了哪个版本。
fallbackCommand = -> buildCommand(GITHUB_LATEST_DOWNLOAD + preferredAssetName())

# 三条通道共用的收尾：校验 tag、比版本、挑资产、拼安装命令。
finish = (dto, source) ->
  tag = String(dto?.tag_name or '').trim()
  throw new Error(source + ' 响应里没有 tag_name') unless tag
  version = tag.replace(/^[vV]/, '')
  valid = /^\d+\.\d+\.\d+/.test(version)
  throw new Error(source + ' 的版本号非法: ' + tag) unless valid
  return null unless isNewer(version, currentVersion())
  fallbackPage = if source.indexOf('Gitee') == 0
    GITEE_RELEASES_PAGE
  else
    GITHUB_RELEASES_PAGE
  asset = pickAsset(dto.assets)
  unless asset
    throw new Error('发现新版本 ' + tag + '，但发布里没有 ' + preferredAssetName() +
      ' 附件，可访问 ' + fallbackPage)
  unless isTrustedUrl(asset.browser_download_url)
    throw new Error('下载地址不受信任，已拒绝: ' + asset.browser_download_url)
  {
    version: version
    tagName: tag
    source: source
    downloadUrl: asset.browser_download_url
    command: buildCommand(asset.browser_download_url, version)
    guideUrl: dto.html_url or fallbackPage
  }

tryGiteeApi = (timeoutMs) ->
  headers = {Accept: 'application/json'}
  fetchJson(GITEE_LATEST_API, timeoutMs or API_TIMEOUT, headers).then((data) ->
    finish(data, 'Gitee API')
  )

tryGithubApi = (timeoutMs) ->
  fetchJson(GITHUB_LATEST_API, timeoutMs or API_TIMEOUT, {
    Accept: 'application/vnd.github+json'
    'X-GitHub-Api-Version': '2022-11-28'
  }).then((data) -> finish(data, 'GitHub API'))

# 不走 api.github.com：跟随 /releases/latest 的 302 从落地 URL 取 tag，
# 再按命名规则拼出资产 URL。只用 CDN + HTML，完全不碰 API 限流。
tryGithubPage = ->
  fetchFinalUrl(GITHUB_LATEST_PAGE, API_TIMEOUT, {
    Accept: 'text/html,application/xhtml+xml'
  }).then((finalUrl) ->
    match = finalUrl.match(/\/releases\/tag\/([^\/?#]+)/)
    throw new Error('无法从 ' + finalUrl + ' 解析版本号') unless match
    tag = match[1]
    assetName = preferredAssetName()
    finish({
      tag_name: tag
      html_url: GITHUB_RELEASES_PAGE + '/tag/' + tag
      assets: [{
        name: assetName
        browser_download_url: GITHUB_BASE + '/releases/download/' + tag +
          '/' + assetName
      }]
    }, 'GitHub 页面')
  )

checkForUpdate = ->
  # GitHub 是公开的发布真源，必须先查它。ZeroOmega 是代理类项目、不允许公开，
  # Gitee 镜像可能返回 403/404，不能让这个不可公开的镜像阻塞正常更新检查。
  tryGithubApi(API_TIMEOUT).then((result) ->
    # GitHub 明确返回"当前已是最新"时直接采纳，不再拿 Gitee 的旧镜像结论
    # 覆盖权威结果。
    result
  ).catch((githubError) ->
    # GitHub API 限流或不可达时，改走 GitHub Releases 页面；它不依赖 API。
    tryGithubPage().catch((pageError) ->
      # 两条 GitHub 通道都不可用时，最后才尝试 Gitee。这里是应急回退，不能
      # 反过来成为默认路径，也不能让 Gitee 的 403 覆盖 GitHub 结果。
      tryGiteeApi(API_TIMEOUT).catch((giteeError) ->
        message = 'GitHub API / Releases 页面 / Gitee 均不可用: ' +
          githubError.message + '; ' + pageError.message + '; ' +
          giteeError.message
        throw new Error(message)
      )
    )
  )

###*
# 检查发布源（GitHub API → GitHub Releases 页面 → Gitee 应急回退），在浏览器启动和每
# CHECK_MINUTES 通知一次。未打包扩展不能替换自身文件，安装仍是复制命令 + 重载。
###
class UpdateCheck
  constructor: (state, log) ->
    @_state = state
    @log = log

  watch: ->
    # Re-creating an alarm resets its timer, and this runs on every service
    # worker start; only create it when it is missing.
    chrome.alarms.get ALARM, (alarm) ->
      chrome.alarms.create(ALARM, {periodInMinutes: CHECK_MINUTES}) if not alarm
    chrome.alarms.onAlarm.addListener (alarm) =>
      @check().catch(-> return) if alarm.name == ALARM
    chrome.notifications?.onClicked.addListener (id) ->
      return unless id == NOTIFICATION_ID
      chrome.notifications.clear(id)
      chrome.tabs.create(url: chrome.runtime.getURL('options.html#!/about'))
    # Opening the browser starts the worker: check then, unless a check ran
    # moments ago (the worker can also restart while the browser stays open).
    @_state.get({'update.checkedAt': 0}).then(({'update.checkedAt': at}) =>
      @check() if Date.now() - at > STARTUP_RECHECK_MINUTES * 60 * 1000
    ).catch(-> return)

  getStatus: ->
    @_state.get({
      'update.latest': ''
      'update.command': ''
      'update.guide': ''
      'update.source': ''
      'update.checkedAt': 0
      'update.error': ''
    }).then((raw) ->
      current = currentVersion()
      latest = raw['update.latest']
      current: current
      latest: latest
      available: isNewer(latest, current)
      command: raw['update.command'] or fallbackCommand()
      checkedAt: raw['update.checkedAt'] or 0
      error: raw['update.error'] or ''
      source: raw['update.source'] or ''
      guideUrl: raw['update.guide'] or GITHUB_RELEASES_PAGE
    )

  check: ->
    checkForUpdate().then((release) =>
      if release
        @_state.set({
          'update.latest': release.version
          'update.command': release.command
          'update.guide': release.guideUrl
          'update.source': release.source
          'update.checkedAt': Date.now()
          'update.error': ''
        })
      else
        @_state.set({
          'update.latest': ''
          'update.command': fallbackCommand()
          'update.guide': GITHUB_RELEASES_PAGE
          'update.source': ''
          'update.checkedAt': Date.now()
          'update.error': ''
        })
    ).catch((e) =>
      # 发布源不可达是常态（内网 / 出国受阻），只在「关于」页显示，不打断启动。
      # 上一轮缓存的版本与命令一并清掉：那份命令指向的是当时的 tag，镜像清理旧
      # 附件后就再也下不动了，留着它会让「关于」页一直挂着旧版本和一个装不上的命令。
      @_state.set({
        'update.latest': ''
        'update.command': ''
        'update.guide': ''
        'update.source': ''
        'update.checkedAt': Date.now()
        'update.error': e.message or String(e)
      })
    ).then(=> @getStatus()).then((status) =>
      @_notify(status).return(status)
    )

  # One notification per version, so a periodic check does not nag.
  _notify: (status) ->
    return Promise.resolve() unless status.available
    @_state.get({'update.notified': ''}).then(({'update.notified': seen}) =>
      return if seen == status.latest or not chrome.notifications?
      chrome.notifications.create(NOTIFICATION_ID, {
        type: 'basic'
        iconUrl: chrome.runtime.getURL('img/icons/omega-128.png')
        title: chrome.i18n.getMessage('update_notifyTitle', [status.latest])
        message: chrome.i18n.getMessage('update_notifyMessage')
      })
      @_state.set({'update.notified': status.latest})
    )

module.exports = UpdateCheck
