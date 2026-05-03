<#
.SYNOPSIS
	Incremental archiving: pack src/target to .wim, move new files to src/archived,
	create symlinks, and update map.json.
.DESCRIPTION
	This script reads configuration from ..\places.json (relative to script directory),
	packs all content (including symlinks) of src/target into a timestamped .wim file
	in dst/archived, then moves any normal files (excluding symlinks) to src/archived,
	replaces them with relative symbolic links, and records the mapping in dst/map.json.
.PARAMETER DryRun
	If specified, prints the actions that would be taken without performing them.
.EXAMPLE
	.\archive.ps1 -DryRun
#>
#Requires -RunAsAdministrator
param(
	[switch]$DryRun
)

$ErrorActionPreference = "Stop"

# Determine the script's directory (dst/ps1s/)
$ScriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$DstRoot     = Convert-Path (Join-Path $ScriptRoot "..")
$PlacesPath  = Join-Path $DstRoot "ps1s\places.json"
$MapPath     = Join-Path $DstRoot "ps1s\map.json"

# ---- Load configuration ----
if (-not (Test-Path $PlacesPath -PathType Leaf)) {
	Write-Error "Configuration file not found: $PlacesPath"
	exit 1
}
$config       = Get-Content -Path $PlacesPath -Raw | ConvertFrom-Json
$srcBase      = Convert-Path $config.src
$dstBase      = Convert-Path $config.dst
$targetName   = $config.target
$archivedName = $config.archived

# Check information consistency
if ($dstBase -ne $DstRoot) {
	Write-Error "Information about the path of dst/ does not consist: the script is at $($DstRoot); places.json says $($dstBase)"
	exit 2
}

# Build absolute paths
$srcTarget   = Join-Path $srcBase $targetName
$srcArchived = Join-Path $srcBase $archivedName
$dstArchived = Join-Path $dstBase $archivedName

# Verify that required directories exist
@(
	@{ Path = $srcTarget;   Name = "src/target" },
	@{ Path = $srcArchived; Name = "src/archived" },
	@{ Path = $dstArchived; Name = "dst/archived" }
) | ForEach-Object {
	if (-not (Test-Path $_.Path -PathType Container)) {
		Write-Error "$($_.Name) directory not found: $($_.Path)"
		exit 2
	}
}

# Generate timestamped .wim file name: YYYYMMDDTHHMMSS±HHMM.wim
$now          = Get-Date
$timeStr      = $now.ToString("yyyyMMddTHHmmss")
$offsetStr    = $now.ToString("zzz").Replace(":", "")   # e.g., +0800
$wimFileName  = "$timeStr$offsetStr.wim"
$wimPath      = Join-Path $dstArchived $wimFileName

# ------------------------------------------------------------------
# Step 1: Create WIM archive of src/target (including symlinks as links)
# ------------------------------------------------------------------
Write-Host "Creating archive: $wimFileName"
$7zArgs = @(
	"a",
	$wimPath,
	(Join-Path $srcTarget "*"),	# archive contents, not the folder itself
	"-mtc",						# store file creation time
	"-mta",						# store file last access time
	"-sni",						# store NTFS alternate data streams
	"-sns",						# store NTFS security info
	"-snh",						# store hard links as links
	"-snl",						# store symbolic links as links
	"-ssp",						# store file security
	"-ssw"						# store file last write time
)
if ($DryRun) {
	Write-Host "[DRY RUN] 7z $($7zArgs -join ' ')"
} else {
	Set-Alias 7z (Join-Path $env:ProgramFiles "7-Zip\7z.exe")
	& 7z $7zArgs
	if ($LASTEXITCODE -ne 0) {
		Write-Error "7z failed with exit code $LASTEXITCODE"
		exit 3
	}
}

# ------------------------------------------------------------------
# Step 2 & 3: Process normal files (exclude symbolic links)
#             - add to map.json
#             - move to src/archived
#             - create relative symlink in src/target
# ------------------------------------------------------------------
$normalFiles = @(Get-ChildItem -LiteralPath $srcTarget -Recurse -File | Where-Object { $_.LinkType -ne 'SymbolicLink' })

if ($normalFiles.Count -gt 0) {
	# Load existing map.json (PSCustomObject), preserving old entries
	$map = New-Object PSObject
	if (Test-Path $MapPath -PathType Leaf) {
		$existing = Get-Content -Path $MapPath -Raw | ConvertFrom-Json
		foreach ($prop in $existing.PSObject.Properties) {
			Add-Member -InputObject $map -MemberType NoteProperty -Name $prop.Name -Value $prop.Value -Force
		}
	}

	$wimBaseName = [System.IO.Path]::GetFileName($wimPath)

	foreach ($file in $normalFiles) {
		# Relative path from src/target (same structure as in src/archived)
		$relativePath = $file.FullName.Substring($srcTarget.Length).TrimStart([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
		if (-not $relativePath) { continue }

		# Add/new update map entry
		Add-Member -InputObject $map -MemberType NoteProperty -Name $relativePath -Value $wimBaseName -Force

		# Destination in src/archived
		$archivedFileFull = Join-Path $srcArchived $relativePath
		$archivedDir      = Split-Path $archivedFileFull -Parent

		# Compute relative symlink target: up to srcBase, then down into archived
		$upCount          = ($relativePath -split '[\\/]').Count
		$upString         = "..\" * $upCount
		$linkTargetRel    = "$upString$archivedName\$relativePath"

		if ($DryRun) {
			Write-Host "[DRY RUN] Move: $($file.FullName) -> $archivedFileFull"
			Write-Host "[DRY RUN] Symlink: $($file.FullName) -> $linkTargetRel"
		} else {
			# Ensure the archived directory exists
			if (-not (Test-Path $archivedDir -PathType Container)) {
				New-Item -ItemType Directory -Path $archivedDir -Force | Out-Null
			}
			# Move the file
			Move-Item -LiteralPath $file.FullName -Destination $archivedFileFull
			# Create symbolic link pointing to the new location
			New-Item -ItemType SymbolicLink -Path $file.FullName -Target $linkTargetRel -Force | Out-Null
		}
	}

	# Write updated map.json (UTF-8 without BOM)
	if (-not $DryRun) {
		$mapJson = $map | ConvertTo-Json -Depth 10
		[System.IO.File]::WriteAllText($MapPath, $mapJson, [System.Text.Encoding]::UTF8)
	}
	Write-Host "Processed $($normalFiles.Count) file(s)."
} else {
	Write-Host "No normal files to process."
}

if ($DryRun) {
	Write-Host "Dry run completed."
} else {
	Write-Host "Archiving completed successfully."
}
exit 0