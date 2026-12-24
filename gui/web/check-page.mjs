// @ts-check
// Open the teaching mode's page in a headless browser and use it: it must load with no
// error and no request to another machine, pressing Step must change the picture, a link
// must lead to its address in the middle of the memory, and a
// program written there must compile and still be there after a reload.
// gui/web/check.sh runs this with Node, which has all that it needs.
//
//     node check-page.mjs ADDRESS BROWSER PICTURES
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

/** @type {string[]} */
const [address, browser, pictures] = process.argv.slice(2);
/** @type {string[]} */
const problems = [];

/** @type {string} */
const profile = mkdtempSync(join(tmpdir(), "page-"));
const process_ = spawn(browser, [
  "--headless",
  "--no-sandbox",
  "--remote-debugging-port=0",
  "--use-angle=swiftshader",
  "--enable-unsafe-swiftshader",
  "--window-size=1440,900",
  `--user-data-dir=${profile}`,
  "about:blank",
], { stdio: ["ignore", "ignore", "pipe"] });

/** @type {(milliseconds: number) => Promise<void>} */
const wait = (milliseconds) =>
  new Promise((resolve) => setTimeout(resolve, milliseconds));

/** The address the browser says it takes commands at.
 * @type {string} */
const commands = await new Promise((resolve, reject) => {
  let said = "";
  process_.stderr.on("data", (/** @type {Buffer} */ chunk) => {
    said += chunk;
    // "DevTools listening on ws://127.0.0.1:40123/devtools/browser/...": the address
    const found = said.match(/listening on (ws:\S+)/);
    if (found) resolve(found[1]);
  });
  process_.on("exit", () => reject(new Error(`the browser ended: ${said}`)));
});

/** @type {WebSocket} */
const socket = new WebSocket(commands);
await new Promise((resolve) => socket.addEventListener("open", resolve));
/** @type {Map<number, (answer: any) => void>} */
const waiting = new Map();
/** @type {number} */
let sent = 0;
/** The page's own, once there is one.
 * @type {{ id?: string }} */
const session = {};

/** Give the browser a command, and return its answer, or {} when none comes: a page
 * that is being left does not answer.
 * @type {(method: string, params?: object) => Promise<any>} */
const command = (method, params = {}) =>
  new Promise((resolve) => {
    sent += 1;
    waiting.set(sent, resolve);
    setTimeout(() => resolve({}), 10_000).unref();
    socket.send(
      JSON.stringify({ id: sent, method, params, sessionId: session.id }),
    );
  });

socket.addEventListener("message", (event) => {
  /** @type {any} */
  const message = JSON.parse(String(event.data));
  if (message.id !== undefined) {
    waiting.get(message.id)?.(message.result ?? {});
  } else if (message.method === "Runtime.exceptionThrown") {
    problems.push(JSON.stringify(message.params.exceptionDetails));
  } else if (
    message.method === "Runtime.consoleAPICalled" &&
    ["error", "assert"].includes(message.params.type)
  ) {
    problems.push(JSON.stringify(message.params.args));
  } else if (message.method === "Network.requestWillBeSent") {
    /** @type {string} */
    const url = message.params.request.url;
    // The page's own files, and what it makes itself.
    const own = [address, "data:", "blob:"].some((start) =>
      url.startsWith(start)
    );
    if (!own) problems.push(`it asked for ${url}`);
  } else {
    // Nothing to check.
  }
});

/** What the page looks like now, kept as NAME.png.
 * @type {(name: string) => Promise<string>} */
const picture = async (name) => {
  /** @type {string} */
  const data = (await command("Page.captureScreenshot")).data;
  writeFileSync(join(pictures, `${name}.png`), Buffer.from(data, "base64"));
  return data;
};

