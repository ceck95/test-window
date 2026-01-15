#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Comprehensive Windows Laptop Health Check Script for Used Machine Purchase
.DESCRIPTION
    This script performs extensive health checks on a Windows laptop to help
    determine if it's safe to purchase a used machine. It checks:
    - Battery health and wear level
    - Hard drive/SSD health (SMART data)
    - RAM status
    - CPU information and temperature
    - System stability (BSOD history, critical errors)
    - Windows activation and installation date
    - Hardware component status
    - Driver issues
    - And much more...
.NOTES
    Version: 2.1
    Author: Health Check Script
    Run as Administrator for full functionality
#>

param(
    [switch]$ExportTxt,
    [string]$OutputPath = "$env:USERPROFILE\Desktop\LaptopHealthReport_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
)

$ErrorActionPreference = "Continue"
trap {
    Write-Host "`n[ERROR] $_" -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor Red
    continue
}

# Colors for console output
$colors = @{
    Good = "Green"
    Warning = "Yellow"
    Critical = "Red"
    Info = "Cyan"
    Header = "Magenta"
}

# Initialize report
$script:Report = @()
$script:OverallScore = 100
$script:Issues = @()
$script:Warnings = @()

function Write-Header {
    param([string]$Text)
    Write-Host "`n" -NoNewline
    Write-Host ("=" * 70) -ForegroundColor $colors.Header
    Write-Host "  $Text" -ForegroundColor $colors.Header
    Write-Host ("=" * 70) -ForegroundColor $colors.Header
    $script:Report += "`n$("=" * 70)`n  $Text`n$("=" * 70)"
}

function Write-Status {
    param(
        [string]$Label,
        [string]$Value,
        [string]$Status = "Info",
        [int]$ScoreDeduction = 0
    )

    $color = $colors[$Status]
    $statusIcon = switch($Status) {
        "Good" { "[OK]" }
        "Warning" { "[!]" }
        "Critical" { "[X]" }
        default { "[i]" }
    }

    Write-Host "  $statusIcon " -ForegroundColor $color -NoNewline
    Write-Host "$Label`: " -NoNewline
    Write-Host $Value -ForegroundColor $color

    $script:Report += "  $statusIcon $Label`: $Value"

    if ($ScoreDeduction -gt 0) {
        $script:OverallScore -= $ScoreDeduction
    }

    if ($Status -eq "Critical") {
        $script:Issues += "$Label`: $Value"
    }
    elseif ($Status -eq "Warning") {
        $script:Warnings += "$Label`: $Value"
    }
}

function Get-SystemInfo {
    Write-Header "SYSTEM INFORMATION"

    try {
        $cs = Get-CimInstance Win32_ComputerSystem
        $os = Get-CimInstance Win32_OperatingSystem
        $bios = Get-CimInstance Win32_BIOS

        Write-Status "Computer Name" $cs.Name
        Write-Status "Manufacturer" $cs.Manufacturer
        Write-Status "Model" $cs.Model
        Write-Status "System Type" $cs.SystemType

        # Windows Version
        $winVer = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion")
        $displayVersion = $winVer.DisplayVersion
        if (-not $displayVersion) { $displayVersion = $winVer.ReleaseId }
        Write-Status "Windows Version" "$($os.Caption) ($displayVersion) Build $($os.BuildNumber)"

        # Installation Date
        $installDate = $os.InstallDate
        $daysSinceInstall = (New-TimeSpan -Start $installDate -End (Get-Date)).Days
        Write-Status "OS Install Date" "$installDate ($daysSinceInstall days ago)"

        # BIOS Info
        Write-Status "BIOS Version" $bios.SMBIOSBIOSVersion
        if ($bios.ReleaseDate) {
            Write-Status "BIOS Date" $bios.ReleaseDate.ToString("yyyy-MM-dd")
        }
        Write-Status "Serial Number" $bios.SerialNumber

        # Uptime
        $uptime = (Get-Date) - $os.LastBootUpTime
        Write-Status "System Uptime" "$($uptime.Days)d $($uptime.Hours)h $($uptime.Minutes)m"

        # Windows Activation
        $activation = Get-CimInstance SoftwareLicensingProduct | Where-Object { $_.PartialProductKey -and $_.Name -like "*Windows*" } | Select-Object -First 1
        if ($activation) {
            $licenseStatus = switch ($activation.LicenseStatus) {
                0 { "Unlicensed" }
                1 { "Licensed" }
                2 { "OOB Grace" }
                3 { "OOT Grace" }
                4 { "Non-Genuine Grace" }
                5 { "Notification" }
                6 { "Extended Grace" }
                default { "Unknown" }
            }
            if ($activation.LicenseStatus -eq 1) {
                Write-Status "Windows Activation" $licenseStatus "Good"
            } else {
                Write-Status "Windows Activation" $licenseStatus "Warning" 5
            }
        }
    }
    catch {
        Write-Status "System Info Error" $_.Exception.Message "Warning"
    }
}

