#!/usr/bin/env bash
set -u
export JAVA_HOME="$HOME/jdk17"
export PATH="$JAVA_HOME/bin:$PATH"
export GARMIN_HOME="$HOME/.Garmin"
SDK=~/ciq84
cd /mnt/d/kody/garmin-bike-field
mkdir -p bin
rm -rf gen external-mir internal-mir bin/*.iq 2>/dev/null

"$SDK/bin/monkeyc" \
  -f monkey.jungle \
  -d fr245 \
  -o bin/BikeField-fr245.iq \
  -e \
  -y developer_key.der \
  -w --disable-v2-opcodes 2>&1 | head -120
echo "monkeyc exit=${PIPESTATUS[0]}"
echo "=== result ==="
ls -la bin/ 2>&1
