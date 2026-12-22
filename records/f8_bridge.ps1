# RunArchive F8 bridge.
# The mod writes records\.f8_signal when F8 is pressed; this hidden watcher opens viewer.html.
# Starting the browser here keeps the game from blocking on cmd.exe / start.
# Only one instance runs per Windows session (named mutex); it exits after 4 idle hours.

$ErrorActionPreference = 'SilentlyContinue'
try {
    $dir = $PSScriptRoot
    if (-not $dir) { $dir = Split-Path -Parent $MyInvocation.MyCommand.Path }
    # One watcher per mod folder (the same mod may be installed twice: local test copy + workshop copy)
    $h = 0
    foreach ($ch in $dir.ToCharArray()) { $h = ($h * 31 + [int]$ch) -band 0x7fffffff }
    $created = $false
    $mutex = New-Object System.Threading.Mutex($true, ('Local\RunArchiveF8_' + $h), [ref]$created)
    if (-not $created) { exit 0 }

    $sig = Join-Path $dir '.f8_signal'
    $viewer = Join-Path $dir 'viewer.html'

    $last = ''
    $idleSince = Get-Date
    while ($true) {
        if (Test-Path -LiteralPath $sig) {
            $item = Get-Item -LiteralPath $sig
            $t = $item.LastWriteTimeUtc.Ticks
            if ($t -ne $last) {
                $last = $t
                if (Test-Path -LiteralPath $viewer) {
                    Start-Process -FilePath $viewer
                }
                $idleSince = Get-Date
            }
        }
        if (((Get-Date) - $idleSince).TotalHours -gt 4) { break }
        Start-Sleep -Milliseconds 60
    }
} catch { }
