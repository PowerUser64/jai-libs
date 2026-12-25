# Testing in a DAW

What to try in a real host, and what's known from one. [An issue](https://github.com/PowerUser64/jai-libs/issues) with the host, its version, the platform and what happened helps. For an overview, see [README.md](README.md).

**What's known from a DAW so far**: in Bitwig Studio on Linux, on a Wayland desktop where editors run through X11, all eleven example and test plugins load. Every editor that was opened came up too small for the screen, which is why there's now a choice of scale: see [Display scale](EDITORS.md#display-scale). A modulator on the gain plugin's Gain changes the sound, and the knob doesn't move with it. Formats, automation, saved projects and the other plugins' sound haven't been checked there. Nothing is known from other DAWs.

To try one:

1. Build it: `jaic examples/gain/build.jai -import_dir ..` from this folder, on the platform you'll test.
2. Copy `examples/gain/Gain.clap` (a folder on macOS) to the CLAP folder: `~/.clap` on Linux, `~/Library/Audio/Plug-Ins/CLAP` on macOS, `C:\Program Files\Common Files\CLAP` on Windows.
3. In a CLAP host (Bitwig Studio, REAPER, FL Studio 2024 or later, Studio One 6.5 or later), rescan plugins and add "Jai Gain" from "jai-libs" to an audio track.
4. Check: the level drops by 6 dB at Gain -6.02; automating Gain moves the level smoothly and at the right place; saving and reopening the project restores the value; the host's plugin scanner reports no errors.

For VST3:

1. Build as above; it writes `examples/gain/Gain.vst3`, a folder on every platform.
2. Copy the whole `Gain.vst3` folder to the VST3 folder: `~/.vst3` on Linux, `~/Library/Audio/Plug-Ins/VST3` on macOS, `C:\Program Files\Common Files\VST3` on Windows.
3. Open it in a host and rescan:
   - **REAPER** (all three platforms): Options > Preferences > Plug-ins > VST, "Re-scan", then add "Jai Gain" from the FX browser's VST3 list.
   - **Bitwig Studio** (all three): Settings > Locations, check the VST3 folder is listed, rescan, then find "Jai Gain" under jai-libs in the browser.
   - **Ableton Live** (macOS, Windows): Preferences > Plug-Ins, turn on "Use VST3 Plug-In System Folders", "Rescan", then Plug-Ins > jai-libs > Jai Gain.
   - **Cubase or Nuendo** (macOS, Windows): Studio > VST Plug-in Manager shows "Jai Gain" under Fx; if it's in the blocklist, the reason is shown there. Cubase is Steinberg's own and the strictest about VST3.
4. Check the same as for CLAP, plus: the plugin is listed under the Tools or Fx category, its one parameter shows as "Gain" in dB, and a project saved with it in one host opens with the same value in the same host.

Report what host, version and platform you used, and what happened.

**Audio Units, on macOS, in Logic Pro, GarageBand or REAPER.** Not done by us either:

1. Build as above on a Mac; you get `Gain.component` beside `Gain.clap`.
2. Copy it: `cp -R examples/gain/Gain.component ~/Library/Audio/Plug-Ins/Components/`, then `killall -9 AudioComponentRegistrar` so the system notices it.
3. Check the system sees it: `auval -v aufx zamn Jail` should end with AU VALIDATION SUCCEEDED. For the probe, an instrument, `auval -v aumu qmys Jail`.
4. Logic Pro: open Plug-in Manager (Logic Pro > Settings > Plug-in Manager), find "jai-libs: Jai Gain", and if it isn't marked as passed, select it and click "Reset & Rescan Selection". On an audio track, add it from Audio Units > jai-libs. GarageBand: add it from the track's Plug-ins area, under Audio Units. REAPER: Options > Preferences > Plug-ins > AU, then pick it from the FX browser's AU list.
5. Check, as for the other formats: Gain at -6.02 halves the level; automation moves it at the right place (Audio Units get sample offsets, so it should be exact); saving and reopening the project restores the value; for the probe on a software instrument track, notes from the keyboard or a region reach it (its output 1 shows the key).

Report the host, its version, macOS version, Mac (Intel or Apple silicon) and what happened.

## Sidechain, MIDI controllers, latency and resizing in a DAW

Not done by us. In a clone of jai-libs, as packages don't have `tests/`, build `tests/features/build.jai` and `tests/features/resizing/build.jai` as above and install `Features` and `Resizing`.

1. **Sidechain** (REAPER, Bitwig, Cubase for VST3; REAPER, Bitwig for CLAP; Logic Pro and REAPER for Audio Units, where Logic's Side Chain menu is at the top right of the plugin's window): route a track to the plugin's "Sidechain" input. Output 2 (right) shows that signal instead of a steady -1 (keep the monitors off, it's full scale: watch a meter).
2. **Pitch bend and mod wheel in VST3:** the plugin sends MIDI back unchanged: put it before an instrument or a MIDI monitor, move the wheels, and see them come out. Check the host's parameter list doesn't show "MIDI 0" and so on.
3. **Latency:** change Lookahead while playing. The host should restart the plugin and show the new latency, and compensate. In VST3 with the editor closed it may wait for the next call on the main thread.
4. **Transport:** set Show to 1, and watch the Beats and Tempo values in the host's generic view (VST3, and Audio Units in Logic: View > Controls) while playing, stopping and looping.
5. **Resizing** (Audio Units in Logic Pro and REAPER too): drag `Resizing`'s window edge, from 200 x 100 to 600 x 400: the knob stays centred, and the size lasts through closing and opening the editor.

