// After an upload: waits for App Store Connect to finish processing the
// build, gives it its What to Test notes, and makes sure the internal
// "Team" group (every build, the account's own people in it) has it.
//   bun ios/scripts/testflight.ts <build number> [notes]
import { asc } from "./asc.ts";

const appId = "6848003799";
const [build, notes = "Pick several objects (hold and draw round them, or Select All), drag a corner to resize one, and rename objects and boxes from their menus."] = process.argv.slice(2);
if (!build) throw new Error("usage: testflight.ts <build number> [notes]");
const log = (s: string) => console.log(`[testflight] ${s}`);
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

// The build, once it has arrived and been processed (usually 5–15 minutes)
const started = Date.now();
let found: any = null;
for (;;) {
  const list = (await asc("GET", `/v1/builds?filter[app]=${appId}&filter[version]=${build}&limit=1`)).data;
  found = list[0];
  const state = found?.attributes?.processingState ?? "not arrived yet";
  const waited = Math.round((Date.now() - started) / 1000);
  log(`build ${build}: ${state} (${waited}s)`);
  if (state === "VALID") break;
  if (state === "FAILED" || state === "INVALID") throw new Error(`build ${build} is ${state}`);
  if (waited > 3600) throw new Error("gave up waiting after an hour");
  await sleep(30000);
}

// What to Test
const locs = (await asc("GET", `/v1/builds/${found.id}/betaBuildLocalizations`)).data;
const en = locs.find((l: any) => l.attributes.locale === "en-US");
if (en) await asc("PATCH", `/v1/betaBuildLocalizations/${en.id}`, { data: { type: "betaBuildLocalizations", id: en.id, attributes: { whatsNew: notes } } });
else await asc("POST", "/v1/betaBuildLocalizations", { data: { type: "betaBuildLocalizations", attributes: { locale: "en-US", whatsNew: notes },
  relationships: { build: { data: { type: "builds", id: found.id } } } } });
log("what to test: set");

// The internal group, getting every build
let group = (await asc("GET", `/v1/betaGroups?filter[app]=${appId}`)).data.find((g: any) => g.attributes.isInternalGroup);
if (!group) {
  group = (await asc("POST", "/v1/betaGroups", { data: { type: "betaGroups", attributes: { name: "Team", isInternalGroup: true, hasAccessToAllBuilds: true },
    relationships: { app: { data: { type: "apps", id: appId } } } } })).data;
  log(`made the internal group ${group.attributes.name}`);
}
if (!group.attributes.hasAccessToAllBuilds)
  await asc("POST", `/v1/betaGroups/${group.id}/relationships/builds`, { data: [{ type: "builds", id: found.id }] });

// The account's own people in it
const testers = (await asc("GET", `/v1/betaGroups/${group.id}/betaTesters?limit=50`)).data.map((t: any) => t.attributes.email?.toLowerCase());
for (const u of (await asc("GET", "/v1/users?limit=50")).data) {
  const email = u.attributes.username?.toLowerCase();
  if (!email || testers.includes(email)) continue;
  await asc("POST", "/v1/betaTesters", { data: { type: "betaTesters",
    attributes: { email, firstName: u.attributes.firstName, lastName: u.attributes.lastName },
    relationships: { betaGroups: { data: [{ type: "betaGroups", id: group.id }] } } } });
  log(`added ${u.attributes.firstName} to ${group.attributes.name}`);
}
log(`build ${build} is on TestFlight for ${group.attributes.name}`);
