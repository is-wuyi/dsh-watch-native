#!/usr/bin/env bash
set -euo pipefail
xcrun simctl list runtimes available
mkdir "$RUNNER_TEMP/sample"
cp -R WatchApp Shared iOSApp project.yml "$RUNNER_TEMP/sample/"
cp preview/WatchSample.swift "$RUNNER_TEMP/sample/WatchApp/Sources/DSHWatchApp.swift"
cd "$RUNNER_TEMP/sample"
# A standalone preview avoids waiting on a paired phone or real services.
ruby -ryaml -e 'spec = YAML.load_file("project.yml"); info = spec["targets"]["DSHWatchWatch"]["info"]["properties"]; info.delete("WKCompanionAppBundleIdentifier"); info["WKWatchOnly"] = true; File.write("project.yml", spec.to_yaml)'
xcodegen generate --spec project.yml
xcodebuild -quiet -project DSHWatch.xcodeproj -scheme DSHWatchWatch -configuration Debug -sdk watchsimulator -destination "generic/platform=watchOS Simulator" -derivedDataPath "$RUNNER_TEMP/sample-build" SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG WATCH_LAYOUT_SAMPLE" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
