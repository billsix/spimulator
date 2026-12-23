// The program's window.  It sends session commands to the Rust program and draws the
// answers.  It holds no knowledge of the machine: the words come from the session and
// from the explanation pages.

import { element, invoke, link, links, make, paragraph } from "./text.js";

/** @typedef {import("./text.js").Page} Page */

/** @typedef {{file: number, line: number}} Place */
/** @typedef {{register: number, value: number}} Read */
/** @typedef {{register: number, before: number, after: number}} Write */
/** @typedef {{text: string, page: string, name: string}} Operand */
/** @typedef {{name: string, high: number, low: number, value: number}} Field */
/**
 * @typedef {Place & {number: number, address: number, text: string, real: string,
 *   mnemonic: string, part: number, parts: number, statement: string, c: string,
 *   changed: string, reads: Read[], writes: Write[],
 *   memory: {address: number, width: number, wrote: boolean, name: string} | null,
 *   operands: Operand[], syscall: number, exception: number, delay_slot: boolean,
 *   bits: {encoding: number, format: string, fields: Field[]}, detail: string,
 *   registers: number[]}} Step
 */
/**
 * @typedef {{status: string, exit_status: number, next: Place & {address: number},
 *   step: Step | null, viewing: number, steps: number, output: string,
 *   messages: string, registers: number[], breakpoints: number[][],
 *   stopped_at: string}} State
 */
/** @typedef {{line: number, text: string, address: number}} Line */
/** @typedef {{file: number, name: string, lines: Line[]}} SourceFile */
/** @typedef {{address: number, value: number, name: string, text: string}} Row */
/** @typedef {{topic: string, name: string, files: string[], arguments: string[]}} Demo */

/** The program loaded when none is named. @type {string} */
const FIRST_DEMO = "print1through10";
/** The instructions run between two looks at the window. @type {number} */
const RUN_STEPS = 2000;
/** @type {string[]} */
const FORMATS = ["decimal", "hex", "binary", "characters"];
/** The registers of a state, in order. @type {string[]} */
const REGISTERS =
  ("zero at v0 v1 a0 a1 a2 a3 t0 t1 t2 t3 t4 t5 t6 t7 s0 s1 s2 s3 s4 s5 s6 s7 " +
    "t8 t9 k0 k1 gp sp fp ra pc hi lo").split(" ");
/** @type {Record<string, string>} */
const REGISTER_PAGES = {
  zero: "reg:r0",
  pc: "term:program-counter",
  hi: "term:hi-lo",
  lo: "term:hi-lo",
};
/** These hold addresses, which are no use in decimal. @type {Set<string>} */
const ADDRESSES = new Set(["gp", "sp", "fp", "ra", "pc"]);
/** @type {number} */
const STACK_POINTER = 29;
/** @type {number} */
const FRAME_POINTER = 30;
/** @type {Record<string, string>} */
const SETTINGS = {
  delayed_branches: "Delayed branches",
  delayed_loads: "Delayed loads",
  pseudo: "Accept pseudo-instructions",
  bare: "Bare machine (as the hardware is)",
  mapped_io: "Memory-mapped input and output",
  handler: "Load the exception handler",
  startup: "Show the startup code",
};
/** @type {string[]} */
const HELP = [
  "table:start",
  "term:stack",
  "term:segments",
  "table:instructions",
];

/** @type {Record<string, Page>} */
let pages = {};
/** @type {State | null} */
let state = null;
/** @type {boolean} */
let running = false;
/** The step whose explanation practice has shown. @type {number} */
let revealed = 0;
/** Each source line's row, by "file:line". @type {Map<string, HTMLElement>} */
const lineRows = new Map();

/**
 * Send a session command.
 * @param {(string | number)[]} words
 * @returns {Promise<any>} the answer, whose type depends on the command
 */
async function ask(...words) {
  return JSON.parse(
    /** @type {string} */ (await invoke("session", { line: words.join("\t") })),
  );
}

/**
 * A 32-bit value in one of FORMATS.
 * @param {number} value
 * @param {string} form
 * @returns {string}
 */
