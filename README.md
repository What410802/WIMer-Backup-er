# Incremental backup script

This small project aims to build a backup'er script for daily use or a long-term incremental backup demand. The main role is similar to rsync, etc., but it stores every increment in a separate package, and make it easy for the mobile side to decide which data are already backed up and can be deleted without concern, using symbolic/soft link technique. By default this script uses WIM format to archive things.

3 storage directories are involved:
- `"src/target"`: The mobile side, including normal files and symlinks created by this script.
- `"src/archived"`: The mobile backed-up folder, including normal files.
- `"dst/archived"`: The archive folder, including WIM archives.

Some other necessary files are:
- The script, `"dst/ps1s/archive.ps1"`.
- The indicator of what `"src"`, `"dst"`, `"target"`, and `"archived"` really are, `"dst/ps1s/places.json"`, of which `"dst"` is already implied by the script's location, but is still needed for consistency checking.
- `"dst/ps1s/map.json"` maps each backed-up file to the incremental package it is in, for manually retrieving, etc.

Usage: To initialize a backup destination, you need to make the directory structure as above, create and configure `places.json`, place `archive.ps1` to its place, make sure the source is ready, and finally run the script.


## Tests
For developers, if testing work is needed, you should also install (the latest) Pester package:

(If you have an older version of Pester installed, you may need to uninstall it using `Uninstall-Module -Name Pester`.)

`Install-Module -Name Pester -Force -SkipPublisherCheck`
<!-- (All of the branches above are needed!) -->

To run tests, open an Administrator PowerShell window, run `cd [project dir]`, and `Invoke-Pester .\tests\Archive.Tests.ps1`.