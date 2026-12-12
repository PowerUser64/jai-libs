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
# tests/virtual_devices.jai does nothing unless it finds MINIAUDIO_VIRTUAL. Then it first has to be sure that it talks to the server from here: its
# socket is in the folder that's made here, and one of its sinks is named after a secret that's made here.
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
secret=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
(umask 077; printf %s "$secret" > "$dir/secret")
# Each of these decides by itself where a program looks for a server, so each of them is set.
export XDG_RUNTIME_DIR="$dir/run" PIPEWIRE_RUNTIME_DIR="$dir/run" PULSE_RUNTIME_PATH="$dir/run/pulse" PIPEWIRE_REMOTE="$dir/run/pipewire-0"
export XDG_CONFIG_HOME="$dir/config" XDG_STATE_HOME="$dir/state"
export DBUS_SESSION_BUS_ADDRESS=disabled: DBUS_SYSTEM_BUS_ADDRESS=disabled:
export PULSE_SERVER="unix:$dir/run/pulse/native" PULSE_COOKIE="$dir/state/cookie"
unset PULSE_SINK PULSE_SOURCE PULSE_CONFIG PULSE_CONFIG_PATH PULSE_STATE_PATH PULSE_SCRIPT PIPEWIRE_CONFIG_NAME PIPEWIRE_NODE WIREPLUMBER_CONFIG_DIR JACK_DEFAULT_SERVER
export JACK_NO_START_SERVER=1 PULSE_CLIENTCONFIG="$dir/client.conf"
printf 'autospawn = no\n' > "$dir/client.conf"

if command -v pulseaudio >/dev/null && [ "${MINIAUDIO_SERVER:-}" != pipewire ]; then
    mkdir -p -m 700 "$dir/run/pulse"
    cat > "$dir/pulse.pa" <<END
load-module module-native-protocol-unix socket=$dir/run/pulse/native auth-anonymous=1
load-module module-null-sink sink_name=jai_libs_test format=float32le rate=48000 channels=2 sink_properties=device.description=jai-libs-test
load-module module-null-sink sink_name=jai_libs_other format=s16le rate=44100 channels=2 sink_properties=device.description=jai-libs-other
load-module module-null-sink sink_name=jai_libs_cable format=float32le rate=48000 channels=2 sink_properties=device.description=jai-libs-cable
load-module module-null-sink sink_name=jai_libs_proof sink_properties=device.description=jai-libs-proof-$secret
load-module module-null-source source_name=jai_libs_silence description=jai-libs-silence rate=48000
set-default-sink jai_libs_test
set-default-source jai_libs_silence
END
    pulseaudio -n -F "$dir/pulse.pa" --daemonize=no --use-pid-file=no --exit-idle-time=-1 --disable-shm=yes --log-target=stderr 2> "$dir/server.log" &
    pids+=($!)
elif command -v pipewire >/dev/null; then
    # PIPEWIRE_CONFIG_DIR: that one file is read, not the system's or yours.
    mkdir "$dir/pipewire"
    sed "s/@SECRET@/$secret/" "$here/pipewire.conf" > "$dir/pipewire/pipewire.conf"
    PIPEWIRE_CONFIG_DIR="$dir/pipewire" pipewire 2> "$dir/server.log" &
    pids+=($!)
    for _ in $(seq 100); do [ -S "$dir/run/pipewire-0" ] && break; sleep 0.1; done
    # WirePlumber must never look for another one.
    if [ ! -S "$dir/run/pipewire-0" ]; then echo "PipeWire didn't start:"; tail -n 20 "$dir/server.log"; exit 1; fi
    # It connects streams to devices. The profile "policy" is the one without hardware.
    wireplumber -p policy 2> "$dir/wireplumber.log" &
    pids+=($!)
else
    echo "neither pulseaudio nor pipewire is installed"
    exit 1
fi
ready=0
for _ in $(seq 100); do
    if pactl --server="$PULSE_SERVER" info 2>/dev/null | grep -q 'Default Sink: jai_libs_test'; then ready=1; break; fi
    sleep 0.1
done
if [ $ready = 0 ]; then
    echo "the sound server didn't start:"; tail -n 20 "$dir"/*.log
    exit 1
fi

cat > "$dir/alsa.conf" <<END
# $secret
pcm.!default { type plug slave.pcm "jai_libs_file" }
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
export MINIAUDIO_CABLE=yes
"$@"
