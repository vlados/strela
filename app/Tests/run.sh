#!/bin/bash
# Runs the checks for the parts of the app that work without a window.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p build
swiftc -swift-version 5 -parse-as-library app/Sources/CrashReport.swift app/Tests/CrashReportTests.swift -o build/app-tests
build/app-tests
