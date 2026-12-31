#!/bin/bash
# Keeps a picture of every screen, light and dark, in app/screens. Needs a booted simulator and a debug build in app/build.
set -eu
cd "$(dirname "$0")"
screens="today menuHalf menu camera barcode label search describe exercise weight meal day streaks milestones progress you
  provider dailyGoal weightGoal personalDetails reminders export"
mkdir -p screens
xcrun simctl install booted build/Build/Products/Debug-iphonesimulator/Tare.app

for look in "" Dark; do
  printf today > /tmp/tareScreen
  xcrun simctl launch --terminate-running-process booted dev.transbay.tare -sample -waiting -follow ${look:+-dark} > /dev/null
  sleep 10
  for screen in $screens; do
    printf %s "$screen" > /tmp/tareScreen
    sleep 2.5
    xcrun simctl io booted screenshot "screens/$screen$look.png" 2> /dev/null
  done
done
