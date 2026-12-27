#!/bin/bash
set -eu
cd "$(dirname "$0")"

mkdir -p .build/cache
swiftc -target arm64-apple-macos14.0 -module-cache-path .build/cache \
    Sources/Models.swift \
    Sources/EventPlanner.swift \
    Tests/ParserAndPlannerTests.swift \
    -o .build/tests

.build/tests
