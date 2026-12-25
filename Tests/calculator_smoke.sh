#!/bin/sh
set -eu
work=$(mktemp -d "${TMPDIR:-/tmp}/keylight-calc.XXXXXX")
trap 'rm -rf "$work"' EXIT
swiftc -module-cache-path "$work/module-cache" Sources/Config.swift Sources/Requests.swift Sources/AppClassification.swift Sources/AppScanner.swift Sources/Calculator.swift Tests/CalculatorSmoke.swift -o "$work/check"
"$work/check"
