#!/bin/zsh
# Runs the automatic tests. The Command Line Tools keep the Testing framework outside the usual search path.
# Levels are pretend ones in there: display, speakers and trackpad are left alone.
set -e
cd "${0:A:h}/.."
developer=$(xcode-select -p)
frameworks=$developer/Library/Developer/Frameworks
flags=()
[[ -d $frameworks/Testing.framework ]] && flags=(-Xswiftc -F$frameworks -Xlinker -F$frameworks
    -Xlinker -rpath -Xlinker $frameworks -Xlinker -rpath -Xlinker $developer/Library/Developer/usr/lib)
swift test $flags "$@"
