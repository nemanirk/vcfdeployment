<#
.SYNOPSIS
    Prompts for a folder path containing RVTools Excel workbooks, displays a numbered
    list of available .xlsx files to choose from, prompts for a custom vCenter / Environment Name,
    extracts host, compute capacity (# Cores, CPU %, Memory GB/TB, Memory %), network, dvSwitch,
    vSource (vCenter), and vHBA storage adapter data into a structured multi-tab Excel workbook,
    and generates an interactive HTML dashboard titled "VMware Environment Summary - <Name>".
#>

[CmdletBinding()]
param (
    [Parameter(Mandatory = $false)]
    [string]$FolderPath,

    [Parameter(Mandatory = $false)]
    [string]$FilePath,

    [Parameter(Mandatory = $false)]
    [string]$EnvironmentName
)

# ---------------------------------------------------------
# 1. Prerequisite Check: ImportExcel Module
# ---------------------------------------------------------
$moduleName = "ImportExcel"
if (-not (Get-Module -ListAvailable -Name $moduleName)) {
    try {
        Write-Host "Installing '$moduleName' module..." -ForegroundColor Yellow
        Install-Module -Name $moduleName -Scope CurrentUser -Force -AllowClobber -ErrorAction Stop
    } catch {
        Write-Error "Failed to install '$moduleName'. Please install manually: Install-Module ImportExcel"
        return
    }
}
Import-Module -Name $moduleName -ErrorAction Stop

# ---------------------------------------------------------
# 2. Interactive Folder Scan, Workbook Selection & Environment Name Prompt
# ---------------------------------------------------------
if (-not $FilePath -or -not (Test-Path -Path $FilePath -PathType Leaf)) {
    if (-not $FolderPath -or -not (Test-Path -Path $FolderPath -PathType Container)) {
        do {
            $FolderPath = Read-Host "Enter the folder path containing your RVTools Excel file(s) [Press Enter for current directory]"
            if ([string]::IsNullOrWhiteSpace($FolderPath)) {
                $FolderPath = (Get-Location).Path
            } else {
                $FolderPath = $FolderPath.Trim('"').Trim("'")
            }
            if (-not (Test-Path -Path $FolderPath -PathType Container)) {
                Write-Host "Folder not found. Please enter a valid directory path." -ForegroundColor Red
            }
        } while (-not (Test-Path -Path $FolderPath -PathType Container))
    }

    $excelFiles = @(Get-ChildItem -Path $FolderPath -Filter "*.xlsx" -File | Where-Object { $_.Name -notlike "~$*" -and $_.Name -notlike "*_Analyzed_Inventory_*" } | Sort-Object LastWriteTime -Descending)

    if ($excelFiles.Count -eq 0) {
        Write-Error "No .xlsx Excel workbooks found in '$FolderPath'."
        return
    }

    Write-Host "`nAvailable Excel Workbooks in '$FolderPath':" -ForegroundColor Cyan
    for ($i = 0; $i -lt $excelFiles.Count; $i++) {
        $sizeKB = [math]::Round($excelFiles[$i].Length / 1KB, 1)
        $modDate = $excelFiles[$i].LastWriteTime.ToString("yyyy-MM-dd HH:mm")
        Write-Host ("  [{0}] {1} ({2} KB | Modified: {3})" -f ($i + 1), $excelFiles[$i].Name, $sizeKB, $modDate)
    }

    $selectedIndex = -1
    do {
        $choice = Read-Host "`nSelect workbook number (1-$($excelFiles.Count)) [Default: 1]"
        if ([string]::IsNullOrWhiteSpace($choice)) { $choice = "1" }
        if ($choice -match '^\d+$') {
            $idx = [int]$choice - 1
            if ($idx -ge 0 -and $idx -lt $excelFiles.Count) {
                $selectedIndex = $idx
            }
        }
        if ($selectedIndex -eq -1) {
            Write-Host "Invalid selection. Enter a number between 1 and $($excelFiles.Count)." -ForegroundColor Red
        }
    } while ($selectedIndex -eq -1)

    $FilePath = $excelFiles[$selectedIndex].FullName
    Write-Host "Selected File: $($excelFiles[$selectedIndex].Name)" -ForegroundColor Green
}

$rawFileInfo = Get-Item -Path $FilePath
$exportDir   = $rawFileInfo.DirectoryName

if ([string]::IsNullOrWhiteSpace($EnvironmentName)) {
    $EnvironmentName = Read-Host "`nEnter the vCenter or Environment Name (e.g., Prod-vCenter-01, Corp-VCF)"
    if ([string]::IsNullOrWhiteSpace($EnvironmentName)) {
        $EnvironmentName = $rawFileInfo.BaseName
    }
}
$EnvironmentName = $EnvironmentName.Trim()

$cleanEnvPrefix = ($EnvironmentName -replace '[\\/:*?"<>|]', '_') -replace '\s+', '_'
$timestamp      = Get-Date -Format "yyyyMMdd_HHmmss"

$CombinedExportXlsx = Join-Path -Path $exportDir -ChildPath "${cleanEnvPrefix}_Analyzed_Inventory_$timestamp.xlsx"
$SummaryOutputHtml  = Join-Path -Path $exportDir -ChildPath "${cleanEnvPrefix}_Cluster_Summary_$timestamp.html"

# ---------------------------------------------------------
# 3. Helper Functions & Broadcom KB Build Mappings
# ---------------------------------------------------------
function Get-ESXiBuildMapping {
    $map = @{
        '25782009'='ESXi 9.1.1.0100'; '25595025'='ESXi 9.0.2.0100'; '24755229'='ESXi 9.0 GA';
        '25595708'='ESXi 8.0 Update 3k'; '25429389'='ESXi 8.0 Update 3j'; '25205845'='ESXi 8.0 Update 3i'; 
        '25067014'='ESXi 8.0 Update 3h'; '24859861'='ESXi 8.0 Update 3g'; '24784735'='ESXi 8.0 Update 3f'; 
        '24674464'='ESXi 8.0 Update 3e'; '24585383'='ESXi 8.0 Update 3d'; '24414501'='ESXi 8.0 Update 3c'; 
        '24280767'='ESXi 8.0 Update 3b'; '24022510'='ESXi 8.0 Update 3';  '23305546'='ESXi 8.0 Update 2b'; 
        '22380479'='ESXi 8.0 Update 2';  '21495797'='ESXi 8.0 Update 1';  '20513097'='ESXi 8.0 GA';
        '24784741'='ESXi 7.0 Update 3w'; '24723872'='ESXi 7.0 Update 3v'; '24585291'='ESXi 7.0 Update 3s'; 
        '24411414'='ESXi 7.0 Update 3r'; '23794027'='ESXi 7.0 Update 3q'; '23307199'='ESXi 7.0 Update 3p'; 
        '22348816'='ESXi 7.0 Update 3o'; '21930508'='ESXi 7.0 Update 3n'; '21686933'='ESXi 7.0 Update 3m'; 
        '21424296'='ESXi 7.0 Update 3l'; '21313628'='ESXi 7.0 Update 3k'; '21053776'='ESXi 7.0 Update 3j'; 
        '20842708'='ESXi 7.0 Update 3i'; '20328353'='ESXi 7.0 Update 3g'; '19482537'='ESXi 7.0 Update 3d'; 
        '16850804'='ESXi 7.0 Update 1';  '15843807'='ESXi 7.0 GA'
    }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $req = Invoke-WebRequest -Uri "https://knowledge.broadcom.com/external/article/316595/build-numbers-and-versions-of-vmware-esx.html" -UseBasicParsing -TimeoutSec 3 -ErrorAction SilentlyContinue
        if ($req -and $req.Content) {
            $regex = '(?i)<tr[^>]*>\s*<td[^>]*>.*?</td>\s*<td[^>]*>(?<ReleaseName>.*?)</td>\s*<td[^>]*>.*?</td>\s*<td[^>]*>.*?(?<BuildNumber>\d{6,8}).*?</td>'
            $matches = [regex]::Matches($req.Content, $regex)
            foreach ($m in $matches) {
                $rel = [System.Net.WebUtility]::HtmlDecode(($m.Groups['ReleaseName'].Value -replace '<[^>]+>','').Trim())
                $build = $m.Groups['BuildNumber'].Value.Trim()
                if ($build -match '^\d+$' -and $rel) { $map[$build] = $rel }
            }
        }
    } catch {}
    return $map
}

$esxBuildMap = Get-ESXiBuildMapping
if (-not $esxBuildMap) { $esxBuildMap = @{} }

function Get-Prop ($row, [string[]]$candidates) {
    foreach ($cand in $candidates) {
        $p = $row.psobject.Properties | Where-Object { $_.Name.Trim() -eq $cand } | Select-Object -First 1
        if ($p -and $null -ne $p.Value -and $p.Value.ToString().Trim() -ne '') {
            return $p.Value.ToString().Trim()
        }
    }
    foreach ($cand in $candidates) {
        $p = $row.psobject.Properties | Where-Object { $_.Name -like "*$cand*" } | Select-Object -First 1
        if ($p -and $null -ne $p.Value -and $p.Value.ToString().Trim() -ne '') {
            return $p.Value.ToString().Trim()
        }
    }
    return ""
}

function Parse-NumericValue ([string]$rawVal) {
    if ([string]::IsNullOrWhiteSpace($rawVal)) { return 0.0 }
    $cleaned = ($rawVal -replace '[,%\s]', '') -replace '[^\d\.\-]', ''
    $num = 0.0
    if ([double]::TryParse($cleaned, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$num)) {
        return $num
    }
    return 0.0
}

function Get-UsageBarClass ([double]$pct) {
    if ($pct -ge 85) { return "bar-crit" }
    if ($pct -ge 70) { return "bar-warn" }
    return "bar-ok"
}

