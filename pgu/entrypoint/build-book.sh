#!/bin/env bash
# Build the book in one Sphinx format without docs/Makefile, whose targets run an
# interactive aspell pass first.  Usage: build-book.sh html|latexpdf|epub
# Renders the SVG figures to PNG, then runs sphinx-build -M.
format="$1"
cd /pgu/docs || exit 1
for svg in source/_static/*.svg; do
    inkscape "$svg" --export-filename="${svg%.svg}.png" || exit 1
done
exec sphinx-build -M "$format" source build
