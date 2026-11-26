$script:VD = @{
    Primary   = 'Green'
    Secondary = 'DarkGreen'
    Accent    = 'Cyan'
    Danger    = 'Red'
    Warning   = 'Yellow'
    Data      = 'White'
    Muted     = 'DarkGray'
    Tag       = '[VOIDDROID]'
}

function Write-VD {
    param(
        [string]$Message,
        [string]$Color = $script:VD.Primary,
        [string]$Prefix = $script:VD.Tag
    )
    Write-Host "$Prefix $Message" -ForegroundColor $Color
}

$script:NotifyConfig = @{
    HistoryFolder   = "$HOME\.VoidDroid\Notifications"
    HistoryFile     = "$HOME\.VoidDroid\Notifications\history.jsonl"
    RetentionDays   = 7
    Profiles        = @{}
    KeywordAlerts   = @("urgent", "security alert", "payment received")
    Sounds          = @{}
    ToastEnabled    = $true
    TerminalEnabled = $true
}

$script:NotifyModulePath = $PSCommandPath
$script:NotifyStreamJob  = $null
$script:NotifyStreamLog  = Join-Path $script:NotifyConfig.HistoryFolder "stream.log"
$script:NotifySeen       = @{}
$script:NotifyActive     = @{}
$script:NotifyDevices    = @{}

function Initialize-PhoneNotify {
    New-Item -ItemType Directory -Path $script:NotifyConfig.HistoryFolder -Force | Out-Null
    if (-not (Test-Path $script:NotifyConfig.HistoryFile)) {
        New-Item -ItemType File -Path $script:NotifyConfig.HistoryFile -Force | Out-Null
    }
    Write-VD "ENGINE ONLINE ::"
    Write-VD "Retention window : $($script:NotifyConfig.RetentionDays) days" $script:VD.Accent
}

function Get-PhoneNotificationHistory {
    if (-not (Test-Path $script:NotifyConfig.HistoryFile)) {
        return @()
    }
    $records = foreach ($line in Get-Content $script:NotifyConfig.HistoryFile) {
        if ($line.Trim()) {
            try { $line | ConvertFrom-Json } catch {}
        }
    }
    return @($records)
}

function Search-PhoneNotification {
    param(
        [string]$Query,
        [string]$App,
        [string]$Device
    )
    $results = Get-PhoneNotificationHistory
    if ($Query) {
        $results = $results | Where-Object {
            $_.Title -like "*$Query*" -or $_.Text -like "*$Query*"
        }
    }
    if ($App) {
        $results = $results | Where-Object {
            $_.Package -like "*$App*" -or $_.App -like "*$App*"
        }
    }
    if ($Device) {
        $results = $results | Where-Object { $_.Device -eq $Device }
    }
    return $results
}

function Set-PhoneNotificationProfile {
    param(
        [Parameter(Mandatory)][string]$Package,
        [bool]$Enabled = $true
    )
    $script:NotifyConfig.Profiles[$Package] = @{ Enabled = $Enabled }
    $state = if ($Enabled) { "ENABLED" } else { "MUTED" }
    Write-VD "PROFILE :: $Package -> $state" $script:VD.Accent
}

function Add-PhoneKeywordAlert {
    param([Parameter(Mandatory)][string]$Keyword)
    if ($script:NotifyConfig.KeywordAlerts -notcontains $Keyword) {
        $script:NotifyConfig.KeywordAlerts += $Keyword
    }
    Write-VD "KEYWORD ARMED :: $Keyword" $script:VD.Danger
}

function Remove-PhoneKeywordAlert {
    param([Parameter(Mandatory)][string]$Keyword)
    $script:NotifyConfig.KeywordAlerts = @(
        $script:NotifyConfig.KeywordAlerts | Where-Object { $_ -ne $Keyword }
    )
    Write-VD "KEYWORD DISARMED :: $Keyword" $script:VD.Warning
}

function Set-PhoneNotificationSound {
    param(
        [Parameter(Mandatory)][string]$Package,
        [Parameter(Mandatory)][string]$Path
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Write-VD "SOUND REJECTED :: file not found" $script:VD.Danger
        return
    }
    if ([IO.Path]::GetExtension($Path) -ne ".wav") {
        Write-VD "SOUND REJECTED :: WAV required" $script:VD.Danger
        return
    }
    $script:NotifyConfig.Sounds[$Package] = (Resolve-Path $Path).Path
    Write-VD "SOUND BOUND :: $Package" $script:VD.Accent
}