function Get-BatteryHealth {
    Write-Header "BATTERY HEALTH (CRITICAL FOR LAPTOPS)"

    try {
        # Generate battery report
        $batteryReportPath = "$env:TEMP\battery-report.xml"
        $null = powercfg /batteryreport /xml /output $batteryReportPath 2>$null

        $battery = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue

        if (-not $battery) {
            Write-Status "Battery" "No battery detected (Desktop or battery removed)" "Info"
            return
        }

        # Battery basic info
        Write-Status "Battery Name" $battery.Name
        Write-Status "Battery Status" $battery.Status

        # Current charge
        Write-Status "Current Charge" "$($battery.EstimatedChargeRemaining)%"

        # Battery health from WMI
        $batteryFullCap = Get-CimInstance -Namespace "root\WMI" -ClassName "BatteryFullChargedCapacity" -ErrorAction SilentlyContinue
        $batteryStaticData = Get-CimInstance -Namespace "root\WMI" -ClassName "BatteryStaticData" -ErrorAction SilentlyContinue

        if ($batteryFullCap -and $batteryStaticData) {
            $designCap = $batteryStaticData.DesignedCapacity
            $fullChargeCap = $batteryFullCap.FullChargedCapacity

            if ($designCap -gt 0) {
                $healthPercent = [math]::Round(($fullChargeCap / $designCap) * 100, 1)
                $wearPercent = 100 - $healthPercent

                Write-Status "Design Capacity" "$designCap mWh"
                Write-Status "Current Full Charge Capacity" "$fullChargeCap mWh"

                if ($healthPercent -ge 80) {
                    Write-Status "Battery Health" "$healthPercent% (Wear: $wearPercent%)" "Good"
                }
                elseif ($healthPercent -ge 60) {
                    Write-Status "Battery Health" "$healthPercent% (Wear: $wearPercent%) - Moderate wear" "Warning" 10
                }
                elseif ($healthPercent -ge 40) {
                    Write-Status "Battery Health" "$healthPercent% (Wear: $wearPercent%) - High wear, consider replacement" "Warning" 20
                }
                else {
                    Write-Status "Battery Health" "$healthPercent% (Wear: $wearPercent%) - SEVERE WEAR, NEEDS REPLACEMENT" "Critical" 30
                }
            }
        }

        # Parse XML report for cycle count if available
        if (Test-Path $batteryReportPath) {
            try {
                [xml]$batteryXml = Get-Content $batteryReportPath
                $cycleCount = $batteryXml.BatteryReport.Batteries.Battery.CycleCount
                if ($cycleCount) {
                    if ([int]$cycleCount -lt 300) {
                        Write-Status "Battery Cycle Count" $cycleCount "Good"
                    }
                    elseif ([int]$cycleCount -lt 500) {
                        Write-Status "Battery Cycle Count" "$cycleCount (Moderate usage)" "Warning" 5
                    }
                    elseif ([int]$cycleCount -lt 1000) {
                        Write-Status "Battery Cycle Count" "$cycleCount (Heavy usage)" "Warning" 15
                    }
                    else {
                        Write-Status "Battery Cycle Count" "$cycleCount (Excessive - battery likely degraded)" "Critical" 25
                    }
                }
            }
            catch {}
            Remove-Item $batteryReportPath -Force -ErrorAction SilentlyContinue
        }

        # Charging status (per Microsoft Win32_Battery documentation)
        $chargingStatus = switch ($battery.BatteryStatus) {
            1 { "Other" }
            2 { "Unknown" }
            3 { "Fully Charged" }
            4 { "Low" }
            5 { "Critical" }
            6 { "Charging" }
            7 { "Charging (High)" }
            8 { "Charging (Low)" }
            9 { "Charging (Critical)" }
            10 { "Undefined" }
            11 { "Partially Charged" }
            default { "Unknown" }
        }
        Write-Status "Charging Status" $chargingStatus

    }
    catch {
        Write-Status "Battery Check Error" $_.Exception.Message "Warning"
    }
}