function written(value, form) {
  switch (form) {
    case "hex":
      return `0x${value.toString(16).padStart(8, "0")}`;
    case "binary":
      return value.toString(2).padStart(32, "0").replace(/.{4}(?=.)/g, "$& ");
    case "characters":
      return [0, 8, 16, 24].map((/** @type {number} */ shift) => {
        /** @type {number} */
        const byte = (value >>> shift) & 255;
        return byte >= 32 && byte < 127 ? String.fromCharCode(byte) : ".";
      }).join("");
    default:
      return String(value | 0);
  }
}

/**
 * An address as eight hex digits.
 * @param {number} address
 * @returns {string}
 */
function hex(address) {
  return address.toString(16).padStart(8, "0");
}

/**
 * Whether an earlier step is shown.
 * @param {State} now
 * @returns {boolean}
 */
function lookingBack(now) {
  return now.viewing < now.steps;
}

/**
 * One line on what the program is doing.
 * @param {State} now
 * @returns {string}
 */
function where(now) {
  if (lookingBack(now)) {
    return `Looking back: step ${now.viewing} of ${now.steps}`;
  }
  switch (now.stopped_at) {
    case "breakpoint":
      return "Stopped at a breakpoint.";
    case "limit":
      return "Still going; ask again to go on.";
    default:
      break;
  }
  switch (now.status) {
    case "empty":
      return "Choose a demo in the File menu.";
    case "needs_input":
      return "The program is waiting for you to type.";
    case "exited":
      return `Finished, with exit status ${now.exit_status}.`;
    case "error":
      return "The program could not go on; see Output.";
    default:
      return "";
  }
}

/**
 * Draw the program's text, after a load.
 * @returns {Promise<void>}
 */
async function drawSource() {
  /** @type {SourceFile[]} */
  const files = (await ask("program")).files;
  /** @type {HTMLElement} */
  const place = element("source", HTMLElement);
  place.replaceChildren();
  lineRows.clear();
  for (const file of files) {
    if (files.length > 1) {
      place.append(make("h3", "quiet", file.name.split("/").at(-1) ?? ""));
    }
    /** @type {HTMLElement} */
    const table = make("table", "");
    for (const line of file.lines) {
      /** @type {HTMLElement} */
      const stop = make("td", "quiet", String(line.line).padStart(5));
      if (line.address !== 0) {
        stop.className = "stop";
        stop.title = "Click: breakpoint.  Right-click: run to here.";
        stop.addEventListener("click", async () => {
          take(await ask("break", file.file, line.line), false);
        });
        stop.addEventListener(
          "contextmenu",
          async (/** @type {Event} */ event) => {
            event.preventDefault();
            take(await ask("run_to", file.file, line.line));
          },
        );
      }
      /** @type {HTMLElement} */
      const row = make(
        "tr",
        "",
        stop,
        make(
          "td",
          "quiet address",
          line.address === 0 ? "" : hex(line.address),
        ),
        make(
          "td",
          line.text.trimStart().startsWith("#") ? "quiet" : "",
          line.text,
        ),
      );
      lineRows.set(`${file.file}:${line.line}`, row);
      table.append(row);
    }
    place.append(table);
  }
  showAddresses();
}

/**
 * Show or hide the column of addresses.
 * @returns {void}
 */
function showAddresses() {
  /** @type {boolean} */
  const shown = element("addresses", HTMLInputElement).checked;
  for (const cell of document.querySelectorAll("#source .address")) {
    cell.toggleAttribute("hidden", !shown);
  }
}

/**
 * Mark the next line, the shown step's line and the breakpoints.
 * @param {State} now
 * @param {boolean} scroll - whether to bring the marked line into sight
 * @returns {void}
 */
function markSource(now, scroll) {
  /** @type {string} */
  const next = `${now.next.file}:${now.next.line}`;
  /** @type {string} */
  const shown = now.step === null ? "" : `${now.step.file}:${now.step.line}`;
  /** @type {Set<string>} */
  const stops = new Set(
    now.breakpoints.map((/** @type {number[]} */ place) => place.join(":")),
  );
  for (const [place, row] of lineRows) {
    row.className = place === next ? "next" : place === shown ? "shown" : "";
    row.firstElementChild?.classList.toggle("set", stops.has(place));
  }
  if (scroll) {
    (lineRows.get(lookingBack(now) || !lineRows.has(next) ? shown : next))
      ?.scrollIntoView({ block: "center" });
  }
}

