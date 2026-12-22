# RunArchive F8 bridge.
# The mod writes records\.f8_signal when F8 is pressed; this hidden watcher opens viewer.html.
# It writes a heartbeat to records\.f8_alive and exits by itself within ~2 seconds after the
# game process is gone, so no background process is left behind (a leftover child process makes
# Steam keep showing the game as "running"). Only one watcher runs per mod folder.

$ErrorActionPreference = 'SilentlyContinue'
$alive = $null
try {
    $dir = $PSScriptRoot
    if (-not $dir) { $dir = Split-Path -Parent $MyInvocation.MyCommand.Path }

    $h = 0
    foreach ($ch in $dir.ToCharArray()) { $h = ($h * 31 + [int]$ch) -band 0x7fffffff }
    $created = $false
    $mutex = New-Object System.Threading.Mutex($true, ('Local\RunArchiveF8_' + $h), [ref]$created)
    if (-not $created) { exit 0 }

    $exeName = 'isaac-ng'
    if ([System.Diagnostics.Process]::GetProcessesByName($exeName).Length -eq 0) { exit 0 }

    $sig = Join-Path $dir '.f8_signal'
    $alive = Join-Path $dir '.f8_alive'
    $viewer = Join-Path $dir 'viewer.html'

    [System.IO.File]::WriteAllText($alive, [string][DateTimeOffset]::UtcNow.ToUnixTimeSeconds())

    $last = [int64]0
    $i = 0
    while ($true) {
        if ([System.IO.File]::Exists($sig)) {
            $t = [System.IO.File]::GetLastWriteTimeUtc($sig).Ticks
            if ($t -ne $last) {
                $last = $t
                $lag = [int64](([DateTime]::UtcNow.Ticks - $t) / 10000)
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                if ([System.IO.File]::Exists($viewer)) {
                    Start-Process -FilePath $viewer
                }
                $sw.Stop()
                try {
                    [System.IO.File]::WriteAllText((Join-Path $dir '.f8_trace'), ("lagMs={0} startMs={1} atMs={2}" -f $lag, $sw.ElapsedMilliseconds, [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()))
                } catch { }
            }
        }
        $i++
        if ($i % 25 -eq 0) {
            [System.IO.File]::WriteAllText($alive, [string][DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
            if ([System.Diagnostics.Process]::GetProcessesByName($exeName).Length -eq 0) { break }
            if ($i -gt 900000) { break }
        }
        Start-Sleep -Milliseconds 80
    }
} catch { }
try { if ($alive) { [System.IO.File]::Delete($alive) } } catch { }
