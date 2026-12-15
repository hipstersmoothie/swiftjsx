// Runs as a guest (GuestTests.swift): granted nothing, network limited to
// mock.test. Everything else must be refused with a message that says why.
import {
  notifications, openURL, canOpenURL, loadFont, prefetchImage,
  takePhoto, savePhoto, getContacts, getEvents, health, pickPhotos, pickContact,
} from "swiftjsx";
import { runChecks, eq, type Checks } from "./support/checks";

/** Rejects with an error whose message mentions `text`. */
async function refused(promise: Promise<unknown>, text: string) {
  try {
    await promise;
  } catch (error: any) {
    if (!String(error?.message).includes(text)) throw new Error(`expected a message about ${text}, got: ${error?.message}`);
    return;
  }
  throw new Error(`expected a refusal mentioning ${text}`);
}

const checks: Checks = {
  "no native backend"() {
    eq(typeof (globalThis as any).native, "undefined");
    eq(typeof (globalThis as any).__swiftjsx_mainHop, "undefined");
  },
  async "fetch to a declared host"() {
    const response = await fetch("https://mock.test/json");
    eq((await response.json()).hello, "world");
  },
  async "fetch elsewhere is refused"() {
    await refused(fetch("https://evil.test/steal"), 'Add "evil.test" to "network"');
  },
  async "file URLs are refused"() {
    await refused(fetch("file:///etc/hosts"), "can't load file: URLs");
  },
  async "data URLs are fine"() {
    eq(await (await fetch("data:text/plain,hi")).text(), "hi");
  },
  async "redirects elsewhere aren't followed"() {
    const response = await fetch("https://mock.test/redirect?to=https://evil.test/x");
    eq(response.status, 302);
  },
  async "websockets elsewhere are refused"() {
    const events = await new Promise<string[]>((resolve) => {
      const seen: string[] = [];
      const socket = new WebSocket("wss://evil.test/socket");
      socket.onerror = () => seen.push("error");
      socket.onclose = () => resolve([...seen, "close"]);
    });
    eq(events.join(","), "error,close");
  },
  async "notifications need the permission"() {
    eq(await notifications.getPermission(), "denied");
    await refused(notifications.schedule({ title: "hi" }), 'needs the "notifications" permission');
    await refused(notifications.requestPermission(), 'needs the "notifications" permission');
  },
  async "the badge is off limits"() {
    await refused(notifications.setBadgeCount(3), "isn't available to guest apps");
  },
  async "clipboard reads need the permission"() {
    await refused(navigator.clipboard.readText(), 'needs the "clipboard" permission');
  },
  async "openURL only opens web pages"() {
    await refused(openURL("tel:5551234"), "can only open web pages");
    eq(await canOpenURL("tel:5551234"), false);
  },
  async "location needs the permission"() {
    const error = await new Promise<{ code: number; message: string }>((resolve, reject) =>
      navigator.geolocation.getCurrentPosition(() => reject(new Error("got a position")), resolve),
    );
    eq(error.code, 1);
    if (!error.message.includes('"location" permission')) throw new Error(error.message);
  },
  async "the device's private things need their permissions"() {
    await refused(takePhoto(), 'needs the "camera" permission');
    await refused(savePhoto("data:image/png;base64,iVBORw0KGgo="), 'needs the "photos" permission');
    await refused(getContacts(), 'needs the "contacts" permission');
    await refused(getEvents({ start: new Date(), end: new Date() }), 'needs the "calendar" permission');
    await refused(health.total("steps"), 'needs the "health" permission');
    await refused(health.save("water", 250), 'needs the "health" permission');
  },
  async "the system pickers need no permission"() {
    // Not refused for permission; on a Mac (swift test) there are no pickers.
    await refused(pickPhotos(), "isn't available on this device");
    await refused(pickContact(), "isn't available on this device");
  },
  async "fonts and images only from declared hosts"() {
    await refused(loadFont("https://evil.test/font.ttf"), "evil.test");
    await refused(loadFont("file:///System/Library/Fonts/Helvetica.ttc"), "file: URLs");
    await refused(prefetchImage("https://evil.test/a.png"), "evil.test");
  },
};

runChecks(checks);
