#!/bin/env bash

# build the EPUB
/usr/local/bin/build-book.sh epub || exit 1

# copy the output to the host OS
mkdir -p /output/pgu/epub/
cp -r /pgu/docs/build/epub/* /output/pgu/epub/
