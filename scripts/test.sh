#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project"

mkdir -p .build/checks .build/modules
xcrun swiftc -O -module-cache-path .build/modules \
  Sources/LenexArchive.swift Sources/LenexDocument.swift Sources/Report.swift Tests/CoreChecks.swift -o .build/checks/core
if [[ $# -ge 1 ]]; then
  .build/checks/core Sources/Demo.lef "$1" .build/checks/real-round-trip.lxf
  unzip -tq .build/checks/real-round-trip.lxf
else
  .build/checks/core Sources/Demo.lef
fi

if [[ "${SWIMENTRY_CORE_ONLY:-}" == 1 ]]; then exit 0; fi
testDir="$(mktemp -d /tmp/swimentry-ui.XXXXXX)"
cp Tests/ui-test.js "$testDir/"
cp Sources/Demo.lef "$testDir/invitation.lef"
(
  cd "$testDir"
  zip -q invitation.alias.lxf invitation.lef
)
if [[ "${SWIMENTRY_PREPARE_UI:-}" == 1 ]]; then
  SWIMENTRY_UI_WORKSPACE="$testDir" scripts/build.sh ui-test
  ditto -x -k .build/ui-test/SwimEntry-UI.zip "$testDir"
  printf 'Open with Finder: %s\nResults: %s\n' "$testDir/SwimEntry.app" "$testDir/result.txt"
  exit 0
fi

trap 'rm -rf "$testDir"' EXIT
scripts/build.sh ui-test
ditto -x -k .build/ui-test/SwimEntry-UI.zip "$testDir"
python3 - "$testDir/SwimEntry.app" "$testDir" <<'PY'
from pathlib import Path
import subprocess
import sys
import xml.etree.ElementTree as ET
import zipfile

app = sys.argv[1]
folder = Path(sys.argv[2])
for _ in range(2):
    outcome = subprocess.run(["open", "-n", "-W", "-a", app, "--args", "--ui-test", str(folder)], timeout=85)
    report = folder / "result.txt"
    outcome.check_returncode()
    result = report.read_text()
    print(result, flush=True)
    report.unlink()
    assert result.startswith("PASS")

with zipfile.ZipFile(folder / "reply.lxf") as archive:
    assert archive.testzip() is None
    root = ET.fromstring(archive.read("entry.lef"))
xml = ET.parse(folder / "reply.lef").getroot()
for version in (root, xml):
    swimmer = version.find(".//ATHLETE[@lastname='Воронова']")
    assert swimmer is not None
    entry = swimmer.find(".//ENTRY")
    assert entry.attrib["eventid"] == "101" and entry.attrib["entrytime"] == "00:00:31.75"
    assert version.find(".//RELAY/ENTRIES/ENTRY").attrib["entrytime"] == "00:02:06.51"
csv = (folder / "reply.csv").read_text(encoding="utf-8-sig")
assert "Воронова" in csv and '"00:31:75"' in csv and '"02:06:51"' in csv
for filename in ("reply.pdf", "reply.print.pdf"):
    assert (folder / filename).read_bytes().startswith(b"%PDF-")
print("PASS: files verified independently after UI export")
PY
