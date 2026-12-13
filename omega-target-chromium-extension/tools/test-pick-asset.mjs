/**
 * pickAsset 行为回归（与 update_check.coffee 保持一致）。
 * 运行：node omega-target-chromium-extension/tools/test-pick-asset.mjs
 */
const CHROMIUM_ASSET = 'chromium-release.zip';
const FIREFOX_ASSET = 'firefox-release.zip';

function pickAsset(assets, preferred) {
  if (!assets || !assets.length) return null;
  for (const asset of assets) {
    if (asset?.name && String(asset.name).toLowerCase() === preferred) return asset;
  }
  return null;
}

let pass = 0, fail = 0;
const ok = (name, cond, detail = '') => {
  if (cond) { pass++; console.log('  PASS  ' + name); }
  else { fail++; console.log('  FAIL  ' + name + '  ' + detail); }
};

const both = [
  { name: 'chromium-release.zip', browser_download_url: 'https://github.com/x/c.zip' },
  { name: 'firefox-release.zip', browser_download_url: 'https://github.com/x/f.zip' },
];
const onlyFx = [{ name: 'firefox-release.zip', browser_download_url: 'https://github.com/x/f.zip' }];
const onlyCr = [{ name: 'chromium-release.zip', browser_download_url: 'https://github.com/x/c.zip' }];
const sourceZip = [{ name: 'source-code.zip', browser_download_url: 'https://github.com/x/s.zip' }];
const empty = [];

ok('Chromium 双包齐全选 chromium', pickAsset(both, CHROMIUM_ASSET)?.name === CHROMIUM_ASSET);
ok('Firefox 双包齐全选 firefox', pickAsset(both, FIREFOX_ASSET)?.name === FIREFOX_ASSET);
ok('Chromium 只剩 Firefox 包时不跨选', pickAsset(onlyFx, CHROMIUM_ASSET) === null);
ok('Firefox 只剩 Chromium 包时不跨选', pickAsset(onlyCr, FIREFOX_ASSET) === null);
ok('仅有源码 ZIP 不选', pickAsset(sourceZip, CHROMIUM_ASSET) === null);
ok('附件为空不选', pickAsset(empty, CHROMIUM_ASSET) === null);
ok('校验文件不选', pickAsset([{ name: 'SHA256SUMS' }], CHROMIUM_ASSET) === null);

console.log('\n' + pass + ' passed, ' + fail + ' failed');
process.exit(fail ? 1 : 0);
