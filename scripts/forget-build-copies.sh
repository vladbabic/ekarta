#!/usr/bin/env bash
# Odjavljuje sve kopije eKarta ekstenzije van /Applications (Debug build, xcarchive, export).
#
# Zašto: xcodebuild svaki napravljeni eKarta.app prijavi sistemu. Kad je registrovano više
# kopija ekstenzije, a jedna se zameni, macOS ubije ekstenziju koja radi, a ctkd ponekad zadrži
# zastarelu vezu ka njoj. Token ostaje u Keychain-u, ali niko ne može da ga koristi: svaki
# program koji pretražuje sertifikate (Chrome, Slack, curl…) čeka ~30 s po zahtevu, pa sajtovi
# ne rade dok se kartica ne izvadi. Pozivaju ga dev.sh, test.sh i build.sh posle build-a.
set -uo pipefail

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

pluginkit -mAvvv -p com.apple.ctk-tokens 2>/dev/null \
  | sed -n 's/^[[:space:]]*Path = \(.*eKartaToken\.appex\)$/\1/p' \
  | while IFS= read -r appex; do
      [[ "$appex" == /Applications/* ]] && continue
      echo "→ Odjavljujem kopiju ekstenzije: $appex"
      pluginkit -r "$appex" 2>/dev/null || true
      "$LSREGISTER" -u "${appex%/Contents/PlugIns/eKartaToken.appex}" 2>/dev/null || true
    done
exit 0
