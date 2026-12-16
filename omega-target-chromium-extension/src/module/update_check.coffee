### @module omega-target-chromium-extension/update_check ###
OmegaTarget = require('omega-target')
Promise = OmegaTarget.Promise

REPO_OWNER = 'soldier-cv'
REPO_NAME = 'ZeroOmega'
GITHUB_BASE = 'https://github.com/' + REPO_OWNER + '/' + REPO_NAME
GITHUB_LATEST_API = 'https://api.github.com/repos/' + REPO_OWNER +
  '/' + REPO_NAME + '/releases/latest'
GITHUB_LATEST_PAGE = GITHUB_BASE + '/releases/latest'
# 按资产名解析当前最新，不需要 tag、不依赖 API，浏览器自己跟随 302。
GITHUB_LATEST_DOWNLOAD = GITHUB_BASE + '/releases/latest/download/'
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
  'github.com', 'githubusercontent.com',
  'objects.githubusercontent.com',
  'github-releases.githubusercontent.com',
  'release-assets.githubusercontent.com'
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
  manifest = null
  try
    manifest = chrome?.runtime?.getManifest?()
  catch e
    manifest = null
  return FIREFOX_ASSET if manifest?.browser_specific_settings?.gecko
  ua = ''
  try
    ua = navigator?.userAgent or ''
  catch e
    ua = ''
  if /Firefox/i.test(ua) then FIREFOX_ASSET else CHROMIUM_ASSET

pickAsset = (assets) ->
  return null unless assets?.length
  preferred = preferredAssetName()
  for asset in assets
    name = asset?.name and String(asset.name).toLowerCase()
    return asset if name == preferred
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

makeFatalError = (msg, guideUrl) ->
  err = new Error(msg)
  err.fatal = true
  err.guideUrl = guideUrl if guideUrl
  err

headAssetExists = (url, timeoutMs) ->
  # 与 handscroll 一致：404/410 才算缺包；403/405/网络抖动算「验不了」，
  # 不阻断页面回退选包，交给下载命令里的 latest 兜底。
  controller = new AbortController()
  timer = setTimeout((-> controller.abort()), timeoutMs)
  opts =
    method: 'HEAD'
    cache: 'no-store'
    signal: controller.signal
    redirect: 'follow'
  fetch(url, opts).then((res) ->
    clearTimeout(timer)
    return false if res.status == 404 or res.status == 410
    true
  ).catch((e) ->
    clearTimeout(timer)
    true
  )

# 两条通道共用的收尾：校验 tag、比版本、挑资产、拼安装命令。
finish = (dto, source) ->
  tag = String(dto?.tag_name or '').trim()
  throw makeFatalError(source + ' 响应里没有 tag_name') unless tag
  version = tag.replace(/^[vV]/, '')
  valid = /^\d+\.\d+\.\d+/.test(version)
  throw makeFatalError(source + ' 的版本号非法: ' + tag) unless valid
  return null unless isNewer(version, currentVersion())
  guideUrl = dto.html_url or GITHUB_RELEASES_PAGE
  asset = pickAsset(dto.assets)
  unless asset
    msg = '发现新版本 ' + tag + '，但发布里没有 ' + preferredAssetName() +
      ' 附件，可访问 ' + guideUrl
    throw makeFatalError(msg, guideUrl)
  unless isTrustedUrl(asset.browser_download_url)
    msg = '下载地址不受信任，已拒绝: ' + asset.browser_download_url
    throw makeFatalError(msg, guideUrl)
  {
    version: version
    tagName: tag
    source: source
    downloadUrl: asset.browser_download_url
    command: buildCommand(asset.browser_download_url, version)
    guideUrl: guideUrl
  }

tryGithubApi = (timeoutMs) ->
  fetchJson(GITHUB_LATEST_API, timeoutMs or API_TIMEOUT, {
    Accept: 'application/vnd.github+json'
    'X-GitHub-Api-Version': '2022-11-28'
  }).then((data) -> finish(data, 'GitHub API'))

# 不走 api.github.com：跟随 /releases/latest 的 302 从落地 URL 取 tag，
# 确认新版后再 HEAD 核验目标浏览器附件确实存在，避免凭空生成 404 命令。
tryGithubPage = ->
  fetchFinalUrl(GITHUB_LATEST_PAGE, API_TIMEOUT, {
    Accept: 'text/html,application/xhtml+xml'
  }).then((finalUrl) ->
    match = finalUrl.match(/\/releases\/tag\/([^\/?#]+)/)
    throw new Error('无法从 ' + finalUrl + ' 解析版本号') unless match
    tag = match[1]
    version = tag.replace(/^[vV]/, '')
    unless /^\d+\.\d+\.\d+/.test(version)
      throw makeFatalError('GitHub 页面 的版本号非法: ' + tag)
    return null unless isNewer(version, currentVersion())
    assetName = preferredAssetName()
    guideUrl = GITHUB_RELEASES_PAGE + '/tag/' + tag
    assetUrl = GITHUB_BASE + '/releases/download/' + tag + '/' + assetName
    headAssetExists(assetUrl, API_TIMEOUT).then((exists) ->
      unless exists
        msg = '发现新版本 ' + tag + '，但发布里没有 ' + assetName +
          ' 附件，可访问 ' + guideUrl
        throw makeFatalError(msg, guideUrl)
      finish({
        tag_name: tag
        html_url: guideUrl
        assets: [{
          name: assetName
          browser_download_url: assetUrl
        }]
      }, 'GitHub 页面')
    )
  )

checkForUpdate = ->
  # GitHub 是公开发布真源。Gitee 项目已不可用（API 404），不再作为应急源。
  tryGithubApi(API_TIMEOUT).then((result) ->
    result
  ).catch((githubError) ->
    # 缺包 / 非法版本 / 不受信任地址属于权威校验失败，绝不降级到页面猜包。
    throw githubError if githubError?.fatal
    # GitHub API 限流或不可达时，改走 GitHub Releases 页面；它不依赖 API。
    tryGithubPage().catch((pageError) ->
      throw pageError if pageError?.fatal
      message = 'GitHub API / Releases 页面均不可用: ' +
        githubError.message + '; ' + pageError.message
      throw new Error(message)
    )
  )

###*
# 检查发布源（GitHub API → GitHub Releases 页面），在浏览器启动和每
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
      error = raw['update.error'] or ''
      # 检查失败时强制清空命令与 available，避免旧缓存脏数据盖住失败态。
      command = if error
        ''
      else
        (raw['update.command'] or fallbackCommand())
      current: current
      latest: latest
      available: not error and isNewer(latest, current)
      command: command
      checkedAt: raw['update.checkedAt'] or 0
      error: error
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
        # 已是最新：写入当前版本，关于页才能显示「已是最新」，
        # 也不会因为 latest 为空而每次打开关于页都再打一遍 GitHub。
        @_state.set({
          'update.latest': currentVersion()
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
        'update.guide': e.guideUrl or ''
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