/** @type {(x: number, y: number) => Promise<void>} */
const click = async (x, y) => {
  // Slowly: Dear ImGui sees a click only if the button is down for a whole frame.
  for (const type of ["mouseMoved", "mousePressed", "mouseReleased"]) {
    const button = type === "mouseMoved" ? "none" : "left";
    await command("Input.dispatchMouseEvent", {
      type,
      x,
      y,
      button,
      clickCount: 1,
    });
    await wait(250);
  }
};

/** @type {{ targetId: string }} */
const target = await command("Target.createTarget", { url: "about:blank" });
session.id = (await command("Target.attachToTarget", {
  targetId: target.targetId,
  flatten: true,
})).sessionId;
await command("Runtime.enable");
await command("Network.enable");
await command("Page.enable");
await command("Emulation.setDeviceMetricsOverride", {
  width: 1440,
  height: 900,
  deviceScaleFactor: 1,
  mobile: false,
});
await command("Page.navigate", { url: address });

/** Whether a JavaScript expression is true in the page.
 * @type {(expression: string) => Promise<boolean>} */
const holds = async (expression) =>
  (await command("Runtime.evaluate", { expression })).result?.value === true;

/** Whether a picture has the color that lights up what a link led to, in an area: its
 * left, top, width and height.
 * @type {(data: string, area: number[]) => Promise<boolean>} */
const isMarked = async (data, area) =>
  (await command("Runtime.evaluate", {
    awaitPromise: true,
    expression: `(async () => {
      const image = new Image();
      image.src = "data:image/png;base64,${data}";
      await image.decode();
      const context = new OffscreenCanvas(1440, 900).getContext("2d");
      context.drawImage(image, 0, 0);
      const { data } = context.getImageData(${area.join(", ")});
      for (let i = 0; i < data.length; i += 4) {
        if (data[i] === 107 && data[i + 1] === 41 && data[i + 2] === 117) return true;
      }
      return false;
    })()`,
  })).result?.value === true;

/** Wait for the page to take its "Loading..." away and draw.
 * @type {() => Promise<void>} */
const load = async () => {
  const loaded =
    "!!document.querySelector('canvas') && !document.getElementById('status')";
  for (let tries = 0; tries < 60 && !(await holds(loaded)); tries += 1) {
    await wait(500);
  }
  if (!(await holds(loaded))) problems.push("it did not finish loading");
  await wait(1500);
};
await load();

/** @type {string} */
const before = await picture("web-1");
for (let i = 0; i < 3; i += 1) await click(30, 68);
/** @type {string} */
const after = await picture("web-2");
if (before === after) problems.push("stepping changed nothing on the screen");
// The value of pc, which leads to its instruction.
await click(960, 737);
/** @type {string} */
const followed = await picture("web-link");
if (!(await isMarked(followed, [1060, 645, 330, 50]))) {
  problems.push("the link to memory did not put its address in the middle");
}
if (!(await isMarked(followed, [20, 350, 600, 70]))) {
  problems.push("the link to memory did not put its line in the middle of the program");
}

// Write a program, compile it, and load it: File > New C program, then the Source
// window's "Compile and load".
await click(28, 12);
await click(60, 103);
await click(740, 416);
await wait(1000);
if (await picture("web-3") === after) problems.push("no program was compiled");
if (!(await holds("FS.analyzePath('/programs/program.spimcc.asm').exists"))) {
  problems.push("the compiler left no assembly");
}
// The user's programs outlive the page.
await command("Page.reload");
await wait(1000);
await load();
if (!(await holds("FS.analyzePath('/programs/program.c').exists"))) {
  problems.push("the program was gone after a reload");
}

process_.removeAllListeners("exit");
await new Promise((resolve) => {
  process_.on("exit", resolve);
  process_.kill();
});
rmSync(profile, { recursive: true, force: true });
for (const problem of problems) console.error(`page: ${problem}`);
if (problems.length === 0) {
  console.log("page: opened, stepped, followed a link, compiled a program and kept it");
}
process.exit(problems.length === 0 ? 0 : 1);
