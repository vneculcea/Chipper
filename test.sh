#!/bin/bash
# Compiles everything except the app's own main.swift with the tests, and runs them.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 $(ls Sources/*.swift | grep -v '/main.swift$') Tests/main.swift -o build/tests
build/tests
