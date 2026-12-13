const ext = globalThis.browser ?? chrome;
ext.action.onClicked.addListener(tab => {
  if (tab.id != null) ext.scripting.executeScript({target: {tabId: tab.id}, files: ["media.js"]});
});
const ports = new Map();
ext.runtime.onMessage.addListener((message, sender, reply) => {
  if (!sender.tab || sender.id !== ext.runtime.id || sender.frameId !== 0) return false;
  const tab = sender.tab;
  const receive = command => {
    if (command?.type === "open" && command.expires > Date.now() / 1000) {
      ext.windows.update(tab.windowId, {focused:true});
      ext.tabs.update(tab.id, {active:true});
    }
    reply(command || {});
  };
  if (globalThis.browser && navigator.userAgent.includes("Safari") && !navigator.userAgent.includes("Chrome")) {
    browser.runtime.sendNativeMessage("org.rpegorov.notch", message).then(receive, () => reply({}));
  } else {
    let session = ports.get(tab.id);
    if (!session) {
      const port = ext.runtime.connectNative("org.rpegorov.notch");
      session = {port, pending: []};
      ports.set(tab.id, session);
      port.onMessage.addListener(result => { session.pending.shift()?.(result); });
      port.onDisconnect.addListener(() => {
        void chrome.runtime.lastError;
        if (ports.get(tab.id) === session) ports.delete(tab.id);
        session.pending.splice(0).forEach(done => done({}));
      });
    }
    if (session.pending.length >= 4) { reply({}); return false; }
    session.pending.push(receive);
    try { session.port.postMessage(message); }
    catch { session.pending.pop(); reply({}); }
  }
  return true;
});
ext.tabs.onRemoved.addListener(id => { ports.get(id)?.port.disconnect(); ports.delete(id); });