/**
 * The instruction as written, with its name and operands linked.
 * @param {Step} step
 * @returns {HTMLElement}
 */
function instructionLine(step) {
  /** @type {HTMLElement} */
  const line = make("p", "", link(step.mnemonic, `instr:${step.mnemonic}`));
  for (const operand of step.operands) {
    line.append(" ", link(operand.text, operand.page));
    if (operand.name !== "") {
      line.append(" ", make("span", "quiet", `(${operand.name})`));
    }
  }
  if (step.parts > 1) {
    line.append(
      make("span", "quiet", `   part ${step.part} of ${step.parts}: `),
      step.real,
      " ",
      link("why?", "term:pseudo-instruction"),
    );
  }
  return line;
}

/**
 * The machine's side of a step.
 * @param {Step} step
 * @returns {HTMLElement}
 */
function detail(step) {
  /** @type {string} */
  const form = element("register-format", HTMLSelectElement).value;
  /** @type {string[]} */
  const lines = [
    `${hex(step.address)}  ${step.real}`,
    ...step.reads.map((/** @type {Read} */ read) =>
      `read   $${REGISTERS[read.register]} = ${written(read.value, form)}`
    ),
    ...step.writes.map((/** @type {Write} */ write) =>
      `wrote  $${REGISTERS[write.register]}: ${
        written(write.before, form)
      } -> ` +
      written(write.after, form)
    ),
  ];
  if (step.memory !== null) {
    lines.push(
      `${
        step.memory.wrote ? "wrote" : "read "
      }  ${step.memory.width} bytes at ` +
        hex(step.memory.address) +
        (step.memory.name === "" ? "" : ` (${step.memory.name})`),
    );
  }
  /** @type {HTMLElement} */
  const made = make("div", "", make("pre", "", lines.join("\n")));
  /** @type {Field[]} */
  const fields = step.bits.fields;
  if (fields.length === 0) {
    made.append(
      make("pre", "", `bits  ${written(step.bits.encoding, "binary")}`),
    );
  } else {
    /** @type {(cell: (field: Field) => Node | string) => HTMLElement} */
    const row = (cell) =>
      make(
        "tr",
        "",
        ...fields.map((/** @type {Field} */ field) =>
          make("td", "", cell(field))
        ),
      );
    made.append(
      make(
        "table",
        "bits",
        row((field) => link(field.name, `field:${field.name}`)),
        row((field) =>
          field.value.toString(2).padStart(field.high - field.low + 1, "0")
        ),
        row((field) => String(field.value)),
      ),
      link(`${step.bits.format}-type`, `format:${step.bits.format}`),
    );
  }
  made.append(make("pre", "", step.detail.trim()));
  return made;
}

/**
 * What the shown step did: the C, the change, and one sentence.
 * @param {State} now
 * @returns {void}
 */
function drawStep(now) {
  /** @type {HTMLElement} */
  const place = element("step-text", HTMLElement);
  /** @type {boolean} */
  const wasOpen = place.querySelector("details")?.open ?? false;
  /** @type {Step | null} */
  const step = now.step;
  if (step === null) {
    place.replaceChildren(
      make("p", "", "Press Step to run the first instruction."),
    );
    return;
  }
  if (
    element("practice", HTMLInputElement).checked && revealed !== step.number
  ) {
    /** @type {HTMLElement} */
    const button = make("button", "", "Show me");
    button.addEventListener("click", () => {
      revealed = step.number;
      drawStep(now);
    });
    place.replaceChildren(
      make("p", "", step.text),
      make("p", "", "What did it change? Look at the registers and memory."),
      button,
    );
    return;
  }
  place.replaceChildren();
  if (step.statement !== "") {
    place.append(
      make("p", "", make("span", "quiet", "C statement "), step.statement),
    );
  }
  place.append(instructionLine(step));
  if (step.c !== "") {
    place.append(make("p", "strong", step.c));
  }
  if (step.changed !== "") {
    place.append(make("p", "changed", `=> ${step.changed}`));
  }
  /** @type {string} */
  const call = `syscall:${step.syscall}`;
  /** @type {Page | undefined} */
  const page = pages[call] ?? pages[`instr:${step.mnemonic}`];
  if (page !== undefined) {
    place.append(paragraph(page.summary));
  }
  if (call in pages) {
    place.append(make("p", "", link(`system call ${step.syscall}`, call)));
  }
  if (step.exception >= 0) {
    place.append(make("p", "problem", "It raised an exception; see Output."));
  }
  if (step.delay_slot) {
    place.append(
      make("p", "", link("It ran in a delay slot.", "term:delay-slot")),
    );
  }
  /** @type {HTMLDetailsElement} */
  const more = document.createElement("details");
  more.open = wasOpen;
  more.append(make("summary", "", "In detail"), detail(step));
  place.append(more);
}