function Get-StorageHealth {
    Write-Header "STORAGE HEALTH (SMART DATA)"

    try {
        $disks = Get-PhysicalDisk

        foreach ($disk in $disks) {
            Write-Host "`n  --- Disk $($disk.DeviceId): $($disk.FriendlyName) ---" -ForegroundColor $colors.Info
            $script:Report += "`n  --- Disk $($disk.DeviceId): $($disk.FriendlyName) ---"

            Write-Status "Media Type" $disk.MediaType
            Write-Status "Size" "$([math]::Round($disk.Size / 1GB, 2)) GB"
            Write-Status "Bus Type" $disk.BusType

            # Health Status
            $healthStatus = $disk.HealthStatus
            if ($healthStatus -eq "Healthy") {
                Write-Status "Health Status" $healthStatus "Good"
            }
            elseif ($healthStatus -eq "Warning") {
                Write-Status "Health Status" "$healthStatus - DISK MAY BE FAILING" "Warning" 20
            }
            else {
                Write-Status "Health Status" "$healthStatus - CRITICAL DISK ISSUE" "Critical" 40
            }

            # Operational Status
            if ($disk.OperationalStatus -eq "OK") {
                Write-Status "Operational Status" $disk.OperationalStatus "Good"
            }
            else {
                Write-Status "Operational Status" $disk.OperationalStatus "Warning" 10
            }

            # Get SMART data using Get-StorageReliabilityCounter
            try {
                $reliability = Get-PhysicalDisk -DeviceNumber $disk.DeviceId | Get-StorageReliabilityCounter

                if ($reliability) {
                    # Temperature
                    if ($reliability.Temperature) {
                        $rawTemp = $reliability.Temperature
                        if ($rawTemp -gt 200) {
                            $tempC = $rawTemp - 273  # Convert from Kelvin
                        } else {
                            $tempC = $rawTemp  # Already in Celsius
                        }
                        if ($tempC -lt 50) {
                            Write-Status "Temperature" "$tempC°C" "Good"
                        }
                        elseif ($tempC -lt 60) {
                            Write-Status "Temperature" "$tempC°C (Warm)" "Warning" 5
                        }
                        else {
                            Write-Status "Temperature" "$tempC°C (HOT!)" "Critical" 15
                        }
                    }

                    # Wear (for SSDs)
                    if ($null -ne $reliability.Wear) {
                        $wearPercent = $reliability.Wear
                        if ($wearPercent -lt 10) {
                            Write-Status "SSD Wear Level" "$wearPercent%" "Good"
                        }
                        elseif ($wearPercent -lt 50) {
                            Write-Status "SSD Wear Level" "$wearPercent%" "Warning" 10
                        }
                        else {
                            Write-Status "SSD Wear Level" "$wearPercent% - HIGH WEAR" "Critical" 25
                        }
                    }

                    # Read/Write Errors
                    if ($reliability.ReadErrorsTotal -gt 0) {
                        Write-Status "Read Errors" $reliability.ReadErrorsTotal "Warning" 15
                    }
                    if ($reliability.WriteErrorsTotal -gt 0) {
                        Write-Status "Write Errors" $reliability.WriteErrorsTotal "Warning" 15
                    }

                    # Power On Hours
                    if ($reliability.PowerOnHours) {
                        $powerOnDays = [math]::Round($reliability.PowerOnHours / 24, 0)
                        $powerOnYears = [math]::Round($powerOnDays / 365, 1)
                        Write-Status "Power On Time" "$($reliability.PowerOnHours) hours (~$powerOnDays days / $powerOnYears years)"
                    }
                }
            }
            catch {
                Write-Status "SMART Data" "Could not retrieve detailed SMART data" "Info"
            }
        }

        # Disk space check
        Write-Host "`n  --- Disk Space Usage ---" -ForegroundColor $colors.Info
        $script:Report += "`n  --- Disk Space Usage ---"

        $volumes = Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' }
        foreach ($vol in $volumes) {
            $freePercent = [math]::Round(($vol.SizeRemaining / $vol.Size) * 100, 1)
            $usedGB = [math]::Round(($vol.Size - $vol.SizeRemaining) / 1GB, 1)
            $totalGB = [math]::Round($vol.Size / 1GB, 1)

            if ($freePercent -gt 20) {
                Write-Status "Drive $($vol.DriveLetter):" "$usedGB GB / $totalGB GB used ($freePercent% free)" "Good"
            }
            elseif ($freePercent -gt 10) {
                Write-Status "Drive $($vol.DriveLetter):" "$usedGB GB / $totalGB GB used ($freePercent% free) - Low space" "Warning" 5
            }
            else {
                Write-Status "Drive $($vol.DriveLetter):" "$usedGB GB / $totalGB GB used ($freePercent% free) - CRITICAL" "Critical" 10
            }
        }

    }
    catch {
        Write-Status "Storage Check Error" $_.Exception.Message "Warning"
    }
}

