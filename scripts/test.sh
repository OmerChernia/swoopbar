#!/bin/bash
# Runs the unit tests, as a debug build and optimised like the app: a compiler fault in the optimised build once made 0.2.1 crash.
# The Command Line Tools keep Swift Testing outside the default search path; Xcode does not.
cd "$(dirname "$0")/.." || exit 1
case "$(xcode-select -p)" in *CommandLineTools*) ;; *) swift test "$@" && swift test -c release -Xswiftc -enable-testing "$@"; exit ;; esac
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
L=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
run() { swift test -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays -Xswiftc -F -Xswiftc $F -Xlinker -F -Xlinker $F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker $L "$@"; }
run "$@" && run -c release -Xswiftc -enable-testing "$@"
