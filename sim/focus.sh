# Two things the first walk-through left open: where the quiet notification goes, and what tapping it does.
APP=${APP:-com.theagora.la}; NAME=${NAME:-Agora Pod}; OUT=$PWD/out; export MAESTRO_CLI_NO_ANALYTICS=1 MAESTRO_DRIVER_STARTUP_TIMEOUT=300000
version() { xcrun simctl spawn "$SIM" defaults write -g AppUpdateTest "$1"; }   # read by every launch, however the app is opened
flow() { printf 'appId: %s\n---\n%s\n' "$APP" "$2" > "/tmp/$1.yaml"; local t=$SECONDS; (cd "$OUT/.." && perl -e 'alarm 900; exec @ARGV' maestro --device "$SIM" test "/tmp/$1.yaml") > "$OUT/$1.log" 2>&1; echo "$1 exit $? in $((SECONDS-t))s" | tee -a "$OUT/results.txt"; }
version 99.0
flow quiet "- launchApp
- extendedWaitUntil: {visible: '.*ew [Vv]ersion.*', timeout: 60000}
- takeScreenshot: out/1-app
- pressKey: Home
- swipe: {start: '20%, 1%', end: '20%, 85%', duration: 600}
- takeScreenshot: out/2-center
- swipe: {start: '50%, 88%', end: '50%, 30%', duration: 500}
- takeScreenshot: out/3-center-scrolled
- extendedWaitUntil: {visible: '.*A new version of $NAME is ready.*', timeout: 15000}
- swipe: {from: {text: '.*A new version of $NAME is ready.*'}, direction: RIGHT, duration: 400}
- takeScreenshot: out/4-swiped
- tapOn: {text: 'Open', optional: true}
- takeScreenshot: out/5-opened
- extendedWaitUntil: {visible: '.*Podcasts that ask.*', timeout: 25000}
- takeScreenshot: out/6-in-the-app"
xcrun simctl spawn "$SIM" launchctl list | grep "$APP" | tee "$OUT/running.txt"; xcrun simctl io "$SIM" screenshot "$OUT/9-end.png"
sleep 5; for f in $(find ~/Library/Logs/DiagnosticReports -name '*.ips' -mmin -15 2>/dev/null); do cp "$f" "$OUT/"; done
xcrun simctl spawn "$SIM" log show --last 16m --style compact --predicate 'process == "TheAgoraLA" AND category != "BackgroundTask" AND (eventMessage CONTAINS "main thread" OR eventMessage CONTAINS "itms" OR eventMessage CONTAINS "Failed to open" OR eventMessage CONTAINS "exception" OR eventMessage CONTAINS "openURL" OR eventMessage CONTAINS "didReceiveNotificationResponse")' 2>/dev/null | cut -c1-300 | tail -30 > "$OUT/log.txt"
find ~/.maestro/tests -name '*.png' -exec cp {} "$OUT/" \;
ls "$OUT"; cat "$OUT/log.txt"; true
