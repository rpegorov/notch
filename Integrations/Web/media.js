(() => {
  if (globalThis.notchConnected) return;
  globalThis.notchConnected = true;
  const id = crypto.randomUUID();
  const ext = globalThis.browser ?? chrome;
  let busy = false;
  async function update() {
    if (busy) return;
    const candidates = Array.from(document.querySelectorAll("video,audio")).filter(x => x.currentSrc && x.readyState > 0);
    const player = candidates.find(x => !x.paused) || candidates.find(x => x.currentTime > 0);
    if (!player) return;
    busy = true;
    try {
      const meta = navigator.mediaSession?.metadata;
      const state = { id, source: location.hostname, title: (meta?.title || document.title).slice(0, 1024),
        artist: (meta?.artist || "").slice(0, 1024), isPlaying: !player.paused,
        position: player.currentTime, duration: Number.isFinite(player.duration) ? player.duration : 0 };
      const cmd = await ext.runtime.sendMessage(state);
      if (!cmd || !(cmd.expires > Date.now() / 1000)) return;
      if (cmd.type === "pause") player.pause();
      if (cmd.type === "play") await player.play();
      if (cmd.type === "seek" && Number.isFinite(cmd.seconds)) player.currentTime = cmd.seconds;
      if (cmd.type === "next") document.querySelector(".ytp-next-button,ytmusic-player-bar .next-button")?.click();
      if (cmd.type === "previous") document.querySelector(".ytp-prev-button,ytmusic-player-bar .previous-button")?.click();
    } catch { /* The user may not have installed the native host yet. */ }
    finally { busy = false; }
  }
  setInterval(update, 950);
})();
