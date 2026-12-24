# 把对局记录导出成 records.js，供 viewer.html 读取。
# 记录格式为 TSV（每行一局），来源优先级：
#   1) runs.tsv（本目录，游戏内写入，需要 --luadebug）
#   2) <游戏目录>\data\runarchive\save1.dat（Mod 存档，兼容模式）
$ErrorActionPreference = "Stop"

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$game = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $here))
$tsvMod = Join-Path $here "runs.tsv"
$tsvSave = Join-Path $game "data\runarchive\save1.dat"
$out = Join-Path $here "records.js"

# 金色饰品在引擎里的 id 带 TRINKET_GOLDEN_FLAG(0x8000) 标记（如 32826 = 0x8000 | 58），
# 统一还原成基础 id，否则名字查不到（会显示 #SAMSONS_LOCK_NAME 这种本地化键）、图标也缺
function Convert-BaseTrinketId([int]$v) {
	if ($v -ge 0x8000 -and $v -lt 65536 -and ($v % 0x8000) -gt 0) { return $v - 0x8000 }
	return $v
}

$dat = $null
if (Test-Path -LiteralPath $tsvMod) { $dat = $tsvMod }
elseif (Test-Path -LiteralPath $tsvSave) { $dat = $tsvSave }

if (-not $dat) {
	Write-Host "没找到记录数据：" -ForegroundColor Yellow
	Write-Host "  $tsvMod"
	Write-Host "  $tsvSave"
	Write-Host "先在游戏里开启「记录对局」并完整打完一局。"
	# pause handled by export.bat
	exit 1
}

$lines = @(Get-Content -LiteralPath $dat -Encoding UTF8)
if ($lines.Count -lt 2) {
	Write-Host "记录文件里还没有对局。" -ForegroundColor Yellow
	# 仍然写一份空数据，避免页面读旧记录
	Set-Content -LiteralPath $out -Value ("window.ICONS = {};`nwindow.RECORDS = [];") -Encoding UTF8
	Write-Host "已写入空记录 -> $out" -ForegroundColor Green
	# pause handled by export.bat
	exit 0
}

