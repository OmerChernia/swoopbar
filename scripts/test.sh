#!/bin/bash
# Runs the unit tests. The Command Line Tools keep Swift Testing outside the default search path; Xcode does not.
cd "$(dirname "$0")/.." || exit 1
case "$(xcode-select -p)" in *CommandLineTools*) ;; *) exec swift test "$@" ;; esac
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
L=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
exec swift test -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays -Xswiftc -F -Xswiftc $F -Xlinker -F -Xlinker $F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker $L "$@"
