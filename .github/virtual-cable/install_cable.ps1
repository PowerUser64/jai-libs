# Installs VB-CABLE by VB-Audio Software (https://vb-audio.com/Cable/) on a CI machine, for bindings/miniaudio/tests/virtual_devices.jai: a playback device whose
# sound comes back from a recording device. Only .github/workflows/miniaudio.yml uses this, when it's started by hand with cable=windows.
#
# VB-CABLE is donationware and not part of this repository: it's downloaded from its maker each time, used for this test, and thrown away with
# the machine. Its terms: https://vb-audio.com/Services/licensing.htm
#
# Nothing here can ask a question or wait for a restart: the driver is installed through Windows' own calls, and not by VB-CABLE's setup program.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') { throw "This installs a driver. It's only for GitHub's own machines." }
if ($env:JAI_LIBS_OFFLINE) { throw 'JAI_LIBS_OFFLINE is set, and this downloads.' }

$url = 'https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack46.zip'
$sha256 = 'bc44e8974191a5a2427d6c979e2dab08dbb09925f3f435dfa2f0ba3e45b6eb90'
$folder = Join-Path $env:RUNNER_TEMP 'cable'
$zip = Join-Path $env:RUNNER_TEMP 'cable.zip'
& curl.exe -fsSL --retry 3 --max-time 120 -o $zip $url
if ($LASTEXITCODE -ne 0) { throw "couldn't download $url" }
$actual = (Get-FileHash -Algorithm SHA256 $zip).Hash.ToLower()
if ($actual -ne $sha256) { throw "$url has the SHA-256 $actual, expected $sha256" }
Expand-Archive -LiteralPath $zip -DestinationPath $folder

Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

public static class RootDevice {
    [StructLayout(LayoutKind.Sequential)]
    struct DevInfoData { public uint Size; public Guid Class; public uint Instance; public IntPtr Reserved; }

    [DllImport("setupapi.dll", SetLastError = true)]
    static extern IntPtr SetupDiCreateDeviceInfoList(ref Guid cls, IntPtr window);
    [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode, EntryPoint = "SetupDiCreateDeviceInfoW")]
    static extern bool SetupDiCreateDeviceInfo(IntPtr set, string name, ref Guid cls, string description, IntPtr window, uint flags, ref DevInfoData data);
    [DllImport("setupapi.dll", SetLastError = true, EntryPoint = "SetupDiSetDeviceRegistryPropertyW")]
    static extern bool SetupDiSetDeviceRegistryProperty(IntPtr set, ref DevInfoData data, uint property, byte[] value, uint size);
    [DllImport("setupapi.dll", SetLastError = true)]
    static extern bool SetupDiCallClassInstaller(uint function, IntPtr set, ref DevInfoData data);
    [DllImport("setupapi.dll")]
    static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);
    [DllImport("newdev.dll", SetLastError = true, CharSet = CharSet.Unicode, EntryPoint = "UpdateDriverForPlugAndPlayDevicesW")]
    static extern bool UpdateDriverForPlugAndPlayDevices(IntPtr window, string hardwareId, string inf, uint flags, out bool restart);

    static void Check(bool ok, string what) { if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error(), what + ": " + new Win32Exception(Marshal.GetLastWin32Error()).Message); }

    // What `devcon install` does: makes a device that no bus reports, and gives it its driver. Returns whether Windows wants a restart.
    public static bool Install(string inf, string hardwareId) {
        Guid media = new Guid("4d36e96c-e325-11ce-bfc1-08002be10318");
        IntPtr set = SetupDiCreateDeviceInfoList(ref media, IntPtr.Zero);
        Check(set != new IntPtr(-1), "SetupDiCreateDeviceInfoList");
        try {
            DevInfoData data = new DevInfoData();
            data.Size = (uint) Marshal.SizeOf(typeof(DevInfoData));
            Check(SetupDiCreateDeviceInfo(set, "MEDIA", ref media, null, IntPtr.Zero, 1 /* DICD_GENERATE_ID */, ref data), "SetupDiCreateDeviceInfo");
            byte[] id = Encoding.Unicode.GetBytes(hardwareId + "\0\0");
            Check(SetupDiSetDeviceRegistryProperty(set, ref data, 1 /* SPDRP_HARDWAREID */, id, (uint) id.Length), "SetupDiSetDeviceRegistryProperty");
            Check(SetupDiCallClassInstaller(0x19 /* DIF_REGISTERDEVICE */, set, ref data), "SetupDiCallClassInstaller");
        } finally { SetupDiDestroyDeviceInfoList(set); }
        bool restart;
        Check(UpdateDriverForPlugAndPlayDevices(IntPtr.Zero, hardwareId, inf, 1 | 4 /* INSTALLFLAG_FORCE | INSTALLFLAG_NONINTERACTIVE */, out restart), "UpdateDriverForPlugAndPlayDevices");
        return restart;
    }
}
'@

