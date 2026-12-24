#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p build
swiftc -D TESTING -parse-as-library Sources/{Model,Cloud,Profile,Provision,Tunnel}.swift Tests/Checks.swift -o build/checks
build/checks
swiftc -D TESTING -parse-as-library Sources/{Cloud,Profile,Provision,Tunnel,Bootstrap}.swift Tests/Wizard.swift -o build/wizard-checks
build/wizard-checks
swiftc -D TESTING -parse-as-library Sources/{Cloud,Profile,Provision,Tunnel,BrowserLogin}.swift Tests/Login.swift -o build/login-checks
build/login-checks "$@"
swiftc -D TESTING -parse-as-library Sources/{Cloud,Profile,Provision,Tunnel,BrowserLogin}.swift Tests/Transfer.swift -o build/transfer-checks
python3 Tests/transfer.py
