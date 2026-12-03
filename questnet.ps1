param(
    [Parameter(Mandatory=$true)][string]$Ssid,
    [Parameter(Mandatory=$true)][string]$Pass,
    [string]$StatusFile = (Join-Path $PSScriptRoot 'questnet-status.tmp'),
    [string]$PidFile    = (Join-Path $PSScriptRoot 'questnet-pid.tmp'),
    [string]$StopFile   = (Join-Path $PSScriptRoot 'questnet-stop.tmp')
)
$ErrorActionPreference = 'Stop'
if (Test-Path $StopFile) { Remove-Item $StopFile -ErrorAction SilentlyContinue }
"booting" | Out-File -FilePath $StatusFile -Encoding ascii
try {
    # WinRT projection types exist only in Windows PowerShell 5.1
    # (powershell.exe); PowerShell 7 cannot load them.
    [void][Windows.Devices.WiFiDirect.WiFiDirectAdvertisementPublisher,Windows.Devices.WiFiDirect,ContentType=WindowsRuntime]

    $adv = New-Object Windows.Devices.WiFiDirect.WiFiDirectAdvertisementPublisher
    # Independent = this PC does not join any other Wi-Fi Direct group.
    # LegacyMode + LegacySettings advertise a normal WPA2 network that
    # any device (including the Quest) can join as regular Wi-Fi.
    $adv.AdvertisementType = [Windows.Devices.WiFiDirect.WiFiDirectAdvertisementListenStateDiscoverability]::Independent
    $adv.LegacyMode = $true
    $adv.LegacySettings.Ssid = $Ssid
    $adv.LegacySettings.Passphrase.Password = $Pass
    $adv.Start()
    Start-Sleep -Milliseconds 800
    if ($adv.State.ToString() -ne 'Started') {
        throw "publisher did not start (state: $($adv.State)); Wi-Fi radio off or adapter cannot do Wi-Fi Direct"
    }
    $PID | Out-File -FilePath $PidFile -Encoding ascii
    "started ssid=$Ssid" | Out-File -FilePath $StatusFile -Encoding ascii

    # The network lives only while this process runs; the bats ask it
    # to stop via the stop file (or kill it) when the stream closes.
    while ($true) {
        if (Test-Path $StopFile) { break }
        Start-Sleep -Seconds 1
    }
} catch {
    $_.Exception.Message | Out-File -FilePath $StatusFile -Encoding ascii
    exit 1
}
