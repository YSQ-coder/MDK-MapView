@echo off
setlocal DisableDelayedExpansion
set "KBV_SCRIPT=%~f0"
set "KBV_INPUT=%~1"
set "KBV_LINKER_OUTPUT=%~2"
set "KBV_OPTION=%~3"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -Command "$source = [IO.File]::ReadAllText($env:KBV_SCRIPT); $body = [regex]::Split($source, '(?m)^# BEGIN POWERSHELL\r?$', 2)[1]; & ([scriptblock]::Create($body))"
exit /b %errorlevel%

# BEGIN POWERSHELL
$ErrorActionPreference = 'Stop'

# Usage: mdk-mapview.bat [project.uvprojx [linker-output] | image.map] [-s]
# In Keil After Build/Rebuild: .\mdk-mapview.bat "#P" "#L"
function Get-ProjectMap($projectPath, $linkerOutput) {
    $project = New-Object System.Xml.XmlDocument
    $project.Load($projectPath)
    $projectDirectory = [IO.Path]::GetDirectoryName($projectPath)
    $targets = @($project.SelectNodes('/Project/Targets/Target'))
    if ($linkerOutput) {
        $outputFile = [IO.Path]::GetFileName($linkerOutput)
        $targets = @($targets | Where-Object {
            $outputName = $_.TargetOption.TargetCommonOption.OutputName
            $outputFile -eq $outputName -or $outputFile -eq "$outputName.axf"
        })
        if ($targets.Count -gt 1 -and [IO.Path]::IsPathRooted($linkerOutput)) {
            $outputDirectory = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($linkerOutput))
            $targets = @($targets | Where-Object {
                $configured = [string]$_.TargetOption.TargetCommonOption.OutputDirectory
                $candidate = [IO.Path]::GetFullPath([IO.Path]::Combine($projectDirectory, $configured))
                $candidate.TrimEnd('\', '/') -eq $outputDirectory.TrimEnd('\', '/')
            })
        }
    }
    if ($targets.Count -eq 0) {
        throw "No matching target in $projectPath (linker output: '$linkerOutput'). Pass the exact .map path if needed."
    }

    $optionTargets = @()
    $optionsExtension = if ([IO.Path]::GetExtension($projectPath) -eq '.uvprojx') { '.uvoptx' } else { '.uvopt' }
    $optionsPath = [IO.Path]::ChangeExtension($projectPath, $optionsExtension)
    if ([IO.File]::Exists($optionsPath)) {
        $options = New-Object System.Xml.XmlDocument
        $options.Load($optionsPath)
        $optionTargets = @($options.SelectNodes('/*/Target'))
    }

    if ($targets.Count -gt 1) {
        # Multiple targets can share the same linker output name.
        $activeNames = @($optionTargets | Where-Object { $_.SelectSingleNode('.//IsCurrentTarget[text()="1"]') } | ForEach-Object { $_.TargetName })
        $targets = @($targets | Where-Object { $_.TargetName -in $activeNames })
        if ($targets.Count -ne 1) {
            throw 'Cannot select one target. Pass the exact .map path as the only argument.'
        }
    }

    $settings = $targets[0].TargetOption.TargetCommonOption
    if (-not $settings.OutputName) {
        throw "No OutputName in $projectPath."
    }
    $listingPath = [string]$settings.ListingPath
    # uVision can use the per-target ListingPath from its options file.
    $targetOptions = $optionTargets | Where-Object { $_.TargetName -eq $targets[0].TargetName } | Select-Object -First 1
    if ($targetOptions) {
        $listingOption = $targetOptions.SelectSingleNode('.//ListingPath')
        if ($listingOption -and $listingOption.InnerText) {
            $listingPath = $listingOption.InnerText
        }
    }
    $directory = [IO.Path]::Combine($projectDirectory, $listingPath)
    return [IO.Path]::GetFullPath([IO.Path]::Combine($directory, "$($settings.OutputName).map"))
}

function Format-MemorySize([UInt64]$bytes) {
    if ($bytes -gt 0) {
        if ($bytes % 1GB -eq 0) { return "$($bytes -shr 30) GB" }
        if ($bytes % 1MB -eq 0) { return "$($bytes -shr 20) MB" }
        if ($bytes % 1KB -eq 0) { return "$($bytes -shr 10) KB" }
    }
    return "$bytes B"
}

function Write-Region($region, $rowFormat) {
    $kind = if ($region.kind -eq 'Load') { 'Load' } else { 'Exec' }
    $used = [Convert]::ToUInt64($region.used, 16)
    $limit = [Convert]::ToUInt64($region.limit, 16)
    $usedSize = Format-MemorySize $used
    if ($limit -eq 0 -or $limit -eq [UInt32]::MaxValue -or $limit -eq [UInt64]::MaxValue) {
        $rowFormat -f $region.name, $kind, $region.base, $usedSize, '-', '-', ''
        return
    }

    $ratio = $used / $limit
    $width = 20
    $filled = [int][Math]::Min($width, [Math]::Round($width * $ratio))
    if ($used -gt 0 -and $filled -eq 0) { $filled = 1 }
    $bar = ('#' * $filled) + ('.' * ($width - $filled))
    $percent = (100 * $ratio).ToString('F2', [Globalization.CultureInfo]::InvariantCulture) + '%'
    $rowFormat -f $region.name, $kind, $region.base, $usedSize, (Format-MemorySize $limit), $percent, "[$bar]"
}