function Get-MemoryHealth {
    Write-Header "MEMORY (RAM) HEALTH"

    try {
        $memory = Get-CimInstance Win32_PhysicalMemory
        $os = Get-CimInstance Win32_OperatingSystem

        $totalRAM = ($memory | Measure-Object Capacity -Sum).Sum / 1GB
        Write-Status "Total RAM" "$totalRAM GB"

        # Memory modules
        $slotCount = (Get-CimInstance Win32_PhysicalMemoryArray).MemoryDevices
        $usedSlots = $memory.Count
        Write-Status "Memory Slots" "$usedSlots of $slotCount used"

        foreach ($stick in $memory) {
            $sizeGB = $stick.Capacity / 1GB
            $speed = $stick.Speed
            $manufacturer = $stick.Manufacturer
            Write-Status "Module" "$sizeGB GB @ $speed MHz ($manufacturer)"
        }

        # Current memory usage
        $freeRAM = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
        $usedRAM = [math]::Round($totalRAM - $freeRAM, 2)
        $usagePercent = [math]::Round(($usedRAM / $totalRAM) * 100, 1)

        if ($usagePercent -lt 70) {
            Write-Status "Current Usage" "$usedRAM GB / $totalRAM GB ($usagePercent%)" "Good"
        }
        elseif ($usagePercent -lt 90) {
            Write-Status "Current Usage" "$usedRAM GB / $totalRAM GB ($usagePercent%)" "Warning"
        }
        else {
            Write-Status "Current Usage" "$usedRAM GB / $totalRAM GB ($usagePercent%) - Very High" "Warning" 5
        }

        # Memory diagnostics - check for recent errors
        try {
            $memErrors = Get-WinEvent -FilterHashtable @{
                LogName = 'System'
                ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results'
            } -MaxEvents 5 -ErrorAction SilentlyContinue

            if ($memErrors) {
                foreach ($memEvent in $memErrors) {
                    if ($memEvent.Message -match "problems") {
                        Write-Status "Memory Diagnostic" "Previous memory test found problems!" "Critical" 25
                    }
                    else {
                        Write-Status "Memory Diagnostic" "Previous test passed" "Good"
                    }
                }
            }
            else {
                Write-Status "Memory Diagnostic" "No recent memory tests found" "Info"
            }
        }
        catch {}

    }
    catch {
        Write-Status "Memory Check Error" $_.Exception.Message "Warning"
    }
}

function Get-CPUHealth {
    Write-Header "CPU INFORMATION"

    try {
        $cpu = Get-CimInstance Win32_Processor

        foreach ($proc in $cpu) {
            Write-Status "Processor" $proc.Name
            Write-Status "Cores / Threads" "$($proc.NumberOfCores) / $($proc.NumberOfLogicalProcessors)"
            Write-Status "Max Clock Speed" "$($proc.MaxClockSpeed) MHz"
            Write-Status "Current Clock Speed" "$($proc.CurrentClockSpeed) MHz"

            # CPU Load
            $load = $proc.LoadPercentage
            if ($load -lt 50) {
                Write-Status "Current Load" "$load%" "Good"
            }
            elseif ($load -lt 80) {
                Write-Status "Current Load" "$load%" "Warning"
            }
            else {
                Write-Status "Current Load" "$load% (High - check for runaway processes)" "Warning" 5
            }

            # CPU Temperature (if available through WMI)
            try {
                $temp = Get-CimInstance MSAcpi_ThermalZoneTemperature -Namespace "root/wmi" -ErrorAction SilentlyContinue
                if ($temp) {
                    $tempC = [math]::Round(($temp.CurrentTemperature - 2732) / 10, 1)
                    if ($tempC -lt 60) {
                        Write-Status "Temperature" "$tempC°C" "Good"
                    }
                    elseif ($tempC -lt 80) {
                        Write-Status "Temperature" "$tempC°C (Warm)" "Warning" 5
                    }
                    else {
                        Write-Status "Temperature" "$tempC°C (HOT - Check cooling!)" "Critical" 15
                    }
                }
            }
            catch {
                Write-Status "Temperature" "Not available via WMI" "Info"
            }
        }

        # Check for throttling events
        try {
            $throttleEvents = Get-WinEvent -FilterHashtable @{
                LogName = 'System'
                Id = 37
            } -MaxEvents 10 -ErrorAction SilentlyContinue

            if ($throttleEvents) {
                Write-Status "CPU Throttling" "$($throttleEvents.Count) throttling events found (possible overheating)" "Warning" 10
            }
            else {
                Write-Status "CPU Throttling" "No recent throttling events" "Good"
            }
        }
        catch {}

    }
    catch {
        Write-Status "CPU Check Error" $_.Exception.Message "Warning"
    }
}

function Get-GPUHealth {
    Write-Header "GPU INFORMATION"

    try {
        $gpus = Get-CimInstance Win32_VideoController

        $regVramMap = @{}
        0..10 | ForEach-Object {
            $regPath = "HKLM:\SYSTEM\ControlSet001\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\$('{0:D4}' -f $_)"
            if (Test-Path $regPath) {
                $props = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
                $gpuName = $props.'DriverDesc'
                $vram = $props.'HardwareInformation.qwMemorySize'
                if ($gpuName -and $vram) {
                    $regVramMap[$gpuName] = [math]::Round($vram / 1GB, 0)
                }
            }
        }

        foreach ($gpu in $gpus) {
            Write-Status "GPU Name" $gpu.Name
            Write-Status "Driver Version" $gpu.DriverVersion
            if ($gpu.DriverDate) {
                Write-Status "Driver Date" $gpu.DriverDate.ToString("yyyy-MM-dd")
            }

            $vramGB = 0
            if ($regVramMap.ContainsKey($gpu.Name)) {
                $vramGB = $regVramMap[$gpu.Name]
            }

            if ($vramGB -le 0) {
                $vramGB = [math]::Round($gpu.AdapterRAM / 1GB, 2)
            }

            if ($vramGB -gt 0) {
                Write-Status "VRAM" "$vramGB GB"
            }

            if ($gpu.CurrentHorizontalResolution -and $gpu.CurrentVerticalResolution) {
                Write-Status "Resolution" "$($gpu.CurrentHorizontalResolution) x $($gpu.CurrentVerticalResolution)"
            }

            if ($gpu.Status -eq "OK") {
                Write-Status "GPU Status" $gpu.Status "Good"
            }
            else {
                Write-Status "GPU Status" $gpu.Status "Warning" 10
            }
        }

    }
    catch {
        Write-Status "GPU Check Error" $_.Exception.Message "Warning"
    }
}

