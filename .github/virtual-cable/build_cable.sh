#!/usr/bin/env bash
# Builds and installs a virtual cable on one of CI's Macs, for bindings/miniaudio/tests/virtual_devices.jai: a device that records what's played into it. It's
# BlackHole by Existential Audio (https://github.com/ExistentialAudio/BlackHole), built from its source, which is under the GPL-3.0. Only
# .github/workflows/miniaudio.yml uses this, when it's started by hand with cable=macos.
#
# The ready-made installer isn't used: its license reserves all rights. What's built here has another name, as BlackHole's README explains and
# its license asks of other builds. It's used for this test and thrown away with the machine, and nothing of it is in this repository.
set -euo pipefail
if [ "${GITHUB_ACTIONS:-}" != true ] || [ "${RUNNER_ENVIRONMENT:-}" != github-hosted ]; then
    echo "This installs a driver. It's only for GitHub's own machines."
    exit 1
fi
if [ -n "${JAI_LIBS_OFFLINE:-}" ]; then echo "JAI_LIBS_OFFLINE is set, and this downloads."; exit 1; fi

commit=e2b22aaaba4e507a097131704bf96dabc004d9cf # v0.7.1
sha256=5d523d51165873ee339bfb670694de61ad2ce84a0c72a6df32dbb283313f26b0
name=jai-libs-cable
bundle=jai.libs.cable2ch

work="$RUNNER_TEMP/cable"
mkdir "$work"
cd "$work"
curl -fsSL --retry 3 --max-time 120 -o source.tar.gz "https://github.com/ExistentialAudio/BlackHole/archive/$commit.tar.gz"
echo "$sha256  source.tar.gz" | shasum -a 256 -c -
tar xzf source.tar.gz
cd "BlackHole-$commit"

# As in its README, "Renaming BlackHole". Without its volume control, which would change the level if macOS gave a new device another volume than 1.
xcodebuild -quiet -project BlackHole.xcodeproj -configuration Release -target BlackHole CONFIGURATION_BUILD_DIR="$work/build" \
    PRODUCT_BUNDLE_IDENTIFIER=$bundle CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
    GCC_PREPROCESSOR_DEFINITIONS='$GCC_PREPROCESSOR_DEFINITIONS kNumber_Of_Channels=2 kEnableVolumeControl=false kPlugIn_BundleID=\"'$bundle'\" kDriver_Name=\"'$name'\"'

driver="/Library/Audio/Plug-Ins/HAL/$name.driver"
sudo mkdir -p /Library/Audio/Plug-Ins/HAL
sudo cp -R "$work/build/BlackHole.driver" "$driver"
sudo chown -R root:wheel "$driver"
codesign -dv "$driver" 2>&1 | grep -E '^(Identifier|Signature|Format)' || true
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod || sudo killall coreaudiod

for _ in $(seq 30); do
    devices=$(system_profiler SPAudioDataType) # first all of it: grep -q stops reading, which pipefail would take for a failure
    if [[ "$devices" == *"$name 2ch"* ]]; then
        echo "\"$name 2ch\" is there"
        exit 0
    fi
    sleep 1
done
echo "the cable didn't appear in 30 s"
exit 1
