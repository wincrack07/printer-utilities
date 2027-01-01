#!/bin/sh
# Renders the four README banners from assets/banner.html with headless Chrome, at 1600 × 500.
set -e
cd "$(dirname "$0")"
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
page="file://$PWD/banner.html"
render() { # theme lang output
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 \
    --allow-file-access-from-files --window-size=1600,500 --virtual-time-budget=2000 \
    --screenshot="$PWD/$3" "$page?theme=$1&lang=$2" >/dev/null 2>&1
  echo "$3"
}
render light en banner-light.png
render dark en banner-dark.png
render light es banner-light-es.png
render dark es banner-dark-es.png
