/**
 * update_check.coffee 真实源码端到端回归测试。
 * 直接编译并加载 src/module/update_check.coffee（非手抄副本）。
 * 运行：node omega-target-chromium-extension/tools/test-pick-asset.mjs
 */
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const extDir = path.resolve(__dirname, '..');
const require = createRequire(path.join(extDir, 'package.json'));

require('coffee-script/register');

// 在加载真实模块前准备运行期全局桩
let manifest = { version: '3.7.6' };
let ua = 'Mozilla/5.0 Chrome/140.0.0.0';
let fetchHandler = async () => {
  throw new Error('unexpected fetch');
};
let fetchCalls = [];

globalThis.chrome = {
  runtime: {
    getManifest: () => manifest,
    getURL: (p) => 'chrome-extension://test/' + p,
  },
  i18n: {
    getMessage: (k) => k,
  },
  notifications: null,
};

Object.defineProperty(globalThis, 'navigator', {
  configurable: true,
  get: () => ({ userAgent: ua }),
});

globalThis.fetch = async (url, init) => {
  fetchCalls.push({ url, method: init?.method || 'GET' });
  return fetchHandler(url, init);
};

const Bluebird = require('omega-target').Promise;
const UpdateCheck = require(path.join(extDir, 'src/module/update_check.coffee'));

function createState(initial = {}) {
  const data = { ...initial };
  return {
    data,
    get: (defaults) => {
      const out = {};
      for (const [k, v] of Object.entries(defaults)) {
        out[k] = k in data ? data[k] : v;
      }
      return Bluebird.resolve(out);
    },
    set: (patch) => {
      Object.assign(data, patch);
      return Bluebird.resolve();
    },
  };
}

let pass = 0;
let fail = 0;
const ok = (name, cond, detail = '') => {
  if (cond) {
    pass++;
    console.log('  PASS  ' + name);
  } else {
    fail++;
    console.error('  FAIL  ' + name + (detail ? ' :: ' + detail : ''));
  }
};

const API_URL = 'https://api.github.com/repos/soldier-cv/ZeroOmega/releases/latest';
const PAGE_URL = 'https://github.com/soldier-cv/ZeroOmega/releases/latest';

function jsonRes(body, status = 200) {
  return { ok: status >= 200 && status < 300, status, json: async () => body };
}

function reset(nextUa, nextManifest = { version: '3.7.6' }) {
  ua = nextUa;
  manifest = nextManifest;
  fetchCalls = [];
}

const CHROME_UA = 'Mozilla/5.0 (Windows NT 10.0) Chrome/140.0.0.0 Safari/537.36';
const FIREFOX_UA = 'Mozilla/5.0 (Windows NT 10.0; rv:128.0) Gecko/20100101 Firefox/128.0';
const bothAssets = [
  {
    name: 'chromium-release.zip',
    browser_download_url: 'https://github.com/soldier-cv/ZeroOmega/releases/download/v3.8.0/chromium-release.zip',
  },
  {
    name: 'firefox-release.zip',
    browser_download_url: 'https://github.com/soldier-cv/ZeroOmega/releases/download/v3.8.0/firefox-release.zip',
  },
];

// 1. Chromium 双包齐全选 chromium
reset(CHROME_UA);
fetchHandler = async () => jsonRes({
  tag_name: 'v3.8.0',
  html_url: 'https://github.com/soldier-cv/ZeroOmega/releases/tag/v3.8.0',
  assets: bothAssets,
});
let st = await new UpdateCheck(createState()).check();
ok('Chromium 双包齐全选 chromium', st.available && st.command.includes('chromium-release.zip') && !st.error);

// 2. Firefox（含 manifest gecko 判定）双包齐全选 firefox
reset(CHROME_UA, { version: '3.7.6', browser_specific_settings: { gecko: { id: 'zo@test' } } });
st = await new UpdateCheck(createState()).check();
ok('Firefox manifest gecko 判定选 firefox', st.available && st.command.includes('firefox-release.zip') && !st.error);

// 3. Chromium 只剩 Firefox 包时不跨选，且不得降级到 tryGithubPage 绕过
reset(CHROME_UA);
fetchHandler = async (url) => {
  if (url === API_URL) {
    return jsonRes({
      tag_name: 'v3.8.0',
      html_url: 'https://github.com/soldier-cv/ZeroOmega/releases/tag/v3.8.0',
      assets: [bothAssets[1]],
    });
  }
  return { ok: true, status: 200, url: 'https://github.com/soldier-cv/ZeroOmega/releases/tag/v3.8.0' };
};
st = await new UpdateCheck(createState()).check();
ok(
  'Chromium 缺包报错且不被 tryGithubPage 绕过',
  !st.available && !st.command && st.error.includes('chromium-release.zip') &&
    st.guideUrl.endsWith('/tag/v3.8.0') && fetchCalls.length === 1,
  JSON.stringify({ st, fetchCalls }),
);

