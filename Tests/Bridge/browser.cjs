// Exercise an unpacked extension, a real native host and the Swift playback dispatcher.
// No external media requests, no visible browser and no changes to the user's profile.
const {chromium} = require("playwright");
const fs = require("node:fs"), path = require("node:path"), os = require("node:os");
const {execFile, execFileSync} = require("node:child_process");
const run = require("node:util").promisify(execFile);
const assert = require("node:assert/strict");
const home = fs.mkdtempSync(path.join(os.tmpdir(), "notch-browser-"));
const profile = path.join(home, "profile");
const env = {...process.env, HOME:home, CFFIXED_USER_HOME:home};
const extension = path.resolve("Integrations/Web");

async function test() {
  const ctx = await chromium.launchPersistentContext(profile, {
    channel:"chromium", headless:true, env,
    args: ["--disable-extensions-except=" + extension, "--load-extension=" + extension, "--mute-audio"]
  });
  try {
    const worker = ctx.serviceWorkers()[0] || await ctx.waitForEvent("serviceworker",{timeout:12000});
    const id = new URL(worker.url()).hostname;
    const manifest = execFileSync("Scripts/install-chrome-host",[id,"--app",path.resolve("dist/Notch.app")],
                                  {env,encoding:"utf8"}).trim();
    // Chromium looks under the isolated --user-data-dir when an explicit profile is supplied.
    const target = path.join(profile,"NativeMessagingHosts",path.basename(manifest));
    fs.mkdirSync(path.dirname(target),{recursive:true});
    fs.copyFileSync(manifest,target);
    await ctx.route("**/*",route => {
      if (route.request().url() === "https://www.youtube.com/watch?v=fixture") {
        return route.fulfill({contentType:"text/html",body:'<title>Notch media fixture</title><video muted playsinline></video>'});
      }
      return route.abort();
    });
    const page = await ctx.newPage();
    await page.goto("https://www.youtube.com/watch?v=fixture");
    await page.evaluate(async () => {
      const bytes = new Uint8Array(44 + 8000*90).fill(128);
      const v = new DataView(bytes.buffer);
      const text = (offset,str) => bytes.set(new TextEncoder().encode(str),offset);
      text(0,"RIFF");v.setUint32(4,bytes.length-8,true);text(8,"WAVEfmt ");
      v.setUint32(16,16,true);v.setUint16(20,1,true);v.setUint16(22,1,true);
      v.setUint32(24,8000,true);v.setUint32(28,8000,true);v.setUint16(32,1,true);
      v.setUint16(34,8,true);text(36,"data");v.setUint32(40,bytes.length-44,true);
      const video = document.querySelector("video");
      video.src = URL.createObjectURL(new Blob([bytes],{type:"audio/wav"}));
      await video.play();
    });
    const result = await run("swift",["test","-j","2","--filter","BrowserPlaybackTests"],{
      timeout:120000,env:{...process.env,NOTCH_BROWSER_FIXTURE:home}});
    assert.match(result.stdout + result.stderr, /browserRoundTrip\(\) passed/);
    const final = await page.evaluate(() => ({paused:document.querySelector("video").paused, time:document.querySelector("video").currentTime}));
    assert.ok(!final.paused && final.time > 13.25);
    console.log("Chromium extension: play, pause, seek, resume confirmed by the page and Swift.");
  } finally { await ctx.close(); }
}
test().catch(error=>{ console.error(error.message, error.stdout?.slice(-1150));process.exitCode=1; })
      .finally(()=>fs.rmSync(home,{recursive:true,force:true}));
