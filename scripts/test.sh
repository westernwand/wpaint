#!/bin/sh
# Runs `swift test`, passing any arguments through.
#   scripts/test.sh --package-path Packages/PaintCore
#
# With the Command Line Tools (Swift 6.4.2), plain `swift test` intermittently
# fails with "plugin for module 'TestingMacros' not found", although the plugin
# is installed. Naming its folder explicitly avoids that. Xcode doesn't need it.
set -eu

developer_dir="${DEVELOPER_DIR:-$(xcode-select -p)}"
plugins="$developer_dir/usr/lib/swift/host/plugins/testing"

case "$developer_dir" in
  */CommandLineTools|*/CommandLineTools/)
    if [ -d "$plugins" ]; then
      set -- -Xswiftc -plugin-path -Xswiftc "$plugins" "$@"
    fi
    ;;
esac

# If something in a test ends the whole process, `swift test` can still report success.
# So this also fails when the summary at the end is missing.
{ swift test "$@" 2>&1 || echo "swift test failed"; } | awk '
  $0 == "swift test failed" { failed = 1; next }
  { print; fflush() }
  /Test run with .* passed/ { passed = 1 }
  END {
    if (!failed && !passed) print "error: the tests stopped before the end"
    exit failed || !passed
  }'