// 4. Firefox 只剩 Chromium 包时不跨选
reset(FIREFOX_UA);
fetchHandler = async () => jsonRes({
  tag_name: 'v3.8.0',
  html_url: 'https://github.com/soldier-cv/ZeroOmega/releases/tag/v3.8.0',
  assets: [bothAssets[0]],
});
st = await new UpdateCheck(createState()).check();
ok('Firefox 缺包报错且不跨选', !st.available && !st.command && st.error.includes('firefox-release.zip'));

// 5. 仅有源码 ZIP / 校验文件 / 附件为空均拒绝
for (const [label, assets] of [
  ['仅有源码 ZIP 不选', [{ name: 'source-code.zip', browser_download_url: 'https://github.com/x/s.zip' }]],
  ['校验文件不选', [{ name: 'SHA256SUMS', browser_download_url: 'https://github.com/x/SHA256SUMS' }]],
  ['附件为空不选', []],
]) {
  reset(CHROME_UA);
  fetchHandler = async () => jsonRes({ tag_name: 'v3.8.0', assets });
  st = await new UpdateCheck(createState()).check();
  ok(label, !st.available && !st.command && Boolean(st.error));
}

// 6. 不可信下载地址直接拒绝且不降级到 tryGithubPage
reset(CHROME_UA);
fetchHandler = async (url) => {
  if (url === API_URL) {
    return jsonRes({
      tag_name: 'v3.8.0',
      assets: [{ name: 'chromium-release.zip', browser_download_url: 'https://evil.example/a.zip' }],
    });
  }
  return { ok: true, status: 200, url: 'https://github.com/soldier-cv/ZeroOmega/releases/tag/v3.8.0' };
};
st = await new UpdateCheck(createState()).check();
ok('不可信 URL 拒绝且不降级页面', !st.available && st.error.includes('不受信任') && fetchCalls.length === 1);

// 7. GitHub API 403 限流时走页面回退，HEAD 200 通过
reset(CHROME_UA);
fetchHandler = async (url, init) => {
  if (url === API_URL) return jsonRes({}, 403);
  if (url === PAGE_URL) return { ok: true, status: 200, url: 'https://github.com/soldier-cv/ZeroOmega/releases/tag/v3.8.0' };
  if (init?.method === 'HEAD') return { ok: true, status: 200 };
  throw new Error('unexpected ' + url);
};
st = await new UpdateCheck(createState()).check();
ok(
  'API 403 降级页面 + HEAD 200 成功',
  st.available && st.source === 'GitHub 页面' && st.command.includes('chromium-release.zip'),
  JSON.stringify(st),
);

// 8. GitHub API 403 限流走页面回退，HEAD 404 时缺包报错不生成命令
reset(CHROME_UA);
fetchHandler = async (url, init) => {
  if (url === API_URL) return jsonRes({}, 403);
  if (url === PAGE_URL) return { ok: true, status: 200, url: 'https://github.com/soldier-cv/ZeroOmega/releases/tag/v3.8.0' };
  if (init?.method === 'HEAD') return { ok: false, status: 404 };
  throw new Error('unexpected ' + url);
};
st = await new UpdateCheck(createState()).check();
ok(
  'API 403 降级页面 + HEAD 404 报缺包不生成命令',
  !st.available && !st.command && st.error.includes('chromium-release.zip'),
  JSON.stringify(st),
);

// 9. getStatus 遇旧版残留脏缓存（error + 旧 latest/command）强制清空
reset(CHROME_UA);
const dirtyState = createState({
  'update.latest': '3.9.0',
  'update.command': 'iwr old-bad-command',
  'update.error': '上次失败',
});
st = await new UpdateCheck(dirtyState).getStatus();
ok('getStatus 失败态强制清空旧命令与 available', !st.available && st.command === '' && st.error === '上次失败');


// 10. GitHub API 403 降级页面，HEAD 403/网络抖动不应整条失败
reset(CHROME_UA);
fetchHandler = async (url, init) => {
  if (url === API_URL) return jsonRes({}, 403);
  if (url === PAGE_URL) return { ok: true, status: 200, url: 'https://github.com/soldier-cv/ZeroOmega/releases/tag/v3.8.0' };
  if (init?.method === 'HEAD') return { ok: false, status: 403 };
  throw new Error('unexpected ' + url);
};
st = await new UpdateCheck(createState()).check();
ok(
  'API 403 降级页面 + HEAD 403 仍给出命令',
  st.available && st.source === 'GitHub 页面' && st.command.includes('chromium-release.zip') && !st.error,
  JSON.stringify(st),
);

// 11. 已是最新时 latest 写成当前版本，关于页可显示「已是最新」且不再空 latest
reset(CHROME_UA, { version: '3.8.0' });
fetchHandler = async () => jsonRes({
  tag_name: 'v3.8.0',
  html_url: 'https://github.com/soldier-cv/ZeroOmega/releases/tag/v3.8.0',
  assets: bothAssets,
});
st = await new UpdateCheck(createState()).check();
ok(
  '已是最新时 latest=当前版本且 available=false',
  !st.available && st.latest === '3.8.0' && !st.error,
  JSON.stringify(st),
);

console.log('\n' + pass + ' passed, ' + fail + ' failed');
process.exit(fail ? 1 : 0);