Report the host, version and platform, and what happened.

## Factory presets in a DAW

The test host and validators prove the calls. Only a host can show what it does with them. In a clone of jai-libs, build `tests/features/presets` (`jaic tests/features/presets/build.jai -import_dir ..`), which has four: Init, Half, Bright Band and Quiet; Half is Gain -6.02 dB and Mode Hard.

1. **The selector, anywhere.** Open the plugin's editor. Press `>`: the name goes to Half and the Gain and Mode knobs move; with a tone playing, it's 6 dB quieter at once with no click from a half-applied preset. Move Gain: the name says Custom. Press the name and pick Quiet from the list.
2. **Undo and automation.** In a host with automation write on, press `>`. It's expected to record each changed parameter as a touch, as a knob's would be. Say if the host's undo list is flooded.
3. **CLAP, a host with a preset browser (Bitwig Studio's is the one to try first).** The four presets are listed under the plugin as factory content, with no files. Loading one from the browser moves the editor's knobs and name, and the host's own parameter display. Pick one in the editor: does the browser follow?
4. **CLAP, while dragging.** Hold a knob, and load a preset from the browser with a shortcut or a second pointer if the host can: the knob stops following the mouse, and no gesture stays open.
5. **Audio Units, Logic Pro and GarageBand.** The presets are under Factory in the header's menu. Pick one: the knobs move, and the name in the menu is right. Save the project with Half loaded, then reopen it: the sound's the same, and the menu's name is Half. Logic's plugin header has its own compare and copy: say if those misbehave.
6. **LV2, Ardour or Carla.** The four are in the plugin's preset menu, and picking one moves the editor's knobs.
7. **450 parameters.** `tests/features/presets/many`: pick Ramp and see whether the host stalls. Each is a gesture from the editor.

Nothing here has been tried in a DAW.

## The keyboard, typed values and tooltips in a DAW

With the synth's editor open (its Cutoff knob is drawn from art), in each format and host you try. What's expected is in [EDITORS.md](EDITORS.md#the-keyboard); write down what each host does.

1. **The host keeps its keys.** Click the editor's background, then press Space: the transport starts and stops as with the editor closed. The same for the host's other shortcuts (undo, save).
2. **Typing a value.** Ctrl-click (Command-click on macOS) Gain, type `-20` and press Enter: Gain reads -20.00 dB, and the host's automation lane or generic view agrees, as one undo step. Then press Space: the transport, not the editor, has it again. Double-click Cutoff's value, type `60`, press Enter.
3. **While typing, the keys are the editor's.** In the box, Space, letters and Backspace edit the text and don't reach the host; Escape closes it. In a VST3 host, does it let the editor have them? Say which hosts don't.
4. **Tab.** In a host that gives plugins keys (most VST3 hosts on Windows and macOS), press Tab with the editor focused: a ring goes round Gain; the arrows move it; Tab moves on.
5. **Copy and paste** between the value box and another program's text field, both ways. On Linux, the copied text is gone once the editor closes (X11 without a clipboard manager).
6. **Input methods** (Linux with IBus or Fcitx, Windows with an IME): type a value with one on. Composing happens in the input method's own window.
7. **Tooltips:** rest the pointer on a knob: its name and value show after about half a second, and go on a press.

## The lowpass's logarithmic cutoff in a DAW

Not done by us either. examples/faust_lowpass's Cutoff is `scale=log` over 20 to 20000 Hz. Build it with `jaic examples/faust_lowpass/build.jai -import_dir ..`, install `Lowpass.vst3` and `Lowpass.clap` as above, and put "Jai Faust Lowpass" on a track with a bright sound (noise, or a mix):

1. **VST3** (REAPER, Bitwig, Live, Cubase): open the host's generic controls for it (REAPER: the FX window's "UI" button; Live: the device's generic view; Cubase: "Switch to generic editor"). With the Cutoff slider at its middle it should read about 632.5 Hz, a quarter of the way about 112 Hz and three quarters about 3557 Hz, each quarter a factor of about 5.6 (linear would be 5015, 10010 and 15005 Hz). Turn the plugin's own knob half way: about 632.5 Hz too.
2. Draw an automation lane for Cutoff from bottom to top in a straight line: the sound should brighten at an even rate through the octaves, and the lane's middle should be about 632.5 Hz.
3. **CLAP** (Bitwig, REAPER): the plugin's own knob is logarithmic as in VST3, but the host's generic slider and automation lane are linear in Hz (about 10010 Hz at the middle), since CLAP can't describe a curve. A project saved in any format keeps the same Hz.
4. **AU** (Logic, on a Mac): the generic view's Cutoff slider should be logarithmic.

The reverb's Low crossover (50 to 1000 Hz) and HF damping (1500 to 23520 Hz) are logarithmic the same way: about 224 Hz and 5940 Hz at their middles.

## The reverb in a DAW

Not done by us either. Build it with `jaic examples/faust_reverb/build.jai -import_dir ..`, install `Reverb.clap`, `Reverb.vst3` or `Reverb.component` as above, put "Jai Faust Reverb" on a track with a dry, percussive sound (a snare or hand claps), and check:

1. At Mix 0 the sound is unchanged (null it against a copy of the track with one polarity flipped: silence); at 100 there's no dry sound left.
2. Pre-delay: the reverberation starts later as it goes from 20 to 100 ms; the dry sound doesn't move, and the host reports no latency (no plugin delay compensation is applied).
3. Mid decay at 1 s and then 8 s: the tail after a hit lasts about that long to fall away; Low decay above Mid decay leaves a boomy tail, and HF damping at 1500 Hz a dark one.
4. Stop sending audio (end the clip, or bypass the source) with a long decay: the tail rings out rather than being cut. Hosts that stop processing silent plugins (Cubase and Nuendo for VST3, Logic for AU, Bitwig) should keep it running for its reported 12.1 s.
5. Bouncing or rendering past the end of the clip keeps the tail (REAPER: "Tail" in the render dialog; Logic: "Include Audio Tail").
6. The editor shows six knobs, in two rows, with the names and units above; automation of Mix moves at the right place; saving and reopening the project restores all six.

Report what host, version and platform you used, and what happened.

## LV2 in a DAW

Not done by us: we haven't loaded these plugins in any DAW. LV2 is mostly a Linux format, but Ardour, Carla and REAPER load it on macOS and Windows too. To try one:

1. Build it: `jaic examples/gain/build.jai -import_dir ..` from this folder, on the platform you'll test. You get `examples/gain/Gain.lv2/`, a folder on every platform.
2. Copy the whole folder to an LV2 folder: `~/.lv2` on Linux, `~/Library/Audio/Plug-Ins/LV2` on macOS, `%APPDATA%\LV2` (or `C:\Program Files\Common Files\LV2`) on Windows. Check what the system sees, where lilv's tools are installed (`lilv-utils` on Debian and Ubuntu, `lilv` in Homebrew): `lv2ls | grep jai-libs` lists `urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain`, and `lv2info` on that URI shows its ports and its editor.
3. Open it in a host and rescan:
   - **Ardour** (Linux, macOS, Windows): Window > Plugin Manager, "Rescan" if it isn't listed; then on an audio track's mixer strip, New Plugin > Plugin Selector, search "Jai Gain", type LV2. Double-click it for the editor; Edit with generic controls is in its context menu.
   - **Carla** (Linux, macOS, Windows): Add Plugin, refresh with LV2 ticked, pick "Jai Gain"; "Show custom GUI" opens the editor, the plugin's own window shows the generic controls.
   - **REAPER** (Linux, macOS, Windows): Options > Preferences > Plug-ins > LV2, check the folder is on the LV2 path, "Re-scan", then add "LV2: Jai Gain (jai-libs)" from the FX browser.
   - **jalv** (Linux), the quickest: `jalv.gtk3 urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain` with JACK running, or the console `jalv -c gain_db=-6.0206 <URI>`.
4. Check: Gain at -6.02 halves the level; automating it changes the level at block starts (LV2 control ports have no sample offsets); saving and reopening the session restores the value; the editor's knob and the host's own control for Gain move together, both ways; closing and reopening the editor shows the current value; for the probe (`tests/probe`, `urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.probe`), an instrument, notes from a MIDI track reach it (its output 1 shows the key); for the delay (`tests/latency`), the host shows 48 samples of latency at 48 kHz and compensates for it.

Report the host, its version, platform and what happened, and whether the editor opened embedded.

## Editors, in each format

Not done by us: we haven't opened these editors in any DAW. For each format, with the plugin installed as above:

1. **Open** the plugin's editor (CLAP and VST3 in Bitwig Studio or REAPER; AU in Logic Pro, GarageBand or REAPER on macOS). The gain example shows one knob, "Gain", under a header reading "Jai Gain" and "jai-libs"; the synth shows its own layout, titled "JAI SYNTH".
2. **Drag** the Gain knob up and down: the value under it changes, the sound follows, and the host's own control for Gain (its generic view, or the automation lane) moves with it. Double-click it: it goes back to 0.00 dB. Turn the mouse wheel over it: 1.68 dB a notch.
3. **Automate**: record a drag as automation (the host should show one gesture per drag), then play it back with the editor open: the knob should follow the automation.
4. **Resize**: drag the window's edge, if the host lets you (not on macOS, and not in LV2). The contents scale and keep their shape. Then right-click the editor's background and choose a size, and Automatic again.
5. **Close and reopen** the editor a few times, and with audio playing: it should come back showing the current values.
6. **HiDPI**: on a Retina Mac, or with display scaling at 200% on Windows or Linux, the editor should be sharp and the same size relative to the host's own controls. See [Display scale](EDITORS.md#display-scale) for where the scale comes from, and [Editor scale, in each host](#editor-scale-in-each-host) for the steps.

## Editor scale, in each host

Not done by us in any DAW. The gain example's editor is 120 x 152 at 100%: expect 150 x 190 at 125%, 180 x 228 at 150%, 240 x 304 at 200%, as the host shows it. For each, check the size, that the knob follows a drag under the pointer, and that changing the scale with the editor open resizes it (or closing and reopening does).

**Linux** (X11 session, or Wayland with the X11 apps' scaling described under [Display scale](EDITORS.md#display-scale)). Set the scale one of these ways, then start the host from that environment:
- the desktop's display scaling (GNOME: Settings, Displays, Scale; KDE: Display Configuration, Scale), which sets Xft.dpi or XSETTINGS; check with `xrdb -query | grep dpi`;
- or by hand: `echo 'Xft.dpi: 120' | xrdb -merge` for 125% (144 for 150%, 192 for 200%), which also works with the editor open;
- or, per host process, `GDK_SCALE=2` (200%) or `QT_SCALE_FACTOR=1.5`, with `GDK_SCALE` unset for the latter (some desktops export `GDK_SCALE=1`, which takes precedence).

Then:
1. **REAPER** (CLAP, VST3): open the gain plugin in each format. REAPER may send its own scale (Preferences, General, Advanced UI/system tweaks, "HiDPI mode"): if it does, the editor follows REAPER's, not the system's; report which.
2. **Bitwig Studio** (CLAP, VST3; Settings, Display: its own scale): check the editor matches Bitwig's controls at each system scale, and whether changing Bitwig's own scale changes the editor (that would be set_scale or setContentScaleFactor).
3. **Ardour** (VST3 via its embedded editor; Preferences, Appearance, "GUI and font scaling"): Ardour's own scaling likely isn't passed to plugins, so expect the system's.
4. **Carla** (CLAP, VST3, as a standalone and as a plugin in another host): Carla is Qt, so try `QT_SCALE_FACTOR` as well as Xft.dpi.

**Windows** (one host, such as REAPER): Settings, System, Display, Scale at 125%, 150%, 200%. In REAPER, the result depends on its DPI awareness (Preferences, General, Advanced UI/system tweaks): per-monitor aware should give a sharp editor at the monitor's scale, and moving it to a monitor with another scale should resize it; otherwise it's at the system scale or stretched by Windows.

**macOS** (one host, such as REAPER or Logic): on a Retina screen the editor should be sharp at its 120 x 152 point size; dragging the window between a Retina and a non-Retina screen should keep it sharp on each.

Report the host, its version, platform and scale, and what happened, especially anything that differs between formats.