function Get-SystemStability {
    Write-Header "SYSTEM STABILITY & ERROR HISTORY"

    try {
        # Blue Screen (BSOD) history
        Write-Host "`n  --- Blue Screen (BSOD) History ---" -ForegroundColor $colors.Info
        $script:Report += "`n  --- Blue Screen (BSOD) History ---"

        $bsodEvents = Get-WinEvent -FilterHashtable @{
            LogName = 'System'
            ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'
        } -MaxEvents 50 -ErrorAction SilentlyContinue

        $bsodCount = if ($bsodEvents) { $bsodEvents.Count } else { 0 }

        if ($bsodCount -eq 0) {
            Write-Status "BSOD Events" "None found in event logs" "Good"
        }
        elseif ($bsodCount -lt 3) {
            $lastBsod = $bsodEvents[0].TimeCreated
            Write-Status "BSOD Events" "$bsodCount (Last: $lastBsod)" "Warning" 10
            Write-Host "    Recent crashes:" -ForegroundColor $colors.Warning
            $bsodEvents | Select-Object -First 3 | ForEach-Object {
                Write-Host "      - $($_.TimeCreated)" -ForegroundColor $colors.Warning
            }
        }
        else {
            $lastBsod = $bsodEvents[0].TimeCreated
            Write-Status "BSOD Events" "$bsodCount found - SYSTEM INSTABILITY! (Last: $lastBsod)" "Critical" 25
            Write-Host "    Recent crashes:" -ForegroundColor $colors.Warning
            $bsodEvents | Select-Object -First 3 | ForEach-Object {
                Write-Host "      - $($_.TimeCreated)" -ForegroundColor $colors.Warning
            }
        }

        # Critical System Errors (last 30 days)
        Write-Host "`n  --- Critical Errors (Last 30 Days) ---" -ForegroundColor $colors.Info
        $script:Report += "`n  --- Critical Errors (Last 30 Days) ---"

        $startDate = (Get-Date).AddDays(-30)
        $criticalErrors = Get-WinEvent -FilterHashtable @{
            LogName = 'System'
            Level = 1  # Critical
            StartTime = $startDate
        } -MaxEvents 100 -ErrorAction SilentlyContinue

        $critCount = if ($criticalErrors) { $criticalErrors.Count } else { 0 }

        if ($critCount -eq 0) {
            Write-Status "Critical Errors (30d)" "None" "Good"
        }
        elseif ($critCount -lt 5) {
            Write-Status "Critical Errors (30d)" $critCount "Warning" 5
        }
        else {
            Write-Status "Critical Errors (30d)" "$critCount - Many critical errors!" "Critical" 15
        }

        # Application crashes
        $appCrashes = Get-WinEvent -FilterHashtable @{
            LogName = 'Application'
            ProviderName = 'Application Error'
            StartTime = $startDate
        } -MaxEvents 100 -ErrorAction SilentlyContinue

        $crashCount = if ($appCrashes) { $appCrashes.Count } else { 0 }

        if ($crashCount -lt 10) {
            Write-Status "Application Crashes (30d)" $crashCount "Good"
        }
        elseif ($crashCount -lt 30) {
            Write-Status "Application Crashes (30d)" $crashCount "Warning" 5
        }
        else {
            Write-Status "Application Crashes (30d)" "$crashCount - High crash rate" "Warning" 10
        }

        # Unexpected shutdowns
        $unexpectedShutdowns = Get-WinEvent -FilterHashtable @{
            LogName = 'System'
            Id = 41  # Kernel-Power unexpected shutdown
            StartTime = $startDate
        } -MaxEvents 50 -ErrorAction SilentlyContinue

        $shutdownCount = if ($unexpectedShutdowns) { $unexpectedShutdowns.Count } else { 0 }

        if ($shutdownCount -eq 0) {
            Write-Status "Unexpected Shutdowns (30d)" "None" "Good"
        }
        elseif ($shutdownCount -lt 3) {
            Write-Status "Unexpected Shutdowns (30d)" $shutdownCount "Warning" 10
        }
        else {
            Write-Status "Unexpected Shutdowns (30d)" "$shutdownCount - Possible power or hardware issue!" "Critical" 20
        }

        # System File Integrity - Skip SFC as it takes 10-30 minutes
        Write-Host "`n  --- System File Integrity ---" -ForegroundColor $colors.Info
        $script:Report += "`n  --- System File Integrity ---"
        Write-Status "System File Check" "Skipped (run 'sfc /verifyonly' manually - takes 10-30 min)" "Info"

    }
    catch {
        Write-Status "Stability Check Error" $_.Exception.Message "Warning"
    }
}

