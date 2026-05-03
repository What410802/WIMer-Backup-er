# tests/Archive.Tests.ps1
#Requires -Modules Pester
param([switch]$SkipCleanup)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ---- Global configuration (accessible everywhere) ----
$global:ProjectRoot     = Resolve-Path (Join-Path $PSScriptRoot '..')
$global:ArchiveSource   = Join-Path $global:ProjectRoot 'WIMer-Backup-er_ps1s\archive.ps1'
$global:TestCasesRoot   = Join-Path $PSScriptRoot 'TestCases'

# ---- Global helpers (will be callable inside Pester blocks) ----

function global:Initialize-TestCase($caseDir) {
    # Clean Dst\Archived
    $dstArchived = Join-Path $caseDir 'Dst\Archived'
    if (Test-Path $dstArchived) {
        Remove-Item (Join-Path $dstArchived "*") -Force -Recurse -ErrorAction SilentlyContinue
    } else {
        New-Item -ItemType Directory -Path $dstArchived -Force | Out-Null
    }

    # Remove map.json if exists
    $mapPath = Join-Path $caseDir 'Dst\ps1s\map.json'
    if (Test-Path $mapPath) { Remove-Item $mapPath -Force }

    # Copy archive.ps1 to dst/ps1s/
    $ps1Dest = Join-Path $caseDir 'Dst\ps1s\archive.ps1'
    # Use global variable
    # Copy-Item -Path $global:ArchiveSource -Destination $ps1Dest -Force
	New-Item -ItemType SymbolicLink -Path $ps1Dest -Target $global:ArchiveSource -Force | Out-Null

    # Ensure Src\Target and Src\Archived folders are clean
    $srcTarget   = Join-Path $caseDir 'Src\Target'
    $srcArchived = Join-Path $caseDir 'Src\Archived'
    foreach ($dir in $srcTarget, $srcArchived) {
        if (Test-Path $dir) {
            Remove-Item "$dir\*" -Recurse -Force -ErrorAction SilentlyContinue
        } else {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
    }
}

function global:Invoke-ArchiveScript($caseDir, [switch]$DryRun) {
    Push-Location (Join-Path $caseDir 'Dst\ps1s')
    try {
        if ($DryRun) {
            & .\archive.ps1 -DryRun *>&1 | Out-Null
        } else {
            & .\archive.ps1 *>&1 | Out-Null
        }
        return $LASTEXITCODE
    } finally {
        Pop-Location
    }
}

# Ensure 7z alias exists
if (-not (Get-Command '7z' -ErrorAction SilentlyContinue)) {
    $7zPath = Join-Path $env:ProgramFiles '7-Zip\7z.exe'
    if (Test-Path $7zPath) {
        Set-Alias 7z $7zPath -Scope Global
    } else {
        throw '7-Zip not found. Please install 7-Zip to run these tests.'
    }
}

# ---- Pester test suite ----
Describe 'archive.ps1 Integration Tests' {

    BeforeAll {
        # Create directories and places.json for all test cases
        $cases = 'TC1_Basic','TC2_Symlinks','TC3_SubDirs','TC4_Unicode','TC5_LongPath','TC6_MapUpdate','TC7_DryRun','TC8_Empty'
        foreach ($case in $cases) {
            $casePath = Join-Path $global:TestCasesRoot $case
            $null = New-Item -ItemType Directory -Force -Path $casePath\Src\Target, $casePath\Src\Archived, $casePath\Dst\ps1s, $casePath\Dst\Archived
            $places = @{ # Relative to archive.ps1
                src      = '../../Src'
                dst      = '..'
                target   = 'Target'
                archived = 'Archived'
            } | ConvertTo-Json
            Set-Content -Path (Join-Path $casePath 'Dst\ps1s\places.json') -Value $places -Encoding UTF8
        }
    }

    Context 'TC1: Basic backup' {
        BeforeEach {
            $caseDir = Join-Path $global:TestCasesRoot 'TC1_Basic'
            Initialize-TestCase $caseDir
            'Hello' | Set-Content (Join-Path $caseDir 'Src\Target\a.txt') -Encoding UTF8
        }
        It 'exits 0 and yields expected structure (manual check)' {
            $exitCode = Invoke-ArchiveScript $caseDir
            $exitCode | Should -Be 0
            Write-Host "Check TC1_Basic directory manually: a.wim created, a.txt moved & symlinked, map.json updated."
        }
    }

    Context 'TC2: Exclude existing symlinks' {
        BeforeEach {
            $caseDir = Join-Path $global:TestCasesRoot 'TC2_Symlinks'
            Initialize-TestCase $caseDir
            $srcTarget   = Join-Path $caseDir 'Src\Target'
            $srcArchived = Join-Path $caseDir 'Src\Archived'
            'already archived' | Set-Content (Join-Path $srcArchived 'existing.dat') -Encoding UTF8
            New-Item -ItemType SymbolicLink -Path (Join-Path $srcTarget 'existing.dat') -Target '..\Archived\existing.dat' -Force | Out-Null
            'new content' | Set-Content (Join-Path $srcTarget 'new.doc') -Encoding UTF8
        }
        It 'exits 0, only new.doc processed (manual check)' {
            $exitCode = Invoke-ArchiveScript $caseDir
            $exitCode | Should -Be 0
            Write-Host "Check TC2_Symlinks: new.doc moved, new.doc symlink created; existing.dat symlink untouched."
        }
    }

    Context 'TC3: Subdirectories' {
        BeforeEach {
            $caseDir = Join-Path $global:TestCasesRoot 'TC3_SubDirs'
            Initialize-TestCase $caseDir
            $sub = New-Item -ItemType Directory (Join-Path $caseDir 'Src\Target\sub') -Force
            'deep' | Set-Content (Join-Path $sub 'c.txt') -Encoding UTF8
        }
        It 'exits 0, sub directory mirrored in archived (manual check)' {
            $exitCode = Invoke-ArchiveScript $caseDir
            $exitCode | Should -Be 0
            Write-Host "Check TC3_SubDirs: c.txt placed under Archived\sub\c.txt with relative symlink."
        }
    }

    Context 'TC4: Unicode file names' {
        BeforeEach {
            $caseDir = Join-Path $global:TestCasesRoot 'TC4_Unicode'
            Initialize-TestCase $caseDir
            'русский текст' | Set-Content (Join-Path $caseDir 'Src\Target\中文файл.txt') -Encoding UTF8
        }
        It 'exits 0, unicode file handled (manual check)' {
            $exitCode = Invoke-ArchiveScript $caseDir
            $exitCode | Should -Be 0
            Write-Host "Check TC4_Unicode: unicode file moved and symlinked correctly."
        }
    }

    Context 'TC5: Long path' -Skip:(-not ($PSVersionTable.PSVersion.Major -ge 5 -or [Environment]::OSVersion.Version -ge [Version]'10.0.14393')) {
        BeforeEach {
            $caseDir = Join-Path $global:TestCasesRoot 'TC5_LongPath'
            Initialize-TestCase $caseDir
            $deep = Join-Path $caseDir 'Src\Target'
            1..15 | ForEach-Object { $deep = Join-Path $deep "a$_" }
            New-Item -ItemType Directory $deep -Force | Out-Null
            'long path' | Set-Content (Join-Path $deep 'long.txt') -Encoding UTF8
        }
        It 'exits 0, long path handled (manual check)' {
            $exitCode = Invoke-ArchiveScript $caseDir
            $exitCode | Should -Be 0
            Write-Host "Check TC5_LongPath: long path file successfully archived."
        }
    }

    Context 'TC6: Update existing map.json' {
        BeforeEach {
            $caseDir = Join-Path $global:TestCasesRoot 'TC6_MapUpdate'
            Initialize-TestCase $caseDir
            @{ 'old_file.txt' = '20200101T120000+0800.wim' } | ConvertTo-Json | Set-Content (Join-Path $caseDir 'Dst\ps1s\map.json') -Encoding UTF8
            'new data' | Set-Content (Join-Path $caseDir 'Src\Target\new_file.txt') -Encoding UTF8
        }
        It 'exits 0, preserves old entry, adds new (manual check)' {
            $exitCode = Invoke-ArchiveScript $caseDir
            $exitCode | Should -Be 0
            Write-Host "Check TC6_MapUpdate: map.json should have both old_file.txt and new_file.txt entries."
        }
    }

    Context 'TC7: DryRun mode' {
        BeforeEach {
            $caseDir = Join-Path $global:TestCasesRoot 'TC7_DryRun'
            Initialize-TestCase $caseDir
            'dry run test' | Set-Content (Join-Path $caseDir 'Src\Target\dry.txt') -Encoding UTF8
        }
        It 'exits 0, no file changes (manual check)' {
            $exitCode = Invoke-ArchiveScript $caseDir -DryRun
            $exitCode | Should -Be 0
            Write-Host "Check TC7_DryRun: no .wim, no symlink, no map.json update, file stays in Target."
        }
    }

    Context 'TC8: Empty Target' {
        BeforeEach {
            $caseDir = Join-Path $global:TestCasesRoot 'TC8_Empty'
            Initialize-TestCase $caseDir
            # target is intentionally empty
        }
        It 'exits 0, no action (manual check)' {
            $exitCode = Invoke-ArchiveScript $caseDir
            $exitCode | Should -Be 0
            Write-Host "Check TC8_Empty: no .wim or files produced."
        }
    }
}