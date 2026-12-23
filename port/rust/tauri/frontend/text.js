// What both windows use: the way to the program behind them, and the drawing of an
// explanation page's text.  The Python port's spimulator_gui/pages.py is the same.

/**
 * One explanation, as tools/gen_gui_pages.py writes it.
 * @typedef {{title: string, summary: string, text: string[], table: string[][],
 *   see: string[]}} Page
 */

/**
 * Run a command of the Rust program (src/main.rs).
 * @type {(name: string, values?: Record<string, unknown>) => Promise<unknown>}
 */
// Tauri adds __TAURI__ to the window when it runs, so its type is not known here.
export const invoke = /** @type {any} */ (globalThis).__TAURI__.core.invoke;

/**
 * The element with this id, which index.html or explain.html has.
 * @template {HTMLElement} T
 * @param {string} id
 * @param {new () => T} kind - its class
 * @returns {T}
 */
export function element(id, kind) {
  /** @type {HTMLElement | null} */
  const found = document.getElementById(id);
  if (!(found instanceof kind)) {
    throw new Error(`no ${kind.name} ${id}`);
  }
  return found;
}

/**
 * A new element.
 * @param {string} tag
 * @param {string} kind - its class, or ""
 * @param {(Node | string)[]} content
 * @returns {HTMLElement}
 */
export function make(tag, kind, ...content) {
  /** @type {HTMLElement} */
  const made = document.createElement(tag);
  if (kind !== "") {
    made.className = kind;
  }
  made.append(...content);
  return made;
}

/**
 * What a click on a link does; each window sets its own.
 * @type {{follow: (page: string, fresh: boolean) => void}}
 */
export const links = { follow: () => {} };

/**
 * Words that explain themselves when they are clicked.
 * @param {string} text
 * @param {string} page - the page id
 * @returns {HTMLElement}
 */
export function link(text, page) {
  /** @type {HTMLElement} */
  const made = make("a", "", text);
  made.setAttribute("href", `#${page}`);
  made.addEventListener("click", (/** @type {MouseEvent} */ event) => {
    event.preventDefault();
    links.follow(page, event.ctrlKey);
  });
  return made;
}

/**
 * A page's paragraph: its links, `code`, **strong text** and *emphasis*.
 * @param {string} text
 * @returns {HTMLElement}
 */
export function paragraph(text) {
  if (text.startsWith("```")) {
    return make("pre", "", text.replaceAll("```", "").trim());
  }
  /** @type {RegExp} */
  const marked =
    /\[\[([^\]|]+)\|([^\]]+)\]\]|`([^`]+)`|\*\*([^*]+)\*\*|(?<![\w(])\*(\w[^*]*\w)\*(?!\w)/g;
  /** @type {HTMLElement} */
  const made = make("p", "");
  /** @type {number} */
  let end = 0;
  for (const match of text.matchAll(marked)) {
    made.append(text.slice(end, match.index));
    made.append(
      match[1] !== undefined
        ? link(match[2], match[1])
        : make("span", "strong", match[3] ?? match[4] ?? match[5]),
    );
    end = match.index + match[0].length;
  }
  made.append(text.slice(end));
  return made;
}