# ---------------------------------------------------------
# 4. CPU Series Resolver for ESXi 9.1 Compatibility
# ---------------------------------------------------------
$knownCPUSeries = @(
    @{ Series = "Intel Xeon Platinum 8500 (Emerald-Rapids-SP) Series"; Family = "Xeon"; Tier = "Platinum"; Numbers = @("8500"); Supported91 = $true },
    @{ Series = "Intel Xeon Gold 6500/5500 (Emerald-Rapids-SP) Series"; Family = "Xeon"; Tier = "Gold"; Numbers = @("6500","5500"); Supported91 = $true },
    @{ Series = "Intel Xeon Silver 4500 (Emerald-Rapids-SP) Series"; Family = "Xeon"; Tier = "Silver"; Numbers = @("4500"); Supported91 = $true },
    @{ Series = "Intel Xeon Platinum 8400 (Sapphire-Rapids-SP) Series"; Family = "Xeon"; Tier = "Platinum"; Numbers = @("8400"); Supported91 = $true },
    @{ Series = "Intel Xeon Gold 6400/5400 (Sapphire-Rapids-SP) Series"; Family = "Xeon"; Tier = "Gold"; Numbers = @("6400","5400"); Supported91 = $true },
    @{ Series = "Intel Xeon Silver 4400 (Sapphire-Rapids-SP) Series"; Family = "Xeon"; Tier = "Silver"; Numbers = @("4400"); Supported91 = $true },
    @{ Series = "Intel Xeon Bronze 3400 (Sapphire-Rapids-SP) Series"; Family = "Xeon"; Tier = "Bronze"; Numbers = @("3400"); Supported91 = $true },
    @{ Series = "Intel Xeon Platinum 8300 (Ice-Lake-SP) Series"; Family = "Xeon"; Tier = "Platinum"; Numbers = @("8300"); Supported91 = $true },
    @{ Series = "Intel Xeon Gold 6300/5300 (Ice-Lake-SP) Series"; Family = "Xeon"; Tier = "Gold"; Numbers = @("6300","5300"); Supported91 = $true },
    @{ Series = "Intel Xeon Silver 4300 (Ice-Lake-SP) Series"; Family = "Xeon"; Tier = "Silver"; Numbers = @("4300"); Supported91 = $true },
    @{ Series = "Intel Xeon Platinum 8200 (Cascade-Lake-SP/Refresh) Series"; Family = "Xeon"; Tier = "Platinum"; Numbers = @("8200"); Supported91 = $false },
    @{ Series = "Intel Xeon Gold 6200/5200 (Cascade-Lake-SP/Refresh) Series"; Family = "Xeon"; Tier = "Gold"; Numbers = @("6200","5200"); Supported91 = $false },
    @{ Series = "Intel Xeon Silver 4200, Bronze 3200 (Cascade-Lake-SP/Refresh) Series"; Family = "Xeon"; Tier = "Silver|Bronze"; Numbers = @("4200","3200"); Supported91 = $false },
    @{ Series = "Intel Xeon Platinum 8100 (Skylake-SP) Series"; Family = "Xeon"; Tier = "Platinum"; Numbers = @("8100"); Supported91 = $false },
    @{ Series = "Intel Xeon Gold 6100/5100 (Skylake-SP) Series"; Family = "Xeon"; Tier = "Gold"; Numbers = @("6100","5100"); Supported91 = $false },
    @{ Series = "Intel Xeon Silver 4100, Bronze 3100 (Skylake-SP) Series"; Family = "Xeon"; Tier = "Silver|Bronze"; Numbers = @("4100","3100"); Supported91 = $false },
    @{ Series = "AMD EPYC 9004 Series"; Family = "EPYC"; Tier = ""; Numbers = @("9004"); Supported91 = $true },
    @{ Series = "AMD EPYC 7003 Series"; Family = "EPYC"; Tier = ""; Numbers = @("7003"); Supported91 = $true },
    @{ Series = "AMD EPYC 7002 Series"; Family = "EPYC"; Tier = ""; Numbers = @("7002"); Supported91 = $true },
    @{ Series = "AMD EPYC 7001 Series"; Family = "EPYC"; Tier = ""; Numbers = @("7001"); Supported91 = $false }
)

function Resolve-CPUSeriesLocal ($CleanCpu, $BaseNumber) {
    $detectedTier = ""
    if ($CleanCpu -match '\bPlatinum\b') { $detectedTier = "Platinum" }
    elseif ($CleanCpu -match '\bGold\b')   { $detectedTier = "Gold" }
    elseif ($CleanCpu -match '\bSilver\b') { $detectedTier = "Silver" }
    elseif ($CleanCpu -match '\bBronze\b') { $detectedTier = "Bronze" }

    foreach ($entry in $knownCPUSeries) {
        if ($CleanCpu -notmatch $entry.Family) { continue }
        if ($detectedTier -and $entry.Tier) {
            if ($entry.Tier -notmatch "\b$detectedTier\b") { continue }
        }
        if ($entry.Numbers -contains $BaseNumber) { return $entry }
    }
    return $null
}

# ---------------------------------------------------------
# 5. Inspect Workbook Tabs & Import RVTools Sheets
# ---------------------------------------------------------
Write-Host "`n[1/5] Reading worksheets from '$($rawFileInfo.Name)'..." -ForegroundColor Yellow

$sheetInfo  = Get-ExcelSheetInfo -Path $FilePath
$sheetNames = $sheetInfo.Name

function Import-RVSheet ([string[]]$possibleNames) {
    foreach ($name in $possibleNames) {
        $match = $sheetNames | Where-Object { $_ -ieq $name } | Select-Object -First 1
        if ($match) {
            return Import-Excel -Path $FilePath -WorksheetName $match
        }
    }
    return @()
}

$rawHosts      = Import-RVSheet @('vHost', 'Hosts')
$rawNetworks   = Import-RVSheet @('vNetwork', 'vPort', 'Network')
$rawDvSwitches = Import-RVSheet @('dvSwitch', 'vDS')
$rawSources    = Import-RVSheet @('vSource', 'vCenter')
$rawHbas       = Import-RVSheet @('vHBA', 'HBA')

if ($rawHosts.Count -eq 0) {
    Write-Error "Could not locate a valid 'vHost' worksheet inside '$($rawFileInfo.Name)'."
    return
}

# Extract vCenter Version from vSource
$vCenterSummaryText = "vCenter Server (Unknown Version)"
if ($rawSources.Count -gt 0) {
    $vcList = foreach ($s in $rawSources) {
        $sName  = Get-Prop $s @('Name', 'Server', 'Host', 'VI SDK Server')
        $sVer   = Get-Prop $s @('Version', 'API Version')
        $sBuild = Get-Prop $s @('Build', 'Build Number')
        if ($sName -or $sVer) {
            "$sName (vCenter $sVer, Build $sBuild)".Trim()
        }
    }
    if ($vcList) { $vCenterSummaryText = ($vcList | Select-Object -Unique) -join ' | ' }
}

# ---------------------------------------------------------
# 6. Normalize Host, Compute Capacity, Network, dvSwitch & vHBA Records
# ---------------------------------------------------------
Write-Host "[2/5] Normalizing compute capacity (# Cores, Memory, Usage %), network, dvSwitch, and vHBA records..." -ForegroundColor Yellow

$normalizedHostRows = @()
$hostClusterLookup  = @{}

foreach ($h in $rawHosts) {
    $hName = Get-Prop $h @('Host', 'Name', 'VMHost')
    if (-not $hName) { continue }

    $dcName = Get-Prop $h @('Datacenter', 'DC')
    if (-not $dcName) { $dcName = "Default Datacenter" }

    $clName = Get-Prop $h @('Cluster')
    $hostClusterLookup[$hName] = $clName

    $cpuModel = Get-Prop $h @('CPU Model', 'CPU', 'Processor Type')
    $esxVer   = Get-Prop $h @('ESX Version', 'Version')
    $buildNum = Get-Prop $h @('Build', 'Build Number')

    if ($buildNum -and $esxBuildMap.ContainsKey($buildNum)) {
        $esxRelease = "$($esxBuildMap[$buildNum]) (Build: $buildNum)"
    } elseif ($buildNum -and $esxVer -notmatch 'Build') {
        $esxRelease = "$esxVer (Build: $buildNum)"
    } elseif ($esxVer) {
        $esxRelease = $esxVer
    } else {
        $esxRelease = "ESXi (Unknown)"
    }

    $rawCores  = Get-Prop $h @('# Cores', 'Cores', 'NumCpuCores')
    $rawMem    = Get-Prop $h @('# Memory', 'Memory', 'MemorySize')
    $rawCpuPct = Get-Prop $h @('CPU usage %', 'CPU Usage %', 'CpuUsagePct', 'CPU usage')
    $rawMemPct = Get-Prop $h @('Memory usage %', 'Memory Usage %', 'MemUsagePct', 'Memory usage')

    $coresCount = [int](Parse-NumericValue $rawCores)
    $memVal     = Parse-NumericValue $rawMem
    $memGB = if ($memVal -gt 16384) { [math]::Round($memVal / 1024, 1) } else { [math]::Round($memVal, 1) }

    $cpuUsagePct = Parse-NumericValue $rawCpuPct
    $memUsagePct = Parse-NumericValue $rawMemPct
    if ($cpuUsagePct -gt 0 -and $cpuUsagePct -le 1.0 -and $rawCpuPct -notmatch '%') { $cpuUsagePct = [math]::Round($cpuUsagePct * 100, 1) } else { $cpuUsagePct = [math]::Round($cpuUsagePct, 1) }
    if ($memUsagePct -gt 0 -and $memUsagePct -le 1.0 -and $rawMemPct -notmatch '%') { $memUsagePct = [math]::Round($memUsagePct * 100, 1) } else { $memUsagePct = [math]::Round($memUsagePct, 1) }

    $usedCores = [math]::Round($coresCount * ($cpuUsagePct / 100.0), 1)
    $usedMemGB = [math]::Round($memGB * ($memUsagePct / 100.0), 1)

    $normalizedHostRows += [PSCustomObject]@{
        'Host'           = $hName
        'Datacenter'     = $dcName
        'Cluster'        = $clName
        'CPU Model'      = if ($cpuModel) { $cpuModel } else { "Unknown CPU" }
        '# Cores'        = $coresCount
        'Used Cores'     = $usedCores
        'CPU Usage %'    = $cpuUsagePct
        'Memory (GB)'    = $memGB
        'Used Mem (GB)'  = $usedMemGB
        'Memory Usage %' = $memUsagePct
        'Current EVC'    = Get-Prop $h @('Current EVC', 'EVC Mode')
        'Max EVC'        = Get-Prop $h @('Max EVC')
        'ESX Version'    = $esxRelease
        'Vendor'         = Get-Prop $h @('Vendor', 'Manufacturer')
        'Model'          = Get-Prop $h @('Model')
    }
}

