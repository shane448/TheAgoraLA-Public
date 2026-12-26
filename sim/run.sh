APP=com.theagora.la
OUT=$PWD/out
flow() { # name, yaml body
  printf 'appId: %s\n---\n%s\n' "$APP" "$2" > "/tmp/$1.yaml"
  local start=$SECONDS
  maestro --device "$SIM" test "/tmp/$1.yaml" > "$OUT/$1.log" 2>&1; echo "$1 exit $? in $((SECONDS-start))s" >> "$OUT/results.txt"
}
shot() { xcrun simctl io "$SIM" screenshot "$OUT/$1.png" > /dev/null 2>&1; }
launch() { xcrun simctl terminate "$SIM" $APP 2>/dev/null; xcrun simctl launch "$SIM" $APP "$@" > /dev/null; sleep 5; }
flip() { # taps the switch at the right end of the row with this label
  maestro --device "$SIM" hierarchy 2>/dev/null > /tmp/h.txt
  P=$(python3 - "$1" <<'PY'
import json,re,sys
t=open('/tmp/h.txt').read(); d=json.loads(t[t.index('{'):])
best=None
def walk(n):
    global best
    a=n.get('attributes',{})
    if any(sys.argv[1] in str(a.get(k,'')) for k in ('accessibilityText','text','title','label')):
        x1,y1,x2,y2=map(int,re.findall(r'-?\d+',a['bounds'])); best=(x2-30,(y1+y2)//2) if not best or x2-30>best[0] else best
    for c in n.get('children',[]): walk(c)
walk(d); print('%d,%d'%best if best else '')
PY
)
  echo "switch '$1' at $P" >> "$OUT/results.txt"
  flow "flip-$2" "- tapOn: {point: \"$P\"}"
}
NC='- swipe: {start: "20%, 1%", end: "20%, 85%", duration: 600}
- waitForAnimationToEnd'

# 1. An ordinary launch: up to date (or not yet in the App Store), so no card.
launch; shot 0-ordinary
flow no-card '- assertNotVisible: "A New Version Is Ready"'

# 2. A newer version: the card, and no question about notifications.
launch -AppUpdateTest 99.0; shot 1-card
flow card '- assertVisible: "A New Version Is Ready"
- assertVisible: "Version 99.0 of Agora Pod.*"
- assertNotVisible: ".*Would Like to Send.*"'

# 3. Closing the app sends the quiet notification.
flow close '- pressKey: Home'; sleep 4; shot 2-home
flow quiet "$NC
- assertVisible: '.*A new version of Agora Pod is ready.*'"; shot 3-notification-center
flow leave '- pressKey: Home'

# 4. The setting: off, then on asks the ordinary question even after the quiet one.
launch -AppUpdateTest 99.1
flow settings '- tapOn: "Settings"
- scrollUntilVisible: {element: "Notify Me About New Versions", direction: DOWN}
- assertVisible: "Notify Me About New Versions"'; shot 4-setting
flip "Notify Me About New Versions" off; sleep 1; shot 5-off
flip "Notify Me About New Versions" on; sleep 2; shot 6-question
flow question '- assertVisible: ".*Would Like to Send.*"
- tapOn: "Allow"'; sleep 1; shot 7-allowed

# 5. With permission, the notification shows as a banner.
flow close2 '- pressKey: Home'; sleep 1; shot 8-banner; sleep 1; shot 8b-banner
flow banner "$NC
- assertVisible: '.*A new version of Agora Pod is ready.*'
- tapOn: '.*A new version of Agora Pod is ready.*'"; sleep 5; shot 9-after-tap

# 6. Not Now hides this version, and the next one shows again.
launch -AppUpdateTest 99.1
flow not-now '- tapOn: "Not Now"
- assertNotVisible: "A New Version Is Ready"'; shot 10-not-now
launch -AppUpdateTest 99.1; flow stays-hidden '- assertNotVisible: "A New Version Is Ready"'
launch -AppUpdateTest 99.2; flow next-shows '- assertVisible: "A New Version Is Ready"'
xcrun simctl spawn "$SIM" defaults read $APP 2>/dev/null | grep AppUpdate >> "$OUT/results.txt"
cat "$OUT/results.txt"