/**
 * Every register; the ones the shown step wrote stand out.
 * @param {State} now
 * @returns {void}
 */
function drawRegisters(now) {
  /** @type {string} */
  const form = element("register-format", HTMLSelectElement).value;
  /** @type {number[]} */
  const values = now.step !== null && lookingBack(now)
    ? now.step.registers
    : now.registers;
  /** @type {Set<number>} */
  const changed = new Set(
    (now.step?.writes ?? []).map((/** @type {Write} */ write) =>
      write.register
    ),
  );
  /** @type {HTMLElement} */
  const list = make("div", form === "binary" ? "registers wide" : "registers");
  REGISTERS.forEach(
    (/** @type {string} */ name, /** @type {number} */ number) => {
      list.append(
        make(
          "div",
          "",
          link(
            `${number < 32 ? "$" : ""}${name}`,
            REGISTER_PAGES[name] ?? `reg:${name}`,
          ),
          make(
            "span",
            changed.has(number) ? "changed" : "",
            written(
              values[number],
              form === "decimal" && ADDRESSES.has(name) ? "hex" : form,
            ),
          ),
        ),
      );
    },
  );
  element("register-values", HTMLElement).replaceChildren(list);
}

/**
 * One region of memory; the stack with its highest address on top.
 * @param {State} now
 * @returns {Promise<void>}
 */
async function drawMemory(now) {
  /** @type {string} */
  const region = element("region", HTMLSelectElement).value;
  /** @type {HTMLInputElement} */
  const address = element("address", HTMLInputElement);
  address.hidden = region !== "an address";
  /** @type {string} */
  const digits = /^[0-9a-f]{1,8}$/i.test(address.value) ? address.value : "0";
  /** @type {Row[]} */
  const rows =
    (await ask("memory", region === "an address" ? digits : region)).rows;
  /** @type {boolean} */
  const isStack = region === "stack";
  if (isStack) {
    rows.reverse();
  }
  element("stack-link", HTMLElement).hidden = !isStack;
  element("memory-note", HTMLElement).textContent = lookingBack(now)
    ? "Memory as it is now, not at the step shown."
    : "";
  /** @type {string} */
  const form = element("memory-format", HTMLSelectElement).value;
  /** @type {number} */
  const touched = now.step?.memory ? now.step.memory.address & ~3 : -1;
  /** @type {HTMLElement} */
  const table = make("table", "");
  /** @type {HTMLElement | null} */
  let top = null;
  for (const row of rows) {
    /** @type {string[]} */
    const notes = [row.name];
    for (const number of [STACK_POINTER, FRAME_POINTER]) {
      if (isStack && now.registers[number] === row.address) {
        notes.push(`<- $${REGISTERS[number]}`);
      }
    }
    /** @type {HTMLElement} */
    const drawn = make(
      "tr",
      "",
      make("td", "quiet", hex(row.address)),
      make(
        "td",
        (row.address | 0) === touched ? "changed" : "",
        row.text === "" ? written(row.value, form) : row.text,
      ),
      make("td", "", notes.join(" ").trim()),
    );
    if (isStack && now.registers[STACK_POINTER] === row.address) {
      top = drawn;
    }
    table.append(drawn);
  }
  element("words", HTMLElement).replaceChildren(
    rows.length === 0 ? make("p", "quiet", "Nothing there.") : table,
  );
  top?.scrollIntoView({ block: "center" });
}

/**
 * Take a new state from the session and draw it.
 * @param {State} now
 * @param {boolean} scroll - whether to bring the next line into sight
 * @returns {void}
 */