function Get-DriverStatus {
    Write-Header "DRIVER STATUS"

    try {
        # Problem devices
        $problemDevices = Get-PnpDevice | Where-Object { $_.Status -ne 'OK' -and $_.Status -ne 'Unknown' }

        if ($problemDevices) {
            Write-Status "Problem Devices" "$($problemDevices.Count) device(s) with issues" "Warning" 10
            foreach ($device in $problemDevices) {
                Write-Host "    - $($device.FriendlyName): $($device.Status)" -ForegroundColor $colors.Warning
                $script:Report += "    - $($device.FriendlyName): $($device.Status)"
            }
        }
        else {
            Write-Status "Device Status" "All devices functioning properly" "Good"
        }

        # Check for unsigned drivers
        $signedDrivers = Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue
        if ($signedDrivers) {
            $unsignedDrivers = @($signedDrivers | Where-Object { $_.IsSigned -eq $false })
            $unsignedCount = $unsignedDrivers.Count

            if ($unsignedCount -gt 0) {
                Write-Status "Unsigned Drivers" "$unsignedCount unsigned driver(s)" "Warning" 5
            }
            else {
                Write-Status "Driver Signatures" "All drivers are signed" "Good"
            }

            # Old drivers check
            $threeYearsAgo = (Get-Date).AddYears(-3)
            $oldDrivers = @($signedDrivers | Where-Object {
                if ($_.DriverDate) {
                    try {
                        $driverDate = [datetime]::ParseExact($_.DriverDate.Substring(0,8), 'yyyyMMdd', $null)
                        return $driverDate -lt $threeYearsAgo
                    } catch {
                        return $false
                    }
                }
                return $false
            })

            if ($oldDrivers.Count -gt 5) {
                Write-Status "Outdated Drivers" "$($oldDrivers.Count) drivers are over 3 years old" "Warning" 5
            }
        }

    }
    catch {
        Write-Status "Driver Check Error" $_.Exception.Message "Warning"
    }
}

function Get-NetworkStatus {
    Write-Header "NETWORK ADAPTERS"

    try {
        $adapters = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -or $_.PhysicalMediaType -ne 'Unspecified' }

        foreach ($adapter in $adapters) {
            $status = if ($adapter.Status -eq 'Up') { "Good" } else { "Info" }
            Write-Status "$($adapter.Name)" "$($adapter.Status) - $($adapter.LinkSpeed)" $status

            if ($adapter.MediaType -eq '802.11') {
                Write-Status "  WiFi" "Wireless adapter present" "Info"
            }
        }

        # Check for network errors
        $netStats = Get-NetAdapterStatistics | Where-Object { $_.ReceivedDiscards -gt 100 -or $_.OutboundDiscards -gt 100 }
        if ($netStats) {
            Write-Status "Network Errors" "High packet discard rate detected" "Warning" 5
        }

    }
    catch {
        Write-Status "Network Check Error" $_.Exception.Message "Warning"
    }
}

function Get-SecurityStatus {
    Write-Header "SECURITY STATUS"

    try {
        # Windows Defender status
        $defender = Get-MpComputerStatus -ErrorAction SilentlyContinue

        if ($defender) {
            if ($defender.AntivirusEnabled) {
                Write-Status "Windows Defender" "Enabled" "Good"
            }
            else {
                Write-Status "Windows Defender" "Disabled!" "Warning" 10
            }

            if ($defender.RealTimeProtectionEnabled) {
                Write-Status "Real-time Protection" "Enabled" "Good"
            }
            else {
                Write-Status "Real-time Protection" "Disabled!" "Warning" 5
            }

            $lastScan = $defender.QuickScanEndTime
            if ($lastScan) {
                $daysSinceScan = (New-TimeSpan -Start $lastScan -End (Get-Date)).Days
                if ($daysSinceScan -lt 7) {
                    Write-Status "Last Scan" "$lastScan ($daysSinceScan days ago)" "Good"
                }
                else {
                    Write-Status "Last Scan" "$lastScan ($daysSinceScan days ago)" "Warning" 5
                }
            }
        }

        # Firewall status
        $firewall = Get-NetFirewallProfile | Where-Object { $_.Enabled -eq $false }
        if ($firewall) {
            Write-Status "Firewall" "Some profiles disabled" "Warning" 5
        }
        else {
            Write-Status "Firewall" "All profiles enabled" "Good"
        }

        # BitLocker status
        try {
            $bitlocker = Get-BitLockerVolume -MountPoint "C:" -ErrorAction SilentlyContinue
            if ($bitlocker) {
                if ($bitlocker.ProtectionStatus -eq "On") {
                    Write-Status "BitLocker (C:)" "Enabled" "Good"
                }
                else {
                    Write-Status "BitLocker (C:)" "Not enabled" "Info"
                }
            }
        }
        catch {}

        # Secure Boot status
        try {
            $secureBoot = Confirm-SecureBootUEFI -ErrorAction SilentlyContinue
            if ($secureBoot) {
                Write-Status "Secure Boot" "Enabled" "Good"
            }
            else {
                Write-Status "Secure Boot" "Disabled" "Info"
            }
        }
        catch {
            Write-Status "Secure Boot" "Not available (Legacy BIOS)" "Info"
        }

    }
    catch {
        Write-Status "Security Check Error" $_.Exception.Message "Warning"
    }
}