# Build Cluster-Wise Compute Capacity & Utilization Summary
$clusterCapacitySummary = @()
$capGroups = $normalizedHostRows | Group-Object Datacenter, @{E={ if ([string]::IsNullOrWhiteSpace($_.Cluster)) { "Standalone Hosts" } else { $_.Cluster.Trim() } }}

foreach ($cg in $capGroups) {
    $dcName   = ($cg.Group | Select-Object -ExpandProperty Datacenter -First 1).Trim()
    $clName   = if ([string]::IsNullOrWhiteSpace($cg.Group[0].Cluster)) { "Standalone Hosts" } else { $cg.Group[0].Cluster.Trim() }
    $hCount   = $cg.Group.Count
    $totCores = ($cg.Group | Measure-Object '# Cores' -Sum).Sum
    $usdCores = [math]::Round(($cg.Group | Measure-Object 'Used Cores' -Sum).Sum, 1)
    $totMemGB = [math]::Round(($cg.Group | Measure-Object 'Memory (GB)' -Sum).Sum, 1)
    $usdMemGB = [math]::Round(($cg.Group | Measure-Object 'Used Mem (GB)' -Sum).Sum, 1)
    $totMemTB = [math]::Round($totMemGB / 1024, 2)

    $weightedCpuPct = if ($totCores -gt 0) { [math]::Round(($usdCores / $totCores) * 100, 1) } else { [math]::Round(($cg.Group | Measure-Object 'CPU Usage %' -Average).Average, 1) }
    $weightedMemPct = if ($totMemGB -gt 0) { [math]::Round(($usdMemGB / $totMemGB) * 100, 1) } else { [math]::Round(($cg.Group | Measure-Object 'Memory Usage %' -Average).Average, 1) }

    $clusterCapacitySummary += [PSCustomObject]@{
        'Datacenter'         = $dcName
        'Cluster'            = $clName
        'Hosts'              = $hCount
        'Total Cores'        = $totCores
        'Used Cores (Est.)'  = $usdCores
        'CPU Usage %'        = $weightedCpuPct
        'Total Memory (GB)'  = $totMemGB
        'Total Memory (TB)'  = $totMemTB
        'Used Memory (GB)'   = $usdMemGB
        'Memory Usage %'     = $weightedMemPct
    }
}
$clusterCapacitySummary = $clusterCapacitySummary | Sort-Object Datacenter, Cluster

# Normalize dvSwitch Inventory
$dvSwitchMap = @{}
$normalizedDvRows = @()
foreach ($dvs in $rawDvSwitches) {
    $swName = Get-Prop $dvs @('Switch', 'Name', 'dvSwitch')
    if (-not $swName) { continue }
    $swVer  = Get-Prop $dvs @('Version')
    $dvSwitchMap[$swName] = $swVer

    $normalizedDvRows += [PSCustomObject]@{
        'dvSwitch' = $swName
        'Version'  = $swVer
        'Vendor'   = Get-Prop $dvs @('Vendor')
        'Hosts'    = Get-Prop $dvs @('Hosts', '# Hosts')
    }
}

# Normalize Network / Portgroup Bindings
$normalizedNetRows = @()
foreach ($n in $rawNetworks) {
    $hName  = Get-Prop $n @('Host', 'VMHost')
    $swName = Get-Prop $n @('Switch', 'vSwitch')
    $pgName = Get-Prop $n @('Network', 'Port Group', 'Portgroup')
    if (-not $hName -and -not $swName) { continue }

    $dcName = Get-Prop $n @('Datacenter')
    $clName = Get-Prop $n @('Cluster')
    if (-not $clName -and $hName -and $hostClusterLookup.ContainsKey($hName)) {
        $clName = $hostClusterLookup[$hName]
    }

    $normalizedNetRows += [PSCustomObject]@{
        'Datacenter' = $dcName
        'Cluster'    = $clName
        'Host'       = $hName
        'Switch'     = $swName
        'Network'    = $pgName
        'VLAN'       = Get-Prop $n @('VLAN', 'VLAN ID')
    }
}

# Normalize vHBA Storage Adapters
$normalizedHbaRows = @()
foreach ($hba in $rawHbas) {
    $hName = Get-Prop $hba @('Host', 'VMHost')
    $dev   = Get-Prop $hba @('Device', 'HBA')
    if (-not $hName -and -not $dev) { continue }

    $dcName = Get-Prop $hba @('Datacenter')
    $clName = Get-Prop $hba @('Cluster')
    if (-not $clName -and $hName -and $hostClusterLookup.ContainsKey($hName)) {
        $clName = $hostClusterLookup[$hName]
    }

    $vid  = (Get-Prop $hba @('VID', 'Vendor ID')).ToLower()
    $did  = (Get-Prop $hba @('DID', 'Device ID')).ToLower()
    $svid = (Get-Prop $hba @('SVID', 'SubVendor ID')).ToLower()
    $ssid = (Get-Prop $hba @('SSID', 'SubDevice ID')).ToLower()
    $pciCombined = Get-Prop $hba @('VID:DID:SVID:SSID', 'PCI ID')

    if (-not $pciCombined -and $vid -and $did) {
        if (-not $svid) { $svid = "0000" }
        if (-not $ssid) { $ssid = "0000" }
        $pciCombined = "$vid`:$did`:$svid`:$ssid"
    } elseif ($pciCombined -and $pciCombined -match '^([0-9a-fA-F]{4}):([0-9a-fA-F]{4}):([0-9a-fA-F]{4}):([0-9a-fA-F]{4})$') {
        $vid  = $Matches[1].ToLower()
        $did  = $Matches[2].ToLower()
        $svid = $Matches[3].ToLower()
        $ssid = $Matches[4].ToLower()
    }

    $ioVcgUrl = if ($vid -and $did) {
        "https://compatibilityguide.broadcom.com/search?program=io&persona=live&column=&order=asc&vid=%5B$vid%5D&did=%5B$did%5D&svid=%5B$svid%5D&maxSsid=%5B$ssid%5D&productReleaseVersion=%5BESXi+9.1%5D&activePage=1&activeDelta=20"
    } else { "" }

    $normalizedHbaRows += [PSCustomObject]@{
        'Datacenter'          = $dcName
        'Cluster'             = $clName
        'Host'                = $hName
        'Type'                = Get-Prop $hba @('Type', 'Adapter Type')
        'Device'              = $dev
        'VID:DID:SVID:SSID'   = if ($pciCombined) { $pciCombined } else { "N/A" }
        'ESXi 9.1 IO VCG URL' = $ioVcgUrl
        'Status'              = Get-Prop $hba @('Status', 'State')
        'Driver'              = Get-Prop $hba @('Driver')
        'Model'               = Get-Prop $hba @('Model', 'Description')
    }
}

# ---------------------------------------------------------
# 7. Cluster vSwitch Isolation Analysis (vSS-Only Detection)
# ---------------------------------------------------------
Write-Host "[3/5] Evaluating Cluster vSwitch architecture (dvSwitch vs. vSS-Only)..." -ForegroundColor Yellow

function Test-IsDvSwitchName ([string]$swName) {
    if (-not $swName) { return $false }
    $cleanSw = $swName.Trim()
    if ($dvSwitchMap.ContainsKey($cleanSw)) { return $true }
    foreach ($key in $dvSwitchMap.Keys) {
        if ($cleanSw -eq $key -or $cleanSw -match [regex]::Escape($key)) { return $true }
    }
    if ($cleanSw -match '(?i)(dvSwitch|dvs|vDS)') { return $true }
    return $false
}

$clusterSwitchAnalysis = @()
$groupedClusters = $normalizedHostRows | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Cluster) } | Group-Object Datacenter, Cluster

foreach ($clGrp in $groupedClusters) {
    $dcName   = ($clGrp.Group | Select-Object -ExpandProperty Datacenter -First 1).Trim()
    $clName   = ($clGrp.Group | Select-Object -ExpandProperty Cluster -First 1).Trim()
    $hostList = $clGrp.Group | Select-Object -ExpandProperty Host -Unique

    $clNetRows = $normalizedNetRows | Where-Object {
        ($_.Cluster -and $_.Cluster.Trim() -eq $clName) -or
        ($_.Host -and $hostList -contains $_.Host.Trim())
    }

    $uniqueSwitches = $clNetRows | Select-Object -ExpandProperty Switch -Unique | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    $hasDvSwitch = $false
    $vssList = @()
    $dvsList = @()

    foreach ($sw in $uniqueSwitches) {
        if (Test-IsDvSwitchName -swName $sw) {
            $hasDvSwitch = $true
            $dvsList += $sw.Trim()
        } else {
            $vssList += $sw.Trim()
        }
    }

    $isStandardSwitchOnly = (-not $hasDvSwitch -and $vssList.Count -gt 0)
    $statusText = if ($isStandardSwitchOnly) {
        "Standard Switch (vSS) ONLY"
    } elseif ($hasDvSwitch -and $vssList.Count -eq 0) {
        "dvSwitch ONLY"
    } elseif ($hasDvSwitch -and $vssList.Count -gt 0) {
        "Hybrid (dvSwitch + vSS)"
    } else {
        "No Switch Data Found"
    }

    $clusterSwitchAnalysis += [PSCustomObject]@{
        Datacenter          = $dcName
        Cluster             = $clName
        HostCount           = $hostList.Count
        HasDvSwitch         = $hasDvSwitch
        IsStandardOnly      = $isStandardSwitchOnly
        Status              = $statusText
        StandardSwitches    = ($vssList | Select-Object -Unique) -join ', '
        DistributedSwitches = ($dvsList | Select-Object -Unique) -join ', '
    }
}
$vssOnlyClusters = $clusterSwitchAnalysis | Where-Object { $_.IsStandardOnly }

# ---------------------------------------------------------
# 8. ESXi 9.1 Broadcom VCG Compatibility Analysis
# ---------------------------------------------------------
Write-Host "[4/5] Evaluating ESXi 9.1 Hardware & CPU Compatibility..." -ForegroundColor Yellow

$uniqueHardware = $normalizedHostRows | Select-Object Model, 'CPU Model' -Unique | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Model) }
$vcgSummaries = @()

