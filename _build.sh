#!/usr/bin/env bash
set -u
export JAVA_HOME="$HOME/jdk17"
export PATH="$JAVA_HOME/bin:/usr/bin:/bin"
export _JAVA_OPTIONS="-Djava.awt.headless=true"
SDK=~/ciq84
# Device profiles for fr245/fr245m (not bundled in SDK 8.4.1; generated from
# SDK 3.2.5 devices.xml). Override point monkeyc at this folder so it loads
# compiler.json for each device instead of the built-in (absent) ones.
DEVS="$(dirname "$0")/devices"
cd "$(dirname "$0")"
mkdir -p bin
rm -rf gen external-mir internal-mir bin/*.iq 2>/dev/null

"$SDK/bin/monkeyc" \
  -f monkey.jungle \
  -d fr245 \
  --override-devices-json "$DEVS" \
  -o bin/BikeField-fr245.iq \
  -e \
  -y developer_key.der \
  -w 2>&1 | head -120
echo "monkeyc exit=${PIPESTATUS[0]}"
echo "=== result ==="
ls -la bin/ 2>&1