#!/bin/zsh
# Проверяет, что у каждой строки интерфейса есть английский перевод и нет лишних.
set -euo pipefail
cd "${0:A:h}/.."
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/keys" "$TMP/objects"
SOURCES=($PWD/Sources/Potok/**/*.swift)
(cd "$TMP/objects" && xcrun swiftc -swift-version 6 -default-isolation MainActor -sdk "$(xcrun --show-sdk-path)" \
  -target arm64-apple-macos27.0 -module-name Potok -Onone -c -j8 \
  -emit-localized-strings -emit-localized-strings-path "$TMP/keys" $SOURCES)
plutil -convert json -o "$TMP/en.json" Resources/en.lproj/Localizable.strings
python3 -I - "$TMP" $SOURCES <<'P'
import collections, glob, json, re, sys
tmp, sources = sys.argv[1], sys.argv[2:]
russian = re.compile('[А-Яа-яЁё]')
used = {e['key'] for f in glob.glob(tmp + '/keys/*.stringsdata')
        for table in json.load(open(f)).get('tables', {}).values() for e in table}
text = '\n'.join(open(f).read() for f in sources)
# названия вкладок хранятся в перечислениях, компилятор их не выдаёт
used |= {m for line in re.findall(r'^ *case \w+ = ".*$', text, re.M) for m in re.findall(r'= "([^"]+)"', line)}
used = {k for k in used if russian.search(k)}
known = set(json.load(open(tmp + '/en.json')))
for k in sorted(used - known): print('нет перевода:', k)
for k in sorted(known - used): print('лишний перевод:', k)
# литералы, которые компилятор не считает переводимыми: на экране они остались бы русскими
places = collections.Counter((json.load(open(f))['source'].rsplit('/', 1)[-1], e['location']['startingLine'])
          for f in glob.glob(tmp + '/keys/*.stringsdata')
          for table in json.load(open(f)).get('tables', {}).values() for e in table if 'location' in e)
missed = 0
for f in sources:
    name = f.rsplit('/', 1)[-1]
    for number, line in enumerate(open(f), 1):
        code = re.sub(r'(^|\s)//.*', '', line)
        count = len([m for m in re.findall(r'"(?:[^"\\]|\\.)*"', code) if russian.search(m)])
        if count > places[name, number] and not re.match(r' *case \w+ = "', line):
            print(f'не переводится: {name}:{number}: {line.strip()[:150]}'); missed += 1
if used != known or missed: sys.exit(1)
print('переведены все строки:', len(known))
P
