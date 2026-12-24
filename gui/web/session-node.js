// Linked before the session's WebAssembly (gui/web/build.sh), for the test under Node:
// the program sees the real files and the real environment, and the first file it opens
// is descriptor 3, as in a native program.
Module.preRun = [
  () => {
    for (
      const name of ["USER", "LOGNAME", "PATH", "PWD", "HOME", "LANG", "_"]
    ) {
      ENV[name] = undefined; // leave out the ones Emscripten makes up
    }
    Object.assign(ENV, process.env);
    for (const folder of ["/spimulator", "/tmp"]) {
      if (!FS.analyzePath(folder).exists) FS.mkdir(folder);
      FS.mount(NODEFS, { root: folder }, folder);
    }
    // Where the page has them, too.
    FS.symlink("/spimulator/examples", "/examples");
    FS.chdir(process.cwd());
  },
];
