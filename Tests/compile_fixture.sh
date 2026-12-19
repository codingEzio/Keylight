#!/bin/sh
set -eu
prefix=${WEBP_PREFIX:-$(brew --prefix webp)}
exec swiftc "$@" "$prefix/lib/libwebp.a" "$prefix/lib/libsharpyuv.a"
