import { test } from "node:test";
import assert from "node:assert/strict";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { mkdtemp, readFile, readdir, rm } from "node:fs/promises";
import { mountWorker } from "orca/testing";
import { subscribe } from "./main.mjs";

test("A terminal transition signals the Hub without writing session data", async () => {
  const dir = await mkdtemp(join(tmpdir(), "notch-orca-"));
  const event = "agent.status.changed";
  const worker = await mountWorker({default: orca => { subscribe(orca, dir); }}, {events:[event]});
  try {
    await worker.emit(event, {workspaceId:null, state:"waiting", paneKey:"demo", receivedAt:Date.now(), title:"Private"});
    await worker.emit(event, {workspaceId:null, state:"done", paneKey:"demo", receivedAt:Date.now()});
    assert.deepEqual(await readdir(dir), ["revision"]);
    assert.equal(await readFile(join(dir, "revision"), "utf8"), "");
  } finally {
    await worker.deactivate();
    await rm(dir,{recursive:true,force:true});
  }
});