foreach ($hw in $uniqueHardware) {
    $modelRaw = if ($hw.Model) { $hw.Model.ToString().Trim() } else { "Unknown Model" }
    $cpuRaw   = if ($hw.'CPU Model') { $hw.'CPU Model'.ToString().Trim() } else { "Unknown CPU" }
    
    $cleanCpu = $cpuRaw -ireplace '\(R\)', '' -ireplace '\(TM\)', '' -replace '\+', ''
    $cleanCpu = $cleanCpu -ireplace '@\s*[\d\.]+\s*[gG][hH][zZ]', ''
    $cleanCpu = $cleanCpu -ireplace '\b[\d\.]+\s*[gG][hH][zZ]\b', ''
    $cleanCpu = $cleanCpu -ireplace '\bCPU\b', ''
    $cleanCpu = ($cleanCpu -replace '\s+', ' ').Trim()

    $baseNumber = ""
    if ($cleanCpu -match '\b(\d{2})\d{2}[a-zA-Z]*\b') {
        $baseNumber = "$($Matches[1])00"
    } elseif ($cleanCpu -match '\b(7\d{3})\b') {
        $prefix = $Matches[1].Substring(0,1)
        $suffix = $Matches[1].Substring(3,1)
        $baseNumber = "${prefix}00${suffix}"
    }

    $matchedSeriesObj = Resolve-CPUSeriesLocal -CleanCpu $cleanCpu -BaseNumber $baseNumber
    $cleanModel = ($modelRaw -replace '\s*-\s*\[.*?\]-?', '').Trim()
    $encodedModel = [uri]::EscapeDataString($cleanModel) -replace '%20', '+'
    $url = "https://compatibilityguide.broadcom.com/search?program=server&persona=live&keyword=$encodedModel&productReleaseVersion=%5BESXi+9.1%5D&activePage=1&activeDelta=20&column=partnerName&order=asc"

    if ($matchedSeriesObj) {
        $seriesTitle = $matchedSeriesObj.Series
        $status = if ($matchedSeriesObj.Supported91) { "Compatible with 9.1" } else { "Not Compatible with 9.1" }
    } else {
        $seriesTitle = if ($baseNumber) { "$cleanCpu (Series $baseNumber)" } else { $cleanCpu }
        $status = "Not Compatible with 9.1"
    }

    $vcgSummaries += [PSCustomObject]@{
        Model    = $modelRaw
        CPU      = $cpuRaw
        CleanCPU = $cleanCpu
        Series   = $seriesTitle
        Status   = $status
        Link     = $url
    }
}

# Summary Metrics
$totalDCs        = ($normalizedHostRows | Select-Object Datacenter -Unique | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Datacenter) }).Count
$totalClusters   = ($normalizedHostRows | Select-Object Datacenter, Cluster -Unique | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Cluster) }).Count
$totalHosts      = ($normalizedHostRows | Select-Object Host -Unique | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Host) }).Count
$totalStandalone = ($normalizedHostRows | Where-Object { [string]::IsNullOrWhiteSpace($_.Cluster) -and (-not [string]::IsNullOrWhiteSpace($_.Host)) }).Count
$totalSwitches   = ($normalizedNetRows | Select-Object Switch -Unique | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Switch) }).Count
$dvSwitchCount   = ($normalizedDvRows | Select-Object dvSwitch -Unique).Count
$standardSwitchCount = ($totalSwitches - $dvSwitchCount)
if ($standardSwitchCount -lt 0) { $standardSwitchCount = 0 }
$totalHbas       = $normalizedHbaRows.Count

$envTotalCores   = ($normalizedHostRows | Measure-Object '# Cores' -Sum).Sum
$envTotalMemTB   = [math]::Round((($normalizedHostRows | Measure-Object 'Memory (GB)' -Sum).Sum) / 1024, 2)

$hwGroups  = $normalizedHostRows | Group-Object Model | Sort-Object Count -Descending
$esxGroups = $normalizedHostRows | Group-Object 'ESX Version' | Sort-Object Count -Descending

$hbaModelTypeGroups = $normalizedHbaRows | Group-Object { "$($_.Model)###$($_.Type)" } | ForEach-Object {
    $parts = $_.Name -split '###'
    $mVal = if ([string]::IsNullOrWhiteSpace($parts[0])) { "Generic Storage Adapter" } else { $parts[0].Trim() }
    $tVal = if ($parts.Length -gt 1 -and -not [string]::IsNullOrWhiteSpace($parts[1])) { $parts[1].Trim() } else { "Storage" }
    [PSCustomObject]@{
        Model = $mVal
        Type  = $tVal
        Count = $_.Count
    }
} | Sort-Object Count -Descending

# ---------------------------------------------------------
# 9. Export Structured Multi-Tab Excel Workbook
# ---------------------------------------------------------
Write-Host "[5/5] Exporting Multi-Tab Excel & Interactive HTML Dashboard..." -ForegroundColor Yellow

$excelParams = @{
    Path         = $CombinedExportXlsx
    AutoSize     = $true
    AutoFilter   = $true
    BoldTopRow   = $true
    FreezeTopRow = $true
    ClearSheet   = $true
}

$normalizedHostRows | Export-Excel @excelParams -WorksheetName "vHost_Inventory"
if ($clusterCapacitySummary.Count -gt 0) {
    $clusterCapacitySummary | Export-Excel @excelParams -WorksheetName "Cluster_Capacity_Summary"
}
if ($normalizedNetRows.Count -gt 0) {
    $normalizedNetRows | Export-Excel @excelParams -WorksheetName "vNetwork_Inventory"
}
if ($normalizedDvRows.Count -gt 0) {
    $normalizedDvRows | Export-Excel @excelParams -WorksheetName "dvSwitch_Inventory"
}
if ($normalizedHbaRows.Count -gt 0) {
    $normalizedHbaRows | Export-Excel @excelParams -WorksheetName "vHBA_Inventory"
}
if ($clusterSwitchAnalysis.Count -gt 0) {
    $clusterSwitchAnalysis | Export-Excel @excelParams -WorksheetName "Cluster_Switch_Architecture"
}
if ($vssOnlyClusters.Count -gt 0) {
    $vssOnlyClusters | Export-Excel @excelParams -WorksheetName "vSS_Only_Clusters"
}
if ($vcgSummaries.Count -gt 0) {
    $vcgSummaries | Export-Excel @excelParams -WorksheetName "ESXi91_VCG_Compatibility"
}

# ---------------------------------------------------------
# 10. Generate Interactive HTML Dashboard
# ---------------------------------------------------------
$displayTitle     = "VMware Environment Summary - $EnvironmentName"
$encodedTitle     = [System.Web.HttpUtility]::HtmlEncode($displayTitle)
$encodedVcSummary = [System.Web.HttpUtility]::HtmlEncode($vCenterSummaryText)

