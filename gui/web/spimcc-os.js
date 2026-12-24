// The bodies of gui/web/spimcc-os.h.  Whoever starts the compiler (run_spimcc in
// gui/compiler.c) gives it its input as `source`, and takes its output with `write`.
addToLibrary({
  $sourcePosition: 0,
  os_read__deps: ["$sourcePosition"],
  os_read: (_descriptor, buffer, length) => {
    const part = Module["source"].subarray(
      sourcePosition,
      sourcePosition + length,
    );
    HEAPU8.set(part, buffer);
    sourcePosition += part.length;
    return part.length;
  },
  os_write: (_descriptor, buffer, length) => {
    Module["write"](HEAPU8.subarray(buffer, buffer + length));
    return length;
  },
  os_exit: (status) => {
    throw { spimccStatus: status };
  },
});
