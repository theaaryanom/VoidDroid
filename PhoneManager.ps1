# ============================================================
# ANDROID WIRELESS ADB MANAGER
# AUTHOR: Angad (0xVoid)
# Version: 1.0
# Main command: phone
# ============================================================

$script:PhoneManagerConfig = @{
    RetryCount = 3
    RetryDelay = 2
    PreferredDevice = ""
    ScreenshotFolder = "$HOME\Pictures\PhoneScreenshots"
}

function Test-PhoneADB {
    if (-not (Get-Command adb -ErrorAction SilentlyContinue)) {
        Write-Host "ADB not found. Install Android Platform Tools and add adb to PATH." -ForegroundColor Red
        return $false
    }
    return $true
}

function Start-PhoneADB {
    if (-not (Test-PhoneADB)) { return $false }
    & adb start-server | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Unable to start ADB server." -ForegroundColor Red
        return $false
    }
    return $true
}

function Get-PhoneMDNSServices {
    if (-not (Test-PhoneADB)) { return }
    $services = & adb mdns services 2>$null
    $endpoints = foreach ($line in $services) {
        if ($line -match '(?i)_adb-tls-connect\._tcp\.?\s+(\d{1,3}(?:\.\d{1,3}){3}:\d+)') {
            $Matches[1]
        }
    }
    return @($endpoints | Select-Object -Unique)
}

function phone-connect {
    param([switch]$Force)

    if (-not (Start-PhoneADB)) { return }

    Write-Host "`nSearching for wireless debugging services..." -ForegroundColor Cyan
    $endpoints = @(Get-PhoneMDNSServices)

    if ($endpoints.Count -eq 0) {
        Write-Host "No wireless ADB services found." -ForegroundColor Yellow
        Write-Host "Enable Wireless Debugging on your Android phone."
        return
    }

    Write-Host "`nDiscovered devices:" -ForegroundColor Green
    for ($i = 0; $i -lt $endpoints.Count; $i++) {
        Write-Host "[$($i + 1)] $($endpoints[$i])"
    }

    $selectedEndpoint = $null

    if ($endpoints.Count -eq 1) {
        $selectedEndpoint = $endpoints[0]
    }
    else {
        $choice = Read-Host "`nSelect device number"
        if ($choice -notmatch '^\d+$' -or [int]$choice -lt 1 -or [int]$choice -gt $endpoints.Count) {
            Write-Host "Invalid selection." -ForegroundColor Red
            return
        }
        $selectedEndpoint = $endpoints[[int]$choice - 1]
    }

    $existing = & adb devices
    if (-not $Force -and $existing -match [regex]::Escape($selectedEndpoint) + '\s+device') {
        Write-Host "`nAlready connected to $selectedEndpoint" -ForegroundColor Green
        return
    }

    for ($attempt = 1; $attempt -le $script:PhoneManagerConfig.RetryCount; $attempt++) {
        Write-Host "`nConnection attempt $attempt..." -ForegroundColor Cyan
        $result = & adb connect $selectedEndpoint 2>&1
        $result | ForEach-Object { Write-Host $_ }

        if ($LASTEXITCODE -eq 0) {
            $devices = & adb devices
            if ($devices -match [regex]::Escape($selectedEndpoint) + '\s+device') {
                $script:PhoneManagerConfig.PreferredDevice = $selectedEndpoint
                Write-Host "`nPhone connected successfully!" -ForegroundColor Green
                return
            }
        }

        if ($attempt -lt $script:PhoneManagerConfig.RetryCount) {
            Start-Sleep -Seconds $script:PhoneManagerConfig.RetryDelay
        }
    }

    Write-Host "`nConnection failed after all retries." -ForegroundColor Red
}

function Get-PhoneDevice {
    if (-not (Test-PhoneADB)) { return }

    $devices = @(
        & adb devices |
        Select-Object -Skip 1 |
        ForEach-Object {
            if ($_ -match '^(\S+)\s+device(?:\s|$)') { $Matches[1] }
        }
    )

    if ($devices.Count -eq 0) {
        Write-Host "No connected Android devices." -ForegroundColor Yellow
        return
    }

    if ($script:PhoneManagerConfig.PreferredDevice -and $devices -contains $script:PhoneManagerConfig.PreferredDevice) {
        return $script:PhoneManagerConfig.PreferredDevice
    }

    if ($devices.Count -eq 1) { return $devices[0] }

    Write-Host "`nConnected devices:" -ForegroundColor Cyan
    for ($i = 0; $i -lt $devices.Count; $i++) {
        Write-Host "[$($i + 1)] $($devices[$i])"
    }

    $choice = Read-Host "Select device number"
    if ($choice -notmatch '^\d+$' -or [int]$choice -lt 1 -or [int]$choice -gt $devices.Count) {
        Write-Host "Invalid selection." -ForegroundColor Red
        return
    }

    return $devices[[int]$choice - 1]
}