$htmlBuilder = New-Object System.Text.StringBuilder
$null = $htmlBuilder.AppendLine(@"
<!DOCTYPE html>
<html>
<head>
    <meta charset="utf-8">
    <title>$encodedTitle</title>
    <style>
        body { font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif; background-color: #f4f6f9; color: #333; margin: 0; padding: 20px; }
        .container { max-width: 1450px; margin: 0 auto; }
        .header-card { background: #004578; color: #fff; padding: 24px 28px; border-radius: 8px; margin-bottom: 20px; box-shadow: 0 4px 6px rgba(0,0,0,0.1); }
        .header-card h1 { margin: 0 0 10px 0; font-size: 24px; }
        .vcenter-bar { font-size: 14px; background: rgba(0,0,0,0.2); padding: 8px 14px; border-radius: 6px; display: inline-flex; align-items: center; gap: 8px; margin-bottom: 15px; border: 1px solid rgba(255,255,255,0.2); }
        .vcenter-bar strong { color: #80c8ff; }
        
        .summary-stats { display: flex; gap: 10px; font-size: 13px; flex-wrap: wrap; }
        .stat-badge { background: rgba(255,255,255,0.2); padding: 6px 13px; border-radius: 18px; font-weight: 600; }
        .stat-badge-alert { background: rgba(209, 52, 56, 0.85); }
        .stat-badge-net { background: rgba(16, 124, 65, 0.75); }
        .stat-badge-hba { background: rgba(135, 100, 184, 0.85); }
        .stat-badge-dvs { background: rgba(16, 124, 65, 0.95); border: 1px solid rgba(255,255,255,0.4); }
        .stat-badge-vss { background: rgba(0, 120, 212, 0.75); border: 1px solid rgba(255,255,255,0.3); }
        .stat-badge-cap { background: rgba(216, 59, 1, 0.85); border: 1px solid rgba(255,255,255,0.3); }

        .breakdown-container { display: flex; gap: 20px; margin-bottom: 20px; flex-wrap: wrap; }
        .breakdown-card { background: #fff; border-radius: 8px; padding: 20px; flex: 1; min-width: 320px; box-shadow: 0 2px 4px rgba(0,0,0,0.05); border-top: 4px solid #0078d4; }
        .breakdown-card.hba-top-card { border-top-color: #8764b8; }
        .breakdown-card h3 { margin-top: 0; color: #004578; font-size: 16px; border-bottom: 1px solid #eee; padding-bottom: 10px; display: flex; justify-content: space-between; align-items: center; }
        .breakdown-card.hba-top-card h3 { color: #5c2d91; }
        .breakdown-list { list-style: none; padding: 0; margin: 0; font-size: 14px; max-height: 250px; overflow-y: auto; }
        .breakdown-list li { display: flex; justify-content: space-between; align-items: center; padding: 8px 0; border-bottom: 1px dashed #f0f0f0; }
        .breakdown-list li:last-child { border-bottom: none; }
        .count-badge { background: #0078d4; color: #fff; padding: 2px 10px; border-radius: 12px; font-size: 12px; font-weight: bold; }
        .count-badge-hba { background: #8764b8; color: #fff; padding: 2px 10px; border-radius: 12px; font-size: 12px; font-weight: bold; }
        .mini-type-tag { font-size: 10px; font-weight: bold; background: #efe2fe; color: #5c2d91; border: 1px solid #d3bcfc; padding: 1px 6px; border-radius: 3px; margin-left: 6px; text-transform: uppercase; }

        /* Cluster Capacity & Utilization Card */
        .cap-card { background: #fff; border-radius: 8px; padding: 20px; margin-bottom: 20px; box-shadow: 0 2px 4px rgba(0,0,0,0.06); border-top: 4px solid #d83b01; }
        .cap-card h3 { margin-top: 0; color: #a80000; font-size: 17px; border-bottom: 1px solid #eee; padding-bottom: 10px; display: flex; justify-content: space-between; align-items: center; }
        .cap-table { width: 100%; border-collapse: collapse; font-size: 13px; text-align: left; }
        .cap-table th, .cap-table td { padding: 10px 12px; border-bottom: 1px solid #eee; }
        .cap-table th { background-color: #f8f9fa; color: #333; font-weight: 600; }
        .cap-table tr:hover { background-color: #faf9f8; }
        
        .prog-wrap { display: flex; align-items: center; gap: 8px; min-width: 140px; }
        .prog-track { flex: 1; height: 8px; background: #e1dfdd; border-radius: 4px; overflow: hidden; }
        .prog-fill { height: 100%; border-radius: 4px; }
        .bar-ok { background-color: #107c10; }
        .bar-warn { background-color: #d83b01; }
        .bar-crit { background-color: #d13438; }
        .prog-label { font-family: Consolas, monospace; font-size: 12px; font-weight: bold; min-width: 44px; text-align: right; }

        .vss-alert-card { background: #fff; border-radius: 8px; padding: 18px 20px; margin-bottom: 20px; box-shadow: 0 2px 4px rgba(0,0,0,0.06); border-left: 6px solid #d13438; }
        .vss-alert-card.vss-all-clean { border-left-color: #107c10; }
        .vss-alert-title { font-size: 16px; font-weight: bold; margin: 0 0 8px 0; display: flex; align-items: center; gap: 8px; }
        .vss-alert-title.danger { color: #d13438; }
        .vss-alert-title.clean { color: #107c10; }
        .vss-table { width: 100%; border-collapse: collapse; font-size: 13px; margin-top: 10px; }
        .vss-table th, .vss-table td { padding: 8px 12px; border: 1px solid #edebe9; text-align: left; }
        .vss-table th { background: #fdf2f2; color: #a80000; }
        .vss-badge-danger { background: #fde7e9; color: #d13438; border: 1px solid #f3b2b6; padding: 2px 8px; border-radius: 4px; font-weight: bold; font-size: 11px; }

        .hba-card { background: #fff; border-radius: 8px; padding: 20px; margin-bottom: 20px; box-shadow: 0 2px 4px rgba(0,0,0,0.06); border-top: 4px solid #8764b8; }
        .hba-card h3 { color: #5c2d91; display: flex; justify-content: space-between; align-items: center; margin-top: 0; }
        .hba-filter-panel { background: #fdfdfd; border: 1px solid #edebe9; border-radius: 6px; padding: 12px 15px; margin-bottom: 15px; display: flex; gap: 12px; align-items: center; flex-wrap: wrap; }
        .hba-filter-select { padding: 6px 10px; border-radius: 4px; border: 1px solid #ccc; font-size: 13px; outline: none; background: #fff; min-width: 160px; }
        .hba-table-container { max-height: 520px; overflow-y: auto; border: 1px solid #eee; border-radius: 6px; }
        .hba-table { width: 100%; border-collapse: collapse; font-size: 13px; text-align: left; }
        .hba-table th, .hba-table td { padding: 10px 12px; border-bottom: 1px solid #eee; }
        .hba-table th { background-color: #f8f9fa; color: #333; position: sticky; top: 0; z-index: 2; border-bottom: 2px solid #ddd; }
        .hba-table tr:hover { background-color: #faf9f8; }
        .badge-hba-type { background-color: #efe2fe; color: #5c2d91; border: 1px solid #d3bcfc; padding: 2px 8px; border-radius: 4px; font-size: 11px; font-weight: bold; }
        .badge-hba-pci { font-family: Consolas, monospace; background-color: #f3f2f1; color: #201f1e; border: 1px solid #ccc; padding: 2px 6px; border-radius: 3px; font-size: 11px; font-weight: bold; }
        .badge-hba-status { background-color: #f3f2f1; color: #323130; padding: 2px 8px; border-radius: 4px; font-size: 11px; font-weight: 600; }
        .badge-status-online { background-color: #dff6dd; color: #107c10; }
        .badge-status-offline { background-color: #fde7e9; color: #d13438; }

        .vcg-card { background: #fff; border-radius: 8px; padding: 20px; margin-bottom: 20px; box-shadow: 0 2px 4px rgba(0,0,0,0.05); border-top: 4px solid #107c10; }
        .vcg-card h3 { margin-top: 0; color: #107c10; font-size: 18px; border-bottom: 1px solid #eee; padding-bottom: 10px; }
        .vcg-table { width: 100%; border-collapse: collapse; font-size: 14px; text-align: left; }
        .vcg-table th, .vcg-table td { padding: 10px; border-bottom: 1px solid #eee; }
        .vcg-table th { background-color: #f8f9fa; color: #333; }
        .badge-compat { background: #dff6dd; color: #107c10; padding: 4px 10px; border-radius: 4px; font-weight: bold; font-size: 12px; }
        .badge-incompat { background: #fde7e9; color: #d13438; padding: 4px 10px; border-radius: 4px; font-weight: bold; font-size: 12px; }
        .link-btn { background-color: #0078d4; color: #fff; text-decoration: none; padding: 5px 12px; border-radius: 4px; font-size: 12px; font-weight: bold; display: inline-block; white-space: nowrap; }
        .link-btn:hover { background-color: #005a9e; }

        .control-panel { background: #fff; padding: 15px 20px; border-radius: 8px; margin-bottom: 20px; box-shadow: 0 2px 4px rgba(0,0,0,0.05); display: flex; align-items: center; justify-content: space-between; flex-wrap: wrap; gap: 15px; }
        .filters { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; }
        .filter-select { padding: 8px 12px; border-radius: 4px; border: 1px solid #ccc; font-size: 14px; min-width: 190px; outline: none; background: #fafafa; }
        .btn { background: #e0e0e0; color: #004578; border: none; padding: 8px 15px; border-radius: 4px; cursor: pointer; font-weight: bold; transition: background 0.2s; }
        
        .collapsible-title { cursor: pointer; user-select: none; display: flex; align-items: center; transition: color 0.2s; }
        .collapsible-title:hover { color: #0078d4; }
        .icon { display: inline-block; width: 20px; transition: transform 0.2s; font-size: 14px; }
        .collapsed .icon { transform: rotate(-90deg); }
        .dc-block { background: #fff; border-radius: 8px; padding: 20px; margin-bottom: 20px; box-shadow: 0 2px 4px rgba(0,0,0,0.05); border-left: 5px solid #0078d4; }
        .dc-title { font-size: 20px; color: #004578; margin: 0; padding-bottom: 10px; border-bottom: 1px solid #eee; }
        .cluster-block { margin-left: 10px; margin-bottom: 20px; border-left: 3px solid #e0e0e0; padding-left: 15px; }
        .cluster-title { font-size: 18px; color: #2b579a; margin: 0 0 10px 0; }
        .status-badge { display: inline-block; padding: 5px 10px; border-radius: 4px; font-size: 13px; font-weight: bold; margin-bottom: 10px; }
        .status-uniform { background-color: #dff6dd; color: #107c10; border: 1px solid #107c10; }
        .status-mixed { background-color: #fde7e9; color: #d13438; border: 1px solid #d13438; }
        .status-standalone { background-color: #fff4ce; color: #795e00; border: 1px solid #795e00; }
        ul.hardware-list { list-style-type: none; padding-left: 0; margin-top: 0; }
        ul.hardware-list li { background: #f8f9fa; padding: 10px 15px; margin-bottom: 8px; border-radius: 5px; border: 1px solid #eaeaea; font-size: 13px; display: flex; align-items: center; flex-wrap: wrap; gap: 14px; justify-content: space-between; }
        .host-info-group { display: flex; align-items: center; flex-wrap: wrap; gap: 12px; }
        .host-metrics-group { display: flex; align-items: center; gap: 16px; background: #fff; padding: 5px 12px; border-radius: 5px; border: 1px solid #e1dfdd; }
        .host-name { font-weight: bold; color: #000; min-width: 145px; font-size: 14px; }
        .hl-label { color: #555; font-size: 12px; }
    </style>
</head>
<body>
<div class="container">
    <div class="header-card">
        <h1>$encodedTitle</h1>
        <div class="vcenter-bar">
            <span>&#128187; <strong>vCenter Source:</strong> $encodedVcSummary</span>
        </div>
        <div class="summary-stats">
            <span class="stat-badge">Datacenters: $totalDCs</span>
            <span class="stat-badge">Clusters: $totalClusters</span>
            <span class="stat-badge">Hosts: $totalHosts</span>
            <span class="stat-badge stat-badge-cap">Total CPU Cores: $envTotalCores</span>
            <span class="stat-badge stat-badge-cap">Total Memory: $envTotalMemTB TB</span>
            <span class="stat-badge stat-badge-alert">Standalone Hosts: $totalStandalone</span>
            <span class="stat-badge stat-badge-net">Total Switches: $totalSwitches</span>
            <span class="stat-badge stat-badge-dvs">&#10003; dvSwitches: $dvSwitchCount</span>
            <span class="stat-badge stat-badge-vss">Standard Switches: $standardSwitchCount</span>
            <span class="stat-badge $(if($vssOnlyClusters.Count -gt 0){'stat-badge-alert'}else{'stat-badge-dvs'})">vSS-Only Clusters: $($vssOnlyClusters.Count)</span>
            <span class="stat-badge stat-badge-hba">Storage Adapters: $totalHbas</span>
        </div>
    </div>

    <!-- Top Breakdown Cards -->
    <div class="breakdown-container">
        <div class="breakdown-card">
            <h3><span>Hosts by Hardware Model</span> <span class="count-badge">$($hwGroups.Count)</span></h3>
            <ul class="breakdown-list">
"@)

foreach ($grp in $hwGroups) {
    $mName = if ([string]::IsNullOrWhiteSpace($grp.Name)) { "Unknown / Blank" } else { [System.Web.HttpUtility]::HtmlEncode($grp.Name) }
    $null = $htmlBuilder.AppendLine("<li><span>$mName</span> <span class='count-badge'>$($grp.Count)</span></li>")
}

$null = $htmlBuilder.AppendLine(@"
            </ul>
        </div>

        <div class="breakdown-card">
            <h3><span>Hosts by ESXi Version</span> <span class="count-badge">$($esxGroups.Count)</span></h3>
            <ul class="breakdown-list">
"@)

foreach ($grp in $esxGroups) {
    $eName = if ([string]::IsNullOrWhiteSpace($grp.Name)) { "Unknown / Blank" } else { [System.Web.HttpUtility]::HtmlEncode($grp.Name) }
    $null = $htmlBuilder.AppendLine("<li><span>$eName</span> <span class='count-badge'>$($grp.Count)</span></li>")
}

$null = $htmlBuilder.AppendLine(@"
            </ul>
        </div>

        <div class="breakdown-card hba-top-card">
            <h3><span>Storage Adapters by Model &amp; Type</span> <span class="count-badge-hba">$($hbaModelTypeGroups.Count)</span></h3>
            <ul class="breakdown-list">
"@)

if ($hbaModelTypeGroups.Count -eq 0) {
    $null = $htmlBuilder.AppendLine("<li style='color:#777;'>No storage adapters found</li>")
} else {
    foreach ($grp in $hbaModelTypeGroups) {
        $mName = [System.Web.HttpUtility]::HtmlEncode($grp.Model)
        $tName = [System.Web.HttpUtility]::HtmlEncode($grp.Type)
        $null = $htmlBuilder.AppendLine("<li><div><span>$mName</span><span class='mini-type-tag'>$tName</span></div> <span class='count-badge-hba'>$($grp.Count)</span></li>")
    }
}

$null = $htmlBuilder.AppendLine(@"
            </ul>
        </div>
    </div>

    <!-- Cluster-Wise Compute Capacity & Utilization Breakdown -->
    <div class="cap-card">
        <h3>
            <span>Cluster-Wise Compute Capacity &amp; Utilization (CPU &amp; Memory)</span>
            <span style="font-size:12px; font-weight:normal; color:#666;">Weighted by physical cores &amp; host memory</span>
        </h3>
        <table class="cap-table">
            <thead>
                <tr>
                    <th>Datacenter</th>
                    <th>Cluster</th>
                    <th>Hosts</th>
                    <th>CPU Cores (Used / Total)</th>
                    <th>Cluster CPU Usage %</th>
                    <th>Memory (Used / Total)</th>
                    <th>Cluster Memory Usage %</th>
                </tr>
            </thead>
            <tbody>
"@)

foreach ($cap in $clusterCapacitySummary) {
    $dcHtml  = [System.Web.HttpUtility]::HtmlEncode($cap.Datacenter)
    $clHtml  = [System.Web.HttpUtility]::HtmlEncode($cap.Cluster)
    $cpuPct  = $cap.'CPU Usage %'
    $memPct  = $cap.'Memory Usage %'
    $cpuBarC = Get-UsageBarClass $cpuPct
    $memBarC = Get-UsageBarClass $memPct

    $null = $htmlBuilder.AppendLine("<tr>")
    $null = $htmlBuilder.AppendLine("  <td>$dcHtml</td>")
    $null = $htmlBuilder.AppendLine("  <td><strong>$clHtml</strong></td>")
    $null = $htmlBuilder.AppendLine("  <td>$($cap.Hosts)</td>")
    $null = $htmlBuilder.AppendLine("  <td><code>$($cap.'Used Cores (Est.)') / $($cap.'Total Cores') Cores</code></td>")
    $null = $htmlBuilder.AppendLine("  <td><div class='prog-wrap'><div class='prog-track'><div class='prog-fill $cpuBarC' style='width:$([math]::Min(100, $cpuPct))%;'></div></div><span class='prog-label'>${cpuPct}%</span></div></td>")
    $null = $htmlBuilder.AppendLine("  <td><code>$($cap.'Used Memory (GB)') / $($cap.'Total Memory (GB)') GB</code> <small style='color:#666;'>($($cap.'Total Memory (TB)') TB)</small></td>")
    $null = $htmlBuilder.AppendLine("  <td><div class='prog-wrap'><div class='prog-track'><div class='prog-fill $memBarC' style='width:$([math]::Min(100, $memPct))%;'></div></div><span class='prog-label'>${memPct}%</span></div></td>")
    $null = $htmlBuilder.AppendLine("</tr>")
}

$null = $htmlBuilder.AppendLine(@"
            </tbody>
        </table>
    </div>
"@)

# Cluster vSwitch Isolation Alert Banner
if ($vssOnlyClusters.Count -gt 0) {
    $null = $htmlBuilder.AppendLine(@"
    <div class="vss-alert-card">
        <div class="vss-alert-title danger">
            <span>&#9888; Warning: $($vssOnlyClusters.Count) Cluster(s) Connected ONLY to Standard Switches (vSS)</span>
        </div>
        <p style="margin: 0 0 10px 0; font-size: 13px; color: #666;">
            The following cluster(s) have no bindings to any VMware Distributed Switch (dvSwitch). They operate exclusively on legacy Standard vSwitches.
        </p>
        <table class="vss-table">
            <thead>
                <tr>
                    <th>Datacenter</th>
                    <th>Cluster Name</th>
                    <th>Host Count</th>
                    <th>Detected Standard Switches</th>
                    <th>Status</th>
                </tr>
            </thead>
            <tbody>
"@)
    foreach ($cl in $vssOnlyClusters) {
        $null = $htmlBuilder.AppendLine("<tr>")
        $null = $htmlBuilder.AppendLine("  <td><strong>$([System.Web.HttpUtility]::HtmlEncode($cl.Datacenter))</strong></td>")
        $null = $htmlBuilder.AppendLine("  <td>$([System.Web.HttpUtility]::HtmlEncode($cl.Cluster))</td>")
        $null = $htmlBuilder.AppendLine("  <td>$($cl.HostCount) Hosts</td>")
        $null = $htmlBuilder.AppendLine("  <td><code>$([System.Web.HttpUtility]::HtmlEncode($cl.StandardSwitches))</code></td>")
        $null = $htmlBuilder.AppendLine("  <td><span class='vss-badge-danger'>No dvSwitch Present</span></td>")
        $null = $htmlBuilder.AppendLine("</tr>")
    }
    $null = $htmlBuilder.AppendLine("</tbody></table></div>")
} else {
    $null = $htmlBuilder.AppendLine(@"
    <div class="vss-alert-card vss-all-clean">
        <div class="vss-alert-title clean">
            <span>&#10004; Network Architecture Clean: All Clusters Connected to Distributed Switches (dvSwitch)</span>
        </div>
        <p style="margin: 0; font-size: 13px; color: #444;">
            Every cluster is bound to at least one distributed switch (dvSwitch).
        </p>
    </div>
"@)
}

$null = $htmlBuilder.AppendLine(@"
    <!-- Storage Adapter (vHBA) Tabular Explorer -->
    <div class="hba-card">
        <h3>
            <span>Storage Adapters (vHBA) Details</span>
            <span id="hba-visible-count" style="font-size: 12px; font-weight: normal; color: #666;">Showing all adapters</span>
        </h3>
        
        <div class="hba-filter-panel">
            <strong>Filter Adapters:</strong>
            <select id="hba-cluster-filter" class="hba-filter-select" onchange="applyHbaFilters()">
                <option value="all">All Clusters</option>
            </select>
            <select id="hba-type-filter" class="hba-filter-select" onchange="applyHbaFilters()">
                <option value="all">All Device Types</option>
            </select>
            <select id="hba-model-filter" class="hba-filter-select" onchange="applyHbaFilters()">
                <option value="all">All Models</option>
            </select>
            <select id="hba-pci-filter" class="hba-filter-select" onchange="applyHbaFilters()">
                <option value="all">All PCI IDs (VID:DID:SVID:SSID)</option>
            </select>
            <select id="hba-driver-filter" class="hba-filter-select" onchange="applyHbaFilters()">
                <option value="all">All Drivers</option>
            </select>
            <button class="btn" style="padding: 6px 12px; font-size: 12px;" onclick="resetHbaFilters()">Reset Filters</button>
        </div>

        <div class="hba-table-container">
            <table class="hba-table">
                <thead>
                    <tr>
                        <th>Host</th>
                        <th>Device (VMHBA)</th>
                        <th>Device Type</th>
                        <th>VID:DID:SVID:SSID</th>
                        <th>Broadcom IO VCG Link</th>
                        <th>Driver</th>
                        <th>Model</th>
                        <th>Status</th>
                    </tr>
                </thead>
                <tbody id="hba-table-body">
"@)

if ($normalizedHbaRows.Count -eq 0) {
    $null = $htmlBuilder.AppendLine("<tr><td colspan='8' style='text-align:center; color:#777; padding:20px;'>No storage adapter (vHBA) records found in RVTools export.</td></tr>")
} else {
    foreach ($hba in $normalizedHbaRows) {
        $hostVal    = if ($hba.Host) { $hba.Host.Trim() } else { "Host Unspecified" }
        $clusterVal = if ($hba.Cluster) { $hba.Cluster.Trim() } else { "Standalone Hosts" }
        $typeVal    = if ($hba.Type) { $hba.Type.Trim() } else { "Unknown" }
        $deviceVal  = if ($hba.Device) { $hba.Device.Trim() } else { "Unknown" }
        $pciVal     = if ($hba.'VID:DID:SVID:SSID') { $hba.'VID:DID:SVID:SSID'.Trim() } else { "N/A" }
        $ioUrl      = if ($hba.'ESXi 9.1 IO VCG URL') { $hba.'ESXi 9.1 IO VCG URL' } else { "" }
        $driverVal  = if ($hba.Driver) { $hba.Driver.Trim() } else { "N/A" }
        $modelVal   = if ($hba.Model) { $hba.Model.Trim() } else { "Generic Controller" }
        $statusVal  = if ($hba.Status) { $hba.Status.Trim() } else { "Unknown" }

        $hostAttr    = [System.Web.HttpUtility]::HtmlAttributeEncode($hostVal)
        $clusterAttr = [System.Web.HttpUtility]::HtmlAttributeEncode($clusterVal)
        $typeAttr    = [System.Web.HttpUtility]::HtmlAttributeEncode($typeVal)
        $pciAttr     = [System.Web.HttpUtility]::HtmlAttributeEncode($pciVal)
        $driverAttr  = [System.Web.HttpUtility]::HtmlAttributeEncode($driverVal)
        $modelAttr   = [System.Web.HttpUtility]::HtmlAttributeEncode($modelVal)

        $hostHtml    = [System.Web.HttpUtility]::HtmlEncode($hostVal)
        $deviceHtml  = [System.Web.HttpUtility]::HtmlEncode($deviceVal)
        $typeHtml    = [System.Web.HttpUtility]::HtmlEncode($typeVal)
        $pciHtml     = [System.Web.HttpUtility]::HtmlEncode($pciVal)
        $driverHtml  = [System.Web.HttpUtility]::HtmlEncode($driverVal)
        $modelHtml   = [System.Web.HttpUtility]::HtmlEncode($modelVal)
        $statusHtml  = [System.Web.HttpUtility]::HtmlEncode($statusVal)

        $statusClass = if ($statusVal -match '(?i)(online|connected|up|ok)') {
            "badge-hba-status badge-status-online"
        } elseif ($statusVal -match '(?i)(offline|disconnected|down|error)') {
            "badge-hba-status badge-status-offline"
        } else {
            "badge-hba-status"
        }

        $linkHtml = if ($ioUrl) {
            "<a href='$([System.Web.HttpUtility]::HtmlAttributeEncode($ioUrl))' target='_blank' class='link-btn'>Check in Broadcom IO VCG</a>"
        } else {
            "<span style='color:#777; font-size:11px;'>N/A</span>"
        }

        $null = $htmlBuilder.AppendLine("<tr class='hba-row' data-cluster=`"$clusterAttr`" data-type=`"$typeAttr`" data-pci=`"$pciAttr`" data-model=`"$modelAttr`" data-driver=`"$driverAttr`">")
        $null = $htmlBuilder.AppendLine("  <td><strong>$hostHtml</strong></td>")
        $null = $htmlBuilder.AppendLine("  <td><code>$deviceHtml</code></td>")
        $null = $htmlBuilder.AppendLine("  <td><span class='badge-hba-type'>$typeHtml</span></td>")
        $null = $htmlBuilder.AppendLine("  <td><span class='badge-hba-pci'>$pciHtml</span></td>")
        $null = $htmlBuilder.AppendLine("  <td>$linkHtml</td>")
        $null = $htmlBuilder.AppendLine("  <td><code>$driverHtml</code></td>")
        $null = $htmlBuilder.AppendLine("  <td>$modelHtml</td>")
        $null = $htmlBuilder.AppendLine("  <td><span class='$statusClass'>$statusHtml</span></td>")
        $null = $htmlBuilder.AppendLine("</tr>")
    }
}

$null = $htmlBuilder.AppendLine(@"
                </tbody>
            </table>
        </div>
    </div>

    <!-- ESXi 9.1 Compatibility Summary -->
    <div class="vcg-card">
        <h3>ESXi 9.1 Hardware Compatibility Summary</h3>
        <table class="vcg-table">
            <thead>
                <tr>
                    <th>Hardware Model</th>
                    <th>Exact Broadcom CPU Series</th>
                    <th>ESXi 9.1 Compatibility</th>
                    <th>Broadcom Guide Filtered Link</th>
                </tr>
            </thead>
            <tbody>
"@)

foreach ($v in $vcgSummaries) {
    $bClass = if ($v.Status -eq 'Compatible with 9.1') { 'badge-compat' } else { 'badge-incompat' }
    $null = $htmlBuilder.AppendLine("<tr>")
    $null = $htmlBuilder.AppendLine("<td><strong>$([System.Web.HttpUtility]::HtmlEncode($v.Model))</strong></td>")
    $null = $htmlBuilder.AppendLine("<td>$([System.Web.HttpUtility]::HtmlEncode($v.Series)) <br><small style='color:#777;'>Source: $([System.Web.HttpUtility]::HtmlEncode($v.CPU))</small></td>")
    $null = $htmlBuilder.AppendLine("<td><span class='$bClass'>$($v.Status)</span></td>")
    $null = $htmlBuilder.AppendLine("<td><a href='$($v.Link)' target='_blank' class='link-btn'>Open in Broadcom VCG</a></td>")
    $null = $htmlBuilder.AppendLine("</tr>")
}

$null = $htmlBuilder.AppendLine(@"
            </tbody>
        </table>
    </div>

    <!-- Compute Filters -->
    <div class="control-panel">
        <div class="filters">
            <strong>Compute Filters:</strong>
            <select id="dc-filter" class="filter-select" onchange="onDatacenterChange()">
                <option value="all">All Datacenters</option>
            </select>
            <select id="cluster-filter" class="filter-select" onchange="applyFilters()">
                <option value="all">All Clusters</option>
            </select>
            <select id="esx-filter" class="filter-select" onchange="applyFilters()">
                <option value="all">All ESXi Versions</option>
            </select>
        </div>
        <div class="global-controls">
            <button class="btn" onclick="toggleAll(true)">Expand All</button>
            <button class="btn" onclick="toggleAll(false)">Collapse All</button>
        </div>
    </div>
"@)

# Datacenter & Cluster Rendering with Per-Host Cores, Memory, and Usage %
$dcGroups = $normalizedHostRows | Group-Object Datacenter | Sort-Object Name
foreach ($dc in $dcGroups) {
    if ([string]::IsNullOrWhiteSpace($dc.Name)) { continue }
    $dcRawName = $dc.Name.Trim()
    $dcNameHtml = [System.Web.HttpUtility]::HtmlEncode($dcRawName)
    
    $null = $htmlBuilder.AppendLine("<div class='dc-block' data-dc=`"$dcNameHtml`">")
    $null = $htmlBuilder.AppendLine("<h2 class='dc-title collapsible-title' onclick='toggleSection(this)'><span class='icon'>&#9660;</span> Datacenter: $dcNameHtml</h2>")
    $null = $htmlBuilder.AppendLine("<div class='dc-content'>")
    
    $clusterGroups = $dc.Group | Group-Object Cluster | Sort-Object Name
    foreach ($cluster in $clusterGroups) {
        $isStandalone = [string]::IsNullOrWhiteSpace($cluster.Name)
        $clusterRawName = if ($isStandalone) { "Standalone Hosts" } else { $cluster.Name.Trim() }
        $clusterHtml = [System.Web.HttpUtility]::HtmlEncode($clusterRawName)

        $clCores  = ($cluster.Group | Measure-Object '# Cores' -Sum).Sum
        $clMemGB  = [math]::Round(($cluster.Group | Measure-Object 'Memory (GB)' -Sum).Sum, 1)
        $clUsdC   = ($cluster.Group | Measure-Object 'Used Cores' -Sum).Sum
        $clUsdM   = ($cluster.Group | Measure-Object 'Used Mem (GB)' -Sum).Sum
        $clCpuPct = if ($clCores -gt 0) { [math]::Round(($clUsdC / $clCores) * 100, 1) } else { 0 }
        $clMemPct = if ($clMemGB -gt 0) { [math]::Round(($clUsdM / $clMemGB) * 100, 1) } else { 0 }
        
        $null = $htmlBuilder.AppendLine("<div class='cluster-block' data-cluster=`"$clusterHtml`">")
        if ($isStandalone) {
            $null = $htmlBuilder.AppendLine("<h3 class='cluster-title collapsible-title' onclick='toggleSection(this)'><span class='icon'>&#9660;</span> $clusterHtml ($($cluster.Group.Count) Hosts &bull; $clCores Cores &bull; $clMemGB GB RAM)</h3>")
        } else {
            $null = $htmlBuilder.AppendLine("<h3 class='cluster-title collapsible-title' onclick='toggleSection(this)'><span class='icon'>&#9660;</span> Cluster: $clusterHtml ($($cluster.Group.Count) Hosts &bull; $clCores Cores [${clCpuPct}% Used] &bull; $clMemGB GB RAM [${clMemPct}% Used])</h3>")
        }
        $null = $htmlBuilder.AppendLine("<div class='cluster-content'>")
        
        $uniqueConfigs = $cluster.Group | Select-Object Model, 'CPU Model', 'ESX Version' -Unique
        
        if ($isStandalone) {
            $null = $htmlBuilder.AppendLine("<div class='status-badge status-standalone'>&#8505; Unclustered Hosts</div>")
        }
        elseif ($uniqueConfigs.Count -eq 1) {
            $null = $htmlBuilder.AppendLine("<div class='status-badge status-uniform'>&#10004; Uniform Hardware</div>")
        } else {
            $null = $htmlBuilder.AppendLine("<div class='status-badge status-mixed'>&#9888; Mixed Hardware / ESX Versions</div>")
        }

        $null = $htmlBuilder.AppendLine("<ul class='hardware-list'>")
        foreach ($hostRow in $cluster.Group) {
            $hName   = [System.Web.HttpUtility]::HtmlEncode($hostRow.Host)
            $mName   = [System.Web.HttpUtility]::HtmlEncode($hostRow.Model)
            $cName   = [System.Web.HttpUtility]::HtmlEncode($hostRow.'CPU Model')
            $eName   = [System.Web.HttpUtility]::HtmlEncode($hostRow.'ESX Version')
            $hCores  = $hostRow.'# Cores'
            $hMem    = $hostRow.'Memory (GB)'
            $hCpuPct = $hostRow.'CPU Usage %'
            $hMemPct = $hostRow.'Memory Usage %'
            $hCpuCls = Get-UsageBarClass $hCpuPct
            $hMemCls = Get-UsageBarClass $hMemPct

            $null = $htmlBuilder.AppendLine("<li class='host-item' data-esx=`"$eName`">")
            $null = $htmlBuilder.AppendLine("  <div class='host-info-group'>")
            $null = $htmlBuilder.AppendLine("    <span class='host-name'>$hName</span>")
            $null = $htmlBuilder.AppendLine("    <div><span class='hl-label'>Model:</span> <strong>$mName</strong></div>")
            $null = $htmlBuilder.AppendLine("    <div><span class='hl-label'>CPU:</span> <strong>$cName</strong></div>")
            $null = $htmlBuilder.AppendLine("    <div><span class='hl-label'>ESX:</span> <strong>$eName</strong></div>")
            $null = $htmlBuilder.AppendLine("  </div>")
            $null = $htmlBuilder.AppendLine("  <div class='host-metrics-group'>")
            $null = $htmlBuilder.AppendLine("    <div><span class='hl-label'>Cores:</span> <strong>$hCores</strong> <span class='prog-wrap' style='display:inline-flex; min-width:105px; vertical-align:middle; margin-left:4px;'><span class='prog-track'><span class='prog-fill $hCpuCls' style='display:block; width:$([math]::Min(100, $hCpuPct))%;'></span></span><span class='prog-label'>${hCpuPct}%</span></span></div>")
            $null = $htmlBuilder.AppendLine("    <div><span class='hl-label'>RAM:</span> <strong>${hMem} GB</strong> <span class='prog-wrap' style='display:inline-flex; min-width:105px; vertical-align:middle; margin-left:4px;'><span class='prog-track'><span class='prog-fill $hMemCls' style='display:block; width:$([math]::Min(100, $hMemPct))%;'></span></span><span class='prog-label'>${hMemPct}%</span></span></div>")
            $null = $htmlBuilder.AppendLine("  </div>")
            $null = $htmlBuilder.AppendLine("</li>")
        }
        $null = $htmlBuilder.AppendLine("</ul>")
        $null = $htmlBuilder.AppendLine("</div></div>")
    }
    $null = $htmlBuilder.AppendLine("</div></div>")
}

# Client-Side Filtering Scripts
$null = $htmlBuilder.AppendLine(@"
</div>
<script>
    var envData = {};

    document.addEventListener('DOMContentLoaded', function() {
        var dcBlocks = document.querySelectorAll('.dc-block');
        var dcSelect = document.getElementById('dc-filter');
        var esxSelect = document.getElementById('esx-filter');
        var allEsxVersions = [];
        
        for (var i = 0; i < dcBlocks.length; i++) {
            var dcName = dcBlocks[i].getAttribute('data-dc');
            if (!dcName) continue;
            
            envData[dcName] = [];
            var opt = document.createElement('option');
            opt.value = dcName;
            opt.textContent = dcName;
            dcSelect.appendChild(opt);
            
            var clusterBlocks = dcBlocks[i].querySelectorAll('.cluster-block');
            for (var j = 0; j < clusterBlocks.length; j++) {
                var cName = clusterBlocks[j].getAttribute('data-cluster');
                if (cName && envData[dcName].indexOf(cName) === -1) {
                    envData[dcName].push(cName);
                }
            }
        }

        var hostItems = document.querySelectorAll('.host-item');
        for (var h = 0; h < hostItems.length; h++) {
            var esxVer = hostItems[h].getAttribute('data-esx');
            if (esxVer && allEsxVersions.indexOf(esxVer) === -1) {
                allEsxVersions.push(esxVer);
            }
        }
        allEsxVersions.sort();
        for (var v = 0; v < allEsxVersions.length; v++) {
            var optEsx = document.createElement('option');
            optEsx.value = allEsxVersions[v];
            optEsx.textContent = allEsxVersions[v];
            esxSelect.appendChild(optEsx);
        }

        populateClusterDropdown('all');
        populateHbaDropdowns();
    });

    function onDatacenterChange() {
        var selectedDC = document.getElementById('dc-filter').value;
        populateClusterDropdown(selectedDC);
        applyFilters();
    }

    function populateClusterDropdown(selectedDC) {
        var clusterSelect = document.getElementById('cluster-filter');
        clusterSelect.innerHTML = '<option value="all">All Clusters</option>';
        
        var clusters = [];
        if (selectedDC === 'all') {
            for (var dc in envData) {
                if (envData.hasOwnProperty(dc)) {
                    for (var i = 0; i < envData[dc].length; i++) {
                        if (clusters.indexOf(envData[dc][i]) === -1) {
                            clusters.push(envData[dc][i]);
                        }
                    }
                }
            }
        } else if (envData[selectedDC]) {
            clusters = envData[selectedDC].slice();
        }
        
        clusters.sort();
        for (var k = 0; k < clusters.length; k++) {
            var opt = document.createElement('option');
            opt.value = clusters[k];
            opt.textContent = clusters[k];
            clusterSelect.appendChild(opt);
        }
    }

    function applyFilters() {
        var dcVal = document.getElementById('dc-filter').value;
        var clusterVal = document.getElementById('cluster-filter').value;
        var esxVal = document.getElementById('esx-filter').value;
        var dcBlocks = document.querySelectorAll('.dc-block');
        
        for (var i = 0; i < dcBlocks.length; i++) {
            var dcName = dcBlocks[i].getAttribute('data-dc');
            var dcMatch = (dcVal === 'all' || dcVal === dcName);
            var visibleClustersInThisDC = 0;
            
            var clusterBlocks = dcBlocks[i].querySelectorAll('.cluster-block');
            for (var j = 0; j < clusterBlocks.length; j++) {
                var cName = clusterBlocks[j].getAttribute('data-cluster');
                var clusterMatch = (clusterVal === 'all' || clusterVal === cName);
                var visibleHostsInThisCluster = 0;

                var hostItems = clusterBlocks[j].querySelectorAll('.host-item');
                for (var h = 0; h < hostItems.length; h++) {
                    var hostEsx = hostItems[h].getAttribute('data-esx');
                    var esxMatch = (esxVal === 'all' || esxVal === hostEsx);

                    if (esxMatch) {
                        hostItems[h].style.display = 'flex';
                        visibleHostsInThisCluster++;
                    } else {
                        hostItems[h].style.display = 'none';
                    }
                }
                
                if (dcMatch && clusterMatch && visibleHostsInThisCluster > 0) {
                    clusterBlocks[j].style.display = 'block';
                    visibleClustersInThisDC++;
                } else {
                    clusterBlocks[j].style.display = 'none';
                }
            }
            
            if (dcMatch && visibleClustersInThisDC > 0) {
                dcBlocks[i].style.display = 'block';
            } else {
                dcBlocks[i].style.display = 'none';
            }
        }
    }

    function populateHbaDropdowns() {
        var rows = document.querySelectorAll('.hba-row');
        var clusters = [], types = [], pcis = [], models = [], drivers = [];

        for (var i = 0; i < rows.length; i++) {
            var c = rows[i].getAttribute('data-cluster');
            var t = rows[i].getAttribute('data-type');
            var p = rows[i].getAttribute('data-pci');
            var m = rows[i].getAttribute('data-model');
            var d = rows[i].getAttribute('data-driver');

            if (c && clusters.indexOf(c) === -1) clusters.push(c);
            if (t && types.indexOf(t) === -1) types.push(t);
            if (p && pcis.indexOf(p) === -1) pcis.push(p);
            if (m && models.indexOf(m) === -1) models.push(m);
            if (d && drivers.indexOf(d) === -1) drivers.push(d);
        }

        fillDropdown('hba-cluster-filter', clusters.sort());
        fillDropdown('hba-type-filter', types.sort());
        fillDropdown('hba-pci-filter', pcis.sort());
        fillDropdown('hba-model-filter', models.sort());
        fillDropdown('hba-driver-filter', drivers.sort());
    }

    function fillDropdown(elementId, items) {
        var select = document.getElementById(elementId);
        for (var i = 0; i < items.length; i++) {
            var opt = document.createElement('option');
            opt.value = items[i];
            opt.textContent = items[i];
            select.appendChild(opt);
        }
    }

    function applyHbaFilters() {
        var clusterVal = document.getElementById('hba-cluster-filter').value;
        var typeVal    = document.getElementById('hba-type-filter').value;
        var pciVal     = document.getElementById('hba-pci-filter').value;
        var modelVal   = document.getElementById('hba-model-filter').value;
        var driverVal  = document.getElementById('hba-driver-filter').value;

        var rows = document.querySelectorAll('.hba-row');
        var visibleCount = 0;

        for (var i = 0; i < rows.length; i++) {
            var rCluster = rows[i].getAttribute('data-cluster');
            var rType    = rows[i].getAttribute('data-type');
            var rPci     = rows[i].getAttribute('data-pci');
            var rModel   = rows[i].getAttribute('data-model');
            var rDriver  = rows[i].getAttribute('data-driver');

            var matchCluster = (clusterVal === 'all' || clusterVal === rCluster);
            var matchType    = (typeVal === 'all' || typeVal === rType);
            var matchPci     = (pciVal === 'all' || pciVal === rPci);
            var matchModel   = (modelVal === 'all' || modelVal === rModel);
            var matchDriver  = (driverVal === 'all' || driverVal === rDriver);

            if (matchCluster && matchType && matchPci && matchModel && matchDriver) {
                rows[i].style.display = '';
                visibleCount++;
            } else {
                rows[i].style.display = 'none';
            }
        }

        var counterEl = document.getElementById('hba-visible-count');
        if (counterEl) {
            counterEl.textContent = 'Showing ' + visibleCount + ' of ' + rows.length + ' adapters';
        }
    }

    function resetHbaFilters() {
        document.getElementById('hba-cluster-filter').value = 'all';
        document.getElementById('hba-type-filter').value = 'all';
        document.getElementById('hba-pci-filter').value = 'all';
        document.getElementById('hba-model-filter').value = 'all';
        document.getElementById('hba-driver-filter').value = 'all';
        applyHbaFilters();
    }

    function toggleSection(element) {
        element.classList.toggle('collapsed');
        var content = element.nextElementSibling;
        content.style.display = (content.style.display === 'none') ? 'block' : 'none';
    }

    function toggleAll(expand) {
        var titles = document.querySelectorAll('.collapsible-title');
        for (var i = 0; i < titles.length; i++) {
            var content = titles[i].nextElementSibling;
            if (expand) {
                titles[i].classList.remove('collapsed');
                content.style.display = 'block';
            } else {
                titles[i].classList.add('collapsed');
                content.style.display = 'none';
            }
        }
    }
</script>
</body>
</html>
"@)

$htmlBuilder.ToString() | Out-File -FilePath $SummaryOutputHtml -Encoding UTF8

Write-Host "`nRVTools Analysis Completed Successfully:" -ForegroundColor Green
Write-Host "  Unified Multi-Tab Excel Workbook : $CombinedExportXlsx" -ForegroundColor Cyan
Write-Host "  Interactive HTML Dashboard       : $SummaryOutputHtml`n" -ForegroundColor Cyan
