## Programming From The Ground Up

### Building the book

```
make BUILD_DOCS=1 USE_GRAPHICS=0 docs
```

PDF, EPUB and HTML are under ./output/pgu. The build needs no terminal: it skips
`docs/Makefile`'s interactive aspell pass (run `make -C docs spellcheck` in `make shell`
for that).

### Run the environment, including graphics

```
make BUILD_DOCS=0 USE_GRAPHICS=1 shell
```

### Run one command in the environment

```
make shell-exec CMD='ls src'
```

The image is `programmingfromthegroundup-mips`, distinct from the x86 book's.
