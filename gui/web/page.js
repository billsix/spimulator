// Linked into the page before the program starts (gui/web/page.mk): the user's programs
// (gui/programs.c) are kept in the browser's own storage, and read from it here.
// The list already holds what unpacks the page's files.
Module.preRun = [
  ...(Module.preRun ?? []),
  () => {
    const folder = "/programs";
    FS.mkdir(folder);
    FS.mount(IDBFS, {}, folder);
    addRunDependency("programs");
    FS.syncfs(true, (error) => {
      if (error) {
        console.warn("the browser has no storage for the files", error);
      }
      removeRunDependency("programs");
    });
  },
];