function take(now, scroll = true) {
  state = now;
  markSource(now, scroll);
  drawStep(now);
  drawRegisters(now);
  drawMemory(now);
  /** @type {HTMLElement} */
  const printed = element("printed", HTMLElement);
  printed.replaceChildren(now.output);
  if (now.messages !== "") {
    printed.append(make("span", "problem", now.messages));
  }
  printed.scrollTop = printed.scrollHeight;
  element("where", HTMLElement).textContent = where(now);
  /** @type {boolean} */
  const ready = now.status === "ready";
  /** @type {[string, boolean][]} */
  const enabled = [
    ["step", ready || lookingBack(now)],
    ["statement", ready],
    ["run", ready],
    ["back", now.viewing > 1],
    ["latest", lookingBack(now)],
    ["restart", now.status !== "empty"],
  ];
  for (const [id, on] of enabled) {
    element(id, HTMLButtonElement).disabled = !on;
  }
  element("run", HTMLButtonElement).textContent = running ? "Stop" : "Run";
  if (now.status === "needs_input") {
    element("input", HTMLInputElement).focus();
  }
}

/**
 * Take the state after a load or a restart, with the program's text.
 * @param {State} now
 * @returns {Promise<void>}
 */
async function loaded(now) {
  running = false;
  revealed = 0;
  await drawSource();
  take(now);
}

/**
 * Load a program.
 * @param {string[]} files
 * @param {string[]} programArguments
 * @param {boolean} demo - whether the files are named from the examples
 * @returns {Promise<void>}
 */
async function load(files, programArguments, demo) {
  await loaded(JSON.parse(
    /** @type {string} */ (await invoke("load", {
      files,
      arguments: programArguments,
      demo,
    })),
  ));
}

/** What the buttons and keys do, by the button's id. @type {Record<string, () => Promise<void>>} */
const actions = {
  step: async () =>
    take(await ask(state !== null && lookingBack(state) ? "forward" : "step")),
  statement: async () => take(await ask("statement")),
  back: async () => take(await ask("back")),
  latest: async () => take(await ask("latest")),
  restart: async () => loaded(await ask("restart")),
  run: async () => {
    if (running) {
      running = false;
      return;
    }
    running = true;
    while (running) {
      /** @type {State} */
      const now = await ask("run", RUN_STEPS);
      running &&= now.status === "ready" && now.stopped_at === "";
      take(now);
    }
  },
};
/** @type {Record<string, string>} */
const KEYS = {
  F10: "step",
  F11: "statement",
  F5: "run",
  F9: "back",
  F2: "restart",
};

/**
 * Fill the menus.
 * @param {Demo[]} demos
 * @returns {Promise<void>}
 */
async function drawMenus(demos) {
  /** @type {HTMLElement} */
  const list = element("demos", HTMLElement);
  for (
    const topic of new Set(demos.map((/** @type {Demo} */ demo) => demo.topic))
  ) {
    /** @type {HTMLElement} */
    const group = make("details", "", make("summary", "", topic));
    for (const demo of demos) {
      if (demo.topic === topic) {
        /** @type {HTMLElement} */
        const choice = make(
          "button",
          "",
          [demo.name, ...demo.arguments].join(" "),
        );
        choice.addEventListener("click", () => {
          closeMenus();
          load(demo.files, demo.arguments, true);
        });
        group.append(choice);
      }
    }
    list.append(group);
  }
  /** @type {Record<string, boolean>} */
  const settings = await ask("settings");
  for (const [name, label] of Object.entries(SETTINGS)) {
    /** @type {HTMLInputElement} */
    const box = document.createElement("input");
    box.type = "checkbox";
    box.checked = settings[name];
    box.addEventListener("change", async () => {
      await ask("set", name, box.checked ? "1" : "0");
      if (state !== null && state.status !== "empty") {
        await actions.restart();
      }
    });
    element("settings", HTMLElement).append(
      make("label", "", box, ` ${label}`),
    );
  }
  element("help", HTMLElement).append(
    ...HELP.map((/** @type {string} */ page) => link(pages[page].title, page)),
  );
}

/**
 * Close whichever menu is open.
 * @returns {void}
 */
