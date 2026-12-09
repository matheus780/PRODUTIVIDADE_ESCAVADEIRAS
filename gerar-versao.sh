#!/bin/bash
# Gera um zip versionado do site: versoes/produtividade-escavadeiras-vAAAA.MM.DD-N.zip
set -e
cd "$(dirname "$0")"
d=$(date +%Y.%m.%d); n=1
while [ -e "versoes/produtividade-escavadeiras-v$d-$n.zip" ]; do n=$((n+1)); done
v="v$d-$n"
sed -i -E "s#<span id=\"appVer\">[^<]*</span>#<span id=\"appVer\">$v</span>#" site/index.html
rm -f produtividade-escavadeiras-site.zip
(cd site && zip -q "../versoes/produtividade-escavadeiras-$v.zip" index.html netlify.toml)
cp "versoes/produtividade-escavadeiras-$v.zip" produtividade-escavadeiras-site.zip
echo "$v"
