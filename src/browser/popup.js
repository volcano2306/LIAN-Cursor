const page = document.querySelector("#page"), site = document.querySelector("#site");
const status = document.querySelector("#status"), host = document.querySelector("#host");
let tabId, pattern, here = false, always = false;

function display() {
  page.textContent = here ? "在当前页关闭" : "在当前页启用";
  site.textContent = always ? "撤销此网站授权" : "始终在此网站启用";
  page.disabled = site.disabled = !pattern;
}
async function refresh() {
  const state = await chrome.scripting.executeScript({target: {tabId}, func: () =>
    Boolean((globalThis.lianCursorImageGrip ?? globalThis.lianMouseImageGrip)?.enabled)});
  here = state[0].result;
  const installed = await chrome.scripting.getRegisteredContentScripts();
  always = installed.some(script => script.matches.includes(pattern)) &&
    await chrome.permissions.contains({origins: [pattern]});
  display();
}
async function pageState(enabled) {
  if (enabled) {
    await chrome.scripting.executeScript({target: {tabId}, files: ["hands.js", "images.js"]});
  } else {
    await chrome.scripting.executeScript({target: {tabId}, func: () => (globalThis.lianCursorImageGrip ?? globalThis.lianMouseImageGrip)?.stop()});
  }
}
function failure() {
  status.textContent = "浏览器未允许在此页启用平移抓手。";
  display();
}
page.addEventListener("click", async () => {
  page.disabled = site.disabled = true;
  try {
    await pageState(!here);
    await refresh();
    status.textContent = here ? "本页已启用。" : "本页已关闭。";
  } catch { failure(); }
});
site.addEventListener("click", async () => {
  page.disabled = site.disabled = true;
  try {
    const enable = !always;
    if (enable && !await chrome.permissions.request({origins: [pattern]})) {
      status.textContent = "保留当前设置。"; display(); return;
    }
    const reply = await chrome.runtime.sendMessage({type: "lian-site", pattern, enabled: enable});
    if (!reply?.ok) throw new Error();
    if (enable) {
      await pageState(true);
    } else {
      await pageState(false);
      await chrome.permissions.remove({origins: [pattern]});
    }
    await refresh();
    status.textContent = enable ? "本网站现已启用。" : "已撤销授权。";
  } catch { failure(); }
});
(async () => {
  const [tab] = await chrome.tabs.query({active: true, currentWindow: true});
  const url = new URL(tab.url || "about:blank");
  if (!["http:", "https:"].includes(url.protocol)) {
    status.textContent = "在普通网页上打开此扩展。"; return;
  }
  // Chromium host permissions are scoped to scheme and hostname, across ports.
  tabId = tab.id; pattern = url.protocol + "//" + url.hostname + "/*";
  host.textContent = url.hostname;
  await refresh();
})().catch(() => {pattern = null; failure();});
