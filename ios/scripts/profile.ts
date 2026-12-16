// The App Store provisioning profile for the app, made through the App Store
// Connect API if there isn't one, and installed where Xcode looks for it.
// Prints the profile's name (for ExportOptions.plist) and the certificate's
// SHA-1 (the identity to sign with).
//   bun ios/scripts/profile.ts
import { createHash } from "node:crypto";
import { execSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { asc } from "./asc.ts";

const bundleId = "dev.justin06lee.compartmentalize";
const name = "Compartmentalize App Store";

const log = (s: string) => console.error(`[profile] ${s}`);

// A distribution certificate whose private key is in this Mac's keychain
const identities = execSync("security find-identity -v -p codesigning").toString();
const certs = (await asc("GET", "/v1/certificates?filter[certificateType]=DISTRIBUTION,IOS_DISTRIBUTION&limit=50")).data
  .map((c: any) => ({ id: c.id, expires: c.attributes.expirationDate as string,
    sha1: createHash("sha1").update(Buffer.from(c.attributes.certificateContent, "base64")).digest("hex").toUpperCase() }))
  .filter((c: any) => identities.includes(c.sha1))
  .sort((a: any, b: any) => b.expires.localeCompare(a.expires));
if (!certs.length) throw new Error("no Apple Distribution certificate with its key in this keychain");
const cert = certs[0];
log(`certificate ${cert.id} (${cert.sha1.slice(0, 8)}…), expires ${cert.expires.slice(0, 10)}`);

const bundle = (await asc("GET", `/v1/bundleIds?filter[identifier]=${bundleId}`)).data
  .find((b: any) => b.attributes.identifier === bundleId);
if (!bundle) throw new Error(`no bundle ID ${bundleId}`);

// One already made for this certificate, or a new one
const existing = (await asc("GET", `/v1/profiles?filter[name]=${encodeURIComponent(name)}&include=certificates&limit=20`));
let profile = existing.data.find((p: any) => p.attributes.profileState === "ACTIVE"
  && (p.relationships?.certificates?.data ?? []).some((c: any) => c.id === cert.id));
if (profile) log(`profile ${profile.id} is there`);
else {
  for (const old of existing.data) {
    log(`removing stale profile ${old.id}`);
    await asc("DELETE", `/v1/profiles/${old.id}`);
  }
  profile = (await asc("POST", "/v1/profiles", { data: { type: "profiles",
    attributes: { name, profileType: "IOS_APP_STORE" },
    relationships: { bundleId: { data: { type: "bundleIds", id: bundle.id } },
      certificates: { data: [{ type: "certificates", id: cert.id }] } } } })).data;
  log(`made profile ${profile.id}`);
}

const content = Buffer.from(profile.attributes.profileContent, "base64");
const uuid = profile.attributes.uuid;
for (const dir of [`${homedir()}/Library/MobileDevice/Provisioning Profiles`,
                   `${homedir()}/Library/Developer/Xcode/UserData/Provisioning Profiles`]) {
  mkdirSync(dir, { recursive: true });
  writeFileSync(`${dir}/${uuid}.mobileprovision`, content);
}
log(`installed ${uuid}`);
console.log(`${name}\t${cert.sha1}`);
