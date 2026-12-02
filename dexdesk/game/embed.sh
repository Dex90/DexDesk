#!/usr/bin/env bash
# DexDesk: inserisce il motore di gioco di Moonlight (open source, GPLv3)
# dentro l'app Android di DexDesk come modulo libreria ":moonlight".
# Uso: dexdesk/game/embed.sh   (dalla radice del repository)
set -euo pipefail
ML_TAG="v12.1"
ROOT="$(pwd)"
AND="$ROOT/flutter/android"
TMP="$(mktemp -d)"
git clone -q --depth 1 --branch "$ML_TAG" --recurse-submodules --shallow-submodules \
  https://github.com/moonlight-stream/moonlight-android "$TMP/ml"
rm -rf "$AND/moonlight"
cp -r "$TMP/ml/app" "$AND/moonlight"
M="$AND/moonlight"
G="$M/build.gradle"

python3 - "$G" "$M" <<'PY'
import re, sys, pathlib
g = pathlib.Path(sys.argv[1]); m = pathlib.Path(sys.argv[2])
s = g.read_text()
s = s.replace("apply plugin: 'com.android.application'", "apply plugin: 'com.android.library'")
# righe valide solo per le app
for pat in [r'\n\s*applicationId "[^"]*"', r'\n\s*applicationIdSuffix "[^"]*"',
            r'\n\s*versionName "[^"]*"', r'\n\s*versionCode = \d+', r'\n\s*maxSdk \d+',
            r'\n\s*ndk\.debugSymbolLevel = \'FULL\'', r'\n\s*minifyEnabled true',
            r"\n\s*proguardFiles getDefaultProguardFile\('proguard-android.txt'\), 'proguard-rules.pro'"]:
    s = re.sub(pat, "", s)
s = re.sub(r"\n    bundle \{.*?\n    \}\n", "\n", s, flags=re.S)
s = s.replace("buildConfig = true", "buildConfig = true\n        resValues = true")
s = s.replace("minSdk 16", "minSdk 22\n        consumerProguardFiles 'proguard-rules.pro'")
s = s.replace('"Moonlight (Debug)"', '"DexDesk Gioco"').replace('"Moonlight (Root Debug)"', '"DexDesk Gioco"')
s = s.replace('"Moonlight (Root)"', '"DexDesk Gioco"').replace('"Moonlight"', '"DexDesk Gioco"')
assert "com.android.library" in s and 'applicationId "' not in s and 'applicationIdSuffix "' not in s and "versionCode" not in s
g.write_text(s)

mf = m / "src/main/AndroidManifest.xml"
x = mf.read_text()
# l'application la decide DexDesk: teniamo solo il contenuto
x = re.sub(r"<application[^>]*>", "<application>", x, count=1, flags=re.S)
# nessuna seconda icona nel launcher
x = re.sub(r"\s*<category android:name=\"android.intent.category.(LAUNCHER|MULTIWINDOW_LAUNCHER|LEANBACK_LAUNCHER)\" />", "", x)
x = x.replace('<category android:name="tv.ouya.intent.category.APP" />', '<category android:name="android.intent.category.DEFAULT" />')
# tema di Moonlight per le sue schermate
for act in [".PcView", ".ShortcutTrampoline", ".AppView", ".preferences.StreamSettings",
            ".preferences.AddComputerManually", ".HelpActivity"]:
    x = x.replace(f'android:name="{act}"', f'android:name="{act}"\n            android:theme="@style/AppTheme"', 1)
x = x.replace('android:authorities="poster.${applicationId}"', 'android:authorities="poster.${applicationId}.gioco"')
assert "<application>" in x and "LAUNCHER" not in x
mf.write_text(x)
# anche i manifest dei flavor root/nonRoot impostano l'etichetta dell'app
for fl in ("nonRoot", "root"):
    fm = m / f"src/{fl}/AndroidManifest.xml"
    if fm.exists():
        y = re.sub(r"\s*android:label=\"@string/app_label[a-z_]*\"", "", fm.read_text())
        assert "app_label" not in y
        fm.write_text(y)

pc = m / "src/main/java/com/limelight/PosterContentProvider.java"
p = pc.read_text()
p = p.replace('"poster." + BuildConfig.APPLICATION_ID', '"poster.com.dex90.dexdesk.gioco"')
assert "BuildConfig.APPLICATION_ID" not in p
pc.write_text(p)

# qualita' di partenza: 1080p 60 fps
pr = m / "src/main/java/com/limelight/preferences/PreferenceConfiguration.java"
pr.write_text(pr.read_text().replace('DEFAULT_RESOLUTION = "1280x720"', 'DEFAULT_RESOLUTION = "1920x1080"'))
px = m / "src/main/res/xml/preferences.xml"
px.write_text(px.read_text().replace('android:defaultValue="1280x720"', 'android:defaultValue="1920x1080"'))
# le icone di DexDesk vincono su quelle di Moonlight
for f in m.glob("src/main/res/mipmap-*/ic_launcher*"):
    f.unlink()
for f in m.glob("src/main/res/values/ic_launcher_background.xml"):
    f.unlink()
PY

# collega il modulo all'app
grep -q "jitpack.io" "$AND/build.gradle" || sed -i "0,/        google()/s//        google()\n        maven { url 'https:\/\/jitpack.io' }/" "$AND/build.gradle"
grep -q "jitpack.io" "$AND/build.gradle"
grep -q "':moonlight'" "$AND/settings.gradle" || echo "include ':moonlight'" >> "$AND/settings.gradle"
python3 - "$AND/app/build.gradle" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1]); s = p.read_text()
if "project(':moonlight')" not in s:
    s = s.replace("dependencies {\n", "dependencies {\n    implementation project(':moonlight')\n", 1)
    s = s.replace("        minSdkVersion 22\n", "        minSdkVersion 22\n        missingDimensionStrategy 'root', 'nonRoot'\n", 1)
    assert "missingDimensionStrategy" in s
p.write_text(s)
PY
echo "Motore Gioco inserito in DexDesk ($ML_TAG)"