function closeMenus() {
  for (const menu of document.querySelectorAll("nav > details")) {
    menu.removeAttribute("open");
  }
}

/**
 * Connect the controls.
 * @returns {void}
 */
function connect() {
  links.follow = (/** @type {string} */ page, /** @type {boolean} */ fresh) => {
    if (page in pages) {
      closeMenus();
      invoke("explain", { page, fresh });
    }
  };
  for (const [id, action] of Object.entries(actions)) {
    element(id, HTMLButtonElement).addEventListener("click", action);
  }
  document.addEventListener("keydown", (/** @type {KeyboardEvent} */ event) => {
    /** @type {string | undefined} */
    const id = KEYS[event.key];
    if (id !== undefined) {
      event.preventDefault();
      element(id, HTMLButtonElement).click();
    }
  });
  document.addEventListener("click", (/** @type {MouseEvent} */ event) => {
    if (!(event.target instanceof Element && event.target.closest("nav"))) {
      closeMenus();
    }
  });
  for (const id of ["register-format", "memory-format"]) {
    element(id, HTMLSelectElement).append(
      ...FORMATS.map((/** @type {string} */ form) => make("option", "", form)),
    );
  }
  for (
    const id of [
      "register-format",
      "memory-format",
      "region",
      "address",
      "practice",
    ]
  ) {
    element(id, HTMLElement).addEventListener("change", () => {
      if (state !== null) {
        take(state, false);
      }
    });
  }
  element("addresses", HTMLInputElement).addEventListener(
    "change",
    showAddresses,
  );
  element("stack-link", HTMLElement).append(
    link("It grows downward", "term:stack"),
  );
  element("input-form", HTMLFormElement).addEventListener(
    "submit",
    async (/** @type {Event} */ event) => {
      event.preventDefault();
      /** @type {HTMLInputElement} */
      const input = element("input", HTMLInputElement);
      /** @type {string} */
      const text = input.value;
      input.value = "";
      take(await ask("input", text));
    },
  );
  element("end-input", HTMLButtonElement).addEventListener(
    "click",
    async () => {
      take(await ask("end_input"));
    },
  );
  element("show-assembler", HTMLButtonElement).addEventListener(
    "click",
    async () => {
      closeMenus();
      /** @type {{tree: string, listing: string}} */
      const made = await ask("assembly");
      element("tree", HTMLElement).textContent = made.tree;
      element("listing", HTMLElement).textContent = made.listing;
      element("assembler", HTMLDialogElement).showModal();
    },
  );
  connectOpen();
}

/**
 * Connect the window that names a program to open.
 * @returns {void}
 */
function connectOpen() {
  /** @type {HTMLDialogElement} */
  const dialog = element("open-dialog", HTMLDialogElement);
  /** @type {(id: string) => string[]} */
  const words = (id) =>
    element(id, HTMLInputElement).value.split(/\s+/).filter((
      /** @type {string} */ word,
    ) => word !== "");
  element("open-other", HTMLButtonElement).addEventListener("click", () => {
    closeMenus();
    dialog.showModal();
  });
  element("open-load", HTMLButtonElement).addEventListener(
    "click",
    async (/** @type {Event} */ event) => {
      event.preventDefault();
      /** @type {HTMLElement} */
      const problem = element("open-problem", HTMLElement);
      problem.textContent = "";
      try {
        await load(words("open-path"), words("open-arguments"), false);
        dialog.close();
      } catch (error) {
        problem.textContent = String(error);
      }
    },
  );
}

/**
 * Load the pages, the demos and the first program.
 * @returns {Promise<void>}
 */
async function start() {
  connect();
  pages = JSON.parse(/** @type {string} */ (await invoke("pages")));
  /** @type {Demo[]} */
  const demos = JSON.parse(/** @type {string} */ (await invoke("demos")));
  await drawMenus(demos);
  /** @type {string} */
  const first = /** @type {string} */ (await invoke("load_first"));
  /** @type {Demo | undefined} */
  const demo = demos.find((/** @type {Demo} */ one) => one.name === FIRST_DEMO);
  if (first !== "") {
    await loaded(JSON.parse(first));
  } else if (demo !== undefined) {
    await load(demo.files, demo.arguments, true);
  } else {
    take(await ask("state"));
  }
}

start();
