#!/usr/bin/env bash
# Runs a command beside a sound server of its own, with virtual sinks and no hardware. Linux only.
#   tests/virtual/run.sh jacket test        (from bindings/miniaudio)
#
# It starts PulseAudio if that's installed, else PipeWire with WirePlumber and its PulseAudio service. Either gets a folder of its own for
# its sockets and settings, no D-Bus, and no part that looks for sound cards or Bluetooth. So it never touches the sound server you may
# have running, and nothing can be heard. What is played into a virtual sink comes back from its monitor source. The default source
# gives silence.
#
# ALSA gets a configuration of its own as well, where the default device writes what's played into a file and reads what's recorded from
# another.
#
# tests/virtual_devices.jai does nothing unless it finds MINIAUDIO_VIRTUAL, which is set here alone.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
dir=$(mktemp -d "${TMPDIR:-/tmp}/ma.XXXXXX")
pids=()
finish() {
    # Only what was started here.
    for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
    for pid in "${pids[@]}"; do wait "$pid" 2>/dev/null || true; done
    case "$dir" in */ma.??????) rm -r -- "$dir" ;; esac
}
trap finish EXIT

mkdir -m 700 "$dir/run" "$dir/config" "$dir/state"
export XDG_RUNTIME_DIR="$dir/run" XDG_CONFIG_HOME="$dir/config" XDG_STATE_HOME="$dir/state"
export DBUS_SESSION_BUS_ADDRESS=disabled: DBUS_SYSTEM_BUS_ADDRESS=disabled:
export PULSE_SERVER="unix:$dir/run/pulse/native" PULSE_COOKIE="$dir/state/cookie"
unset PIPEWIRE_REMOTE PULSE_SINK PULSE_SOURCE JACK_DEFAULT_SERVER 2>/dev/null || true

if command -v pulseaudio >/dev/null && [ "${MINIAUDIO_SERVER:-}" != pipewire ]; then
    mkdir -p "$dir/run/pulse"
    cat > "$dir/pulse.pa" <<END
load-module module-native-protocol-unix socket=$dir/run/pulse/native auth-anonymous=1
load-module module-null-sink sink_name=jai_libs_test format=float32le rate=48000 channels=2 sink_properties=device.description=jai-libs-test
load-module module-null-sink sink_name=jai_libs_other format=s16le rate=44100 channels=2 sink_properties=device.description=jai-libs-other
load-module module-null-sink sink_name=jai_libs_cable format=float32le rate=48000 channels=2 sink_properties=device.description=jai-libs-cable
load-module module-null-source source_name=jai_libs_silence description=jai-libs-silence rate=48000
set-default-sink jai_libs_test
set-default-source jai_libs_silence
END
    pulseaudio -n -F "$dir/pulse.pa" --daemonize=no --use-pid-file=no --exit-idle-time=-1 --disable-shm=yes --log-target=stderr 2> "$dir/server.log" &
    pids+=($!)
elif command -v pipewire >/dev/null; then
    # PIPEWIRE_CONFIG_DIR: that one file is read, not the system's or yours.
    mkdir "$dir/pipewire"
    cp "$here/pipewire.conf" "$dir/pipewire/"
    PIPEWIRE_CONFIG_DIR="$dir/pipewire" pipewire 2> "$dir/server.log" &
    pids+=($!)
    for _ in $(seq 100); do [ -S "$dir/run/pipewire-0" ] && break; sleep 0.1; done
    # It connects streams to devices. The profile "policy" is the one without hardware.
    wireplumber -p policy 2> "$dir/wireplumber.log" &
    pids+=($!)
else
    echo "neither pulseaudio nor pipewire is installed"
    exit 1
fi
ready=0
for _ in $(seq 100); do
    if pactl info 2>/dev/null | grep -q 'Default Sink: jai_libs_test'; then ready=1; break; fi
    sleep 0.1
done
if [ $ready = 0 ]; then
    echo "the sound server didn't start:"; pactl info || true; tail -n 20 "$dir"/*.log
    exit 1
fi

cat > "$dir/alsa.conf" <<END
pcm.!default { type plug slave.pcm "jai_libs_file" }
ctl.!default { type hw card 0 }
pcm.jai_libs_file {
    type file
    slave.pcm { type null }
    file "$dir/played.raw"
    infile "$dir/to_record.raw"
    format "raw"
}
END
export ALSA_CONFIG_PATH="$dir/alsa.conf"
export MINIAUDIO_VIRTUAL="$dir"
export MINIAUDIO_CABLE_SINK="jai-libs-cable" MINIAUDIO_CABLE_SOURCE="Monitor of jai-libs-cable"
"$@"
