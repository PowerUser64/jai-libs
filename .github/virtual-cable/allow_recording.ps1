# Lets the programs of this user record, on a CI machine: Windows' own privacy setting for the microphone, for the user and for desktop programs. The
# test through the virtual cable needs it. Only .github/workflows/miniaudio.yml uses this, when it's started by hand with cable=windows.
#
# It changes a privacy setting, so it refuses to run on anybody's own computer. There, it's in Settings, Privacy & security, Microphone.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') { throw "This changes a privacy setting. It's only for GitHub's own machines." }

$store = 'SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone'
function Get-Consent($path) {
    $value = (Get-ItemProperty -Path $path -Name Value -ErrorAction SilentlyContinue).Value
    if ($value) { $value } else { 'not set' }
}
Write-Host "the machine: $(Get-Consent "HKLM:\$store"), not changed"
foreach ($path in "HKCU:\$store", "HKCU:\$store\NonPackaged") {
    $before = Get-Consent $path
    if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
    Set-ItemProperty -Path $path -Name Value -Value Allow -Type String
    Write-Host "$path`: was $before, is $(Get-Consent $path)"
}
