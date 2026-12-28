#!/bin/sh
# Builds ./measure next to this script.
cd "$(dirname "$0")" && clang -O2 -Wall -Wextra -o measure measure.c -framework IOKit -framework CoreFoundation
