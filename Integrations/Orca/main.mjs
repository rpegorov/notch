import { homedir } from "node:os";
import { randomUUID } from "node:crypto";
import { join } from "node:path";
import { writeFile, rename, unlink } from "node:fs/promises";

// Only signal that something changed. Notch re-reads the authenticated host snapshot.
export function subscribe(orca, root) {
  return orca.events.on("agent.status.changed", async () => {
    const temp = join(root, randomUUID());
    try {
      await writeFile(temp, "", {mode:0o600, flag:"wx"});
      try { await rename(temp, join(root, "revision")); }
      catch (error) { await unlink(temp).catch(() => {}); throw error; }
    } catch (error) {
      if (error.code !== "ENOENT") orca.log("Notch activity signal unavailable");
    }
  });
}

export default function activate(orca) {
  subscribe(orca, join(homedir(), "Library/Application Support/Notch/Orca"));
}