$runs = @()
for ($i = 1; $i -lt $lines.Count; $i++) {
	$line = $lines[$i]
	if ([string]::IsNullOrWhiteSpace($line)) { continue }
	$f = $line -split "`t"
	if ($f.Count -lt 19) { continue }

	$items = @()
	if ($f.Count -ge 20 -and $f[19]) {
		foreach ($chunk in $f[19].Split("|")) {
			$p = $chunk.Split(":")
			if ($p.Count -ge 3) {
				$q = 0
				if ($p.Count -ge 4) { $q = [int]$p[3] }
				$k = 0
				if ($p.Count -ge 5) { $k = [int]$p[4] }
				$ow = ""
				if ($p.Count -ge 6) { $ow = [string]$p[5] }
				$items += [pscustomobject]@{ id = [int]$p[0]; name = $p[1]; count = [int]$p[2]; quality = $q; kind = $k; owner = $ow }
			}
		}
	}

	$bosses = @()
	if ($f.Count -ge 21 -and $f[20]) {
		foreach ($b in $f[20].Split("|")) {
			$parts = $b.Split("@")
			$bn = $parts[0]
			$bt = ""
			if ($parts.Count -ge 2) { $bt = $parts[1] }
			$btType = 0
			if ($parts.Count -ge 3) { $btType = [int]$parts[2] }
			$bs = 0
			if ($parts.Count -ge 4) { $bs = [int]$parts[3] }
			$bId = 0
			if ($parts.Count -ge 5) { $bId = [int]$parts[4] }
			$bosses += [pscustomobject]@{ name = $bn; time = $bt; type = $btType; sec = $bs; bid = $bId }
		}
	}

	$dateVal = ""
	if ($f.Count -ge 22) { $dateVal = $f[21] }
	$dayVal = 0
	if ($f.Count -ge 23) { $dayVal = [int]$f[22] }
	$durVal = 0
	if ($f.Count -ge 24) { $durVal = [int]$f[23] }
	$startChar = 0; if ($f.Count -ge 25) { $startChar = [int]$f[24] }
	$activeVal = 0; if ($f.Count -ge 26) { $activeVal = [int]$f[25] }
	$babyVal = 0;   if ($f.Count -ge 27) { $babyVal = [int]$f[26] }
	$heartsTotal = 0; if ($f.Count -ge 28) { $heartsTotal = [int]$f[27] }
	$routeVal = @()
	if ($f.Count -ge 29 -and $f[28]) { $routeVal = @($f[28].Split(">")) }
	$killerVal = ""
	if ($f.Count -ge 30) { $killerVal = $f[29] }
	$blackV = 0; if ($f.Count -ge 34) { $blackV = [double]$f[33] }
	$boneV = 0;  if ($f.Count -ge 35) { $boneV = [double]$f[34] }
	$rottenV = 0; if ($f.Count -ge 36) { $rottenV = [double]$f[35] }
	$shieldsVal = @()
	if ($f.Count -ge 32 -and $f[31]) { $shieldsVal = @($f[31].Split(",")) }
	$formsVal = @()
	if ($f.Count -ge 31 -and $f[30]) {
		$formsVal = @($f[30].Split(",") | ForEach-Object { [int]$_ })
	}

	$trinkets = @()
	if ($f.Count -ge 33 -and $f[32]) {
		foreach ($chunk in $f[32].Split("|")) {
			$p = $chunk.Split(":")
			if ($p.Count -ge 2) {
				$ow = ""
				if ($p.Count -ge 4) { $ow = [string]$p[3] }
				# 旧记录里金色饰品是带 0x8000 标记的 id（如 32826 = 0x8000 | 58）：还原基础 id 并保留「（金色）」后缀
				$rawTid = [int]$p[0]
				$gtag = ""
				if ($rawTid -ge 0x8000 -and $rawTid -lt 65536 -and ($rawTid % 0x8000) -gt 0) { $gtag = "（金色）" }
				$trinkets += [pscustomobject]@{ id = (Convert-BaseTrinketId $rawTid); name = $p[1]; owner = $ow; gtag = $gtag }
			}
		}
	}

	# 第 37-40 列：最终持有的饰品/主动/道具 id（逗号分隔）与种子串
	$finalTrinkets = @()
	if ($f.Count -ge 37 -and $f[36]) {
		$finalTrinkets = @($f[36].Split(",") | Where-Object { $_ -match '^\d+$' } | ForEach-Object { Convert-BaseTrinketId ([int]$_) })
	}
	$finalActives = @()
	if ($f.Count -ge 38 -and $f[37]) {
		$finalActives = @($f[37].Split(",") | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
	}
	$finalItems = @()
	if ($f.Count -ge 39 -and $f[38]) {
		$finalItems = @($f[38].Split(",") | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
	}
	# 旧版把主动道具也写进了 finalItems；主动道具单独在 finalActives 里
	if ($finalActives.Count -gt 0) {
		$finalItems = @($finalItems | Where-Object { $finalActives -notcontains $_ })
	}
	if ($f.Count -ge 3 -and $f[2] -eq "21") {
		# 堕化以撒 8 格换道具：反复换拿次数恒为 1
		foreach ($it in $items) { $it.count = 1 }
	}
	$seedStr = ""
	if ($f.Count -ge 40) { $seedStr = [string]$f[39] }
	# 第 41-42 列：第二份属性（雅各&以扫 的另一人 / 堕化拉撒路的另一形态）
	$altName = ""
	if ($f.Count -ge 41) { $altName = [string]$f[40] }
	$altStats = $null
	if ($f.Count -ge 42 -and $f[41]) {
		$av = $f[41].Split(",")
		if ($av.Count -ge 11) {
			$altStats = [pscustomobject]@{
				damage = $av[0]; tears = $av[1]; range = $av[2]; shotspeed = $av[3]
				speed = $av[4]; luck = $av[5]
				hearts = [double]$av[6]; soul = [double]$av[7]
				black = [double]$av[8]; bone = [double]$av[9]; rotten = [double]$av[10]
			}
		}
	}
	# 第 43 列：重掷历史（每次重掷用 & 分隔，每次是 | 分隔的 item chunk；kind=9 是饰品）
	$rerollLog = @()
	if ($f.Count -ge 43 -and $f[42]) {
		foreach ($seg in $f[42].Split("&")) {
			if (-not $seg) { continue }
			$entry = @()
			foreach ($chunk in $seg.Split("|")) {
				$p = $chunk.Split(":")
				if ($p.Count -ge 3) {
					$q = 0; if ($p.Count -ge 4) { $q = [int]$p[3] }
					$k = 0; if ($p.Count -ge 5) { $k = [int]$p[4] }
					$ow = ""; if ($p.Count -ge 6) { $ow = [string]$p[5] }
					$iid = [int]$p[0]
					if ($k -eq 9) { $iid = Convert-BaseTrinketId $iid }
					$entry += [pscustomobject]@{ id = $iid; name = $p[1]; count = [int]$p[2]; quality = $q; kind = $k; owner = $ow }
				}
			}
			if ($entry.Count -gt 0) { $rerollLog += ,$entry }
		}
	}

	$runs += [pscustomobject]@{
		time     = $f[0]
		date     = $dateVal
		day      = $dayVal
		duration = $durVal
		startChar = $startChar
		active = $activeVal
		baby = $babyVal
		heartsTotal = $heartsTotal
		route = $routeVal
		killer = $killerVal
		forms = $formsVal
		shields = $shieldsVal
		seed   = [long]$f[1]
		seedStr = $seedStr
		altName = $altName
		altStats = $altStats
		charId = [int]$f[2]
		char   = $f[3]
		mode   = $f[4]
		stage  = [int]$f[5]
		result = $f[6]
		streak = [int]$f[7]
		stats  = [pscustomobject]@{
			damage = $f[8]; tears = $f[9]; range = $f[10]; shotspeed = $f[11]
			speed = $f[12]; luck = $f[13]; hearts = $f[14]; soul = $f[15]
			coins = $f[16]; bombs = $f[17]; keys = $f[18]
			black = $blackV; bone = $boneV; rotten = $rottenV
		}
		items  = $items
		bosses = $bosses
		trinkets = $trinkets
		finalTrinkets = $finalTrinkets
		finalActives = $finalActives
		finalItems = $finalItems
		rerollLog = $rerollLog
	}
}

# 当日第几局：旧记录没有 day 字段，这里按日期从旧到新重新编号
$counts = @{}
for ($i = $runs.Count - 1; $i -ge 0; $i--) {
	$r = $runs[$i]
	if (-not $r.date) { $r.date = ($r.time -split '-')[0] }
	$d = [string]$r.date
	if (-not $counts.ContainsKey($d)) { $counts[$d] = 0 }
	$counts[$d] = $counts[$d] + 1
	if (-not $r.day -or $r.day -le 0) { $r.day = $counts[$d] }
}

# 旧记录里的名字是本地化键（#DARK_MATTER_NAME），用 id->中文 映射表回填
$nameMap = @{}
$mapPath = Join-Path $here "names_zh.json"
if (Test-Path -LiteralPath $mapPath) {
	$raw = Get-Content -LiteralPath $mapPath -Raw -Encoding UTF8 | ConvertFrom-Json
	foreach ($prop in $raw.items.PSObject.Properties) { $nameMap["item_" + $prop.Name] = $prop.Value }
	foreach ($prop in $raw.trinkets.PSObject.Properties) { $nameMap["trinket_" + $prop.Name] = $prop.Value }
}
foreach ($r in $runs) {
	foreach ($it in $r.items) {
		if ($it.name -like "#*" -and $nameMap.ContainsKey("item_" + [string]$it.id)) {
			$it.name = $nameMap["item_" + [string]$it.id]
		}
	}
	foreach ($t in $r.trinkets) {
		if ($t.name -like "#*" -and $nameMap.ContainsKey("trinket_" + [string]$t.id)) {
			$t.name = $nameMap["trinket_" + [string]$t.id]
		}
		if ($t.name -like "#*") {
			# 仍未翻译的本地化键（mod 饰品等）：去掉 # 与 _NAME，下划线换空格
			$t.name = (($t.name -replace '^#', '') -replace '_NAME$', '') -replace '_', ' '
		}
		if ($t.gtag -and "$($t.name)" -notlike "*（金色）*") { $t.name = "$($t.name)" + $t.gtag }
		if ($t.PSObject.Properties.Name -contains "gtag") { $t.PSObject.Properties.Remove("gtag") }
	}
	foreach ($it in $r.items) {
		if ($it.name -like "#*") {
			$it.name = (($it.name -replace '^#', '') -replace '_NAME$', '') -replace '_', ' '
		}
	}
}

$json = "["
for ($i = 0; $i -lt $runs.Count; $i++) {
	if ($i -gt 0) { $json += "," }
	$json += (ConvertTo-Json -InputObject $runs[$i] -Depth 8 -Compress)
}
$json += "]"

# 道具图标：从本机解包资源（优先）或游戏自带资源里按 id 复制，按需缓存。
$iconDirs = @(
	(Join-Path $game "extracted_resources\resources\gfx\items\collectibles"),
	(Join-Path $game "resources\gfx\items\collectibles")
)
$iconOut = Join-Path $here "icons"
New-Item -ItemType Directory -Force -Path $iconOut | Out-Null

$copied = 0
foreach ($r in $runs) {
	foreach ($it in $r.items) {
		if (-not $it.id) { continue }
		$dest = Join-Path $iconOut ("{0}.png" -f $it.id)
		if (Test-Path -LiteralPath $dest) { continue }
		$pattern = "collectibles_{0:D3}_*.png" -f [int]$it.id
		foreach ($d in $iconDirs) {
			if (-not (Test-Path -LiteralPath $d)) { continue }
			$f = Get-ChildItem -LiteralPath $d -Filter $pattern -ErrorAction SilentlyContinue | Select-Object -First 1
			if ($f) {
				Copy-Item -LiteralPath $f.FullName -Destination $dest
				$copied++
				break
			}
		}
	}
}
Write-Host "图标：新增 $copied 个（共 $(@(Get-ChildItem -LiteralPath $iconOut -Filter *.png).Count) 个）"

# 饰品图标：gfx/items/trinkets/trinkets_XXX_*.png
$trinketDirs = @(
	(Join-Path $game "extracted_resources\resources\gfx\items\trinkets"),
	(Join-Path $game "resources\gfx\items\trinkets")
)
$tCopied = 0
foreach ($r in $runs) {
	foreach ($t in $r.trinkets) {
		if (-not $t.id) { continue }
		$dest = Join-Path $iconOut ("trinket_{0}.png" -f $t.id)
		if (Test-Path -LiteralPath $dest) { continue }
		$pattern = "trinket_{0:D3}_*.png" -f [int]$t.id
		foreach ($d in $trinketDirs) {
			if (-not (Test-Path -LiteralPath $d)) { continue }
			$f = Get-ChildItem -LiteralPath $d -Filter $pattern -ErrorAction SilentlyContinue | Select-Object -First 1
			if ($f) { Copy-Item -LiteralPath $f.FullName -Destination $dest; $tCopied++; break }
		}
	}
 }
if ($tCopied -gt 0) { Write-Host "饰品图标：新增 $tCopied 个" }

# 图标内联为 base64：只内联本页真正用到的，避免 records.js 膨胀
$needed = @{}
$needed["heart_red"] = 1; $needed["heart_red_half"] = 1; $needed["heart_soul"] = 1
$needed["stat_damage"] = 1; $needed["stat_tears"] = 1; $needed["stat_range"] = 1
$needed["stat_shotspeed"] = 1; $needed["stat_speed"] = 1; $needed["stat_luck"] = 1
$needed["pick_coin"] = 1; $needed["pick_bomb"] = 1; $needed["pick_key"] = 1
foreach ($r in $runs) {
	$needed["char_" + [string]$r.charId] = 1
	foreach ($it in $r.items) { $needed[[string]$it.id] = 1 }
	foreach ($t in $r.trinkets) { $needed["trinket_" + [string]$t.id] = 1 }
	foreach ($b in $r.bosses) {
		if ($b.type) { $needed["boss_" + [string]$b.type] = 1 }
		if ($b.bid) { $needed["bossid_" + [string]$b.bid] = 1 }
	}
	foreach ($e in $r.rerollLog) {
		foreach ($it in $e) {
			if ([int]$it.kind -eq 9) { $needed["trinket_" + [string]$it.id] = 1 }
			else { $needed[[string]$it.id] = 1 }
		}
	}
}

$iconPairs = @()
foreach ($f in Get-ChildItem -LiteralPath $iconOut -Filter *.png) {
	if (-not $needed.ContainsKey($f.BaseName)) { continue }
	$b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($f.FullName))
	$iconPairs += ('"{0}":"data:image/png;base64,{1}"' -f $f.BaseName, $b64)
}
$iconsJs = "window.ICONS = {" + ($iconPairs -join ",") + "};"
Write-Host "内联图标：$($iconPairs.Count) 个"

Set-Content -LiteralPath $out -Value ($iconsJs + "`nwindow.RECORDS = " + $json + ";") -Encoding UTF8
Write-Host "已导出 $($runs.Count) 局 -> $out" -ForegroundColor Green
Start-Process (Join-Path $here "viewer.html")

