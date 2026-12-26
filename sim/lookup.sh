for id in org.theagorala.events com.theagora.la org.agorala.chip org.theagorala.forge; do
  echo "== $id"
  curl -s -m 20 "https://itunes.apple.com/lookup?bundleId=$id" | python3 -c "
import json,sys
d=json.load(sys.stdin); print('count',d['resultCount'])
for r in d['results']: print({k:r.get(k) for k in ('trackId','version','minimumOsVersion','currentVersionReleaseDate','trackName','kind')})"
done