function Get-DisplayHealth {
    Write-Header "DISPLAY INFORMATION"

    try {
        $monitors = Get-CimInstance WmiMonitorBasicDisplayParams -Namespace root/wmi -ErrorAction SilentlyContinue

        foreach ($mon in $monitors) {
            $widthCm = $mon.MaxHorizontalImageSize
            $heightCm = $mon.MaxVerticalImageSize
            $diagonal = [math]::Round([math]::Sqrt(($widthCm * $widthCm) + ($heightCm * $heightCm)) / 2.54, 1)
            Write-Status "Display Size" "~$diagonal inches ($widthCm x $heightCm cm)"
        }

        # Get display adapter info
        $displays = Get-CimInstance Win32_DesktopMonitor
        foreach ($display in $displays) {
            if ($display.ScreenWidth) {
                Write-Status "Resolution" "$($display.ScreenWidth) x $($display.ScreenHeight)"
            }
        }

    }
    catch {
        Write-Status "Display Check" "Could not retrieve display info" "Info"
    }
}

function Get-PeripheralStatus {
    Write-Header "PERIPHERAL DEVICES"

    try {
        # Keyboard
        $keyboards = Get-PnpDevice -Class Keyboard | Where-Object { $_.Status -eq 'OK' }
        Write-Status "Keyboards" "$($keyboards.Count) detected" "Good"

        # Mouse/Touchpad
        $mice = Get-PnpDevice -Class Mouse | Where-Object { $_.Status -eq 'OK' }
        Write-Status "Mouse/Touchpad" "$($mice.Count) detected" "Good"

        # Camera
        $cameras = Get-PnpDevice -Class Camera -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'OK' }
        if ($cameras) {
            Write-Status "Camera" "$($cameras.Count) detected" "Good"
        }
        else {
            # Try image device class
            $cameras = Get-PnpDevice -Class Image -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'OK' }
            if ($cameras) {
                Write-Status "Camera/Scanner" "$($cameras.Count) detected" "Good"
            }
            else {
                Write-Status "Camera" "Not detected" "Info"
            }
        }

        # Audio
        $audio = Get-PnpDevice -Class AudioEndpoint | Where-Object { $_.Status -eq 'OK' }
        Write-Status "Audio Endpoints" "$($audio.Count) detected" "Good"

        # USB devices
        $usb = Get-PnpDevice -Class USB | Where-Object { $_.Status -eq 'OK' }
        Write-Status "USB Devices" "$($usb.Count) connected" "Info"

        # Bluetooth
        $bluetooth = Get-PnpDevice -Class Bluetooth -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'OK' }
        if ($bluetooth) {
            Write-Status "Bluetooth" "Available" "Good"
        }
        else {
            Write-Status "Bluetooth" "Not detected" "Info"
        }

    }
    catch {
        Write-Status "Peripheral Check Error" $_.Exception.Message "Warning"
    }
}

