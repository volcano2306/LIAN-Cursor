/* A persisted content-script registration doubles as the user's site preference. */
const scripts = ["hands.js", "images.js"];
async function registration(origin) {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(origin));
  return "site-" + Array.from(new Uint8Array(bytes), n => n.toString(16).padStart(2, "0")).join("");
}

async function changeSite(pattern, enabled) {
  const id = await registration(pattern);
  const entries = await chrome.scripting.getRegisteredContentScripts({ids: [id]});
  if (enabled) {
    if (!await chrome.permissions.contains({origins: [pattern]})) throw new Error("尚未获得网站授权。");
    if (!entries.length) {
      await chrome.scripting.registerContentScripts([{id, matches: [pattern], js: scripts,
        runAt: "document_start", persistAcrossSessions: true}]);
    }
    return;
  }
  if (entries.length) await chrome.scripting.unregisterContentScripts({ids: [id]});
}

// Notify only our injected listeners. The query needs tab IDs only, never history or tab titles.
async function stopOpenedPages(pattern) {
  for (const tab of await chrome.tabs.query({})) {
    if (tab.id !== undefined) {
      chrome.tabs.sendMessage(tab.id, {type: "lian-site-off", pattern}, {frameId: 0}).catch(() => {});
    }
  }
}
chrome.permissions.onRemoved.addListener(({origins = []}) => {
  for (const pattern of origins) {
    changeSite(pattern, false).catch(() => {});
    stopOpenedPages(pattern).catch(() => {});
  }
});
chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (sender.url !== chrome.runtime.getURL("popup.html") || message.type !== "lian-site") return;
  changeSite(message.pattern, message.enabled).then(() => respond({ok: true}),
    () => respond({ok: false}));
  return true;
});