try {
    $inputPath = $env:KBV_INPUT
    $linkerOutput = $env:KBV_LINKER_OUTPUT
    $hideObjects = $env:KBV_OPTION -eq '-s'
    if (-not $env:KBV_OPTION) {
        if ($linkerOutput -eq '-s') {
            $hideObjects = $true
            $linkerOutput = $null
        } elseif (-not $linkerOutput -and $inputPath -eq '-s') {
            $hideObjects = $true
            $inputPath = $null
        }
    }

    if (-not $inputPath) {
        $projects = @(Get-ChildItem -LiteralPath (Get-Location).Path -File | Where-Object {
            $_.Extension -in '.uvprojx', '.uvproj'
        })
        if ($projects.Count -ne 1) {
            throw 'Specify a .uvprojx, .uvproj or .map path, or run from a folder with one Keil project.'
        }
        $inputPath = $projects[0].FullName
    }
    $inputPath = [IO.Path]::GetFullPath($inputPath)
    switch ([IO.Path]::GetExtension($inputPath)) {
        '.uvprojx' { $mapPath = Get-ProjectMap $inputPath $linkerOutput }
        '.uvproj'  { $mapPath = Get-ProjectMap $inputPath $linkerOutput }
        '.map'     { $mapPath = $inputPath }
        default    { throw 'Expected a Keil .uvprojx, .uvproj or armlink .map file.' }
    }
    if (-not [IO.File]::Exists($mapPath)) {
        throw "MAP not found: $mapPath. Enable Linker Listing in Keil and rebuild."
    }

    $regionPattern = '^\s*(?<kind>Load|Execution) Region\s+(?<name>.+?)\s+\((?:Exec\s+)?Base:\s*(?<base>0x[0-9a-f]+),\s*(?:Load base:\s*[^,]+,\s*)?Size:\s*(?<used>0x[0-9a-f]+),\s*Max:\s*(?<limit>0x[0-9a-f]+)\b'
    $objectPattern = '^\s*(?<code>\d+)\s+\d+\s+(?<ro>\d+)\s+(?<rw>\d+)\s+(?<zi>\d+)\s+\d+\s+(?<name>.+?)\s*$'
    $totalPattern = '^\s*Total\s+(?<kind>ROM|RW)\s+Size\s*\([^)]*\)\s+(?<size>\d+)\b'

    $regions = [Collections.Generic.List[hashtable]]::new()
    $objects = [Collections.Generic.List[string]]::new()
    $totals = @{}
    $inObjectTable = $false
    foreach ($line in [IO.File]::ReadLines($mapPath, [Text.Encoding]::Default)) {
        if ($line -match $regionPattern) {
            $regions.Add($Matches)
        } elseif ($line -match $totalPattern) {
            $totals[$Matches.kind] = [long]$Matches.size
        } elseif ($line -match '^\s*Code\s+\(inc\.\s*data\).*\bObject Name\s*$') {
            $inObjectTable = $true
        } elseif ($line -match '^\s*-{5,}\s*$') {
            $inObjectTable = $false
        } elseif ($inObjectTable -and $line -match $objectPattern) {
            $rom = [long]$Matches.code + [long]$Matches.ro + [long]$Matches.rw
            $ram = [long]$Matches.rw + [long]$Matches.zi
            if ($rom -gt 0 -or $ram -gt 0) {
                $objects.Add(('{0,10} {1,10} {2}' -f $rom, $ram, $Matches.name))
            }
        }
    }
    if ($regions.Count -eq 0 -and $totals.Count -eq 0 -and $objects.Count -eq 0) {
        throw "No armlink sizes or regions found in $mapPath. Enable Memory Map and Size Info in Keil."
    }

    ''
    "[Keil memory report] $mapPath"
    ''
    if (-not $hideObjects) {
        if ($objects.Count) {
            '{0,10} {1,10} {2}' -f 'ROM (B)', 'RAM (B)', 'Object'
            $objects
        } else {
            '[Note] No nonzero object sizes found. Check Size Info and LTO settings.'
        }
        ''
    }

    if ($totals.ContainsKey('ROM')) { 'Image ROM (Code + RO + RW): {0} B' -f $totals.ROM }
    if ($totals.ContainsKey('RW'))  { 'Image RAM (RW + ZI):       {0} B' -f $totals.RW }
    if ($totals.Count -lt 2) { '[Note] Image totals are incomplete. Enable Size Info in Keil.' }

    if ($regions.Count) {
        ''
        $nameWidth = [Math]::Max(13, ($regions | ForEach-Object { $_.name.Length } | Measure-Object -Maximum).Maximum)
        $rowFormat = "{0,-$nameWidth}  {1,-4}  {2,-10}  {3,12}  {4,12}  {5,9}  {6}"
        $rowFormat -f 'Memory region', 'View', 'Base', 'Used Size', 'Region Size', '%age Used', 'Usage'
        foreach ($region in $regions) { Write-Region $region $rowFormat }
    } else {
        '[Note] Region details are unavailable. Enable Memory Map in Keil.'
    }
    exit 0
} catch {
    [Console]::Error.WriteLine('[Keil memory report] ' + $_.Exception.Message)
    exit 1
}
