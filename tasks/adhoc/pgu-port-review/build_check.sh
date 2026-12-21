#!/bin/bash
# Build the pgu book's HTML and PDF into a scratch directory and print the
# warnings.  Run from the repo root through the project's container:
#   make shell-exec SCRIPT=tasks/adhoc/pgu-port-review/build_check.sh
# (needs an image built with BUILD_DOCS=1).
cd /spimulator/pgu/docs || exit 1
for f in source/_static/*.svg; do inkscape "$f" --export-filename="${f%.svg}.png" >/dev/null 2>&1; done
rm -rf /tmp/build
sphinx-build -b html source /tmp/build/html > /tmp/html.log 2>&1; echo "html exit=$?"
grep -E "WARNING|ERROR" /tmp/html.log
sphinx-build -M latexpdf source /tmp/build > /tmp/pdf.log 2>&1; echo "pdf exit=$?"
grep -E "WARNING|ERROR|^!" /tmp/pdf.log | head -20
mkdir -p /spimulator/output/check && rm -rf /spimulator/output/check/*
cp -r /tmp/build/html /spimulator/output/check/ && cp /tmp/build/latex/*.pdf /spimulator/output/check/
git -C /spimulator status --short -- pgu/docs/source/_static