function Invoke-PhoneNotificationSound {
    param([string]$Package)
    $path = $script:NotifyConfig.Sounds[$Package]
    if ($path -and (Test-Path -LiteralPath $path)) {
        try {
            $player = New-Object System.Media.SoundPlayer($path)
            $player.Play()
        }
        catch {
            Write-Verbose "Unable to play notification sound."
        }
    }
}

function Remove-OldPhoneNotifications {
    param([int]$Days = $script:NotifyConfig.RetentionDays)
    if ($Days -lt 1) {
        Write-VD "CLEANUP ABORTED :: retention >= 1 day" $script:VD.Danger
        return
    }
    $cutoff  = (Get-Date).AddDays(-$Days)
    $records = @(Get-PhoneNotificationHistory)
    $remaining = @(
        $records | Where-Object {
            try { [datetime]$_.ReceivedAt -ge $cutoff } catch { $false }
        }
    )
    $temporaryFile = "$($script:NotifyConfig.HistoryFile).tmp"
    $remaining | ForEach-Object {
        $_ | ConvertTo-Json -Compress -Depth 5
    } | Set-Content -LiteralPath $temporaryFile -Encoding UTF8
    Move-Item -LiteralPath $temporaryFile -Destination $script:NotifyConfig.HistoryFile -Force
    Write-VD "CLEANUP :: $($remaining.Count) records remain" $script:VD.Accent
}

function Get-PhoneNotificationCount {
    param([string]$Device)
    $items = @($script:NotifyActive.Values)
    if ($Device) {
        $items = @($items | Where-Object { $_.Device -eq $Device })
    }
    return $items.Count
}

function Get-PhoneADBDevices {
    if (-not (Get-Command adb -ErrorAction SilentlyContinue)) {
        Write-VD "ADB NOT FOUND" $script:VD.Danger
        return @()
    }
    $devices = & adb devices
    if ($LASTEXITCODE -ne 0) { return @() }
    return @(
        $devices | Select-Object -Skip 1 | ForEach-Object {
            if ($_ -match '^(\S+)\s+device(?:\s|$)') { $Matches[1] }
        }
    )
}

function Test-PhoneNotificationConnections {
    $connected = @(Get-PhoneADBDevices)
    foreach ($device in $connected) {
        $script:NotifyDevices[$device] = "CONNECTED"
    }
    foreach ($device in @($script:NotifyDevices.Keys)) {
        if ($device -notin $connected) {
            $script:NotifyDevices[$device] = "DISCONNECTED"
        }
    }
    foreach ($device in $script:NotifyDevices.Keys) {
        $state = $script:NotifyDevices[$device]
        $color = if ($state -eq "CONNECTED") { $script:VD.Primary } else { $script:VD.Danger }
        $icon  = if ($state -eq "CONNECTED") { "[+]" } else { "[-]" }
        Write-Host " $icon $device :: $state" -ForegroundColor $color
    }
}

function Show-PhoneNotification {
    param(
        [string]$App,
        [string]$Title,
        [string]$Text,
        [string]$Package
    )
    if (-not $script:NotifyConfig.ToastEnabled) { return }
    if (-not (Get-Command New-BurntToastNotification -ErrorAction SilentlyContinue)) {
        Write-Verbose "BurntToast module is not installed."
        return
    }
    try {
        New-BurntToastNotification -Text @($App, $Title, $Text)
    }
    catch {
        Write-VD "TOAST FAILED :: Windows notification pipeline" $script:VD.Warning
    }
}

