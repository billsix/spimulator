#!/bin/env bash

# build the PDF
/usr/local/bin/build-book.sh latexpdf || exit 1

# copy the output to the host OS
mkdir -p /output/pgu/pdf/
cp -r /pgu/docs/build/latex/*pdf /output/pgu/pdf/
