#!/bin/bash
# Builds and runs the pure-logic self-test. No framework, no fixtures.
set -e
cd "$(dirname "$0")"
DEBUG=1 ./build.sh >/dev/null
exec ./Clipbin.app/Contents/MacOS/Clipbin --selftest