function Submit-PhoneNotification {
    param(
        [Parameter(Mandatory)][string]$Device,
        [Parameter(Mandatory)][string]$Package,
        [string]$App = "Android App",
        [string]$Title = "",
        [string]$Text = "",
        [string]$Key = "",
        [datetime]$PostedAt = (Get-Date)
    )
    if (-not $Key) { $Key = "$Device|$Package|$Title|$Text" }
    $fingerprint = "$Device|$Key"
    if ($script:NotifySeen.ContainsKey($fingerprint)) { return }
    $script:NotifySeen[$fingerprint] = Get-Date
    $script:NotifyActive[$fingerprint] = [PSCustomObject]@{
        Device  = $Device
        Package = $Package
        App     = $App
        Title   = $Title
    }
    $profile = $script:NotifyConfig.Profiles[$Package]
    if ($null -ne $profile -and -not $profile.Enabled) { return }
    $safeTitle = $Title -replace '(?i)\b(?:OTP|verification code|security code)\b[:\s-]*\d{4,8}\b', '[REDACTED]'
    $safeText  = $Text  -replace '(?i)\b(?:OTP|verification code|security code)\b[:\s-]*\d{4,8}\b', '[REDACTED]'
    $record = [PSCustomObject]@{
        Device     = $Device
        Package    = $Package
        App        = $App
        Title      = $safeTitle
        Text       = $safeText
        ReceivedAt = (Get-Date).ToString("o")
    }
    $record | ConvertTo-Json -Compress -Depth 5 |
        Add-Content -LiteralPath $script:NotifyConfig.HistoryFile -Encoding UTF8
    $combined = "$Title $Text"
    $matched  = @(
        $script:NotifyConfig.KeywordAlerts | Where-Object {
            $combined.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -ge 0
        }
    )
    if ($matched.Count -gt 0) {
        Write-Host " !! KEYWORD ALERT :: $App :: $($matched -join ', ')" -ForegroundColor $script:VD.Danger -BackgroundColor Black
    }
    if ($script:NotifyConfig.TerminalEnabled) {
        Write-Host ("-" * 60) -ForegroundColor $script:VD.Secondary
        Write-Host " >> INTERCEPT $(Get-Date -Format 'HH:mm:ss') :: $App" -ForegroundColor $script:VD.Primary
        Write-Host "    device  :: $Device" -ForegroundColor $script:VD.Muted
        Write-Host "    package :: $Package" -ForegroundColor $script:VD.Muted
        Write-Host "    title   :: $safeTitle" -ForegroundColor $script:VD.Data
        Write-Host "    message :: $safeText" -ForegroundColor $script:VD.Accent
    }
    Show-PhoneNotification -App $App -Title $safeTitle -Text $safeText -Package $Package
    Invoke-PhoneNotificationSound -Package $Package
}

function phone-notify-search {
    param(
        [string]$Query,
        [string]$App,
        [string]$Device
    )
    Search-PhoneNotification -Query $Query -App $App -Device $Device |
        Format-Table ReceivedAt, Device, App, Title, Text -AutoSize -Wrap
}

function phone-notify-history {
    Get-PhoneNotificationHistory |
        Format-Table ReceivedAt, Device, App, Title -AutoSize
}

function phone-notify-stats {
    $history = @(Get-PhoneNotificationHistory)
    Write-Host "`n[VOIDDROID] :: NOTIFICATION STATISTICS" -ForegroundColor $script:VD.Primary
    Write-Host ("=" * 60) -ForegroundColor $script:VD.Secondary
    Write-Host " Total stored events : $($history.Count)" -ForegroundColor $script:VD.Accent
    Write-Host " Active event count  : $(Get-PhoneNotificationCount)" -ForegroundColor $script:VD.Accent
    Write-Host ("-" * 60) -ForegroundColor $script:VD.Secondary
    $history |
        Group-Object App |
        Sort-Object Count -Descending |
        Select-Object Name, Count |
        Format-Table -AutoSize
}

function phone-notify-status {
    Write-Host "`n[VOIDDROID] :: STATUS REPORT" -ForegroundColor $script:VD.Primary
    Write-Host ("=" * 60) -ForegroundColor $script:VD.Secondary
    Write-Host " Active events : $(Get-PhoneNotificationCount)" -ForegroundColor $script:VD.Accent
    Write-Host " Toast enabled : $($script:NotifyConfig.ToastEnabled)" -ForegroundColor $script:VD.Accent
    Write-Host " Terminal live : $($script:NotifyConfig.TerminalEnabled)" -ForegroundColor $script:VD.Accent
    Write-Host ("-" * 60) -ForegroundColor $script:VD.Secondary
    Test-PhoneNotificationConnections
}

function phone-notify-test {
    Write-VD "TOAST TEST :: firing sample notification" $script:VD.Warning
    Show-PhoneNotification -App "VoidDroid Test" -Title "Test notification" -Text "Windows toast integration is working."
}