function phone-status {
    if (-not (Start-PhoneADB)) { return }
    Write-Host "`nADB CONNECTION STATUS" -ForegroundColor Cyan
    & adb devices -l
    Write-Host "`nWIRELESS SERVICES" -ForegroundColor Cyan
    & adb mdns services
}

function phone-devices {
    if (-not (Start-PhoneADB)) { return }
    & adb devices -l
}

function phone-disconnect {
    param([string]$Serial)
    if (-not (Test-PhoneADB)) { return }
    if (-not $Serial) { $Serial = Get-PhoneDevice }
    if (-not $Serial) { return }
    & adb disconnect $Serial
}

function phone-reconnect {
    if (-not (Test-PhoneADB)) { return }
    $Serial = Get-PhoneDevice
    if (-not $Serial) { return }
    & adb disconnect $Serial | Out-Null
    Start-Sleep -Seconds 1
    phone-connect -Force
}

function phone-info {
    $Serial = Get-PhoneDevice
    if (-not $Serial) { return }

    Write-Host "`nANDROID DEVICE INFORMATION" -ForegroundColor Cyan
    $properties = @(
        @("Manufacturer", "ro.product.manufacturer"),
        @("Model", "ro.product.model"),
        @("Android Version", "ro.build.version.release"),
        @("SDK Version", "ro.build.version.sdk"),
        @("Device", "ro.product.device"),
        @("Build", "ro.build.display.id")
    )

    foreach ($property in $properties) {
        $value = & adb -s $Serial shell getprop $property[1]
        Write-Host "$($property[0]): $value"
    }
}

function phone-battery {
    $Serial = Get-PhoneDevice
    if (-not $Serial) { return }
    Write-Host "`nBATTERY INFORMATION" -ForegroundColor Cyan
    & adb -s $Serial shell dumpsys battery
}

function phone-storage {
    $Serial = Get-PhoneDevice
    if (-not $Serial) { return }
    Write-Host "`nSTORAGE INFORMATION" -ForegroundColor Cyan
    & adb -s $Serial shell df -h /data
}

function phone-wifi {
    $Serial = Get-PhoneDevice
    if (-not $Serial) { return }
    Write-Host "`nWIFI INFORMATION" -ForegroundColor Cyan
    & adb -s $Serial shell ip -4 addr show wlan0
    & adb -s $Serial shell ip route
}

function phone-screenshot {
    $Serial = Get-PhoneDevice
    if (-not $Serial) { return }

    $folder = $script:PhoneManagerConfig.ScreenshotFolder
    New-Item -ItemType Directory -Path $folder -Force | Out-Null

    $filename = "Phone_$(Get-Date -Format 'yyyyMMdd_HHmmss').png"
    $localPath = Join-Path $folder $filename
    $remotePath = "/sdcard/$filename"

    & adb -s $Serial shell screencap -p $remotePath
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Screenshot capture failed." -ForegroundColor Red
        return
    }

    & adb -s $Serial pull $remotePath $localPath
    if ($LASTEXITCODE -eq 0) {
        & adb -s $Serial shell rm $remotePath | Out-Null
        Write-Host "Screenshot saved: $localPath" -ForegroundColor Green
    }
}

function phone-log {
    $Serial = Get-PhoneDevice
    if (-not $Serial) { return }
    Write-Host "Press Ctrl+C to stop logcat." -ForegroundColor Yellow
    & adb -s $Serial logcat
}

function phone-shell {
    $Serial = Get-PhoneDevice
    if (-not $Serial) { return }
    & adb -s $Serial shell
}

function phone-install {
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Path
    )

    $Serial = Get-PhoneDevice
    if (-not $Serial) { return }

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Write-Host "APK file not found." -ForegroundColor Red
        return
    }

    & adb -s $Serial install -r $Path
}

