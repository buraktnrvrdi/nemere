#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
mkdir -p "$PWD/build/module-cache"
swiftc -swift-version 5 -module-cache-path "$PWD/build/module-cache" \
  -target "$(uname -m)-apple-macosx14.0" Sources/AgentCatalog.swift Sources/Workflow.swift Sources/ClaudeRunner.swift Sources/CodexRunner.swift Sources/CodexInteractive.swift Sources/ClaudeInteractive.swift \
  Tests/SmokeTests.swift -o "$PWD/build/smoke-tests"
"$PWD/build/smoke-tests" "$@"