function Show-Summary {
    Write-Header "HEALTH CHECK SUMMARY"

    # Calculate final score
    $score = [math]::Max(0, $script:OverallScore)

    Write-Host "`n"

    # Score display
    $scoreColor = if ($score -ge 80) { $colors.Good }
                  elseif ($score -ge 60) { $colors.Warning }
                  else { $colors.Critical }

    Write-Host "  +====================================================+" -ForegroundColor $scoreColor
    Write-Host "  |                                                    |" -ForegroundColor $scoreColor
    Write-Host "  |        OVERALL HEALTH SCORE: " -ForegroundColor $scoreColor -NoNewline
    Write-Host ("{0,3}" -f $score) -ForegroundColor $scoreColor -NoNewline
    Write-Host "/100              |" -ForegroundColor $scoreColor
    Write-Host "  |                                                    |" -ForegroundColor $scoreColor
    Write-Host "  +====================================================+" -ForegroundColor $scoreColor

    $script:Report += "`n`n  OVERALL HEALTH SCORE: $score/100"

    # Recommendation
    Write-Host "`n"
    if ($score -ge 90) {
        Write-Host "  [OK] RECOMMENDATION: EXCELLENT - This laptop appears to be in great condition!" -ForegroundColor $colors.Good
        $script:Report += "`n  RECOMMENDATION: EXCELLENT - Safe to purchase"
    }
    elseif ($score -ge 75) {
        Write-Host "  [OK] RECOMMENDATION: GOOD - Minor issues, but generally safe to purchase" -ForegroundColor $colors.Good
        $script:Report += "`n  RECOMMENDATION: GOOD - Safe to purchase with minor caveats"
    }
    elseif ($score -ge 60) {
        Write-Host "  ! RECOMMENDATION: FAIR - Some concerns, negotiate price or proceed with caution" -ForegroundColor $colors.Warning
        $script:Report += "`n  RECOMMENDATION: FAIR - Proceed with caution"
    }
    elseif ($score -ge 40) {
        Write-Host "  ! RECOMMENDATION: POOR - Significant issues found, reconsider purchase" -ForegroundColor $colors.Warning
        $script:Report += "`n  RECOMMENDATION: POOR - Reconsider purchase"
    }
    else {
        Write-Host "  [X] RECOMMENDATION: DO NOT BUY - Critical issues detected!" -ForegroundColor $colors.Critical
        $script:Report += "`n  RECOMMENDATION: DO NOT BUY - Critical issues"
    }

    # List critical issues
    if ($script:Issues.Count -gt 0) {
        Write-Host "`n  CRITICAL ISSUES:" -ForegroundColor $colors.Critical
        $script:Report += "`n`n  CRITICAL ISSUES:"
        foreach ($issue in $script:Issues) {
            Write-Host "    [X] $issue" -ForegroundColor $colors.Critical
            $script:Report += "`n    - $issue"
        }
    }

    # List warnings
    if ($script:Warnings.Count -gt 0) {
        Write-Host "`n  WARNINGS:" -ForegroundColor $colors.Warning
        $script:Report += "`n`n  WARNINGS:"
        foreach ($warning in $script:Warnings) {
            Write-Host "    ! $warning" -ForegroundColor $colors.Warning
            $script:Report += "`n    - $warning"
        }
    }

    Write-Host "`n"
}

function Export-Report {
    param([string]$Path)

    if ($ExportTxt) {
        $reportContent = $script:Report -join "`n"
        $txtPath = "$Path.txt"
        $reportContent | Out-File -FilePath $txtPath -Encoding UTF8
        Write-Host "  Report saved to: $txtPath" -ForegroundColor $colors.Info
    }
}

# Main execution
try {
    Clear-Host

    Write-Host ""
    Write-Host "  +====================================================================+" -ForegroundColor Cyan
    Write-Host "  |                                                                    |" -ForegroundColor Cyan
    Write-Host "  |        COMPREHENSIVE LAPTOP HEALTH CHECK SCRIPT v2.1               |" -ForegroundColor Cyan
    Write-Host "  |        For Used Windows Laptop Purchase Assessment                 |" -ForegroundColor Cyan
    Write-Host "  |                                                                    |" -ForegroundColor Cyan
    Write-Host "  +====================================================================+" -ForegroundColor Cyan
    Write-Host ""

    Write-Host "  Starting comprehensive health check..." -ForegroundColor Cyan
    Write-Host "  This may take a few minutes. Please wait...`n" -ForegroundColor Cyan

    # Run all checks
    Write-Host "  [1/12] Checking System Info..." -ForegroundColor Gray
    Get-SystemInfo

    Write-Host "  [2/12] Checking Battery Health..." -ForegroundColor Gray
    Get-BatteryHealth

    Write-Host "  [3/12] Checking Storage Health..." -ForegroundColor Gray
    Get-StorageHealth

    Write-Host "  [4/12] Checking Memory Health..." -ForegroundColor Gray
    Get-MemoryHealth

    Write-Host "  [5/12] Checking CPU Health..." -ForegroundColor Gray
    Get-CPUHealth

    Write-Host "  [6/12] Checking GPU Health..." -ForegroundColor Gray
    Get-GPUHealth

    Write-Host "  [7/12] Checking System Stability..." -ForegroundColor Gray
    Get-SystemStability

    Write-Host "  [8/12] Checking Driver Status..." -ForegroundColor Gray
    Get-DriverStatus

    Write-Host "  [9/12] Checking Network Status..." -ForegroundColor Gray
    Get-NetworkStatus

    Write-Host "  [10/12] Checking Security Status..." -ForegroundColor Gray
    Get-SecurityStatus

    Write-Host "  [11/12] Checking Display Health..." -ForegroundColor Gray
    Get-DisplayHealth

    Write-Host "  [12/12] Checking Peripheral Status..." -ForegroundColor Gray
    Get-PeripheralStatus

    # Show summary
    Show-Summary

    # Export report
    Export-Report -Path $OutputPath

    Write-Host "`n  Script completed successfully!" -ForegroundColor Green
}
catch {
    Write-Host ""
    Write-Host "  +====================================================================+" -ForegroundColor Red
    Write-Host "  |                        ERROR OCCURRED                              |" -ForegroundColor Red
    Write-Host "  +====================================================================+" -ForegroundColor Red
    Write-Host ""
    Write-Host "  Error: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "  Line: $($_.InvocationInfo.ScriptLineNumber)" -ForegroundColor Red
    Write-Host "  Stack Trace:" -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor Yellow
}
finally {
    Write-Host "`n  Press any key to exit..." -ForegroundColor Cyan
    $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
}
