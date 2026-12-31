#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -B scripts/acceptance/desktop_policy.py "$@"
source scripts/build-paths.sh

# Swift's async-main executor can exit 0 when AppKit stops the main run loop,
# before Swift Testing finishes (swiftlang/swift#91716). Keep the original
# build, bundle and Testing entry point; only replace that process entry point.
configuration=debug
scratch="$build_root/native"
if [ "${NEARPANE_FOUNDATION_ONLY:-0}" = 1 ]; then scratch="$build_root/native-foundation"; fi
sdk=""
host_flags=(-swift-version 6 -parse-as-library)
list_or_help=0
configure_host() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -c|--configuration) configuration="$2"; shift ;;
      --configuration=*) configuration="${1#*=}" ;;
      --scratch-path|--build-path) scratch="$2"; shift ;;
      --scratch-path=*|--build-path=*) scratch="${1#*=}" ;;
      --sdk) sdk="$2"; host_flags+=(-sdk "$2"); shift ;;
      --sdk=*) sdk="${1#*=}"; host_flags+=(-sdk "$sdk") ;;
      --triple) host_flags+=(-target "$2"); shift ;;
      --triple=*) host_flags+=(-target "${1#*=}") ;;
      -Xswiftc) host_flags+=("$2"); shift ;;
      -Xcc|-Xlinker) host_flags+=("$1" "$2"); shift ;;
      --list-tests|-l|--help|-h|--version) list_or_help=1 ;;
      --) break ;;
    esac
    shift
  done
}
configure_host "$@"
if [ "$list_or_help" = 1 ]; then
  exec bash scripts/test.sh "$@"
fi

# SwiftPM's list subcommand accepts build options but not test-run options.
# Keep their values together so a compiler flag is never mistaken for a filter.
build_arguments=(--list-tests)
collect_build_arguments() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --parallel|--no-parallel) shift ;;
      --filter|--skip|--num-workers|--experimental-maximum-parallelization-width|--xunit-output|--test-output|--specifier|--maximum-repetitions|--repeat-until)
        if [ "$#" -lt 2 ]; then echo "Missing value for $1" >&2; exit 64; fi
        shift 2 ;;
      --filter=*|--skip=*|--num-workers=*|--experimental-maximum-parallelization-width=*|--xunit-output=*|--test-output=*|--specifier=*|--maximum-repetitions=*|--repeat-until=*)
        shift ;;
      -Xswiftc|-Xcc|-Xcxx|-Xlinker)
        if [ "$#" -lt 2 ]; then echo "Missing value for $1" >&2; exit 64; fi
        build_arguments+=("$1" "$2"); shift 2 ;;
      --) break ;;
      *) build_arguments+=("$1"); shift ;;
    esac
  done
}
collect_build_arguments "$@"
# Listing compiles the original bundle without running AppKit test bodies.
# Build errors remain visible and stop this script; the host gets the original
# unmodified arguments below, including every filter and parallelism option.
bash scripts/test.sh "${build_arguments[@]}" >/dev/null
binary_dir="$(cd "$scratch/$configuration" && pwd -P)"
bundle="$binary_dir/NearpanePackageTests.xctest/Contents/MacOS/NearpanePackageTests"
if [ ! -f "$bundle" ]; then
  echo "Missing SwiftPM test bundle: $bundle" >&2
  exit 1
fi

developer_dir="$(xcode-select -p)"
testing_frameworks="$developer_dir/Library/Developer/Frameworks"
testing_libraries="$developer_dir/Library/Developer/usr/lib"
if [ ! -d "$testing_frameworks/Testing.framework" ]; then
  # Full Xcode keeps the SDK's testing frameworks beside its SDKs. Do not
  # force a different SDK from the one used by test.sh or the caller.
  if [ -z "$sdk" ]; then sdk="$(xcrun --show-sdk-path)"; fi
  sdk_developer_dir="$(dirname "$(dirname "$sdk")")"
  testing_frameworks="$sdk_developer_dir/Library/Frameworks"
  testing_libraries="$sdk_developer_dir/usr/lib"
fi
if [ -d "$testing_frameworks/Testing.framework" ]; then
  host_flags+=(-F "$testing_frameworks" -framework Testing
    -Xlinker -rpath -Xlinker "$testing_frameworks")
fi
if [ -d "$testing_libraries" ]; then
  # CLT's Testing framework also loads its interop support from this directory.
  host_flags+=(-L "$testing_libraries" -Xlinker -rpath -Xlinker "$testing_libraries")
fi
host="$binary_dir/nearpane-native-test-host"
xcrun swiftc "${host_flags[@]}" scripts/native-test-host.swift -o "$host"

# SwiftPM likewise forwards its original arguments to this Testing entry point.
# Keep all filters and --no-parallel intact; Testing owns reporting and exit code.
export NEARPANE_NATIVE_TEST_BUNDLE="$bundle"
if [ "${GITHUB_ACTIONS:-}" = true ]; then
  # Keep the original exit status. A signal on CI also reports this process's
  # faulting stack to the job's existing test log without uploading raw reports.
  exec python3 -B scripts/native-test-crash.py "$host" "$@"
fi
exec "$host" "$@"
