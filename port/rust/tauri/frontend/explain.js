// The explanation window: one page at a time, with a way back.

import { element, invoke, link, links, make, paragraph } from "./text.js";

/** @typedef {import("./text.js").Page} Page */

/** @type {Record<string, Page>} */
let pages = {};
/** The pages looked at, the one shown last. @type {string[]} */
const trail = [];

/**
 * Draw the last page of the trail.
 * @returns {void}
 */
function draw() {
  /** @type {Page | undefined} */
  const page = pages[trail[trail.length - 1]];
  if (page === undefined) {
    return;
  }
  /** @type {HTMLElement} */
  const place = element("page", HTMLElement);
  place.replaceChildren(
    make("h3", "", page.title),
    ...[page.summary, ...page.text].map(paragraph),
  );
  if (page.table.length > 0) {
    /** @type {HTMLElement} */
    const table = make("table", "");
    page.table.forEach(
      (/** @type {string[]} */ row, /** @type {number} */ index) => {
        table.append(
          make(
            "tr",
            "",
            ...row.map((/** @type {string} */ cell) =>
              make(index === 0 ? "th" : "td", "", ...paragraph(cell).childNodes)
            ),
          ),
        );
      },
    );
    place.append(table);
  }
  if (page.see.length > 0) {
    /** @type {string[]} */
    const others = page.see.map((/** @type {string} */ other) =>
      `[[${other}|${pages[other].title.split(":")[0]}]]`
    );
    place.append(paragraph(`See also: ${others.join(", ")}`));
  }
  place.scrollTop = 0;
  element("back", HTMLButtonElement).disabled = trail.length < 2;
}

/**
 * Go to a page.  The Rust program calls this too, for a link in the main window.
 * @param {string} page
 * @returns {void}
 */
function show(page) {
  if (trail[trail.length - 1] !== page) {
    trail.push(page);
  }
  draw();
}
Object.assign(globalThis, { show });

links.follow = (/** @type {string} */ page, /** @type {boolean} */ fresh) => {
  if (fresh) {
    invoke("explain", { page, fresh });
  } else {
    show(page);
  }
};

element("back", HTMLButtonElement).addEventListener("click", () => {
  trail.pop();
  draw();
});
element("start", HTMLElement).append(link("All explanations", "table:start"));

/**
 * Load the pages, then show the one the window was opened for.
 * @returns {Promise<void>}
 */
async function start() {
  pages = JSON.parse(/** @type {string} */ (await invoke("pages")));
  show(decodeURIComponent(location.hash.slice(1)));
}

start();