$hardwareId = 'VBAudioVACWDM'
function Get-Cable { @(Get-PnpDevice -Class MEDIA -ErrorAction SilentlyContinue | Where-Object { $_.HardwareID -contains $hardwareId }) }

# Windows asks whether to trust the maker unless its certificate is among the trusted publishers, and can't ask here. The signature itself has to be
# valid in any case.
function Install-Cable($inf, $catalog) {
    $signature = Get-AuthenticodeSignature (Join-Path $folder $catalog)
    Write-Host "$catalog`: $($signature.Status), signed by $($signature.SignerCertificate.Subject)"
    if ($signature.Status -ne 'Valid') { return $false }
    $store = New-Object System.Security.Cryptography.X509Certificates.X509Store('TrustedPublisher', 'LocalMachine')
    $store.Open('ReadWrite'); $store.Add($signature.SignerCertificate); $store.Close()
    try { Write-Host "installed $inf, restart wanted: $([RootDevice]::Install((Join-Path $folder $inf), $hardwareId))" }
    catch { Write-Host "$inf`: $_" }
    $devices = Get-Cable
    $devices | Format-Table -AutoSize Status, Problem, FriendlyName, InstanceId | Out-String | Write-Host
    return $devices.Count -gt 0 -and -not ($devices | Where-Object { $_.Status -ne 'OK' })
}

# The one for Windows 10 is signed in a way that Windows Server may not load. The older one is for that case.
if (-not (Install-Cable 'vbMmeCable64_win10.inf' 'vbaudio_cable64_win10.cat')) {
    Get-Cable | ForEach-Object { & pnputil.exe /remove-device $_.InstanceId | Out-Host }
    if (-not (Install-Cable 'vbMmeCable64_win7.inf' 'vbaudio_cable64_win7.cat')) { throw 'neither driver works here without a click or a restart' }
}

foreach ($service in 'AudioEndpointBuilder', 'Audiosrv') {
    Set-Service $service -StartupType Automatic
    Restart-Service $service -Force
}
$ends = @()
foreach ($try in 1..30) {
    $ends = @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -like 'CABLE*' })
    if ($ends.Count -ge 2) { break }
    Start-Sleep 1
}
$ends | Format-Table -AutoSize Status, FriendlyName, InstanceId | Out-String | Write-Host
if ($ends.Count -lt 2) { throw "the cable's two ends didn't appear" }

# May programs record? Windows' setting for the microphone, which is for the whole machine, for this user, and for programs that aren't apps.
foreach ($key in 'HKLM:', 'HKCU:') {
    foreach ($part in '', '\NonPackaged') {
        $path = "$key\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone$part"
        $value = (Get-ItemProperty -Path $path -Name Value -ErrorAction SilentlyContinue).Value
        Write-Host "microphone, $key$part`: $(if ($value) { $value } else { 'not set' })"
    }
}
