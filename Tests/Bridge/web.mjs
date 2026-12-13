import assert from "node:assert/strict";
import fs from "node:fs";
import vm from "node:vm";

const on = () => {
  const handlers = new Set();
  return { addListener(fn) { handlers.add(fn); }, fire(...args) { for (const fn of handlers) fn(...args); } };
};
const port = { onMessage:on(), onDisconnect:on(), postMessage(){}, disconnect(){ this.onDisconnect.fire(); } };
const runtime = { id:"notch", onMessage:on(), connectNative:() => port };
const tabs = { onRemoved:on(), update(){} };
const chrome = { runtime, tabs, action:{onClicked:on()} };
vm.runInNewContext(fs.readFileSync(new URL("../../Integrations/Web/background.js", import.meta.url),"utf8"), {chrome});
let replies = [];
const sender = {id:"notch", frameId:0, tab:{id:44}};
runtime.onMessage.fire({}, sender, data => replies.push(data.type));
runtime.onMessage.fire({}, sender, data => replies.push(data.type));
port.onMessage.fire({type:"next"});
assert.deepEqual(replies, ["next"]);
port.onMessage.fire({type:"pause"});
assert.deepEqual(replies, ["next", "pause"]);
runtime.onMessage.fire({}, sender, data => replies.push(data.type || "disconnected"));
tabs.onRemoved.fire(44);
assert.deepEqual(replies, ["next", "pause", "disconnected"]);
runtime.onMessage.fire({}, {...sender, id:"other"}, () => assert.fail("unexpected sender"));
console.log("Extension: FIFO replies, disconnect and sender filtering OK");