function phone-apps {
    $Serial = Get-PhoneDevice
    if (-not $Serial) { return }
    & adb -s $Serial shell pm list packages -3
}

function phone-push {
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$LocalPath,
        [Parameter(Position = 1)]
        [string]$RemotePath = "/sdcard/Download/"
    )

    $Serial = Get-PhoneDevice
    if (-not $Serial) { return }

    if (-not (Test-Path -LiteralPath $LocalPath)) {
        Write-Host "Local file or folder not found." -ForegroundColor Red
        return
    }

    & adb -s $Serial push $LocalPath $RemotePath
}

function phone-pull {
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$RemotePath,
        [Parameter(Position = 1)]
        [string]$LocalPath = "$HOME\Downloads"
    )

    $Serial = Get-PhoneDevice
    if (-not $Serial) { return }

    New-Item -ItemType Directory -Path $LocalPath -Force | Out-Null
    & adb -s $Serial pull $RemotePath $LocalPath
}

function phone {
    if (-not (Test-PhoneADB)) { return }

    while ($true) {
        Clear-Host

        Write-Host "========================================" -ForegroundColor Cyan
        Write-Host "       ANDROID WIRELESS ADB MANAGER" -ForegroundColor Cyan
        Write-Host "========================================" -ForegroundColor Cyan
        Write-Host "       Author: Angad 0xVoid" -ForegroundColor Magenta

        $connected = @(
            & adb devices |
            Select-Object -Skip 1 |
            Where-Object { $_ -match '^\S+\s+device(?:\s|$)' }
        )

        if ($connected.Count -gt 0) {
            Write-Host "`nStatus: CONNECTED" -ForegroundColor Green
            $connected | ForEach-Object { Write-Host "  $_" }
        }
        else {
            Write-Host "`nStatus: DISCONNECTED" -ForegroundColor Yellow
        }

        Write-Host "`n============== MAIN MENU ==============" -ForegroundColor Cyan
        Write-Host "[1] Connect phone"
        Write-Host "[2] Connection status"
        Write-Host "[3] List devices"
        Write-Host "[4] Disconnect phone"
        Write-Host "[5] Device information"
        Write-Host "[6] Battery information"
        Write-Host "[7] Storage information"
        Write-Host "[8] Wi-Fi information"
        Write-Host "[9] Take screenshot"
        Write-Host "[10] Live Android logs"
        Write-Host "[11] Open Android shell"
        Write-Host "[12] Install APK"
        Write-Host "[13] List installed apps"
        Write-Host "[14] Push file"
        Write-Host "[15] Pull file"
        Write-Host "[0] Exit"
        Write-Host "========================================" -ForegroundColor Cyan

        $choice = Read-Host "`nSelect an option"

        switch ($choice) {
            "1" { phone-connect }
            "2" { phone-status }
            "3" { phone-devices }
            "4" { phone-disconnect }
            "5" { phone-info }
            "6" { phone-battery }
            "7" { phone-storage }
            "8" { phone-wifi }
            "9" { phone-screenshot }
            "10" { phone-log }
            "11" { phone-shell }
            "12" {
                $path = Read-Host "Enter APK path"
                phone-install -Path $path
            }
            "13" { phone-apps }
            "14" {
                $local = Read-Host "Enter local file/folder path"
                $remote = Read-Host "Enter Android destination path"
                if (-not $remote) { $remote = "/sdcard/Download/" }
                phone-push $local $remote
            }
            "15" {
                $remote = Read-Host "Enter Android file path"
                $local = Read-Host "Enter local destination folder"
                if (-not $local) { $local = "$HOME\Downloads" }
                phone-pull $remote $local
            }
            "0" { return }
            default { Write-Host "Invalid option." -ForegroundColor Red }
        }

        if ($choice -ne "0") {
            Write-Host ""
            Read-Host "Press Enter to return to menu"
        }
    }
}

Set-Alias pconnect phone-connect
Set-Alias pstatus phone-status
Set-Alias pdevices phone-devices
Set-Alias pinfo phone-info
Set-Alias pbatt phone-battery
Set-Alias pshot phone-screenshot
Set-Alias plog phone-log
Set-Alias pshell phone-shell

Write-Host "Android Wireless ADB Manager loaded!" -ForegroundColor Green
Write-Host "Type 'phone' to open dashboard." -ForegroundColor Cyan
