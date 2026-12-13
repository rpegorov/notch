const {mpv, file, utils} = iina;
const folder = utils.resolvePath("~/Library/Application Support/Notch/Media");
const id = "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, c => {
  const v = Math.floor(Math.random() * 16);
  return (c === "x" ? v : (v & 3) | 8).toString(16);
});
const base = folder + "/" + id;
let last;
setInterval(() => {
  try {
    if (!mpv.getString("path")) return;
    file.write(base + ".json", JSON.stringify({
      id, source: "IINA", title: mpv.getString("media-title") || "IINA",
      artist: mpv.getString("metadata/by-key/artist") || "",
      isPlaying: !mpv.getFlag("pause"), position: mpv.getNumber("time-pos") || 0,
      duration: mpv.getNumber("duration") || 0
    }));
    if (!file.exists(base + ".action")) return;
    const raw = file.read(base + ".action");
    if (last === raw) return;
    last = raw;
    const cmd = JSON.parse(raw);
    if (!(cmd.expires > Date.now() / 1000)) return;
    if (cmd.type === "play" || cmd.type === "pause") mpv.set("pause", cmd.type === "pause");
    if (cmd.type === "seek" && Number.isFinite(cmd.seconds)) mpv.command("seek",[String(cmd.seconds),"absolute+exact"]);
    if (cmd.type === "next") mpv.command("playlist-next", []);
    if (cmd.type === "previous") mpv.command("playlist-prev", []);
  } catch (error) { iina.console.error(String(error)); }
}, 900);
