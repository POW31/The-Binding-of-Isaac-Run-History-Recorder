-- Run Archive / 对局档案
-- 记录每一局的角色、面板、道具、Boss、路线、死亡原因与连胜，并用浏览器查看器展示。
-- 存档两处：Isaac.SaveData（没有 io 也能用）和 mod 目录 records/ 下的文件（runs.tsv / records.js / config.txt）。
--
-- 结构：
--   1. 目录定位与配置（resolveRecordDir / config.txt / MCM）
--   2. 存档读写（TSV 序列化，一行一局）
--   3. 对局缓冲与运行中采集（路线 / 道具 / Boss / 死因）
--   4. 结算与导出（viewer 数据、F8）
--   5. 菜单（MCM）与启动
-- 数据表（道具/饰品/Boss 中文名、楼层名）就近放在使用它们的逻辑旁边。

local mod = RegisterMod("RunArchive", 1)
local MOD_VERSION = "1.0.50"
-- 启动时打一行版本：排查时先确认日志里跑的是不是最新代码
Isaac.DebugString("[RunArchive] v" .. MOD_VERSION .. " loaded")

-- ==================== Config ====================
local function hasIo()
	return type(io) == "table" and io.open ~= nil
end

-- 自己的目录不写死：创意工坊安装时文件夹叫 <directory>_<id>（如 runarchive_123456），
-- 手动安装时叫 RunArchive。三个来源依次试：
--   1) debug.getinfo 里本文件的真实路径（最准，但 debug 库不一定有）
--   2) 扫 mods 目录，找名字带 runarchive 且含 records/viewer.html 的文件夹
--   3) 写死的两个常见目录名
local CHUNK_SOURCE = nil
if type(debug) == "table" and debug.getinfo then
	local okInfo, info = pcall(debug.getinfo, 1, "S")
	if okInfo and info then
		CHUNK_SOURCE = info.source
	end
end

local function resolveRecordDir()
	if not hasIo() then
		return nil
	end
	local function ok(dir)
		local f = io.open(dir .. "viewer.html", "r")
		if f then
			f:close()
			return true
		end
		return false
	end
	local cands = {}

	-- 1) 脚本自身路径（优先直接验证，命中就不必再 spawn cmd 扫 mods 目录）
	if type(CHUNK_SOURCE) == "string" and CHUNK_SOURCE ~= "" then
		local src = CHUNK_SOURCE:gsub("^@", ""):gsub("\\", "/")
		local dir = src:match("^(.*)/[^/]+$")
		if dir and dir:lower():find("mods", 1, true) then
			if ok(dir .. "/records/") then
				return dir .. "/records/"
			end
			cands[#cands + 1] = dir .. "/records/"
		end
	end

	-- 2) 列 mods 目录
	local okPipe, pipe = pcall(io.popen, 'dir /b /ad "mods" 2>nul')
	if okPipe and pipe then
		for line in pipe:lines() do
			line = tostring(line):gsub("^%s+", ""):gsub("%s+$", "")
			if line ~= "" and line:lower():find("runarchive", 1, true) then
				cands[#cands + 1] = "mods/" .. line .. "/records/"
			end
		end
		pipe:close()
	end

	-- 3) 兜底
	cands[#cands + 1] = "mods/RunArchive/records/"
	cands[#cands + 1] = "mods/runarchive/records/"
	for _, dir in ipairs(cands) do
		if ok(dir) then
			return dir
		end
	end
	return nil
end

local RECORD_DIR = resolveRecordDir() or "mods/RunArchive/records/"

local state = {
	enabled = true,      -- 新装默认开启；MCM 里可关
	streak = 0,
	runs = {},          -- newest first, capped
}
local MCM_CAT = "对局档案"
local MCM_KEY = "RecordRuns"

local DEFAULT_LIMIT = 2000    -- runs kept in the save; adjustable in MCM ("保留局数")
local CONFIG_FILE = RECORD_DIR .. "config.txt"

-- 不装 Mod Config Menu 也能改设置：records/config.txt（改完重启游戏生效）
-- enabled=1/0  retain=50..10000
local fileConfig = {}

local function loadConfigFile()
	fileConfig = {}
	if not hasIo() then
		return false
	end
	local found = false
	pcall(function()
		local f = io.open(CONFIG_FILE, "r")
		if not f then
			return
		end
		found = true
		for line in f:lines() do
			line = tostring(line):gsub("#.*$", "")
			local k, v = line:match("^%s*(%w+)%s*=%s*(%S+)%s*$")
			if k == "enabled" then
				if v == "1" or v == "true" or v == "on" then
					fileConfig.enabled = true
				elseif v == "0" or v == "false" or v == "off" then
					fileConfig.enabled = false
				end
			elseif k == "retain" then
				local n = tonumber(v)
				if n and n >= 50 then
					fileConfig.retain = math.floor(math.min(n, 10000))
				end
			end
		end
		f:close()
	end)
	return found
end

-- 保留局数：MCM 优先，其次 config.txt，最后默认值
local function currentRetain()
	if ModConfigMenu and ModConfigMenu.Config and ModConfigMenu.Config[MCM_CAT] then
		local configured = tonumber(ModConfigMenu.Config[MCM_CAT].Retain)
		if configured and configured >= 50 then
			return math.floor(configured)
		end
	end
	local n = tonumber(state.retain)
	if n and n >= 50 then
		return math.floor(math.min(n, 10000))
	end
	return DEFAULT_LIMIT
end

local function writeConfigFile()
	if not hasIo() then
		return
	end
	pcall(function()
		local f = io.open(CONFIG_FILE, "w")
		if not f then
			return
		end
		f:write("# 对局档案 设置（改完重启游戏生效）\n")
		f:write("# enabled: 1 记录对局 / 0 关闭\n")
		f:write("# retain: 保留局数，50-10000\n")
		f:write("enabled=" .. (state.enabled and "1" or "0") .. "\n")
		f:write("retain=" .. tostring(currentRetain()) .. "\n")
		f:close()
	end)
end

local function hasOs()
	return type(os) == "table" and os.execute ~= nil
end

-- 毫秒时钟：Repentance / Repentance+ 都有 Isaac.GetTime；万一旧版本没有则退回 os.time / 帧数，
-- 避免非 Plus 的忏悔版在结算或拾取时因为 nil 调用报错。
local function nowMs()
	if Isaac.GetTime then
		local ok, t = pcall(Isaac.GetTime)
		if ok and type(t) == "number" then return t end
	end
	if os and os.time then
		local ok, t = pcall(os.time)
		if ok and type(t) == "number" then return t * 1000 end
	end
	return math.floor((Isaac.GetFrameCount() or 0) * 1000 / 60)
end

-- Minimal JSON writer. The engine's json.encode threw on our table ("save encode failed"),
-- so keep our own: only what we actually store (strings, numbers, booleans, arrays,
-- string-keyed objects). UTF-8 is written raw, which JSON allows.
local function jsonString(str)
	str = tostring(str)
	str = str:gsub("\\", "\\\\"):gsub('"', '\\"')
	str = str:gsub("%c", function(c)
		if c == "\n" then return "\\n" end
		if c == "\r" then return "\\r" end
		if c == "\t" then return "\\t" end
		return string.format("\\u%04x", c:byte())
	end)
	return '"' .. str .. '"'
end

local function encodeValue(value, out)
	local kind = type(value)
	if kind == "nil" then
		out[#out + 1] = "null"
	elseif kind == "boolean" then
		out[#out + 1] = value and "true" or "false"
	elseif kind == "number" then
		out[#out + 1] = string.format("%.14g", value)
	elseif kind == "string" then
		out[#out + 1] = jsonString(value)
	elseif kind == "table" then
		local count = #value
		if count > 0 then
			out[#out + 1] = "["
			for i = 1, count do
				if i > 1 then out[#out + 1] = "," end
				encodeValue(value[i], out)
			end
			out[#out + 1] = "]"
		else
			out[#out + 1] = "{"
			local first = true
			for k, v in pairs(value) do
				if type(k) == "string" or type(k) == "number" then
					if not first then out[#out + 1] = "," end
					first = false
					out[#out + 1] = jsonString(tostring(k)) .. ":"
					encodeValue(v, out)
				end
			end
			out[#out + 1] = "}"
		end
	else
		out[#out + 1] = "null"
	end
end

local function encodeJson(value)
	local out = {}
	encodeValue(value, out)
	return table.concat(out)
end

local writeViewerData   -- forward declaration: finalizeRun uses it before its body
local pushRoute         -- forward declaration: beginRun (below) calls it before its body
local refreshEnabled    -- forward declaration: POST_GAME_STARTED calls it before its body
local finalizeRun       -- forward declaration: POST_GAME_STARTED (中断) uses it before its body
local captureSnapshot   -- forward declaration: POST_UPDATE / PRE_GAME_EXIT use it before its body
local pendingPickups    -- forward declaration: beginRun clears pending pickup queue (holds player refs)
local panel             -- forward declaration: finalizeRun subtracts time spent in the F7 panel
local run = nil         -- forward declaration: current run being recorded（正式赋值见 beginRun 附近）
local checkReroll       -- forward declaration: POST_UPDATE calls it after each snapshot
local persistActiveRun  -- forward declaration: 局中持久化（防崩溃/强退后「继续游戏」丢前半局）
local restoreActiveRun  -- forward declaration: POST_GAME_STARTED(继续) 时恢复局中状态
local rerollPendingFrames = 0   -- MC_USE_ITEM 用了 D4 / D100 / D Infinity 之后的窗口（帧）

-- 名字要进 TSV：制表符/换行/分隔符会把行结构撑坏，统一压平
local function flat(text)
	text = tostring(text or "")
	text = text:gsub("[\t\r\n]+", " "):gsub("[|>@]", " ")
	return text
end

-- Persistence is a plain TSV blob: the engine's json lib refused to encode our table, and
-- we need it readable back without any JSON parser. One line per run, then two trailing
-- columns for items ("id:name:count|...") and bosses ("a|b").
-- 第二份属性（雅各&以扫的另一人 / 堕化拉撒路的另一形态）：
-- 写成 11 个逗号分隔值：damage,tears,range,shotspeed,speed,luck,hearts,soul,black,bone,rotten
local function packAltStats(st)
	if type(st) ~= "table" then return "" end
	local keys = { "damage", "tears", "range", "shotspeed", "speed", "luck",
		"hearts", "soul", "black", "bone", "rotten" }
	local out = {}
	for i, k in ipairs(keys) do
		out[i] = flat(st[k] ~= nil and tostring(st[k]) or "")
	end
	return table.concat(out, ",")
end

local function unpackAltStats(s)
	if type(s) ~= "string" or s == "" then return nil end
	local vals = {}
	for v in (s .. ","):gmatch("(.-),") do vals[#vals + 1] = v end
	if #vals < 6 then return nil end
	local keys = { "damage", "tears", "range", "shotspeed", "speed", "luck",
		"hearts", "soul", "black", "bone", "rotten" }
	local out = {}
	for i, k in ipairs(keys) do
		local v = vals[i]
		if i >= 7 then out[k] = tonumber(v) or 0 else out[k] = v or "" end
	end
	return out
end

local function serialize()
	local lines = { string.format("RA1\t%d\t%d", state.enabled and 1 or 0, state.streak or 0) }
	for _, r in ipairs(state.runs or {}) do
		local st = r.stats or {}
		local row = {
			r.time or "", r.seed or 0, r.charId or 0, r.char or "", r.mode or "",
			r.stage or 0, r.result or "", r.streak or 0,
			st.damage or "", st.tears or "", st.range or "", st.shotspeed or "",
			st.speed or "", st.luck or "", st.hearts or "", st.soul or "",
			st.coins or "", st.bombs or "", st.keys or "",
		}
		local items = {}
		for _, it in ipairs(r.items or {}) do
			local chunk = tostring(it.id) .. ":" .. flat(it.name) .. ":" .. tostring(it.count or 1)
				.. ":" .. tostring(it.quality or 0) .. ":" .. tostring(it.kind or 0)
			local owner = tostring(it.owner or "")
			if owner ~= "" then chunk = chunk .. ":" .. owner end
			items[#items + 1] = chunk
		end
		local bosses = {}
		for _, b in ipairs(r.bosses or {}) do
			bosses[#bosses + 1] = tostring(b)
		end
		lines[#lines + 1] = table.concat(row, "\t") .. "\t" .. table.concat(items, "|")
			.. "\t" .. table.concat(bosses, "|")
			.. "\t" .. tostring(r.date or "") .. "\t" .. tostring(r.day or 0)
			.. "\t" .. tostring(r.duration or 0)
			.. "\t" .. tostring(r.startChar or 0)
			.. "\t" .. tostring(r.active or 0)
			.. "\t" .. tostring(r.baby or 0)
			.. "\t" .. tostring(r.heartsTotal or 0)
			.. "\t" .. table.concat(r.route or {}, ">")
			.. "\t" .. flat(r.killer or "")
			.. "\t" .. table.concat(r.forms or {}, ",")
			.. "\t" .. table.concat(r.shields or {}, ",")
			.. "\t" .. (function()
				local list = {}
				for _, t in ipairs(r.trinkets or {}) do
					local chunk = tostring(t.id) .. ":" .. flat(t.name) .. ":1"
					local owner = tostring(t.owner or "")
					if owner ~= "" then chunk = chunk .. ":" .. owner end
					list[#list + 1] = chunk
				end
				return table.concat(list, "|")
			end)()
			.. "\t" .. tostring(st.black or 0)
			.. "\t" .. tostring(st.bone or 0)
			.. "\t" .. tostring(st.rotten or 0)
			.. "\t" .. table.concat(r.finalTrinkets or {}, ",")
			.. "\t" .. table.concat(r.finalActives or {}, ",")
			.. "\t" .. table.concat(r.finalItems or {}, ",")
			.. "\t" .. flat(r.seedStr or "")
			.. "\t" .. flat(r.altName or "")
			.. "\t" .. flat(packAltStats(r.altStats))
			.. "\t" .. (function()
				-- 第 43 列：重掷历史（每次重掷的记录用 & 分隔，条目用 | 分隔的 item chunk）
				local segs = {}
				for _, entry in ipairs(r.rerollLog or {}) do
					local chunks = {}
					for _, it in ipairs(entry) do
						local chunk = tostring(it.id) .. ":" .. (flat(it.name):gsub("&", " ")) .. ":" .. tostring(it.count or 1)
							.. ":" .. tostring(it.quality or 0) .. ":" .. tostring(it.kind or 0)
						local owner = tostring(it.owner or "")
						if owner ~= "" then chunk = chunk .. ":" .. owner end
						chunks[#chunks + 1] = chunk
					end
					segs[#segs + 1] = table.concat(chunks, "|")
				end
				return table.concat(segs, "&")
			end)()
	end
	return table.concat(lines, "\n")
end

local function splitFields(line)
	local out = {}
	for field in (line .. "\t"):gmatch("(.-)\t") do
		out[#out + 1] = field
	end
	return out
end

-- 金色饰品在引擎里的 id = 基础 TrinketType | TRINKET_GOLDEN_FLAG(0x8000)，例如 32826 = 0x8000 | 58。
-- 记录、查名字/图标、比对是否持有都必须用基础 id，否则：
--   ① 名字查不到，退回 ItemConfig 里的原始本地化键（界面上显示 #SAMSONS_LOCK_NAME 这种「编码」）；
--   ② 图标 trinket_32826 不存在，显示空白；
--   ③ 最终持有 / 拾取去重对不上同一个饰品。
local TRINKET_GOLDEN_FLAG = 0x8000

local function trinketBaseId(id)
	id = tonumber(id) or 0
	if id >= TRINKET_GOLDEN_FLAG and id < 65536 and (id % TRINKET_GOLDEN_FLAG) > 0 then
		return id - TRINKET_GOLDEN_FLAG, true
	end
	return id, false
end

local stateSanitized = false   -- 读档时清掉了旧版假道具，需要回写

local function isBogusItemName(id, name)
	return name == ("道具" .. tostring(id))
end

-- 独立 Boss 房（会召唤小 Boss 的）：旧记录里名字被拼成「本体+小 Boss+…」，
-- 读档时只保留本体名字。双 Boss 房（两个都是本体）不在此列，不受影响。
local SOLO_BOSS_NAMES = { "超级撒但", "精神错乱", "祸兽" }

-- 道具 chunk 解析（items 列 / 重掷列共用）：id:name:count:quality:kind[:owner]
local function parseItemChunk(chunk)
	local id, name, count, quality, kind, owner = chunk:match("^(%-?%d+):(.-):(%d+):(%d+):(%d+):([%a]+)$")
	if not id then
		id, name, count, quality, kind = chunk:match("^(%-?%d+):(.-):(%d+):(%d+):(%d+)$")
	end
	if not id then
		id, name, count, quality = chunk:match("^(%-?%d+):(.-):(%d+):(%d+)$")
	end
	if not id then
		id, name, count = chunk:match("^(%-?%d+):(.-):(%d+)$")
	end
	if not id then return nil end
	return { id = tonumber(id), name = name, count = tonumber(count) or 1,
		quality = tonumber(quality) or 0, kind = tonumber(kind) or 0,
		owner = tostring(owner or "") }
end

-- 第 43 列：重掷历史。每次重掷用 & 分隔，每次是 | 分隔的道具 chunk
local function parseRerollLog(raw)
	local log = {}
	for seg in tostring(raw or ""):gmatch("[^&]+") do
		local entry = {}
		for chunk in seg:gmatch("[^|]+") do
			local it = parseItemChunk(chunk)
			if it then
				if it.kind == 9 then
					-- 重掷记录里的饰品也可能是金色饰品（带 0x8000 标记）
					local base = trinketBaseId(it.id)
					if base ~= it.id then
						it.id = base
						stateSanitized = true
					end
				end
				entry[#entry + 1] = it
			end
		end
		if #entry > 0 then log[#log + 1] = entry end
	end
	return log
end

local function deserialize(data)
	state.runs = {}
	local first = true
	for line in data:gmatch("[^\r\n]+") do
		local f = splitFields(line)
		if first then
			first = false
			if f[1] == "RA1" then
				state.enabled = f[2] == "1"
				state.streak = tonumber(f[3]) or 0
			end
		else
			if #f >= 19 then
				local items = {}
				local bogusIds = {}
				local rowCharId = tonumber(f[3]) or 0
				for chunk in (f[20] or ""):gmatch("[^|]+") do
					local id, name, count, quality, kind, owner = chunk:match("^(%-?%d+):(.-):(%d+):(%d+):(%d+):([%a]+)$")
					if not id then
						id, name, count, quality, kind = chunk:match("^(%-?%d+):(.-):(%d+):(%d+):(%d+)$")
					end
					if not id then
						id, name, count, quality = chunk:match("^(%-?%d+):(.-):(%d+):(%d+)$")
					end
					if not id then
						id, name, count = chunk:match("^(%-?%d+):(.-):(%d+)$")
					end
					if id then
						if isBogusItemName(id, name) then
							-- 旧版 1..900 盲查 HasCollectible 造出来的假道具（只有「道具8xx」这种兜底名）
							bogusIds[tonumber(id)] = true
							stateSanitized = true
						else
							local cnt = tonumber(count) or 1
							-- 堕化以撒（21）：8 格道具栏反复换道具产生的 ×2/×5 次数纠正为 1
							if rowCharId == 21 and cnt ~= 1 then
								cnt = 1
								stateSanitized = true
							end
							items[#items + 1] = { id = tonumber(id), name = name, count = cnt,
								quality = tonumber(quality) or 0, kind = tonumber(kind) or 0,
								owner = tostring(owner or "") }
						end
					end
				end
				local bosses = {}
				for chunk in (f[21] or ""):gmatch("[^|]+") do
					local bname, rest = chunk:match("^([^@]*)@(.*)$")
					if bname and bname:find("+", 1, true) then
						for _, keep in ipairs(SOLO_BOSS_NAMES) do
							if bname:find(keep, 1, true) then
								chunk = keep .. "@" .. rest
								stateSanitized = true
								break
							end
						end
					end
					-- 注：0 秒 Boss（debug 秒杀 / 速杀）是真实记录，不再清理；新逻辑下空 Boss 房路过本来就不会记
					bosses[#bosses + 1] = chunk
				end
				local activeSet = {}
				local finalActivesVal = (function()
					local list = {}
					for seg in tostring(f[38] or ""):gmatch("%d+") do
						local v = tonumber(seg)
						if v and not bogusIds[v] then
							list[#list + 1] = v
							activeSet[v] = true
						end
					end
					return list
				end)()
				local finalItemsVal = (function()
					local list = {}
					for seg in tostring(f[39] or ""):gmatch("%d+") do
						local v = tonumber(seg)
						if v and not bogusIds[v] then
							if activeSet[v] then
								stateSanitized = true     -- 旧版把主动道具也塞进了最终持有被动
							else
								list[#list + 1] = v
							end
						end
					end
					return list
				end)()
				state.runs[#state.runs + 1] = {
					time = f[1], seed = tonumber(f[2]) or 0, charId = tonumber(f[3]) or 0,
					char = f[4], mode = f[5], stage = tonumber(f[6]) or 0,
					result = f[7], streak = tonumber(f[8]) or 0,
					stats = {
						damage = f[9], tears = f[10], range = f[11], shotspeed = f[12],
						speed = f[13], luck = f[14], hearts = f[15], soul = f[16],
						coins = f[17], bombs = f[18], keys = f[19],

					},
					items = items, bosses = bosses,
					trinkets = (function()
						local list = {}
						for chunk in (f[33] or ""):gmatch("[^|]+") do
							local id, name, owner = chunk:match("^(%d+):(.*):%d+:([%a]+)$")
							if not id then
								id, name = chunk:match("^(%d+):(.*):%d+$")
							end
							if id then
								local rawTrinket = tonumber(id)
								local base, golden = trinketBaseId(rawTrinket)
								if base ~= rawTrinket then
									stateSanitized = true   -- 旧记录里的金色饰品（带 0x8000 标记）还原成基础 id
								end
								list[#list + 1] = { id = base, name = name,
									owner = tostring(owner or ""), golden = golden }
							end
						end
						return list
					end)(),
					date = f[22] or "", day = tonumber(f[23]) or 0,
					duration = tonumber(f[24]) or 0,
					startChar = tonumber(f[25]) or 0,
					active = tonumber(f[26]) or 0,
					baby = tonumber(f[27]) or 0,
					heartsTotal = tonumber(f[28]) or 0,
					route = (function()
						local list = {}
						for seg in (f[29] or ""):gmatch("[^>]+") do list[#list + 1] = seg end
						return list
					end)(),
					killer = f[30] or "",
					shields = (function()
						local list = {}
						for seg in (f[32] or ""):gmatch("[^,]+") do list[#list + 1] = seg end
						return list
					end)(),
					black = tonumber(f[34]) or 0, bone = tonumber(f[35]) or 0,
					rotten = tonumber(f[36]) or 0,
					finalTrinkets = (function()
						local list = {}
						for seg in tostring(f[37] or ""):gmatch("%d+") do
							local v = tonumber(seg)
							local base = trinketBaseId(v)
							if base ~= v then stateSanitized = true end
							list[#list + 1] = base
						end
						return list
					end)(),
					finalActives = finalActivesVal,
					finalItems = finalItemsVal,
					seedStr = f[40] or "",
					altName = f[41] or "",
					altStats = unpackAltStats(f[42] or ""),
					rerollLog = parseRerollLog(f[43] or ""),
					forms = (function()
						local list = {}
						for seg in (f[31] or ""):gmatch("%d+") do list[#list + 1] = tonumber(seg) end
						return list
					end)(),
				}
			end
		end
	end
end

-- ==================== 局中活动存档（.active_run） ====================
-- 为什么需要：游戏崩溃 / 进程被强杀 / 直接关窗口时不会有 POST_GAME_END，
-- 重新打开点「继续游戏」时 POST_GAME_STARTED(isContinued=true) 触发，但内存里的 run 已经没了。
-- 旧逻辑会当成新局从当前楼层重新开始记：前面的楼层路线、Boss、重掷历史全丢，时长也从「继续」那刻算起。
-- 现在每局进行中把 run（含路线/道具/Boss/重掷/已用时长）写到 records/.active_run，
-- 继续游戏时读回来接着记；正常结算或判定为「中断」后删掉这个文件。
local activeRun = { file = RECORD_DIR .. ".active_run", tag = "RA_ACTIVE", dirty = false, lastWriteMs = -100000 }

local function activeView()
	if not run then return nil end
	local view = {}
	for k, v in pairs(run) do view[k] = v end
	-- 把最近一次快照里的最终持有/面板数据也带上，恢复后即使用「中断」结算也有内容
	local snap = run.snap
	if snap then
		view.finalTrinkets = snap.finalTrinkets
		view.finalActives = snap.finalActives
		view.finalItems = snap.finalItems
		view.stats = snap.stats
		view.altName = snap.altName or run.altName
		view.altStats = snap.altStats or run.altStats
		view.active = snap.active or 0
		view.baby = snap.baby or 0
		view.heartsTotal = snap.heartsTotal or 0
		view.forms = snap.forms or {}
		view.shields = snap.shields or {}
		view.stage = snap.stage or run.stage
	end
	return view
end

persistActiveRun = function()
	if not run or not hasIo() then return end
	local pms = tonumber(run.pausedMs) or 0
	if panel and panel.open and panel.openedMs then
		pms = pms + math.max(0, nowMs() - panel.openedMs)
	end
	local activeMs = math.max(0, nowMs() - (run.startMs or nowMs()) - pms)
	local view = activeView()
	-- 复用 runs.tsv 的序列化器：只临时塞入这一局
	local savedRuns = state.runs
	state.runs = { view }
	local ok, blob = pcall(serialize)
	state.runs = savedRuns
	if not ok or type(blob) ~= "string" then return end
	pcall(function()
		local f = io.open(activeRun.file, "w")
		if f then
			f:write(activeRun.tag .. "\tv1\t" .. string.format("%d", math.floor(activeMs))
				.. "\t" .. string.format("%d", math.floor(pms)) .. "\n")
			f:write(blob)
			f:close()
		end
	end)
	activeRun.dirty = false
	activeRun.lastWriteMs = nowMs()
end

local function clearActiveRun()
	if hasIo() then
		pcall(function() os.remove(activeRun.file) end)
	end
end

restoreActiveRun = function()
	if run then return true end
	if not hasIo() then return false end
	local raw = nil
	pcall(function()
		local f = io.open(activeRun.file, "r")
		if f then
			raw = f:read("*a")
			f:close()
		end
	end)
	if not raw or raw == "" then return false end
	local firstLine, rest = raw:match("^([^\r\n]*)\r?\n(.*)$")
	if not firstLine or not rest then return false end
	local hf = splitFields(firstLine)
	if hf[1] ~= activeRun.tag then return false end
	local activeMs = tonumber(hf[3]) or 0
	local pausedMs = tonumber(hf[4]) or 0
	local savedRuns, savedEnabled, savedStreak = state.runs, state.enabled, state.streak
	state.runs = {}
	local ok = pcall(deserialize, rest)
	local r = ok and state.runs[1] or nil
	state.runs, state.enabled, state.streak = savedRuns, savedEnabled, savedStreak
	if not ok then
		Isaac.DebugString("[RunArchive] active run parse failed")
	end
	if not r then return false end
	-- 种子对不上说明是别的存档留下的陈旧文件，不恢复
	local curSeed = 0
	pcall(function() curSeed = Game():GetSeeds():GetStartSeed() end)
	if r.seed and r.seed ~= 0 and curSeed ~= 0 and r.seed ~= curSeed then
		Isaac.DebugString("[RunArchive] active run seed mismatch, ignored")
		return false
	end
	pendingPickups = {}
	rerollPendingFrames = 0
	local t = nowMs()
	run = {
		startMs = t - activeMs - pausedMs,
		lastSeenMs = t,
		pausedMs = pausedMs,
		startChar = r.startChar or r.charId or 0,
		time = r.time or "",
		date = r.date or "",
		seed = r.seed or 0,
		seedStr = r.seedStr or "",
		charId = r.charId or 0,
		char = r.char or "",
		mode = r.mode or "",
		stage = r.stage or 0,
		items = r.items or {},
		trinkets = r.trinkets or {},
		bosses = r.bosses or {},
		rerollLog = r.rerollLog or {},
		route = r.route or {},
		forms = r.forms or {},
		shields = r.shields or {},
		altName = r.altName or "",
		altStats = r.altStats,
		active = r.active or 0,
		baby = r.baby or 0,
		heartsTotal = r.heartsTotal or 0,
		finalTrinkets = r.finalTrinkets or {},
		finalActives = r.finalActives or {},
		finalItems = r.finalItems or {},
		killer = r.killer or "",
		_needFloor = false,
		_floorDelay = nil,
	}
	Isaac.DebugString(string.format("[RunArchive] active run restored: route=%s items=%d rerolls=%d active=%ds",
		table.concat(run.route or {}, ">"), #run.items, #run.rerollLog, math.floor(activeMs / 1000)))
	return true
end

-- ModData（游戏存档 data/runarchive/save1.dat）里存一份镜像：
-- 创意工坊更新会重下整个 mod 文件夹，records/runs.tsv 会被删掉；ModData 不受影响，
-- 启动时 runs.tsv 不见了就从它恢复。首行的目录标记用来区分不同安装
-- （本地 mods/RunArchive vs 工坊 mods/runarchive_<id>），不会把别的安装的旧数据灌进来。
local MODDATA_TAG = "RA2"

local function saveModData(blob)
	local payload = MODDATA_TAG .. "\t" .. RECORD_DIR .. "\n" .. blob
	local ok = pcall(function()
		mod:SaveData(payload)
	end)
	if not ok then
		pcall(function()
			Isaac.SaveModData(mod, payload)
		end)
	end
end

-- 返回 body, tag：tag == true 同一安装，false 其他安装，"legacy" 旧版无标记
local function readModData()
	local raw = nil
	local ok, v = pcall(function() return mod:LoadData() end)
	if ok and type(v) == "string" and v ~= "" then
		raw = v
	else
		local ok2, v2 = pcall(function() return Isaac.LoadModData(mod) end)
		if ok2 and type(v2) == "string" and v2 ~= "" then
			raw = v2
		end
	end
	if not raw or raw == "" then
		return nil, nil
	end
	local tagDir, rest = raw:match("^" .. MODDATA_TAG .. "\t([^\r\n]*)\r?\n(.*)$")
	if tagDir then
		return rest, (tagDir == RECORD_DIR)
	end
	return raw, "legacy"
end

local function saveState()
	local blob = serialize()

	if hasIo() then
		pcall(function()
			local f = io.open(RECORD_DIR .. "runs.tsv", "w")
			if f then
				f:write(blob)
				f:close()
			end
		end)
	end

	Isaac.DebugString("[RunArchive] saved runs=" .. tostring(#(state.runs or {}))
		.. " bytes=" .. tostring(#blob))
	saveModData(blob)
end

local function loadState()
	local data = nil
	local restoredFromBackup = false

	if hasIo() then
		pcall(function()
			local f = io.open(RECORD_DIR .. "runs.tsv", "r")
			if f then
				data = f:read("*a")
				f:close()
			end
		end)
		if data == nil then
			-- runs.tsv 不在了（创意工坊更新会重下整个 mod 文件夹）：从 ModData 恢复
			local body, tag = readModData()
			if body and body ~= "" then
				if tag == true or tag == "legacy" then
					data = body
					restoredFromBackup = true
					Isaac.DebugString("[RunArchive] runs.tsv missing, restored from ModData")
				else
					Isaac.DebugString("[RunArchive] ignore ModData from another install")
				end
			end
		end
	else
		-- 没有 io（没开 --luadebug）：ModData 是唯一的存档
		data = readModData()
	end

	if data == "" then
		-- runs.tsv 存在但为空：用户主动清空。同步清掉 ModData，别让旧记录之后复活
		state.runs = {}
		state.streak = 0
		if hasIo() then saveState() end
		return
	end

	if data and data ~= "" then
		local ok, err = pcall(deserialize, data)
		if not ok then
			Isaac.DebugString("[RunArchive] loadState failed: " .. tostring(err))
		end
	end

	-- Backfill for rows written before date/day existed: derive the date from the timestamp
	-- and number the runs within each day oldest-first.
	local counts = {}
	for i = #(state.runs or {}), 1, -1 do
		local r = state.runs[i]
		if not r.date or r.date == "" then
			r.date = tostring(r.time or ""):sub(1, 8)
		end
		local day = r.date
		counts[day] = (counts[day] or 0) + 1
		if (r.day or 0) == 0 then
			r.day = counts[day]
		else
			counts[day] = math.max(counts[day], r.day)
		end
	end

	-- 恢复出来的记录写回 runs.tsv；清空后的空状态也把 ModData 备份同步成空
	if hasIo() and (restoredFromBackup or #(state.runs or {}) == 0) then
		saveState()
	end
end

loadState()

-- 旧记录里清掉的假道具立刻回写（runs.tsv + ModData），不然下次读档还会带出来
if stateSanitized then
	saveState()
end

-- config.txt 是给没有 MCM 的环境用的：文件里写了就以文件为准
do
	local found = loadConfigFile()
	if fileConfig.enabled ~= nil then
		state.enabled = fileConfig.enabled
	end
	if fileConfig.retain ~= nil then
		state.retain = fileConfig.retain
	end
	if not found then
		writeConfigFile()      -- 首次启动落一份，方便玩家直接改
	end
end

-- ==================== Run buffer ====================

run = nil          -- current run being recorded（已在前文 forward 声明）
local seq = 0            -- fallback timestamp counter

local function stamp()
	if hasOs() and os.date then
		local ok, s = pcall(function()
			return os.date("%Y%m%d-%H:%M:%S")
		end)
		if ok and s then
			return s
		end
	end
	seq = seq + 1
	return string.format("run%04d", seq)
end

local PLAYER_NAMES = {
	[PlayerType.PLAYER_ISAAC] = "以撒",
	[PlayerType.PLAYER_MAGDALENE] = "抹大拉",
	[PlayerType.PLAYER_CAIN] = "该隐",
	[PlayerType.PLAYER_JUDAS] = "犹大",
	[PlayerType.PLAYER_BLUEBABY] = "???",
	[PlayerType.PLAYER_EVE] = "夏娃",
	[PlayerType.PLAYER_SAMSON] = "参孙",
	[PlayerType.PLAYER_AZAZEL] = "阿撒泻勒",
	[PlayerType.PLAYER_LAZARUS] = "拉撒路",
	[PlayerType.PLAYER_EDEN] = "伊甸",
	[PlayerType.PLAYER_THELOST] = "游魂",
	[PlayerType.PLAYER_LAZARUS2] = "复活的拉撒路",
	[PlayerType.PLAYER_BLACKJUDAS] = "犹大之影",
	[PlayerType.PLAYER_LILITH] = "莉莉丝",
	[PlayerType.PLAYER_KEEPER] = "店主",
	[PlayerType.PLAYER_APOLLYON] = "亚玻伦",
	[PlayerType.PLAYER_THEFORGOTTEN] = "遗骸",
	[PlayerType.PLAYER_THESOUL] = "遗骸之魂",
	[PlayerType.PLAYER_BETHANY] = "伯大尼",
	[PlayerType.PLAYER_JACOB] = "雅各&以扫",
	[PlayerType.PLAYER_ESAU] = "以扫",

	[PlayerType.PLAYER_ISAAC_B] = "堕化以撒",
	[PlayerType.PLAYER_MAGDALENE_B] = "堕化抹大拉",
	[PlayerType.PLAYER_CAIN_B] = "堕化该隐",
	[PlayerType.PLAYER_JUDAS_B] = "堕化犹大",
	[PlayerType.PLAYER_BLUEBABY_B] = "堕化???",
	[PlayerType.PLAYER_EVE_B] = "堕化夏娃",
	[PlayerType.PLAYER_SAMSON_B] = "堕化参孙",
	[PlayerType.PLAYER_AZAZEL_B] = "堕化阿撒泻勒",
	[PlayerType.PLAYER_LAZARUS_B] = "堕化拉撒路",
	[PlayerType.PLAYER_EDEN_B] = "堕化伊甸",
	[PlayerType.PLAYER_THELOST_B] = "堕化游魂",
	[PlayerType.PLAYER_LILITH_B] = "堕化莉莉丝",
	[PlayerType.PLAYER_KEEPER_B] = "堕化店主",
	[PlayerType.PLAYER_APOLLYON_B] = "堕化亚玻伦",
	[PlayerType.PLAYER_THEFORGOTTEN_B] = "堕化遗骸",
	[PlayerType.PLAYER_BETHANY_B] = "堕化伯大尼",
	[PlayerType.PLAYER_JACOB_B] = "堕化雅各",
	[PlayerType.PLAYER_LAZARUS2_B] = "死亡的堕化拉撒路",
	[PlayerType.PLAYER_JACOB2_B] = "堕化雅各之魂",
	[PlayerType.PLAYER_THESOUL_B] = "堕化遗骸之魂",
}

local function playerLabel(playerType)
	if PLAYER_NAMES[playerType] then
		return PLAYER_NAMES[playerType]
	end
	-- Unknown / modded character: ask the engine, then fall back to the raw id.
	local ok, name = pcall(function()
		return Isaac.GetPlayerTypeName(playerType)
	end)
	if ok and type(name) == "string" and name ~= "" then
		return name
	end
	return "角色" .. tostring(playerType)
end

local function modeLabel()
	local challenge = 0
	pcall(function()
		challenge = Isaac.GetChallenge() or 0
	end)

	local greed, hard = false, false
	pcall(function()
		greed = Game():IsGreedMode() == true
	end)
	pcall(function()
		hard = Game().Difficulty ~= Difficulty.DIFFICULTY_NORMAL
	end)

	local label
	if challenge and challenge > 0 then
		label = "挑战 " .. tostring(challenge)
	elseif greed and hard then
		label = "困难贪婪"
	elseif greed then
		label = "贪婪"
	elseif hard then
		label = "困难"
	else
		label = "普通"
	end

	return label
end

local function snapshotStats(player)
	local tears = 30 / (player.MaxFireDelay + 1)
	local function g(fn)
		local ok, v = pcall(fn)
		if ok and type(v) == "number" then return v end
		return 0
	end
	return {
		damage = string.format("%.1f", player.Damage),
		tears = string.format("%.1f", tears),
		range = string.format("%.1f", player.TearRange / 40),
		speed = string.format("%.2f", player.MoveSpeed),
		shotspeed = string.format("%.2f", player.ShotSpeed),
		luck = string.format("%.1f", player.Luck),
		hearts = player:GetHearts() / 2,
		soul = player:GetSoulHearts() / 2,
		black = g(function() return player:GetBlackHearts() end) / 2,
		bone = g(function() return player:GetBoneHearts() end) / 2,
		rotten = g(function() return player:GetRottenHearts() end) / 2,
		coins = player:GetNumCoins(),
		bombs = player:GetNumBombs(),
		keys = player:GetNumKeys(),
	}
end

local function beginRun()
	state.runs = state.runs or {}
	state.streak = state.streak or 0
	pendingPickups = {}     -- 上一局还没确认的拾取不能串到新局（条目里还存着旧 EntityPlayer 引用）

	local player = Isaac.GetPlayer(0)
	if not player then
		run = nil
		return
	end

	local seed = 0
	local seedStr = ""
	pcall(function()
		local seeds = Game():GetSeeds()
		seed = seeds:GetStartSeed()
		-- Seed2String 是静态方法：必须走 Seeds 表，seeds:Seed2String(...) 会抛错、seedStr 恒空
		if Seeds and Seeds.Seed2String then
			seedStr = tostring(Seeds.Seed2String(seed) or "")
		elseif seeds.Seed2String then
			seedStr = tostring(seeds.Seed2String(seed) or "")
		end
	end)

	local today = ""
	if hasOs() and os.date then
		pcall(function()
			today = os.date("%Y%m%d")
		end)
	end

	local startChar = 0
	pcall(function()
		startChar = Isaac.GetPlayer(0):GetPlayerType()
	end)

	-- 挑战模式不能输入种子、每局随机，记了也没法复现，直接不记
	local challenge = 0
	pcall(function()
		challenge = Isaac.GetChallenge() or 0
	end)
	if challenge and challenge > 0 then
		seed = 0
		seedStr = ""
	end

	run = {
		startMs = nowMs(),
		lastSeenMs = nowMs(),
		pausedMs = 0,           -- F7 面板打开期间累计的毫秒数，结算时长时扣掉
		startChar = startChar,
		time = stamp(),
		date = today,
		seed = seed,
		seedStr = seedStr,
		charId = player:GetPlayerType(),
		char = playerLabel(player:GetPlayerType()),
		mode = modeLabel(),
		stage = Game():GetLevel():GetStage(),
		items = {},
		trinkets = {},
		bosses = {},
		rerollLog = {},
		_needFloor = true,
		_floorDelay = 10,
	}
	pushRoute()
	persistActiveRun()   -- 立刻落盘：万一刚开局就崩溃/强退，继续游戏时也能接上
end

-- ==================== Recording ====================
-- 自动生成：取自 EID descriptions/names/zh_cn.lua（道具/饰品中文名），勿手改。
local ZH_ITEM_NAMES = {
	[1] = "悲伤洋葱",
	[2] = "内眼",
	[3] = "弯勺魔术",
	[4] = "柯吉猫的头",
	[5] = "我的镜像",
	[6] = "小号",
	[7] = "殉道者之血",
	[8] = "波比兄弟",
	[9] = "粪臭素",
	[10] = "苍蝇光环",
	[11] = "1UP!",
	[12] = "魔法蘑菇",
	[13] = "病毒",
	[14] = "过量类固醇",
	[15] = "<3",
	[16] = "生肝",
	[17] = "骷髅钥匙",
	[18] = "一美元",
	[19] = "轰！",
	[20] = "超凡升天",
	[21] = "指南针",
	[22] = "午餐",
	[23] = "正餐",
	[24] = "甜点",
	[25] = "早餐",
	[26] = "烂肉",
	[27] = "木头勺子",
	[28] = "皮带",
	[29] = "妈妈的内裤",
	[30] = "妈妈的高跟鞋",
	[31] = "妈妈的口红",
	[32] = "铁丝衣架",
	[33] = "圣经",
	[34] = "彼列之书",
	[35] = "死灵之书",
	[36] = "大便",
	[37] = "炸弹先生",
	[38] = "塔米猫的头",
	[39] = "妈妈的胸罩",
	[40] = "神风！",
	[41] = "妈妈的卫生巾",
	[42] = "鲍勃的烂头",
	[44] = "传送！",
	[45] = "美味的心",
	[46] = "幸运脚",
	[47] = "胎儿博士的遥控器",
	[48] = "丘比特之箭",
	[49] = "嗖-哒-呜！",
	[50] = "史蒂文",
	[51] = "五芒星",
	[52] = "胎儿博士",
	[53] = "万磁王",
	[54] = "藏宝图",
	[55] = "妈妈的眼睛",
	[56] = "烦事柠檬",
	[57] = "仰慕之交",
	[58] = "影之书",
	[59] = "彼列之书",
	[60] = "梯子",
	[62] = "吸血鬼之魅",
	[63] = "蓄电池",
	[64] = "Steam大促",
	[65] = "无政府主义者食谱",
	[66] = "沙漏",
	[67] = "玛姬姐妹",
	[68] = "科技",
	[69] = "巧克力牛奶",
	[70] = "生长激素",
	[71] = "小蘑菇",
	[72] = "念珠",
	[73] = "肉块",
	[74] = "25美分",
	[75] = "药学博士证",
	[76] = "X光透视",
	[77] = "彩虹独角兽",
	[78] = "启示录",
	[79] = "咒印",
	[80] = "契约",
	[81] = "嗝屁猫",
	[82] = "深渊领主",
	[83] = "钉子",
	[84] = "我们需要深入挖掘！",
	[85] = "卡牌盒",
	[86] = "萌死戳的牙",
	[87] = "洛基的角",
	[88] = "小胖蛆",
	[89] = "蜘蛛之咬",
	[90] = "小石头",
	[91] = "探窟帽",
	[92] = "超级绷带",
	[93] = "游戏掌机",
	[94] = "硬币袋",
	[95] = "机器宝宝",
	[96] = "查德宝宝",
	[97] = "七原罪之书",
	[98] = "圣遗物",
	[99] = "吉什宝宝",
	[100] = "史蒂文宝宝",
	[101] = "光环",
	[102] = "妈妈的药瓶",
	[103] = "普通感冒",
	[104] = "寄生虫",
	[105] = "六面骰",
	[106] = "大爆弹先生",
	[107] = "锯齿剪",
	[108] = "圣饼",
	[109] = "金钱=力量",
	[110] = "妈妈的美瞳",
	[111] = "豆子",
	[112] = "守护天使",
	[113] = "恶魔宝宝",
	[114] = "妈妈的菜刀",
	[115] = "通灵板",
	[116] = "9伏特",
	[117] = "死鸟",
	[118] = "硫磺火",
	[119] = "血袋",
	[120] = "怪异蘑菇(小)",
	[121] = "怪异蘑菇(大)",
	[122] = "巴比伦大淫妇",
	[123] = "怪物手册",
	[124] = "死海古卷",
	[125] = "波比炸弹",
	[126] = "剃刀片",
	[127] = "遗忘药",
	[128] = "孤独一生",
	[129] = "桶装猪油",
	[130] = "小黑马",
	[131] = "炸弹袋",
	[132] = "煤块",
	[133] = "嗝屁猫的爪子",
	[134] = "嗝屁猫的尾巴",
	[135] = "献血袋",
	[136] = "最好的朋友",
	[137] = "起爆器",
	[138] = "圣痕",
	[139] = "妈妈的钱包",
	[140] = "鲍勃的诅咒",
	[141] = "盛装男孩",
	[142] = "肩衣",
	[143] = "混合麻药",
	[144] = "乞丐朋友",
	[145] = "嗝屁猫的头",
	[146] = "祈祷卡",
	[147] = "残损铁镐",
	[148] = "害虫横行",
	[149] = "吐根酊",
	[150] = "严厉的爱",
	[151] = "虫群复击",
	[152] = "科技II",
	[153] = "变异蜘蛛",
	[154] = "化学剥皮法",
	[155] = "窥眼",
	[156] = "修女服",
	[157] = "嗜血",
	[158] = "水晶球",
	[159] = "夜之幽魂",
	[160] = "撕裂苍穹",
	[161] = "安卡十字",
	[162] = "凯尔特十字",
	[163] = "幽灵宝宝",
	[164] = "蓝蜡烛",
	[165] = "九尾鞭",
	[166] = "二十面骰",
	[167] = "小丑宝宝",
	[168] = "史诗胎儿博士",
	[169] = "巨人独眼",
	[170] = "长腿蛛父",
	[171] = "蜘蛛屁股",
	[172] = "献祭匕首",
	[173] = "主教冠",
	[174] = "彩虹宝宝",
	[175] = "爸爸的钥匙",
	[176] = "干细胞",
	[177] = "便携式老虎机",
	[178] = "圣水",
	[179] = "宿命",
	[180] = "黑豆",
	[181] = "小白马",
	[182] = "圣心",
	[183] = "牙签",
	[184] = "圣杯",
	[185] = "死鸽",
	[186] = "血之权利",
	[187] = "嗝屁猫的毛球",
	[188] = "亚伯",
	[189] = "超级食肉男孩死忠粉",
	[190] = "烟火盛宴",
	[191] = "3美元纸币",
	[192] = "心灵感应傻瓜式教程",
	[193] = "生肉！",
	[194] = "魔力八号球",
	[195] = "妈妈的零钱包",
	[196] = "挤压玩具",
	[197] = "耶稣果汁",
	[198] = "盒子",
	[199] = "妈妈的钥匙",
	[200] = "妈妈的眼影",
	[201] = "铁块",
	[202] = "弥达斯之触",
	[203] = "慈善捆绑包",
	[204] = "挎包",
	[205] = "锋利插头",
	[206] = "断头台",
	[207] = "绷带球",
	[208] = "冠军腰带",
	[209] = "屁股炸弹",
	[210] = "狸猫树叶",
	[211] = "蜘蛛宝宝",
	[212] = "嗝屁猫的项圈",
	[213] = "丢失的隐形眼镜",
	[214] = "贫血",
	[215] = "山羊头",
	[216] = "仪式法袍",
	[217] = "妈妈的假发",
	[218] = "胎盘",
	[219] = "旧绷带",
	[220] = "悲伤炸弹",
	[221] = "橡胶胶水",
	[222] = "反重力",
	[223] = "纵火狂",
	[224] = "柯吉猫的身体",
	[225] = "兽性面具",
	[226] = "黑莲花",
	[227] = "小猪存钱罐",
	[228] = "妈妈的香水",
	[229] = "萌死戳的肺",
	[230] = "亚巴顿",
	[231] = "焦油球",
	[232] = "怀表",
	[233] = "小小星球",
	[234] = "害虫横行II",
	[236] = "大肠杆菌",
	[237] = "死神之触",
	[238] = "钥匙碎片1",
	[239] = "钥匙碎片2",
	[240] = "实验性疗法",
	[241] = "地狱契约",
	[242] = "耻辱假面",
	[243] = "三位一体盾",
	[244] = "科技0.5",
	[245] = "完美视力",
	[246] = "蓝地图",
	[247] = "好朋友一辈子！",
	[248] = "虫群之心",
	[249] = "额外选择",
	[250] = "炸弹买一送一",
	[251] = "新手牌组",
	[252] = "小药袋",
	[253] = "魔法血痂",
	[254] = "血块",
	[255] = "螺丝",
	[256] = "炙热炸弹",
	[257] = "火焰意志",
	[258] = "编号丢失",
	[259] = "暗物质",
	[260] = "黑蜡烛",
	[261] = "眼球突出",
	[262] = "遗失的书页2",
	[263] = "透明符文",
	[264] = "智能苍蝇",
	[265] = "枯骨宝宝",
	[266] = "粘液卵囊",
	[267] = "机器宝宝2.0",
	[268] = "腐烂宝宝",
	[269] = "无头宝宝",
	[270] = "水蛭",
	[271] = "神秘的袋子",
	[272] = "大美蝇",
	[273] = "鲍勃的脑浆子",
	[274] = "生死之交",
	[275] = "硫磺火宝宝",
	[276] = "以撒的心脏",
	[277] = "恶灵宝宝",
	[278] = "黑暗乞丐",
	[279] = "大粉丝",
	[280] = "长腿蛛妹妹",
	[281] = "受气包",
	[282] = "跳跃教程",
	[283] = "一百面骰",
	[284] = "四面骰",
	[285] = "十面骰",
	[286] = "空白卡牌",
	[287] = "秘密之书",
	[288] = "蜘蛛盒",
	[289] = "红蜡烛",
	[290] = "罐子",
	[291] = "冲水！",
	[292] = "撒但圣经",
	[293] = "坎卜斯的头",
	[294] = "棉豆",
	[295] = "魔术手指",
	[296] = "转换器",
	[297] = "潘多拉魔盒",
	[298] = "独角兽的残角",
	[299] = "金牛座",
	[300] = "白羊座",
	[301] = "巨蟹座",
	[302] = "狮子座",
	[303] = "室女座",
	[304] = "天秤座",
	[305] = "天蝎座",
	[306] = "人马座",
	[307] = "摩羯座",
	[308] = "宝瓶座",
	[309] = "双鱼座",
	[310] = "夏娃的睫毛膏",
	[311] = "犹大的影子",
	[312] = "抹大拉的蝴蝶结",
	[313] = "神圣屏障",
	[314] = "霹雳大腿",
	[315] = "怪异磁铁",
	[316] = "诅咒之眼",
	[317] = "神秘液体",
	[318] = "双子座",
	[319] = "该隐的另一只眼",
	[320] = "???唯一的朋友",
	[321] = "参孙的脚镣",
	[322] = "蒙戈宝宝",
	[323] = "以撒的泪盆",
	[324] = "未定义",
	[325] = "剪刀",
	[326] = "生命之息",
	[327] = "全家福",
	[328] = "底片",
	[329] = "鲁多维科科技",
	[330] = "豆奶",
	[331] = "神性",
	[332] = "拉撒路的绷带",
	[333] = "思想",
	[334] = "肉体",
	[335] = "灵魂",
	[336] = "烂洋葱",
	[337] = "损坏的怀表",
	[338] = "回旋镖",
	[339] = "安全别针",
	[340] = "咖啡因片",
	[341] = "撕碎的照片",
	[342] = "蓝盖蘑菇",
	[343] = "弹簧锁钥匙",
	[344] = "火柴盒",
	[345] = "合成油脂",
	[346] = "零食",
	[347] = "复视",
	[348] = "安慰剂",
	[349] = "木制镍币",
	[350] = "毒性休克",
	[351] = "超级豆子",
	[352] = "玻璃大炮",
	[353] = "炸弹人",
	[354] = "琥珀爆米花",
	[355] = "妈妈的珍珠项链",
	[356] = "车载电池",
	[357] = "朋友盒",
	[358] = "蠢巫帽",
	[359] = "八寸钉",
	[360] = "淫魔",
	[361] = "宿命的报答",
	[362] = "小箱子",
	[363] = "宣誓守护者",
	[364] = "浅交朋友",
	[365] = "迷路苍蝇",
	[366] = "分裂炸弹",
	[367] = "粘性炸弹",
	[368] = "溢泪症",
	[369] = "连续统",
	[370] = "玩偶先生",
	[371] = "塔之诅咒",
	[372] = "充电宝宝",
	[373] = "死亡之眼",
	[374] = "圣光",
	[375] = "寄居骷髅帽",
	[376] = "补货",
	[377] = "爆裂虫卵",
	[378] = "大号",
	[379] = "双瞳",
	[380] = "充钱游戏",
	[381] = "伊甸的祝福",
	[382] = "友好球",
	[383] = "眼泪引爆器",
	[384] = "肉山宝宝",
	[385] = "乞丐宝",
	[386] = "十二面骰",
	[387] = "香炉",
	[388] = "钥匙乞丐",
	[389] = "符文袋",
	[390] = "撒拉弗",
	[391] = "背叛",
	[392] = "黄道十二宫",
	[393] = "蛇蝎之吻",
	[394] = "十字准星",
	[395] = "科技X",
	[396] = "心室手术刀",
	[397] = "牵引光束",
	[398] = "神体蘑菇",
	[399] = "虚空之喉",
	[400] = "命运之矛",
	[401] = "爆炸物",
	[402] = "混沌",
	[403] = "蜘蛛模组",
	[404] = "放屁宝宝",
	[405] = "恶性漏洞",
	[406] = "八面骰",
	[407] = "纯洁",
	[408] = "祭祀之刃",
	[409] = "空容器",
	[410] = "邪恶之眼",
	[411] = "血嗜",
	[412] = "恶魔受胎",
	[413] = "圣灵受胎",
	[414] = "更多选择",
	[415] = "光明之冠",
	[416] = "深口袋",
	[417] = "魅魔",
	[418] = "水果蛋糕",
	[419] = "传送2.0",
	[420] = "黑色粉末",
	[421] = "腰豆",
	[422] = "发光沙漏",
	[423] = "保护之环",
	[424] = "福袋头",
	[425] = "小夜灯",
	[426] = "狂热粉丝",
	[427] = "工矿炸药包",
	[428] = "睡衣",
	[429] = "店主的头",
	[430] = "狙击蝇老爹",
	[431] = "多维宝宝",
	[432] = "闪光炸弹",
	[433] = "我的影子",
	[434] = "苍蝇罐",
	[435] = "洛基宝宝",
	[436] = "牛奶！",
	[437] = "七面骰",
	[438] = "奶嘴",
	[439] = "妈妈的盒子",
	[440] = "肾结石",
	[441] = "超级喷射",
	[442] = "黑王子之冠",
	[443] = "苹果！",
	[444] = "铅笔",
	[445] = "狗牙",
	[446] = "烂牙",
	[447] = "流连豆",
	[448] = "玻璃碎片",
	[449] = "金属板",
	[450] = "贪婪的眼睛",
	[451] = "塔罗牌桌布",
	[452] = "静脉曲张",
	[453] = "复杂性骨折",
	[454] = "多指畸形",
	[455] = "爸爸丢失的硬币",
	[456] = "夜宵",
	[457] = "蛋头",
	[458] = "肚脐",
	[459] = "鼻窦炎",
	[460] = "青光眼",
	[461] = "拟寄生物",
	[462] = "彼列之眼",
	[463] = "硫酸",
	[464] = "平衡符号",
	[465] = "模拟摇杆",
	[466] = "传染病",
	[467] = "手指！",
	[468] = "阴影",
	[469] = "抑郁症",
	[470] = "死寂宝宝",
	[471] = "萌死戳宝宝",
	[472] = "国王宝宝",
	[473] = "大胖蛆",
	[474] = "损坏的玻璃大炮",
	[475] = "计划C",
	[476] = "一面骰",
	[477] = "虚空",
	[478] = "暂停",
	[479] = "熔炉",
	[480] = "堆肥",
	[481] = "数据破解",
	[482] = "遥控器",
	[483] = "妈咪炸弹！",
	[484] = "等等，啥？",
	[485] = "被掰弯的硬币",
	[486] = "钝剃刀片",
	[487] = "土豆削皮刀",
	[488] = "节拍器",
	[489] = "无限面骰",
	[490] = "伊甸的灵魂",
	[491] = "毒瘾宝宝",
	[492] = "嘿，听好！",
	[493] = "肾上腺素",
	[494] = "雅各布天梯",
	[495] = "断魂椒",
	[496] = "安乐死",
	[497] = "迷彩内裤",
	[498] = "二元性",
	[499] = "圣餐",
	[500] = "袋中袋",
	[501] = "贪婪的胃袋",
	[502] = "大青春痘",
	[503] = "小魔角",
	[504] = "棕色粪块",
	[505] = "宝可GO",
	[506] = "背刺",
	[507] = "尖头吸管",
	[508] = "妈妈的剃刀",
	[509] = "血丝眼",
	[510] = "精神错乱",
	[511] = "愤怒苍蝇",
	[512] = "黑洞",
	[513] = "派对帽",
	[514] = "损坏的调制解调器",
	[515] = "神秘礼物",
	[516] = "洒水器",
	[517] = "快速炸弹",
	[518] = "伙伴盲盒",
	[519] = "精神错乱宝宝",
	[520] = "跨接电缆",
	[521] = "代金券",
	[522] = "念力",
	[523] = "搬家盒",
	[524] = "科技零",
	[525] = "麻风病",
	[526] = "七印",
	[527] = "自我先生！",
	[528] = "天使棱镜",
	[529] = "噗！",
	[530] = "死神名册",
	[531] = "泪血症",
	[532] = "食泪症",
	[533] = "三圣颂",
	[534] = "书包",
	[535] = "毛毯",
	[536] = "祭坛",
	[537] = "呕吐虫宝宝",
	[538] = "弹珠袋",
	[539] = "神秘的卵",
	[540] = "扁石",
	[541] = "骨髓",
	[542] = "滑肋骨",
	[543] = "圣地大便",
	[544] = "尖肋骨",
	[545] = "亡者之书",
	[546] = "爸爸的戒指",
	[547] = "离婚协议书",
	[548] = "颌骨",
	[549] = "脆骨症",
	[550] = "铲子碎片",
	[551] = "铲子碎片",
	[552] = "妈妈的铲子",
	[553] = "毛霉菌病",
	[554] = "恐怖如斯",
	[555] = "金剃刀片",
	[556] = "炼金硫磺",
	[557] = "幸运饼干",
	[558] = "眼瘤",
	[559] = "220伏",
	[560] = "好疼",
	[561] = "杏仁奶",
	[562] = "谷底石",
	[563] = "魅彩炸弹",
	[564] = "肥皂",
	[565] = "嗜血小宠",
	[566] = "捕梦网",
	[567] = "逾越节蜡烛",
	[568] = "神圣干预",
	[569] = "血誓",
	[570] = "黏土饼干",
	[571] = "孤儿的袜子",
	[572] = "玄秘魔眼",
	[573] = "无瑕圣心",
	[574] = "圣体匣",
	[575] = "侵体蜘蛛",
	[576] = "龌龊之心",
	[577] = "达摩克里斯之剑",
	[578] = "免费柠檬水",
	[579] = "英灵剑",
	[580] = "红钥匙",
	[581] = "灵能苍蝇",
	[582] = "迷幻蘑菇",
	[583] = "罐中火箭",
	[584] = "美德之书",
	[585] = "白玉香膏盒",
	[586] = "天堂阶梯",
	[588] = "太阳",
	[589] = "月亮",
	[590] = "水星",
	[591] = "金星",
	[592] = "地球",
	[593] = "火星",
	[594] = "木星",
	[595] = "土星",
	[596] = "天王星",
	[597] = "海王星",
	[598] = "冥王星",
	[599] = "巫毒娃娃头",
	[600] = "眼药水",
	[601] = "痛悔短祷",
	[602] = "会员卡",
	[603] = "电池组",
	[604] = "妈妈的手镯",
	[605] = "挖眼勺",
	[606] = "邪眼裂口",
	[607] = "脓液囊宝宝",
	[608] = "冰冻宝宝",
	[609] = "永恒六面骰",
	[610] = "鸟肥笼",
	[611] = "声带",
	[612] = "迷失游魂",
	[614] = "鲜血炸弹",
	[615] = "屁球宝宝",
	[616] = "鸟眼椒",
	[617] = "磁石",
	[618] = "烂番茄",
	[619] = "长子名分",
	[621] = "红豆汤",
	[622] = "创世记",
	[623] = "尖头钥匙",
	[624] = "扩展包",
	[625] = "超级蘑菇",
	[626] = "菜刀碎片1",
	[627] = "菜刀碎片2",
	[628] = "死亡证明",
	[629] = "机器苍蝇",
	[631] = "切肉刀",
	[632] = "邪眼护符",
	[633] = "教条",
	[634] = "炼狱恶鬼",
	[635] = "织布魔偶",
	[636] = "R键",
	[637] = "强力安眠药",
	[638] = "橡皮擦",
	[639] = "难吃的心",
	[640] = "灵魂之瓮",
	[641] = "血田",
	[642] = "玄奇驴皮",
	[643] = "终末天启",
	[644] = "安慰奖",
	[645] = "小畸胎瘤",
	[646] = "硫磺火炸弹",
	[647] = "4.5伏特",
	[649] = "甜甜糖梅宝",
	[650] = "糖梅溜溜笛",
	[651] = "伯列恒之星",
	[652] = "冰块宝宝",
	[653] = "驱魔护符",
	[654] = "伪造药学博士证",
	[655] = "幸运转盘",
	[656] = "达摩克里斯之剑",
	[657] = "血管炎",
	[658] = "巨细胞",
	[659] = "托吡卡胺",
	[660] = "牌意解读",
	[661] = "五胞胎",
	[663] = "肉中刺",
	[664] = "大胃王",
	[665] = "嗝屁猫的眼睛",
	[667] = "稻草人",
	[668] = "爸爸的便条",
	[669] = "腊肠",
	[670] = "选择？",
	[671] = "糖心",
	[672] = "一磅肉",
	[673] = "赎罪",
	[674] = "灵魂枷锁",
	[675] = "碎裂的宝珠",
	[676] = "空虚之心",
	[677] = "灵魂出窍",
	[678] = "剖腹产",
	[679] = "亚巴顿宝宝",
	[680] = "水土不服症",
	[681] = "黑洞宝宝",
	[682] = "触手朋友",
	[683] = "骨刺",
	[684] = "饥饿幽魂",
	[685] = "魂火罐",
	[686] = "灵魂吊坠",
	[687] = "寻友护符",
	[688] = "内在孩童",
	[689] = "错误王冠",
	[690] = "肚肚软糖",
	[691] = "十字圣球",
	[692] = "血色羁绊",
	[693] = "虫群",
	[694] = "心碎",
	[695] = "嗜血腥风",
	[696] = "救恩",
	[697] = "消失的胞胎",
	[698] = "作孽双子",
	[699] = "阿撒泻勒之怒",
	[700] = "回声室",
	[701] = "以撒的坟墓",
	[702] = "复仇之魂",
	[703] = "小以扫",
	[704] = "狂怒！",
	[705] = "暗仪刺刀",
	[706] = "无底坑",
	[707] = "晚餐",
	[708] = "订书机",
	[709] = "背摔！",
	[710] = "合成宝袋",
	[711] = "生死逆转",
	[712] = "所罗门魔典",
	[713] = "圣血吸管",
	[714] = "召回",
	[715] = "保留",
	[716] = "店主的胯袋",
	[717] = "店主的亲友",
	[719] = "店主的盒子",
	[720] = "百宝罐",
	[721] = "错误技",
	[722] = "孤魂铁索",
	[723] = "计数二十面骰",
	[724] = "高凝血",
	[725] = "大肠激躁症",
	[726] = "咯血症",
	[727] = "幽灵炸弹",
	[728] = "格罗",
	[729] = "飞头攻击",
	[730] = "玻璃眼",
	[731] = "麦粒肿",
	[732] = "妈妈的戒指",
}

local ZH_TRINKET_NAMES = {
	[1] = "被吞下的硬币",
	[2] = "石化大便",
	[3] = "7号电池",
	[4] = "损坏的遥控器",
	[5] = "紫心奖章",
	[6] = "断掉的磁铁",
	[7] = "念珠段",
	[8] = "游戏卡带",
	[9] = "波动虫",
	[10] = "扭扭虫",
	[11] = "环形虫",
	[12] = "扁形虫",
	[13] = "商店积分",
	[14] = "老茧",
	[15] = "幸运石",
	[16] = "妈妈的脚趾甲",
	[17] = "黑色口红",
	[18] = "圣经小册",
	[19] = "回形针",
	[20] = "猴爪",
	[21] = "神秘纸片",
	[22] = "恶魔的尾巴",
	[23] = "寻人启事",
	[24] = "屁股硬币",
	[25] = "神秘糖果",
	[26] = "钩形虫",
	[27] = "鞭形虫",
	[28] = "碎安卡十字",
	[29] = "鱼头",
	[30] = "角膜炎",
	[31] = "图钉",
	[32] = "裸盖蘑菇",
	[33] = "脐带",
	[34] = "小孩的心脏",
	[35] = "弯羊角",
	[36] = "生锈的钥匙",
	[37] = "山羊蹄",
	[38] = "妈妈的珍珠",
	[39] = "癌症",
	[40] = "红补丁",
	[41] = "火柴棍",
	[42] = "幸运脚趾",
	[43] = "诅咒的头骨",
	[44] = "保险瓶盖",
	[45] = "黑桃A",
	[46] = "以撒的叉子",
	[48] = "遗失的书页",
	[49] = "染血硬币",
	[50] = "焦灼硬币",
	[51] = "扁平硬币",
	[52] = "假币",
	[53] = "血虱",
	[54] = "以撒的头",
	[55] = "抹大拉的信仰",
	[56] = "犹大的舌头",
	[57] = "???的灵魂",
	[58] = "参孙的发髻",
	[59] = "该隐的眼睛",
	[60] = "夏娃的鸟爪",
	[61] = "左断手",
	[62] = "闪亮岩石",
	[63] = "安全剪刀",
	[64] = "彩虹虫",
	[65] = "长条虫",
	[66] = "懒懒虫",
	[67] = "碎裂六面骰",
	[68] = "超级磁铁",
	[69] = "褪色的全家福",
	[70] = "虱子",
	[71] = "鲍勃的膀胱",
	[72] = "钮扣电池",
	[73] = "雷管",
	[74] = "饰钉定位器",
	[75] = "错误",
	[76] = "筹码",
	[77] = "水疱",
	[78] = "秒针",
	[79] = "无名无尽",
	[80] = "黑色羽毛",
	[81] = "盲目的怒火",
	[82] = "黄金马蹄铁",
	[83] = "商店钥匙",
	[84] = "贪婪的肋骨",
	[85] = "业报",
	[86] = "小幼虫",
	[87] = "妈妈的吊坠",
	[88] = "不！",
	[89] = "儿童栓绳",
	[90] = "棕色雷管",
	[91] = "胎粪",
	[92] = "碎裂的王冠",
	[93] = "用过的尿布",
	[94] = "鱼尾",
	[95] = "黑牙",
	[96] = "衔尾虫",
	[97] = "扁桃体",
	[98] = "鼻涕泡",
	[99] = "超级弹球",
	[100] = "亮灯泡",
	[101] = "暗灯泡",
	[102] = "塔罗牌残片",
	[103] = "等号！",
	[104] = "许愿骨",
	[105] = "午餐袋",
	[106] = "丢失的瓶塞",
	[107] = "乌鸦的心",
	[108] = "核桃",
	[109] = "胶带",
	[110] = "银币",
	[111] = "染血王冠",
	[112] = "充钱游戏",
	[113] = "战争蝗虫",
	[114] = "瘟疫蝗虫",
	[115] = "饥荒蝗虫",
	[116] = "死亡蝗虫",
	[117] = "征服蝗虫",
	[118] = "蝙蝠翅膀",
	[119] = "干细胞",
	[120] = "发夹",
	[121] = "木十字架",
	[122] = "黄油！",
	[123] = "银丝羽毛",
	[124] = "门挡",
	[125] = "扩接电线",
	[126] = "腐烂硬币",
	[127] = "儿童弯勺",
	[128] = "指骨",
	[129] = "崩掉牙",
	[130] = "嚼烂的笔",
	[131] = "神圣硬币",
	[132] = "损坏的注射器",
	[133] = "短引线",
	[134] = "巨豆",
	[135] = "打火机",
	[136] = "损坏的挂锁",
	[137] = "勿忘草",
	[138] = "'M",
	[139] = "泪滴护符",
	[140] = "所多玛之果",
	[141] = "失落摇篮曲",
	[142] = "伯大尼的信仰",
	[143] = "老旧电容",
	[144] = "脑形虫",
	[145] = "满分考卷",
	[146] = "恶魔王冠",
	[147] = "充能硬币",
	[148] = "友谊项链",
	[149] = "紧急按钮",
	[150] = "蓝钥匙",
	[151] = "扁锉",
	[152] = "望远镜片",
	[153] = "妈妈的发髻",
	[154] = "骰子袋",
	[155] = "神圣王冠",
	[156] = "母亲的吻",
	[157] = "扑克牌残片",
	[158] = "破损的口袋",
	[159] = "镀金钥匙",
	[160] = "幸运袋",
	[161] = "邪恶王冠",
	[162] = "阿撒泻勒的残角",
	[163] = "粪蛋",
	[164] = "火药圈",
	[165] = "滚啊！",
	[166] = "塑型黏土",
	[167] = "抛光骨头",
	[168] = "空壳心",
	[169] = "儿童涂鸦",
	[170] = "水晶钥匙",
	[171] = "店主的协议",
	[172] = "诅咒硬币",
	[173] = "你的灵魂",
	[174] = "数字冰箱贴",
	[175] = "奇怪的钥匙",
	[176] = "小血团",
	[177] = "纹身贴",
	[178] = "被吞下的M80鞭炮",
	[179] = "赛车遥控器",
	[180] = "复得游魂",
	[181] = "扩展电路板",
	[182] = "伯大尼的精华",
	[183] = "双胞胎",
	[184] = "领养协议书",
	[185] = "蟋蟀腿",
	[186] = "亚玻伦的挚友",
	[187] = "碎掉的眼镜",
	[188] = "冰块",
	[189] = "巴风特之印",
}

local function eidItemName(id)
	if not (EID and EID.descriptions) then
		return nil
	end
	local langs = {
		EID.Config and EID.Config.Language,
		"zh_cn",
		"en_us",
	}
	for _, lang in ipairs(langs) do
		if lang and EID.descriptions[lang] and EID.descriptions[lang].collectibles then
			local entry = EID.descriptions[lang].collectibles[id]
			local name = type(entry) == "table" and (entry[2] or entry[1]) or entry
			if type(name) == "string" and name ~= "" and name:sub(1, 1) ~= "#" then
				return name
			end
		end
	end
	return nil
end

-- 没翻译的本地化键（#SAMSONS_LOCK_NAME）→ 可读兜底名 Samson's Lock
local function prettyLocKey(s)
	s = tostring(s or ""):gsub("^#", ""):gsub("_NAME$", ""):gsub("_", " ")
	s = s:gsub("(%a)(%w*)", function(a, b) return a:upper() .. b:lower() end)
	return s
end

local function playerHasTrinket(player, id)
	if not player then
		return false
	end
	local base = trinketBaseId(id)
	for slot = 0, 3 do
		local ok, t = pcall(function() return player:GetTrinket(slot) end)
		if ok and tonumber(t) and trinketBaseId(t) == base then
			return true
		end
	end
	local ok, has = pcall(function() return player:HasTrinket(base) end)
	if ok and has then
		return true
	end
	local ok2, has2 = pcall(function() return player:HasTrinket(base + TRINKET_GOLDEN_FLAG) end)
	return ok2 and has2 == true
end

local function itemName(id)
	local name = ZH_ITEM_NAMES[id] or eidItemName(id)
	if name then
		return name
	end

	pcall(function()
		local cfg = Isaac.GetItemConfig():GetCollectible(id)
		if cfg and cfg.Name and cfg.Name ~= "" then
			name = cfg.Name
		end
	end)
	if type(name) == "string" and name:sub(1, 1) == "#" then
		name = prettyLocKey(name)
	end

	return name or ("道具" .. tostring(id))
end

local function eidTrinketName(id)
	if not (EID and EID.descriptions) then
		return nil
	end
	local langs = { EID.Config and EID.Config.Language, "zh_cn", "en_us" }
	for _, lang in ipairs(langs) do
		if lang and EID.descriptions[lang] and EID.descriptions[lang].trinkets then
			local entry = EID.descriptions[lang].trinkets[id]
			local name = type(entry) == "table" and (entry[2] or entry[1]) or entry
			if type(name) == "string" and name ~= "" and name:sub(1, 1) ~= "#" then
				return name
			end
		end
	end
	return nil
end

local function trinketName(id)
	local base, golden = trinketBaseId(id)
	local name = ZH_TRINKET_NAMES[base] or eidTrinketName(base)
	if not name then
		pcall(function()
			local cfg = Isaac.GetItemConfig():GetTrinket(base)
			if cfg and cfg.Name and cfg.Name ~= "" then
				name = cfg.Name
			end
		end)
	end
	if not name or name == "" then
		name = "饰品" .. tostring(base)
	end
	if type(name) == "string" and name:sub(1, 1) == "#" then
		name = prettyLocKey(name)
	end
	if golden then
		name = name .. "（金色）"
	end
	return name
end

local function addTrinket(id, owner)
	if not run or not id or id < 0 then
		return
	end
	local base, golden = trinketBaseId(id)
	owner = tostring(owner or "")
	for _, entry in ipairs(run.trinkets or {}) do
		-- 同一饰品可能同时持有普通版和金色版：按（基础 id、是否金色、归属）去重
		local entryGolden = type(entry.name) == "string" and entry.name:find("（金色）", 1, true) ~= nil
		if trinketBaseId(entry.id) == base and entryGolden == golden
			and tostring(entry.owner or "") == owner then
			return
		end
	end
	run.trinkets = run.trinkets or {}
	run.trinkets[#run.trinkets + 1] = { id = base, name = trinketName(id), owner = owner }
	activeRun.dirty = true
end

local GLITCHED_ID_MIN = 2147483648   -- 错误道具的乱码 id（如 4294967295）

-- 道具存在性校验：
-- Isaac 的 HasCollectible / GetCollectibleNum 传入「不存在的 id」是未定义行为——
-- 实测在装了其他 mod 的玩家机器上，1~900 里 800~900 这些空洞 id 会随机返回 true，
-- 结算时被当成「最终持有」写进记录，变成一堆只显示编号的假道具。
-- 所以先问 ItemConfig：只有真正注册过的 id 才允许拿去问 HasCollectible。
local validCollectibleIds = nil
local validCollectibleIsActive = {}   -- id -> true 表示主动道具（ItemType == 3）

local function collectibleConfig(id)
	local okIc, ic = pcall(function() return Isaac.GetItemConfig() end)
	if not okIc or not ic then
		return nil
	end
	local ok, cfg = pcall(function() return ic:GetCollectible(id) end)
	if ok then
		return cfg
	end
	return nil
end

local function trinketConfig(id)
	local okIc, ic = pcall(function() return Isaac.GetItemConfig() end)
	if not okIc or not ic then
		return nil
	end
	local base = trinketBaseId(id)
	local ok, cfg = pcall(function() return ic:GetTrinket(base) end)
	if ok then
		return cfg
	end
	return nil
end

-- 原版道具固定 0..732（MOMS_RING），mod 道具在 733 之后按加载顺序连续追加，
-- 上限取决于玩家装了多少 mod（XML 里的 id 只是 mod 本地关联用，游戏内 ID 由运行时分配，
-- 不会顶掉/错乱原版编号）。用指数探测 + 二分找最后一个有效 id，
-- 不调用 GetCollectibles()（旧文档说 Mac 会崩，列表元素也不可靠）。
local VANILLA_LAST_COLLECTIBLE = 732

local function collectibleExistsAt(ic, id)
	local ok, cfg = pcall(function() return ic:GetCollectible(id) end)
	return ok and cfg ~= nil
end

local function getValidCollectibleIds()
	if validCollectibleIds then
		return validCollectibleIds
	end
	local list = {}
	local okIc, ic = pcall(function() return Isaac.GetItemConfig() end)
	if not okIc or not ic then
		return list            -- 配置还没就绪：不缓存，下次再算
	end
	local last = VANILLA_LAST_COLLECTIBLE
	if collectibleExistsAt(ic, last + 1) then
		local span = 64
		while span <= 1048576 do
			if collectibleExistsAt(ic, last + span) then
				last = last + span
				span = span * 2
			else
				break
			end
		end
		-- mod 道具 id 连续：在 [last+1, last+span-1] 内二分找真正的最大值
		local lo, hi = last + 1, last + span - 1
		while lo <= hi do
			local mid = math.floor((lo + hi) / 2)
			if collectibleExistsAt(ic, mid) then
				last = mid
				lo = mid + 1
			else
				hi = mid - 1
			end
		end
	end
	for id = 1, last do
		local ok, cfg = pcall(function() return ic:GetCollectible(id) end)
		if ok and cfg ~= nil then
			list[#list + 1] = id
			validCollectibleIsActive[id] = (tonumber(cfg.Type) == 3)   -- ItemType.ITEM_ACTIVE
		end
	end
	validCollectibleIds = list
	return list
end

-- 饰品 id 枚举（用于扫「吞下的饰品」：不在饰品格里但 GetTrinketMultiplier > 0）
local VANILLA_LAST_TRINKET = 189
local validTrinketIds = nil

local function getValidTrinketIds()
	if validTrinketIds then
		return validTrinketIds
	end
	local list = {}
	local okIc, ic = pcall(function() return Isaac.GetItemConfig() end)
	if not okIc or not ic or not ic.GetTrinket then
		return list
	end
	local function exists(id)
		local ok, cfg = pcall(function() return ic:GetTrinket(id) end)
		return ok and cfg ~= nil
	end
	local last = VANILLA_LAST_TRINKET
	if exists(last + 1) then
		local span = 64
		while span <= 1048576 do
			if exists(last + span) then
				last = last + span
				span = span * 2
			else
				break
			end
		end
		local lo, hi = last + 1, last + span - 1
		while lo <= hi do
			local mid = math.floor((lo + hi) / 2)
			if exists(mid) then
				last = mid
				lo = mid + 1
			else
				hi = mid - 1
			end
		end
	end
	for id = 1, last do
		if exists(id) then
			list[#list + 1] = id
		end
	end
	validTrinketIds = list
	return list
end

-- 当前玩家类型（拿不到就当 0）
local function currentPlayerType()
	local ok, t = pcall(function()
		local p = Isaac.GetPlayer(0)
		return p and p:GetPlayerType() or 0
	end)
	if ok and type(t) == "number" then return t end
	return 0
end

-- 堕化以撒（21）：8 格道具栏，换第 9 件会把旧的丢回台座，反复换着拿会让同一道具累计 ×2、×5。
-- 这些重复拾取不是「拿了多份」，次数一律记为 1。
local function isTaintedIsaacRun()
	if run and tonumber(run.startChar) == 21 then return true end
	return currentPlayerType() == 21
end

-- 双人/双形态归属代码：
--   J=雅各  E=以扫  L=堕化拉撒路·存活形态  D=堕化拉撒路·死亡形态  空=普通角色
local function ownerCodeForType(ptype)
	ptype = tonumber(ptype) or -1
	if ptype == 19 then return "J" end
	if ptype == 20 then return "E" end
	if ptype == 29 then return "L" end
	if ptype == 38 then return "D" end
	return ""
end

local function ownerCodeForPlayer(p)
	local ok, t = pcall(function() return p:GetPlayerType() end)
	if ok then return ownerCodeForType(t) end
	return ""
end

local function addItem(id, owner)
	if not run or not id or id <= 0 then
		return
	end
	run.items = run.items or {}
	owner = tostring(owner or "")

	if id >= GLITCHED_ID_MIN then
		-- 错误技 / 挑战 45：道具是随机组合出来的「错误道具」，id 与名字都是乱码。
		-- 统一按本局顺序编号成「错误道具1、2、3…」，不显示乱码名。
		run.glitchedSeq = (run.glitchedSeq or 0) + 1
		local seq = run.glitchedSeq
		local kind = 0
		pcall(function()
			local cfg = Isaac.GetItemConfig():GetCollectible(id)
			kind = (cfg and cfg.Type) or 0
		end)
		run.items[#run.items + 1] = { id = 1000000000 + seq, name = "错误道具" .. tostring(seq),
			count = 1, quality = 0, kind = kind, owner = owner }
		return
	end

	for _, entry in ipairs(run.items) do
		if entry.id == id and tostring(entry.owner or "") == owner then
			-- 主动道具换来换去不算「拿到几次」：数量恒为 1（旧记录里已累计的也纠正回来）
			local k = tonumber(entry.kind) or 0
			if k == 0 then
				pcall(function()
					local cfg = Isaac.GetItemConfig():GetCollectible(id)
					k = (cfg and cfg.Type) or 0
				end)
			end
			if k == 3 or isTaintedIsaacRun() then          -- ItemType.ITEM_ACTIVE / 堕化以撒换道具
				entry.count = 1
			else
				entry.count = (entry.count or 1) + 1
			end
			return
		end
	end

	local quality, kind = 0, 0
	pcall(function()
		local cfg = Isaac.GetItemConfig():GetCollectible(id)
		quality = cfg.Quality or 0
		kind = cfg.Type or 0
	end)
	run.items[#run.items + 1] = { id = id, name = itemName(id), count = 1,
		quality = quality, kind = kind, owner = owner }
	activeRun.dirty = true
end

-- Boss 中文名。键是 entities2.xml 的 name 属性（#TOKEN 形式的本地化键），
-- 与 BOSS_ID_TOKENS 配合使用。
-- 译名来源：灰机 wiki「头目」页面给出的实体编号（如 实体/79#79.2.0）与
-- entities2.xml 的 (id, variant) 一一对齐，再换算成 bossID，不是按列表位置猜的。
local BOSS_NAMES = {
	["#MONSTRO"] = "萌死戳",
	["#LARRY_JR"] = "拉里子虫",
	["#FAMINE"] = "饥荒骑士",
	["#THE_DUKE_OF_FLIES"] = "苍蝇公爵",
	["#GEMINI"] = "连体双子",
	["#STEVEN"] = "史蒂文",
	["#GURGLING_BOSS"] = "肉山幼崽头目",
	["#TURDLING"] = "粪山幼崽",
	["#DINGLE"] = "坨坨",
	["#DANGLE"] = "滑坨坨",
	["#LITTLE_HORN"] = "小角恶魔",
	["#RAG_MAN"] = "绷带人",
	["#BABY_PLUM"] = "糖梅宝宝",
	["#PIN"] = "钉头虫",
	["#THE_BLIGHTED_OVUM"] = "凋零双子",
	["#WIDOW"] = "灰寡妇蛛",
	["#HAUNT"] = "大恶灵",
	["#WORMWOOD"] = "茵陈",
	["#LIL_BLUB"] = "小水泡",
	["#RAINMAKER"] = "造雨人",
	["#MIN_MIN"] = "冥明火灵",
	["#CLOG"] = "拦路屎",
	["#COLOSTOMIA"] = "结肠造口袋",
	["#TURDLET"] = "虫形大便",
	["#CHUB"] = "胖蛆",
	["#CHAD"] = "查德",
	["#GURDY"] = "肉山",
	["#THE_FRAIL"] = "脆皮虫",
	["#PESTILENCE"] = "瘟疫骑士",
	["#PEEP"] = "嘘嘘怪",
	["#FISTULA"] = "瘘管团",
	["#GURDY_JR"] = "小肉山",
	["#MEGA_MAW"] = "超级大嘴头",
	["#MEGA_FATTY"] = "超级肥仔",
	["#DARK_ONE"] = "黑暗恶魔",
	["#THE_STAIN"] = "血痕畸胎",
	["#THE_FORSAKEN"] = "被遗弃者",
	["#RAG_MEGA"] = "超级绷带人",
	["#BIG_HORN"] = "巨角恶魔",
	["#BUMBINO"] = "大乞丐宝",
	["#THE_HOLLOW"] = "空心虫",
	["#THE_CARRION_QUEEN"] = "腐蛆女王",
	["#THE_HUSK"] = "尸壳",
	["#THE_WRETCHED"] = "伤痕寡妇蛛",
	["#POLYCEPHALUS"] = "多头畸胎",
	["#TUFF_TWIN"] = "灰岩子虫",
	["#REAP_CREEP"] = "裂面爬墙蛛",
	["#HORNFEL"] = "岩角恶魔",
	["#GREAT_GIDEON"] = "大基甸",
	["#THE_SHELL"] = "枯壳虫",
	["#THE_PILE"] = "骨堆畸胎",
	["#SINGE"] = "焦皮小子",
	["#CLUTCH"] = "附身邪鬼",
	["#MONSTRO_II"] = "萌死戳II",
	["#GISH"] = "吉什",
	["#WAR"] = "战争骑士",
	["#LOKI"] = "洛基",
	["#THE_GATE"] = "守门骷髅",
	["#THE_CAGE"] = "大肥笼",
	["#THE_ADVERSARY"] = "敌手",
	["#BROWNIE"] = "布朗尼",
	["#SISTERS_VIS"] = "开膛姐妹",
	["#THE_BLOAT"] = "充血怪",
	["#MASK_OF_INFAMY"] = "耻辱假面",
	["#SIREN"] = "塞壬",
	["#THE_HERETIC"] = "大异端",
	["#THE_VISAGE"] = "锁链假面",
	["#HORNY_BOYS"] = "魔角兄弟",
	["#MOM"] = "妈妈",
	["#MOMS_HEART"] = "妈妈的心脏",
	["#SCOLEX"] = "头节虫",
	["#TERATOMA"] = "畸胎瘤",
	["#MR_FRED"] = "大弗莱德",
	["#BLASTOCYST"] = "囊胚",
	["#DADDY_LONG_LEGS"] = "长腿蛛父",
	["#LOKII"] = "分身洛基",
	["#MAMA_GURDY"] = "母体肉山",
	["#TRIACHNID"] = "三腿蜘蛛",
	["#THE_MATRIARCH"] = "胖蛆族母",
	["#DEATH"] = "死亡骑士",
	["#CONQUEST"] = "征服骑士",
	["#IT_LIVES"] = "它还活着",
	["#THE_SCOURGE"] = "鞭刃怪",
	["#CHIMERA"] = "嵌体怪",
	["#ROTGUT"] = "腐脏巨面",
	["#RAGLICH"] = "绷带巫妖",
	["Great Gideon (defeated)"] = "大基甸",
	["#MOTHER"] = "母亲",
	["#BLUEBABY"] = "???",
	["#HUSH"] = "死寂",
	["#SATAN"] = "撒但",
	["#ISAAC"] = "以撒",
	["#THE_LAMB"] = "羔羊",
	["#DELIRIUM"] = "精神错乱",
	["#DOGMA"] = "教条",
	["#THE_BEAST"] = "祸兽",
	["#MEGA_SATAN"] = "超级撒但",
	["#ULTRA_GREED"] = "究极贪婪",
	["#ULTRA_GREEDIER"] = "究极大贪婪",
	["#HEADLESS_HORSEMAN"] = "无头骑士",
	["#THE_FALLEN"] = "堕落恶魔",
	["#URIEL"] = "乌列",
	["#GABRIEL"] = "加百列",
	["#KRAMPUS"] = "坎普斯",
	["#ENVY"] = "嫉妒",
	["#GLUTTONY"] = "暴食",
	["#GREED"] = "贪婪",
	["#LUST"] = "色欲",
	["#PRIDE"] = "傲慢",
	["#SLOTH"] = "懒惰",
	["#WRATH"] = "暴怒",
	["#SUPER_ENVY"] = "超级嫉妒",
	["#SUPER_GLUTTONY"] = "超级暴食",
	["#SUPER_GREED"] = "超级贪婪",
	["#SUPER_LUST"] = "超级色欲",
	["#SUPER_PRIDE"] = "超级傲慢",
	["#SUPER_SLOTH"] = "超级懒惰",
	["#SUPER_WRATH"] = "超级暴怒",
}


-- 楼层中文名（名字与编号依据灰机 wiki「控制台/变量表/stage」）
-- 键是 BackdropType 枚举值，和 isaac-typescript-definitions 里的 BackdropType 一致。
local BACKDROP_NAMES = {
	[1] = "地下室", [2] = "地窖", [3] = "燃烧地下室",
	[4] = "洞穴", [5] = "墓穴", [6] = "淹水洞穴",
	[7] = "深牢", [8] = "坟场", [9] = "阴湿深牢",
	[10] = "子宫", [11] = "血宫", [12] = "结痂子宫",
	[13] = "???", [14] = "阴间", [15] = "教堂",
	[16] = "暗室", [17] = "玩具箱", [18] = "超级撒但",
	[31] = "下水道", [32] = "矿洞", [33] = "陵墓", [34] = "尸宫",
	[40] = "陵墓", [41] = "陵墓", [42] = "陵墓",
	[43] = "尸宫", [44] = "尸宫",
	[45] = "污水井", [46] = "灰坑", [47] = "炼狱", [48] = "死域",
}

-- 只有"整层地板"类背景才算路线节点；图书馆/商店/隐藏房这些是房间背景，
-- 拿它们当楼层会把路线写成"地下室1>图书馆1>商店1"。
local FLOOR_BACKDROPS = {}
for id in pairs(BACKDROP_NAMES) do
	FLOOR_BACKDROPS[id] = true
end

-- 当前房间所属楼层的背景。
-- ① API 里没有 Level:GetBackdropType()，背景类型只能从 Room 上取；
-- ② 恶魔房/献祭房/隐藏房会带自己的背景（阴间、暗室…），拿它们当楼层会把
--    路线写成「地窖1 › 阴间1 › 地窖1」，所以只在普通房/头目房采样。
local function roomBackdrop()
	local backdrop = 0
	pcall(function()
		local room = Game():GetRoom()
		if room then
			local kind = room:GetType()
			if kind == RoomType.ROOM_DEFAULT or kind == RoomType.ROOM_BOSS then
				backdrop = room:GetBackdropType()
			end
		end
	end)
	if type(backdrop) ~= "number" or not FLOOR_BACKDROPS[backdrop] then
		return nil
	end
	return backdrop
end

local function floorName()
	local backdrop = roomBackdrop()
	return backdrop and BACKDROP_NAMES[backdrop] or nil
end

-- 楼层编号每章只有 I / II（1 或 2）：LevelStage 1=地下室I、2=地下室II、3=洞穴I、4=洞穴II…
-- 1-8 是跨章的全局序号，不能直接当层号用（否则洞穴会写成"洞穴3"）。
local function floorNo(stage)
	if stage >= 1 and stage <= 8 then
		return tostring(((stage - 1) % 2) + 1)
	end
	return ""
end

-- 只能看 stage、不能看房间背景的楼层（虚空每间房背景是随机的）
local STAGE_FIXED_NAMES = {
	[12] = "虚空",
	[13] = "家",
}

-- 挑战 45（错误技）整层背景/主题会被随机替换，房间背景认不出楼层，只能按 stage 用基础章名
local STAGE_BASE_NAMES = {
	[1] = "地下室", [2] = "地下室",
	[3] = "洞穴", [4] = "洞穴",
	[5] = "深牢", [6] = "深牢",
	[7] = "子宫", [8] = "子宫",
	[9] = "???",
}

local function isRandomThemeRun()
	local challenge = 0
	pcall(function() challenge = Isaac.GetChallenge() or 0 end)
	return challenge == 45
end

pushRoute = function()
	-- 每层只在「切层后的第一间普通房」采一次样：
	-- 逐帧读背景会被恶魔房/献祭房/切层瞬间的临时背景带跑。
	if not run or not run._needFloor then return end
	if (run._floorDelay or 0) > 0 then
		run._floorDelay = run._floorDelay - 1
		return
	end

	local stage = 0
	pcall(function()
		local level = Game():GetLevel()
		-- 贪婪模式的 stage 序号和普通模式不一致，Getter 会换算成普通楼层序号
		local okAbs, abs = pcall(function() return level:GetAbsoluteStage() end)
		if okAbs and type(abs) == "number" and abs >= 1 then
			stage = abs
		else
			stage = level:GetStage()
		end
	end)

	local name = STAGE_FIXED_NAMES[stage]
	if not name then
		if isRandomThemeRun() and STAGE_BASE_NAMES[stage] then
			name = STAGE_BASE_NAMES[stage] .. floorNo(stage)
		else
			name = floorName()                   -- 还没进普通房，下一帧再看
			if not name then return end
			name = name .. floorNo(stage)
		end
	end

	run.route = run.route or {}
	-- 每触发一次切层 / 新开一层就记一段：遗忘药、骰子房 5 点重置本层（层数不变）也会记
	run.route[#run.route + 1] = name
	run._needFloor = false
	run._floorDelay = 0
	activeRun.dirty = true
end

-- bossID -> entities2.xml 的 name（本地化 key）。Entity:GetBossID() 与 Room:GetBossID()
-- 返回的都是这个 bossID，用它查表最可靠（实体 Type 与 bossID 不是一回事）。
local BOSS_ID_TOKENS = {
	[1] = "#MONSTRO",
	[2] = "#LARRY_JR",
	[3] = "#CHUB",
	[4] = "#GURDY",
	[5] = "#MONSTRO_II",
	[6] = "#MOM",
	[7] = "#SCOLEX",
	[8] = "#MOMS_HEART",
	[9] = "#FAMINE",
	[10] = "#PESTILENCE",
	[11] = "#WAR",
	[12] = "#DEATH",
	[13] = "#THE_DUKE_OF_FLIES",
	[14] = "#PEEP",
	[15] = "#LOKI",
	[16] = "#BLASTOCYST",
	[17] = "#GEMINI",
	[18] = "#FISTULA",
	[19] = "#GISH",
	[20] = "#STEVEN",
	[21] = "#CHAD",
	[22] = "#HEADLESS_HORSEMAN",
	[23] = "#THE_FALLEN",
	[24] = "#SATAN",
	[25] = "#IT_LIVES",
	[26] = "#THE_HOLLOW",
	[27] = "#THE_CARRION_QUEEN",
	[28] = "#GURDY_JR",
	[29] = "#THE_HUSK",
	[30] = "#THE_BLOAT",
	[31] = "#LOKII",
	[32] = "#THE_BLIGHTED_OVUM",
	[33] = "#TERATOMA",
	[34] = "#WIDOW",
	[35] = "#MASK_OF_INFAMY",
	[36] = "#THE_WRETCHED",
	[37] = "#PIN",
	[38] = "#CONQUEST",
	[39] = "#ISAAC",
	[40] = "#BLUEBABY",
	[41] = "#DADDY_LONG_LEGS",
	[42] = "#TRIACHNID",
	[43] = "#HAUNT",
	[44] = "#DINGLE",
	[45] = "#MEGA_MAW",
	[46] = "#THE_GATE",
	[47] = "#MEGA_FATTY",
	[48] = "#THE_CAGE",
	[49] = "#MAMA_GURDY",
	[50] = "#DARK_ONE",
	[51] = "#THE_ADVERSARY",
	[52] = "#POLYCEPHALUS",
	[53] = "#MR_FRED",
	[54] = "#THE_LAMB",
	[55] = "#MEGA_SATAN",
	[56] = "#GURGLING_BOSS",
	[57] = "#THE_STAIN",
	[58] = "#BROWNIE",
	[59] = "#THE_FORSAKEN",
	[60] = "#LITTLE_HORN",
	[61] = "#RAG_MAN",
	[62] = "#ULTRA_GREED",
	[63] = "#HUSH",
	[64] = "#DANGLE",
	[65] = "#TURDLING",
	[66] = "#THE_FRAIL",
	[67] = "#RAG_MEGA",
	[68] = "#SISTERS_VIS",
	[69] = "#BIG_HORN",
	[70] = "#DELIRIUM",
	[71] = "#ULTRA_GREEDIER",
	[72] = "#THE_MATRIARCH",
	[73] = "#THE_PILE",
	[74] = "#REAP_CREEP",
	[75] = "#LIL_BLUB",
	[76] = "#WORMWOOD",
	[77] = "#RAINMAKER",
	[78] = "#THE_VISAGE",
	[79] = "#SIREN",
	[80] = "#TUFF_TWIN",
	[81] = "#THE_HERETIC",
	[82] = "#HORNFEL",
	[83] = "#GREAT_GIDEON",
	[84] = "#BABY_PLUM",
	[85] = "#THE_SCOURGE",
	[86] = "#CHIMERA",
	[87] = "#ROTGUT",
	[88] = "#MOTHER",
	[91] = "#MIN_MIN",
	[92] = "#CLOG",
	[93] = "#SINGE",
	[94] = "#BUMBINO",
	[95] = "#COLOSTOMIA",
	[96] = "#THE_SHELL",
	[97] = "#TURDLET",
	[98] = "#RAGLICH",
	[99] = "#DOGMA",
	[100] = "#THE_BEAST",
	[101] = "#HORNY_BOYS",
	[102] = "#CLUTCH",
	[110] = "Great Gideon (defeated)",
}

-- Entity:GetName() 在 API 里不存在（老版本靠它取名，所以永远拿到空），
-- 名字只能走 EntityConfig。中文环境返回的就是游戏内译名。
local function entityConfigName(kind, variant)
	if not kind or kind <= 0 then
		return nil
	end
	local ok, name = pcall(function()
		local cfg = EntityConfig.GetEntity(kind, variant or 0, 0)
		if cfg then
			return cfg:GetName()
		end
	end)
	if ok and type(name) == "string" and name ~= "" then
		return name
	end
	return nil
end

-- 未收录的 token：#BIG_HORN -> Big Horn
local function prettyToken(token)
	local plain = tostring(token or ""):gsub("^#", ""):gsub("_", " ")
	plain = plain:gsub("(%a)(%w*)", function(a, b) return a:upper() .. b:lower() end)
	return plain
end

local function bossName(token)
	if type(token) ~= "string" or token == "" then
		return "未知Boss"
	end
	return BOSS_NAMES[token] or prettyToken(token)
end

-- bossID 优先（表里是手写中文名），查不到再问引擎要游戏内译名
local bossLabelCache = {}

-- 没有 bossID 的小 Boss（entities2.xml 里 boss="1" 但 bossID 为空）：按实体类型 / 变体映射到 token。
-- 只认这些确实会当 Boss 打的（七大罪 + 乌列 / 加百列）；其它 boss="1" 但没有 bossID 的
-- （堕化雅各的暗黑以扫 866、母亲的暗影 867、调试假人 964、门 / 洞 / 特效 294/411/1000.x 等）
-- 不是普通 Boss，不能拿去记，否则会冒出「Boss0」。
local BOSS_TYPE_TOKENS = {
	[46] = "#SLOTH", [47] = "#LUST", [48] = "#WRATH", [49] = "#GLUTTONY",
	[50] = "#GREED", [51] = "#ENVY", [52] = "#PRIDE",
	[271] = "#URIEL", [272] = "#GABRIEL",
}
local BOSS_TYPE_VARIANT_TOKENS = {
	["46.1"] = "#SUPER_SLOTH", ["47.1"] = "#SUPER_LUST", ["48.1"] = "#SUPER_WRATH",
	["49.1"] = "#SUPER_GLUTTONY", ["50.1"] = "#SUPER_GREED", ["51.1"] = "#SUPER_ENVY",
	["52.1"] = "#SUPER_PRIDE",
}

local function bossTypeToken(kind, variant)
	local k = tostring(tonumber(kind) or 0) .. "." .. tostring(tonumber(variant) or 0)
	return BOSS_TYPE_VARIANT_TOKENS[k] or BOSS_TYPE_TOKENS[tonumber(kind) or 0]
end

local function bossLabelById(bid, kind, variant)
	bid = tonumber(bid) or 0
	local key = bid .. ":" .. tostring(kind or 0) .. ":" .. tostring(variant or 0)
	if bossLabelCache[key] then
		return bossLabelCache[key]
	end
	local token = BOSS_ID_TOKENS[bid]
	if not token and bid <= 0 then
		token = bossTypeToken(kind, variant)
	end
	local localized = entityConfigName(kind, variant)
	local label
	if token then
		if BOSS_NAMES[token] then
			label = BOSS_NAMES[token]
		elseif localized and localized:sub(1, 1) ~= "#" then
			label = localized
		else
			label = prettyToken(token)
		end
	elseif localized then
		if localized:sub(1, 1) == "#" then
			label = prettyToken(localized)
		else
			label = localized
		end
	else
		label = "Boss" .. tostring(bid)
	end
	if token and not BOSS_NAMES[token] then
		Isaac.DebugString(string.format("[RunArchive] boss without zh: %s (type=%s variant=%s)",
			tostring(token), tostring(kind), tostring(variant)))
	end
	bossLabelCache[key] = label
	return label
end

-- label 形如 "名字@01:23@类型@秒"
local function bossLabelName(label)
	return tostring(label or ""):match("^([^@]*)") or ""
end

local function addBoss(label)
	if not run then
		return
	end
	run.bosses = run.bosses or {}
	local name = bossLabelName(label)
	for _, existing in ipairs(run.bosses) do
		if bossLabelName(existing) == name then
			return
		end
	end
	run.bosses[#run.bosses + 1] = label
	activeRun.dirty = true
end

-- 道具/饰品：碰撞不等于真的拿到（商店买不起、空台座都会触发碰撞）。
-- 更关键的是引擎有 item queue：碰撞那帧只会 "item taken without exchange"，
-- 真正 Adding collectible 要等 queue flush（可能拖到下一次切房），
-- 所以不能在下一帧就下结论，要给一个窗口，拿到就记、超时才丢。
local PICKUP_TIMEOUT = 600   -- 帧（约 10 秒）
local MIN_RUN_SECONDS = 10   -- 不足 10 秒的对局不记录（防长按 R 刷记录）

pendingPickups = {}

local function pickupAcquired(player, p)
	if p.kind == "item" then
		local okHas, has = pcall(function() return player:HasCollectible(p.id) end)
		if okHas and has == true and not p.had then
			return true
		end
		local okNum, num = pcall(function() return player:GetCollectibleNum(p.id) end)
		if okNum and type(num) == "number" and num > p.before then
			return true
		end
		return false
	end
	local okHas, has = pcall(function() return playerHasTrinket(player, p.id) end)
	return (okHas and has == true and not p.had) == true
end

local function flushPickups()
	if #pendingPickups == 0 then
		return
	end
	if not run then
		-- 本局已结算，队列作废
		pendingPickups = {}
		return
	end
	local frame = Isaac.GetFrameCount()
	for i = #pendingPickups, 1, -1 do
		local p = pendingPickups[i]
		-- 雅各&以扫 有两个人：必须用碰到这件东西的那个玩家去查，不能固定查玩家 0
		local player = p.player or Isaac.GetPlayer(0)
		if not player then player = Isaac.GetPlayer(0) end
		local ok, got = false, false
		if player then ok, got = pcall(pickupAcquired, player, p) end
		if ok and got then
			if p.kind == "item" then
				addItem(p.id, p.owner)
			else
				addTrinket(p.rawId or p.id, p.owner)
			end
			table.remove(pendingPickups, i)
		elseif frame > p.deadline then
			Isaac.DebugString(string.format("[RunArchive] pickup %s %s not acquired, dropped",
				tostring(p.kind), tostring(p.id)))
			table.remove(pendingPickups, i)
		end
	end
end

mod:AddCallback(ModCallbacks.MC_PRE_PICKUP_COLLISION, function(_, pickup, collider)
	if not run or not state.enabled then
		return nil
	end
	local player = collider and collider:ToPlayer()
	if not player then
		return nil
	end
	local variant = pickup.Variant
	local rawId = tonumber(pickup.SubType) or 0
	local id = rawId
	if id <= 0 then
		return nil                      -- 空台座（拿完以后还会一直撞），忽略
	end

	local kind
	if variant == PickupVariant.PICKUP_COLLECTIBLE then
		kind = "item"
		-- 不存在的道具 id 不查 HasCollectible（未定义行为）；错误道具（乱码 id）除外
		if id < GLITCHED_ID_MIN and not collectibleConfig(id) then
			return nil
		end
	elseif variant == PickupVariant.PICKUP_TRINKET then
		kind = "trinket"
		-- 金色饰品带 0x8000 标记：统一用基础 id 校验/记录，rawId 留着给名字加「（金色）」
		id = trinketBaseId(id)
		if not trinketConfig(id) then
			return nil
		end
	else
		return nil
	end

	-- 同一件东西连着撞好几帧，只在第一次登记
	for _, queued in ipairs(pendingPickups) do
		if queued.kind == kind and queued.id == id then
			return nil
		end
	end

	local before, had = 0, false
	pcall(function()
		if kind == "item" then
			before = player:GetCollectibleNum(id) or 0
			had = player:HasCollectible(id) == true
		else
			had = playerHasTrinket(player, id) == true
		end
	end)

	pendingPickups[#pendingPickups + 1] = {
		kind = kind, id = id, rawId = rawId, player = player, owner = ownerCodeForPlayer(player),
		before = tonumber(before) or 0, had = had == true,
		deadline = Isaac.GetFrameCount() + PICKUP_TIMEOUT,
	}
	return nil
end)

-- Boss：房间清空（或通关结算瞬间）才算击败。名字只能靠 bossID —— Entity:GetName() 不存在。
-- 以前只认 ROOM_BOSS 房 +「房间没清空就 armed」，有两个问题：
--   ① 回溯路线里会走过「已经打过的空 Boss 房」：进房瞬间 IsClear() 还是 false 就把 pending 置为 armed，
--      随后房间是 clear 的 → 记成「妈妈@00:00」这种 0 秒幽灵 Boss。现在必须真的扫到 Boss 实体才 armed；
--   ② 回溯线的教条 / 祸兽不在普通 Boss 房（而且祸兽一死直接通关，房间来不及变 clear）→ 以前整个漏记。
--      现在任何房间都扫；教条（950）不记、只记祸兽（951 本体 variant 0）；通关结算时把还没记的 pending 补上。
local BOSS_SKIP_TYPES = { [950] = true }   -- 教条（含 Dogma's TV / 天使形态）：不记录
local BEAST_TYPE = 951                      -- 祸兽本体 variant 0；背景 / 超级四骑士 / 灵魂等变体不记
local BOSS_SKIP_ROOMS = { [17] = true }     -- RoomType.ROOM_BOSSRUSH

-- 特殊楼层只认「本层真正的 Boss」：
--   · 暗室（背景 16）：羔羊 54 / 超级撒但 55 / 精神错乱 70
--   · 玩具箱（背景 17，即宝箱层）：??? 40 / 精神错乱 70
--   · 虚空（stage 12）：只有精神错乱 70；其它房间刷出的各层 Boss 全是杂兵，不算
--   · 家（stage 13）：只有祸兽（按实体 951 单独放行），其余一律不算
-- 这些层的普通房 / 红房间里会成批出现带血条的小 Boss（暗室、虚空、宝箱层尤其多），全都不进 Boss 列表。
local specialBoss = {
	ids = {
		void = { [70] = true },
		darkroom = { [54] = true, [55] = true, [70] = true },
		chest = { [40] = true, [70] = true },
		home = {},
	},
}
function specialBoss.special()
	local level = nil
	pcall(function() level = Game():GetLevel() end)
	local stage = 0
	if level then
		local okAbs, abs = pcall(function() return level:GetAbsoluteStage() end)
		if okAbs and type(abs) == "number" and abs >= 1 then stage = abs else stage = level:GetStage() end
	end
	stage = tonumber(stage) or 0
	if stage == 12 then return "void" end
	if stage == 13 then return "home" end
	local bd = nil
	pcall(function()
		local room = Game():GetRoom()
		if room then
			local kind = room:GetType()
			if kind == RoomType.ROOM_DEFAULT or kind == RoomType.ROOM_BOSS then
				bd = room:GetBackdropType()
			end
		end
	end)
	if bd == 16 then return "darkroom" end
	if bd == 17 then return "chest" end
	return nil
end

local function bossEntityRecordable(kind, variant, bid, rtype, special)
	if BOSS_SKIP_TYPES[kind] then
		return false
	end
	if kind == BEAST_TYPE then
		return variant == 0
	end
	-- 非 Boss 房（普通房 / 挑战房 / 红房间等）里带血条的 Boss 一律不记；
	-- 回溯线的祸兽（上面已放行）是唯一例外
	if rtype ~= nil and rtype ~= RoomType.ROOM_BOSS then
		return false
	end
	if special then
		-- 特殊楼层：只认该层真正的 Boss，别的带血条实体全部过滤
		local allow = specialBoss.ids[special]
		return (bid and bid > 0 and allow and allow[bid] == true) or false
	end
	if bid and bid > 0 then
		return true
	end
	-- bossID 为空（0）：只认白名单里的小 Boss（七大罪 / 乌列 / 加百列），其余 boss="1" 实体不记
	return bossTypeToken(kind, variant) ~= nil
end

local function scanBosses(pending, rtype)
	pending.seen = pending.seen or {}
	pending.byId = pending.byId or {}
	local special = specialBoss.special()
	pending.specialFloor = special
	local found = pending.seen
	local okList, entities = pcall(Isaac.GetRoomEntities)
	if not okList or type(entities) ~= "table" then
		return
	end
	for _, entity in ipairs(entities) do
		local isBoss = false
		pcall(function() isBoss = entity:IsBoss() end)
		if isBoss then
			local kind = tonumber(entity.Type) or 0
			local variant = tonumber(entity.Variant) or 0
			local bid = 0
			local okId, id = pcall(function() return entity:GetBossID() end)
			if okId then
				bid = tonumber(id) or 0
			end
			if bossEntityRecordable(kind, variant, bid, rtype, special) then
				local label = bossLabelById(bid, kind, variant)
				if label then
					pending.armed = true
					if bid > 0 then
						pending.byId[bid] = pending.byId[bid] or label
						pending.iconBid = pending.iconBid or bid
					end
					if not found[label] then
						found[label] = true
						pending.names[#pending.names + 1] = label
						pending.kind = pending.kind or kind
					end
				end
			end
		end
	end
end

-- 把一间房里打完的 Boss 写进记录。
-- 这一间房的「本体 Boss」以房间自带 bossID 为准（含双 Boss 房的第二个）：
-- 超级撒但 / 精神错乱 房里召唤的小 Boss（天启四骑士等）也会 IsBoss，
-- 有房间 bossID 时只用房间 bossID；拿不到 bossID 时（如家中的祸兽房）退回扫描到的 IsBoss 实体。
local function flushBossPending(pending, room)
	if not pending or not pending.armed then
		return
	end
	local ids = {}
	if room then
		local okA, a = pcall(function() return room:GetBossID() end)
		a = tonumber(a)
		if okA and a and a > 0 then ids[#ids + 1] = a end
		local okB, b = pcall(function() return room:GetSecondBossID() end)
		b = tonumber(b)
		if okB and b and b > 0 and b ~= a then ids[#ids + 1] = b end
	end
	local names = {}
	local allowSet = pending.specialFloor and specialBoss.ids[pending.specialFloor] or nil
	for _, bid in ipairs(ids) do
		if allowSet and not allowSet[bid] then
			-- 特殊楼层里非本层主 Boss 的房间 bossID 直接丢弃
		else
			local label = (pending.byId and pending.byId[bid]) or bossLabelById(bid, 0, 0)
			if label and label ~= "" then
				local dup = false
				for _, n in ipairs(names) do if n == label then dup = true; break end end
				if not dup then names[#names + 1] = label end
			end
		end
	end
	if #names == 0 then
		names = pending.names
	end
	if #names == 0 then
		return
	end
	local iconBid = (ids[1] and tonumber(ids[1])) or pending.iconBid or 0
	local ms = math.max(0, nowMs() - (pending.enteredMs or nowMs()))
	local clock = string.format("%02d:%02d", math.floor(ms / 60000), math.floor(ms / 1000) % 60)
	local sec = math.floor(ms / 1000)
	local base = string.format("%s@%s@%s@%d", table.concat(names, "+"), clock, tostring(pending.kind or 0), sec)
	if iconBid and iconBid > 0 then
		base = base .. "@" .. string.format("%d", iconBid)
	end
	addBoss(base)
end

-- 每帧：同步 MCM 开关 → 确认拾取 → 采样本层路线 → 扫 Boss 房是否打完
mod:AddCallback(ModCallbacks.MC_POST_UPDATE, function()
	refreshEnabled()
	flushPickups()
	-- F7 面板打开期间：锁死玩家操作（每帧重申）。
	-- 只设一次 ControlsEnabled=false 在个别版本/被引擎或其他 mod 改回时仍会走动，
	-- 这里再加 ControlsCooldown（麻痹药同款字段，>0 时引擎直接屏蔽操作）兜底。
	if panel and panel.open then
		local ok0, p0 = pcall(function() return Isaac.GetPlayer(0) end)
		if not ok0 then p0 = nil end
		if p0 then
			pcall(function() p0.ControlsEnabled = false end)
			pcall(function() p0.ControlsCooldown = 5 end)
		end
		-- 双人角色（雅各&以扫）：另一个玩家也一起锁
		local isDualNow = false
		pcall(function()
			local t = p0:GetPlayerType()
			isDualNow = (t == 19 or t == 20)
		end)
		if isDualNow then
			pcall(function()
				local twin = p0:GetOtherTwin()
				if twin and twin ~= p0 then
					twin.ControlsEnabled = false
					twin.ControlsCooldown = 5
				end
			end)
		end
	end
	if rerollPendingFrames > 0 then
		rerollPendingFrames = rerollPendingFrames - 1
	end
	if not run or not state.enabled then
		return
	end
	run.lastSeenMs = nowMs()
	-- 局中活动存档：有改动后 1.5 秒内落盘，平时每 10 秒刷新一次已用时长
	local tnow = nowMs()
	if tnow - activeRun.lastWriteMs >= (activeRun.dirty and 1500 or 5000) then
		persistActiveRun()
	end
	-- 每 15 帧（约 0.25 秒）存一份玩家快照，退出时靠它结算旧局
	local frame = Isaac.GetFrameCount()
	if not run.snap or frame - (run.snapFrame or 0) >= 15 then
		run.snap = captureSnapshot(Isaac.GetPlayer(0))
		run.snapFrame = frame
		checkReroll(run.snap)   -- 持有集合大幅变化 / 主动道具刚好用了 D4 之类 → 记一次重掷
	end
	pushRoute()
	local room = Game():GetRoom()
	if not room then
		return
	end
	local rtype = room:GetType()
	if BOSS_SKIP_ROOMS[rtype] then
		-- Boss Rush 等挑战房：不记录（一波波小 Boss 拼起来没意义）
		run.pendingBoss = nil
		return
	end
	-- 记录当前房间身份：切房就作废上一间房没结算的 pending，空 Boss 房路过不会留下痕迹
	local roomId = nil
	pcall(function() roomId = Game():GetLevel():GetCurrentRoomIndex() end)
	roomId = tonumber(roomId) or 0
	local pending = run.pendingBoss
	if pending and pending.roomId ~= roomId then
		run.pendingBoss = nil
		pending = nil
	end
	if not pending then
		pending = { names = {}, seen = {}, kind = nil, armed = false, enteredMs = nowMs(), roomId = roomId, rtype = rtype }
		run.pendingBoss = pending
	end

	scanBosses(pending, rtype)

	if not room:IsClear() then
		-- 兜底：个别 mod Boss 没在 entities2.xml 里标 boss="1"（IsBoss() 为 false）。
		-- 只在真正的 Boss 房、且场上确实有敌人才 armed——空 Boss 房刚进房时 IsClear() 也会短暂为 false。
		if not pending.armed and rtype == RoomType.ROOM_BOSS then
			local okC, cnt = pcall(function() return Isaac.CountEnemies() end)
			if okC and (tonumber(cnt) or 0) > 0 then
				pending.armed = true
			end
		end
		return
	end

	run.pendingBoss = nil
	if not pending.armed then
		return
	end
	flushBossPending(pending, room)
end)

mod:AddCallback(ModCallbacks.MC_POST_NEW_LEVEL, function()
	-- 切层瞬间楼层还没加载好，这里只打标记，真正的采样在 POST_UPDATE
	if run then
		run._needFloor = true
		run._floorDelay = 10
	end
end)

-- 开始 / 继续一局。isContinued=true 是「继续游戏」，同一局接着打；
-- false 是新开一局 —— 长按 R 重开、回主菜单后重开、重开挑战都会走到这里，
-- 此时如果还有没结算的旧局，按「中断」结算掉。
mod:AddCallback(ModCallbacks.MC_POST_GAME_STARTED, function(_, isContinued)
	refreshEnabled()
	if not state.enabled then
		run = nil
		return
	end
	if isContinued == true then
		if run then
			-- 继续游戏会重新加载当前楼层（POST_NEW_LEVEL 可能已经给 run 打了 _needFloor），
			-- 这是同一层接着打，不是新楼层
			run._needFloor = nil
			run._floorDelay = nil
			return
		end
		-- 上一段会话崩溃/强退过：从 .active_run 恢复这局的路线、道具、重掷、时长
		if restoreActiveRun() then
			run._needFloor = nil
			run._floorDelay = nil
			return
		end
	end
	if run then
		finalizeRun("中断")
	elseif isContinued ~= true and restoreActiveRun() then
		-- 崩溃后没有点「继续游戏」而是直接开了新局：把崩溃那局按「中断」结算
		finalizeRun("中断")
	end
	beginRun()
end)

-- ==================== 死亡原因 ====================
-- Entity 没有 GetName()，名字只能走 EntityConfig。这里记最后一次伤害来源的
-- 原始字段（不留实体引用，避免句柄失效），结算时再翻成人话。
mod:AddCallback(ModCallbacks.MC_ENTITY_TAKE_DMG, function(_, entity, amount, flags, source, countdown)
	if not run or not state.enabled then
		return nil
	end
	if not entity or not amount or amount <= 0 then
		return nil
	end
	local player = entity:ToPlayer()
	if not player then
		return nil
	end

	local st, sv, sid = 0, 0, 0
	if source then
		st = tonumber(source.Type) or 0
		sv = tonumber(source.Variant) or 0
		local srcEntity = source.Entity
		if srcEntity then
			-- 被泪弹/弹幕打死时，真正动手的是 SpawnerEntity，不然只能记成"敌方弹幕"
			pcall(function()
				local spawner = srcEntity.SpawnerEntity
				if spawner then
					srcEntity = spawner
					st = tonumber(spawner.Type) or st
					sv = tonumber(spawner.Variant) or sv
				end
			end)
			local okBid, bid = pcall(function() return srcEntity:GetBossID() end)
			if okBid and tonumber(bid) and tonumber(bid) > 0 then
				sid = tonumber(bid)
			end
		end
	end
	run.lastHit = { type = st, variant = sv, bossId = sid }
	return nil
end)

-- 常见"环境"死因（EntityConfig 不可用时唯一能用的名字来源）
local HAZARD_NAMES = {
	[0] = "陷阱 / 环境",
	[2] = "敌方泪弹",      -- TEAR
	[9] = "敌方弹幕",      -- PROJECTILE
	[1000] = "环境特效",   -- EFFECT：火焰、岩浆、电流、地刺
	[33] = "火焰",         -- FIREPLACE
	[4] = "炸弹",          -- BOMB
	[7] = "激光",          -- LASER
	[240] = "怪液",        -- WALL_CREEP
	[241] = "怪液",        -- RAGE_CREEP
	[242] = "怪液",        -- BLIND_CREEP
}

local function killerLabel()
	local hit = run and run.lastHit
	if not hit then
		return ""
	end
	local kind = tonumber(hit.type) or 0

	-- Boss/精英：直接给中文名
	if (hit.bossId or 0) > 0 then
		local token = BOSS_ID_TOKENS[hit.bossId]
		if token and BOSS_NAMES[token] then
			return BOSS_NAMES[token]
		end
		local localized = entityConfigName(kind, hit.variant)
		if localized then
			return (localized:sub(1, 1) == "#") and prettyToken(localized) or localized
		end
		return token and prettyToken(token) or "Boss"
	end

	if kind == 0 then
		return "陷阱 / 环境"
	end

	-- EntityConfig 在没装 Repentogon 时不存在，只能靠类型表
	if HAZARD_NAMES[kind] then
		return HAZARD_NAMES[kind]
	end
	local localized = entityConfigName(kind, hit.variant)
	if localized then
		local plain = (localized:sub(1, 1) == "#") and prettyToken(localized) or localized
		if plain ~= "" then
			return plain
		end
	end
	Isaac.DebugString(string.format("[RunArchive] killer unnamed: type=%s variant=%s",
		tostring(kind), tostring(hit.variant)))
	return "敌人"
end

-- 玩家状态快照：最终持有的道具/主动/饰品、面板、血量、套装、护盾。
-- 「中断」是在下一局开局时才结算的，那时新的 player 已经顶掉了旧局的 player，
-- 直接读会拿到新局的开局状态（比如挑战 45 的初始 错误技），所以退出前先存快照。
--
-- 特殊角色：
--   · 雅各&以扫（19/20）：两个 EntityPlayer，各自有独立道具/饰品/主动/血量/属性，
--     用 GetOtherTwin() 拿到另一个；拾取记录也按「谁碰的」归属。
--   · 堕化拉撒路（29/38）：平时只有一个 EntityPlayer，另一形态不在场（没长子名分时
--     GetOtherTwin() 返回 nil）。每次在场就把它那一形态的道具/饰品/主动/血量/属性缓存到
--     run.lazarusForms[形态]，结算时把两个形态合并；属性保留「当前形态 + 另一形态」两份。
--   · 店长/堕化店主（14/33）：硬币心在 Lua 里就是红心容器（GetHearts），血量按红心读；
--     但不能用「总血量为 0」判幽灵形态（它们血量归零只会是死亡，不会变白火游魂）。
--   · 堕化以撒（21）：8 格道具栏反复换道具，次数见 addItem，恒为 1。
local DUAL_JACOB = 19
local DUAL_ESAU = 20
local TYPE_TAINTED_LAZARUS = 29
local TYPE_DEAD_TAINTED_LAZARUS = 38
local TYPE_KEEPER = 14
local TYPE_KEEPER_B = 33

local function addUnique(list, v)
	for _, x in ipairs(list) do
		if x == v then return end
	end
	list[#list + 1] = v
end

local function addUniqueAll(list, src)
	for _, v in ipairs(src or {}) do
		addUnique(list, v)
	end
end

local function snapshotOnePlayer(p, ghostHint, includeSmelted)
	if not p then
		return nil
	end
	local function get(fn)
		local ok, v = pcall(fn)
		return ok and v or 0
	end
	local part = { finalTrinkets = {}, finalActives = {}, finalItems = {}, forms = {}, shields = {} }

	-- 饰品槽最多 4 个（挎包 / 肚脐），主动槽最多 3 个（书包 / 背包）
	for slot = 0, 3 do
		local ok, trinket = pcall(function() return p:GetTrinket(slot) end)
		trinket = tonumber(trinket)
		if ok and trinket and trinket > 0 then
			-- 金色饰品带 0x8000 标记，统一存基础 id（图标/名字/比对都按基础 id），另外记一下金色
			local base, golden = trinketBaseId(trinket)
			part.finalTrinkets[#part.finalTrinkets + 1] = base
			if golden then
				part.trinketGolden = part.trinketGolden or {}
				part.trinketGolden[base] = true
			end
		end
	end
	-- 吞下的饰品（Gulp! 药丸 / 冶炼器）：已不在饰品格里，但效果仍在身上，照样算最终持有。
	-- GetTrinketMultiplier 对「格子里持有的 + 已吞下的」都返回 > 0（金色饰品通常为 2）。
	local okMult, hasMult = pcall(function() return p.GetTrinketMultiplier ~= nil end)
	if includeSmelted and okMult and hasMult then
		for _, tid in ipairs(getValidTrinketIds()) do
			local okQ, mult = pcall(function() return p:GetTrinketMultiplier(tid) end)
			if okQ and (tonumber(mult) or 0) > 0 then
				addUnique(part.finalTrinkets, tid)
			end
		end
	end
	for slot = 0, 2 do
		local ok, item = pcall(function() return p:GetActiveItem(slot) end)
		item = tonumber(item)
		if ok and item and item > 0 then
			part.finalActives[#part.finalActives + 1] = item
		end
	end
	-- 只算能承伤的：已填充红心 + 魂心 + 黑心 + 骨心 + 腐心，金心不算
	-- 店主/堕化店主的硬币心在引擎里就是红心容器，GetHearts() 读到的就是硬币心。
	local halfHearts = get(function() return p:GetHearts() end)
		+ get(function() return p:GetSoulHearts() end)
		+ get(function() return p:GetBlackHearts() end)
		+ get(function() return p:GetBoneHearts() end)
		+ get(function() return p:GetRottenHearts() end)
	part.halfHearts = halfHearts
	part.heartsTotal = math.floor(halfHearts / 2)

	-- 幽灵形态（下水道二白火 / 灵魂之石）：除游魂系、店长系外，活着且总血量归零 = 临时游魂态。
	-- 这种形态会给一个临时的神圣屏障（313），但它不是捡到的道具，不能记进道具 / 最终持有。
	local ptype = tonumber(get(function() return p:GetPlayerType() end)) or 0
	part.ptype = ptype
	part.ownerCode = ownerCodeForType(ptype)
	local dead = false
	pcall(function() dead = p:IsDead() == true end)
	local ghost = ghostHint == true
	if not ghost and not dead and halfHearts == 0
		and ptype ~= 10 and ptype ~= 31
		and ptype ~= TYPE_KEEPER and ptype ~= TYPE_KEEPER_B then
		ghost = true
	end
	part.ghost = ghost

	-- 被动道具的最终持有：四面骰 / 创世记 / 血誓 / 骰子房 会把道具洗掉或吃掉，
	-- 光靠"碰过台座"的记录对不上结算时的实际面板，这里按玩家身上真有的算。
	-- 只遍历 ItemConfig 里真实存在的道具 id（见 getValidCollectibleIds 注释，避免未定义行为造假道具）；
	-- 主动道具不进 finalItems（独立记在 finalActives，避免旧版「主动混进最终持有道具」）。
	for _, id in ipairs(getValidCollectibleIds()) do
		if not (ghost and id == 313) and not validCollectibleIsActive[id] then
			local ok, has = pcall(function() return p:HasCollectible(id) end)
			if ok and has then
				part.finalItems[#part.finalItems + 1] = id
			end
		end
	end

	part.stats = snapshotStats(p)
	part.active = 0
	for slot = 0, 2 do
		local ok, a = pcall(function() return p:GetActiveItem(slot) end)
		a = tonumber(a)
		if ok and a and a > 0 then
			part.active = a
			break
		end
	end
	for f = 0, 20 do
		local ok, has = pcall(function() return p:HasPlayerForm(f) end)
		if ok and has then part.forms[#part.forms + 1] = f end
	end
	local okForm, hasBaby = pcall(function()
		return p:HasPlayerForm(PlayerForm.PLAYERFORM_BABY)
	end)
	part.baby = (okForm and hasBaby) and 1 or 0

	-- 护盾：不算心，显示在最后一颗心右侧（幽灵形态的临时圣盾不算，游魂系自带圣盾代码在前）
	local okM, hasM = pcall(function()
		return p:GetEffects():HasCollectibleEffect(313)   -- 神圣屏障
	end)
	if okM and hasM and not ghost then part.shields[#part.shields + 1] = "mantle" end
	local okT, hasT = pcall(function() return playerHasTrinket(p, 121) end)  -- 木十字架（金色版也算）
	if okT and hasT then part.shields[#part.shields + 1] = "cross" end
	if (ptype == 10 or ptype == 31) and #part.shields == 0 then
		part.shields[#part.shields + 1] = "mantle"
	end
	return part
end

captureSnapshot = function(player, ghostHint, includeSmelted)
	if not player then
		return nil
	end
	local main = snapshotOnePlayer(player, ghostHint, includeSmelted)
	if not main then
		return nil
	end
	local ptype = main.ptype
	local parts = { main }
	local seenType = { [ptype] = true }

	local isDual = ptype == DUAL_JACOB or ptype == DUAL_ESAU
		or ptype == TYPE_TAINTED_LAZARUS or ptype == TYPE_DEAD_TAINTED_LAZARUS
	if isDual then
		-- 雅各↔以扫；堕化拉撒路带长子名分时另一形态也会在这里返回
		local okTwin, twin = pcall(function() return player:GetOtherTwin() end)
		if okTwin and twin and twin ~= player then
			local okType, ttype = pcall(function() return twin:GetPlayerType() end)
			ttype = okType and tonumber(ttype) or 0
			if ttype > 0 and not seenType[ttype] then
				local part = snapshotOnePlayer(twin, nil)
				if part then
					parts[#parts + 1] = part
					seenType[ttype] = true
				end
			end
		end
	end

	-- 堕化拉撒路：两个形态各自在场时缓存快照（每 15 帧刷新），结算时合并两个形态
	local isLazarusRun = ptype == TYPE_TAINTED_LAZARUS or ptype == TYPE_DEAD_TAINTED_LAZARUS
		or (run and tonumber(run.startChar) == TYPE_TAINTED_LAZARUS)
	if isLazarusRun and run then
		run.lazarusForms = run.lazarusForms or {}
		for _, part in ipairs(parts) do
			if part.ptype == TYPE_TAINTED_LAZARUS or part.ptype == TYPE_DEAD_TAINTED_LAZARUS then
				run.lazarusForms[part.ptype] = part
			end
		end
		for _, key in ipairs({ TYPE_TAINTED_LAZARUS, TYPE_DEAD_TAINTED_LAZARUS }) do
			local cached = run.lazarusForms[key]
			if cached and not seenType[key] then
				parts[#parts + 1] = cached
				seenType[key] = true
			end
		end
	end

	local snap = {
		finalTrinkets = {}, finalActives = {}, finalItems = {}, forms = {}, shields = {},
		trinketOwners = {}, activeOwners = {}, itemOwners = {}, trinketGolden = {},
		ghostForm = main.ghost, ptype = ptype,
		stats = main.stats, active = main.active, baby = main.baby,
		heartsTotal = 0, altName = "", altStats = nil,
	}
	for _, part in ipairs(parts) do
		local code = part.ownerCode or ""
		for _, v in ipairs(part.finalTrinkets) do
			addUnique(snap.finalTrinkets, v)
			if code ~= "" and snap.trinketOwners[v] == nil then snap.trinketOwners[v] = code end
		end
		if part.trinketGolden then
			for id in pairs(part.trinketGolden) do snap.trinketGolden[id] = true end
		end
		for _, v in ipairs(part.finalActives) do
			addUnique(snap.finalActives, v)
			if code ~= "" and snap.activeOwners[v] == nil then snap.activeOwners[v] = code end
		end
		for _, v in ipairs(part.finalItems) do
			addUnique(snap.finalItems, v)
			if code ~= "" and snap.itemOwners[v] == nil then snap.itemOwners[v] = code end
		end
		addUniqueAll(snap.forms, part.forms)
		addUniqueAll(snap.shields, part.shields)
		snap.heartsTotal = snap.heartsTotal + (tonumber(part.heartsTotal) or 0)
		if part.baby == 1 then snap.baby = 1 end
	end

	-- 另一份属性（以扫 / 另一形态）单独存一份，不覆盖主属性
	local altPart = nil
	for _, part in ipairs(parts) do
		if part ~= main and part.ptype ~= ptype then
			altPart = part
			break
		end
	end
	if altPart then
		local altNames = {
			[DUAL_JACOB] = "雅各",
			[DUAL_ESAU] = "以扫",
			[TYPE_TAINTED_LAZARUS] = "存活形态",
			[TYPE_DEAD_TAINTED_LAZARUS] = "死亡形态",
		}
		snap.altName = altNames[altPart.ptype] or ""
		local st = altPart.stats or {}
		snap.altStats = {
			damage = st.damage, tears = st.tears, range = st.range,
			shotspeed = st.shotspeed, speed = st.speed, luck = st.luck,
			hearts = st.hearts, soul = st.soul, black = st.black or 0,
			bone = st.bone or 0, rotten = st.rotten or 0,
		}
	end

	snap.stage = Game():GetLevel():GetStage()
	return snap
end

-- ==================== 重掷（D4 / D100 / 堕化伊甸 / 骰子房 / Missing No…） ====================
-- 重掷会把身上持有的道具整批换掉（不是玩家主动放弃）。
-- 局内面板展示不下历史，所以这里只记：重掷次数 + 每次重掷后的持有结果（rerollLog）；
-- 被换掉的旧条目从「拿过的道具」列表里折叠掉（各平台一致：面板只提示去网页版看）。
-- 判定：① 刚用过 D4(284) / D100(283) / D Infinity(489) 的短窗口内持有集合有变化；
--       ② 通用兜底：快照前后持有集合「消失 ≥2 且 新增 ≥2」（骰子房 / Missing No / 堕化伊甸受伤等）；
--       ③ 堕化伊甸（30）：受伤重掷时可能只剩 1 个道具，消失 ≥1 且 新增 ≥1 即算。
-- 雅各&以扫 / 堕化拉撒路 的双人/双形态切换也会让集合大变，不用 ② 兜底（只认 ①）。
local function isDualRerollSkip(ptype)
	return ptype == DUAL_JACOB or ptype == DUAL_ESAU
		or ptype == TYPE_TAINTED_LAZARUS or ptype == TYPE_DEAD_TAINTED_LAZARUS
end

local function rerollEntryOf(id, owner, trinket, golden)
	if trinket then
		local nameId = golden and (id + TRINKET_GOLDEN_FLAG) or id
		return { id = id, name = trinketName(nameId), count = 1, quality = 0, kind = 9, owner = tostring(owner or "") }
	end
	local quality, kind = 0, 0
	local cfg = collectibleConfig(id)
	if cfg then
		quality = tonumber(cfg.Quality) or 0
		kind = tonumber(cfg.Type) or 0
	end
	return { id = id, name = itemName(id), count = 1, quality = quality, kind = kind, owner = tostring(owner or "") }
end

local function recordReroll(snap)
	if not run then return end
	local curItems, curTrinkets = {}, {}
	for _, id in ipairs(snap.finalItems or {}) do curItems[id] = true end
	for _, id in ipairs(snap.finalActives or {}) do curItems[id] = true end
	for _, id in ipairs(snap.finalTrinkets or {}) do curTrinkets[id] = true end

	run.rerollLog = run.rerollLog or {}
	local entry = {}
	for _, id in ipairs(snap.finalActives or {}) do
		entry[#entry + 1] = rerollEntryOf(id, snap.activeOwners and snap.activeOwners[id], false)
	end
	for _, id in ipairs(snap.finalItems or {}) do
		entry[#entry + 1] = rerollEntryOf(id, snap.itemOwners and snap.itemOwners[id], false)
	end
	for _, id in ipairs(snap.finalTrinkets or {}) do
		local golden = snap.trinketGolden and snap.trinketGolden[id] == true
		entry[#entry + 1] = rerollEntryOf(id, snap.trinketOwners and snap.trinketOwners[id], true, golden)
	end
	run.rerollLog[#run.rerollLog + 1] = entry
	activeRun.dirty = true

	-- 折叠：被重掷换掉的旧道具从「拿过的道具」里移除（历史看 rerollLog）
	local kept = {}
	for _, it in ipairs(run.items or {}) do
		local id = tonumber(it.id) or 0
		if id >= 1000000000 or curItems[id] then kept[#kept + 1] = it end
	end
	run.items = kept
	local keptT = {}
	for _, t in ipairs(run.trinkets or {}) do
		if curTrinkets[tonumber(t.id) or -1] then keptT[#keptT + 1] = t end
	end
	run.trinkets = keptT
	rerollPendingFrames = 0
end

checkReroll = function(snap)
	if not run or not snap then return end
	local curItems, curTrinkets = {}, {}
	for _, id in ipairs(snap.finalItems or {}) do curItems[id] = true end
	for _, id in ipairs(snap.finalActives or {}) do curItems[id] = true end
	for _, id in ipairs(snap.finalTrinkets or {}) do curTrinkets[id] = true end
	local prevItems = run.rerollPrevItems
	local prevTrinkets = run.rerollPrevTrinkets
	if prevItems then
		local goneI, addI = 0, 0
		for id in pairs(prevItems) do if not curItems[id] then goneI = goneI + 1 end end
		for id in pairs(curItems) do if not prevItems[id] then addI = addI + 1 end end
		local goneT, addT = 0, 0
		for id in pairs(prevTrinkets or {}) do if not curTrinkets[id] then goneT = goneT + 1 end end
		for id in pairs(curTrinkets) do if not (prevTrinkets or {})[id] then addT = addT + 1 end end
		local changed = goneI + addI + goneT + addT
		local ptype = tonumber(snap.ptype) or 0
		local reroll = false
		if rerollPendingFrames > 0 and changed >= 1 then
			reroll = true
		elseif not isDualRerollSkip(ptype) and goneI >= 2 and addI >= 2 then
			reroll = true
		elseif ptype == 30 and goneI >= 1 and addI >= 1 then      -- 堕化伊甸
			reroll = true
		end
		if reroll then
			recordReroll(snap)
		end
	end
	run.rerollPrevItems = curItems
	run.rerollPrevTrinkets = curTrinkets
end

mod:AddCallback(ModCallbacks.MC_USE_ITEM, function(_, itemId, rng, player, flags, activeItem, isFirstTime)
	local id = tonumber(itemId) or 0
	if id == 284 or id == 283 or id == 489 then    -- D4 / D100 / D Infinity：接下来可能整批重掷
		rerollPendingFrames = 45
	end
	return nil
end)

finalizeRun = function(result)
	if not run or not state.enabled then
		return
	end

	local won = result == "胜利"
	if result ~= "中断" then
		pushRoute()          -- 中断时当前楼层已经是新局的，别往旧局路线上加
	end
	local player = Isaac.GetPlayer(0)

	-- 时长：正常结束用当前时间，中断局用最后一次在游戏里的时间（避免把挂机在主菜单算进去）
	local endMs = nowMs()
	if result == "中断" and run.lastSeenMs then
		endMs = run.lastSeenMs
	end
	local pausedMs = tonumber(run.pausedMs) or 0
	if panel and panel.open and panel.openedMs then
		-- 结算时面板还开着：把这一段也算进去
		pausedMs = pausedMs + math.max(0, nowMs() - panel.openedMs)
	end
	local duration = math.floor(math.max(0, endMs - (run.startMs or endMs) - pausedMs) / 1000)
	if duration < MIN_RUN_SECONDS then
		Isaac.DebugString(string.format("[RunArchive] skip short run: %s %ds", tostring(result), duration))
		clearActiveRun()
		run = nil
		return
	end
	run.duration = duration

	run.result = result
	-- 死亡原因只在「失败」时记；胜利 / 中断留空
	run.killer = (result == "失败") and killerLabel() or ""

	-- 快照：失败/胜利时 player 还是旧局，现场抓一份；中断时新局已经接管 player，
	-- 只能用退出前存的 run.snap，否则会把新局的开局状态当成旧局结算。
	local snap = nil
	if result ~= "中断" then
		-- 死在幽灵形态里时，死亡后血量已清零认不出来，沿用死亡前快照的 ghostForm
		local ghostHint = (result == "失败" and run.snap and run.snap.ghostForm == true)
		snap = captureSnapshot(player, ghostHint, true)
	end
	snap = snap or run.snap
	if snap then
		-- 最终持有：可以同时有多个（书包/背包多主动槽、妈妈挎包/肚脐多饰品槽）
		run.finalTrinkets = snap.finalTrinkets
		run.finalActives = snap.finalActives
		run.finalItems = snap.finalItems
		for _, id in ipairs(snap.finalTrinkets) do
			-- 金色饰品：带上 0x8000 标记传给 addTrinket，名字才会保留「（金色）」后缀
			local raw = id
			if snap.trinketGolden and snap.trinketGolden[id] then raw = id + TRINKET_GOLDEN_FLAG end
			addTrinket(raw, snap.trinketOwners and snap.trinketOwners[id])
		end
		local function ensureItem(id, owner)
			owner = tostring(owner or "")
			for _, entry in ipairs(run.items or {}) do
				if entry.id == id then
					local eo = tostring(entry.owner or "")
					if eo == owner or eo == "" or owner == "" then
						if eo == "" and owner ~= "" then entry.owner = owner end
						return
					end
				end
			end
			addItem(id, owner)
		end
		for _, id in ipairs(snap.finalActives) do ensureItem(id, snap.activeOwners and snap.activeOwners[id]) end
		for _, id in ipairs(snap.finalItems) do ensureItem(id, snap.itemOwners and snap.itemOwners[id]) end

		run.stage = snap.stage
		run.stats = snap.stats
		run.altName = snap.altName or ""
		run.altStats = snap.altStats
		run.heartsTotal = snap.heartsTotal
		run.active = snap.active
		run.forms = snap.forms
		run.baby = snap.baby
		run.shields = snap.shields
	else
		-- 没有快照（例如崩溃后从 .active_run 恢复、按「中断」结算）：
		-- 保留活动存档里已经带上的最终持有/形态/属性，不要清空
		run.finalTrinkets = run.finalTrinkets or {}
		run.finalActives = run.finalActives or {}
		run.finalItems = run.finalItems or {}
		run.stage = run.stage or 0
		run.stats = run.stats or {}
		run.altName = run.altName or ""
		run.altStats = run.altStats
		run.forms = run.forms or {}
		run.shields = run.shields or {}
		run.heartsTotal = run.heartsTotal or 0
		run.active = run.active or 0
		run.baby = run.baby or 0
	end
	if not won and run.stats then
		-- 复活道具会留下 1 颗心，但本局仍算死亡，面板按 0 心记
		run.stats.hearts = 0
		run.stats.soul = 0
	end

	local dayNum = 1
	if run.date and run.date ~= "" then
		for _, past in ipairs(state.runs or {}) do
			if past.date == run.date then
				dayNum = dayNum + 1
			end
		end
	end
	run.day = dayNum

	if run.killer and run.killer ~= "" and run.killer:sub(1, 1) == "#" then
		-- 旧存档里的 token（#TRAP / #MONSTRO）翻成中文
		run.killer = (run.killer == "#TRAP") and "陷阱 / 环境" or bossName(run.killer)
	end

	if won then
		state.streak = (state.streak or 0) + 1
	else
		-- 失败和中断都清零连胜：不然快死时退回主菜单就能保住连胜
		state.streak = 0
	end
	run.streak = state.streak

	if won and run.pendingBoss then
		-- 祸兽这种「打死瞬间直接通关」的 Boss：房间来不及变 clear，通关结算时补记
		local okR, roomNow = pcall(function() return Game():GetRoom() end)
		flushBossPending(run.pendingBoss, okR and roomNow or nil)
	end

	-- 内部字段不进存档
	run.lastHit = nil
	run.pendingBoss = nil
	run._needFloor = nil
	run._floorDelay = nil
	run.snap = nil
	run.snapFrame = nil
	run.glitchedSeq = nil
	run.exitFrame = nil
	run.lastSeenMs = nil

	table.insert(state.runs, 1, run)
	local limit = currentRetain()
	while #state.runs > limit do
		table.remove(state.runs)
	end

	-- Everything is already in Isaac.SaveModData. No per-run files: they would pile up
	-- forever, and export.ps1 reads the save file anyway.
	saveState()
	writeViewerData()
	clearActiveRun()
	run = nil
end

-- 对局怎么结束：
--   · 死亡 / 通关 → MC_POST_GAME_END：IsGameOver=true 记「失败」，false 记「胜利」
--   · 中途退出（回主菜单、长按 R 重开、关掉）→ 只有 MC_PRE_GAME_EXIT，不会触发 POST_GAME_END。
--     所以 PRE_GAME_EXIT 里只标记、不结算；之后没有 POST_GAME_END 而是开了新一局，
--     由 MC_POST_GAME_STARTED(false) 把那局记成「中断」。
mod:AddCallback(ModCallbacks.MC_PRE_GAME_EXIT, function()
	if run then
		run.exitFrame = Isaac.GetFrameCount()
		local snap = captureSnapshot(Isaac.GetPlayer(0), nil, true)
		if snap then run.snap = snap end
		persistActiveRun()
	end
end)

mod:AddCallback(ModCallbacks.MC_POST_GAME_END, function(_, isGameOver)
	finalizeRun(isGameOver == true and "失败" or "胜利")
end)

-- ==================== Mod Config Menu ====================
local function registerMCMImpl()
	if not (ModConfigMenu and ModConfigMenu.AddBooleanSetting) then
		Isaac.DebugString("[RunArchive] ModConfigMenu not found, settings come from records/config.txt")
		return
	end

	ModConfigMenu.AddTitle(MCM_CAT, nil, "对局档案")
	-- The fork treats the 6th arg as info when the 7th is nil, which silently drops the
	-- display proxies, so pass an explicit info table to keep "开/关".
	ModConfigMenu.AddBooleanSetting(MCM_CAT, nil, MCM_KEY, state.enabled, "记录对局",
		{ [true] = "开", [false] = "关" }, { "开启后每局结束自动记录。" })
	ModConfigMenu.AddText(MCM_CAT, nil, function()
		return "连胜 " .. tostring(state.streak or 0)
	end)
	ModConfigMenu.AddNumberSetting(MCM_CAT, nil, "Retain", 50, 10000, 50, DEFAULT_LIMIT, "保留局数")
	ModConfigMenu.AddText(MCM_CAT, nil, "记录保存在 mod 目录的 records\\runs.tsv")
	ModConfigMenu.AddText(MCM_CAT, nil, "查看图表：双击 records\\export.bat")
	ModConfigMenu.AddText(MCM_CAT, nil, "（或直接打开 records\\viewer.html）")
	ModConfigMenu.AddText(MCM_CAT, nil, "F8：立即导出并在浏览器打开")
	ModConfigMenu.AddText(MCM_CAT, nil, "F8 需启动参数 --luadebug")
end

-- 不同 MCM 版本签名可能不同；注册失败只影响游戏内设置菜单，不影响记录功能
local function registerMCM()
	local ok, err = pcall(registerMCMImpl)
	if not ok then
		Isaac.DebugString("[RunArchive] MCM register skipped: " .. tostring(err))
	end
end

-- MCM keeps the toggle in its own config table; read it instead of duplicating state.
local function mcmEnabled()
	if not (ModConfigMenu and ModConfigMenu.Config) then
		return nil
	end
	local cat = ModConfigMenu.Config[MCM_CAT]
	if not cat then
		return nil
	end
	if cat[MCM_KEY] == nil then
		return nil
	end
	return cat[MCM_KEY] == true
end

local function gameDir()
	if not hasIo() then
		return nil
	end
	local ok, pipe = pcall(io.popen, "cd")
	if not ok or not pipe then
		return nil
	end
	local dir = pipe:read("*l")
	pipe:close()
	return dir
end

-- 结果缓存：RECORD_DIR 是相对路径时，第一次要 popen("cd") 取游戏目录（会 spawn cmd，
-- 可能几百毫秒到数秒）；之前 F8 每次调用都在热路径重复 spawn，这才是卡顿真凶。
local recordsAbsCache = nil
local function recordsAbsDir()
	if recordsAbsCache then return recordsAbsCache end
	local rel = RECORD_DIR:gsub("/", "\\"):gsub("\\$", "")
	if rel:match("^%a:") or rel:sub(1, 1) == "\\" then
		recordsAbsCache = rel
		return rel
	end
	local dir = gameDir()
	if dir then
		recordsAbsCache = dir .. "\\" .. rel
		return recordsAbsCache
	end
	return nil
end

local function viewerPath()
	local abs = recordsAbsDir()
	return abs and (abs .. "\\viewer.html") or (RECORD_DIR .. "viewer.html")
end

local viewerCacheBody = nil

writeViewerData = function()
	if not hasIo() then
		Isaac.DebugString("[RunArchive] no file access")
		return
	end
	local ok, err = pcall(function()
		local list = {}
		for _, r in ipairs(state.runs or {}) do
			local st = r.stats or {}
			local bosses = {}
			for _, b in ipairs(r.bosses or {}) do
				-- 名字@用时@实体类型@秒[@bossID]
				local name, clock, kind, sec, bid = tostring(b):match("^(.-)@([%d:]+)@(%-?%d+)@(%-?%d+)@?(%-?%d*)$")
				if name then
					bosses[#bosses + 1] = { name = name, time = clock,
						type = tonumber(kind) or 0, sec = tonumber(sec) or 0,
						bid = tonumber(bid) or 0 }
				else
					bosses[#bosses + 1] = { name = tostring(b), time = "", type = 0, sec = 0, bid = 0 }
				end
			end
			list[#list + 1] = {
				time = r.time, date = r.date or "", day = r.day or 0,
				seed = r.seed or 0, seedStr = r.seedStr or "",
				charId = r.charId or 0, startChar = r.startChar or 0,
				char = r.char or "", mode = r.mode or "", stage = r.stage or 0,
				result = r.result or "", streak = r.streak or 0,
				duration = r.duration or 0, active = r.active or 0, baby = r.baby or 0,
				heartsTotal = r.heartsTotal or 0,
				route = r.route or {}, killer = r.killer or "",
				forms = r.forms or {}, shields = r.shields or {},
				stats = { damage = st.damage, tears = st.tears, range = st.range,
					shotspeed = st.shotspeed, speed = st.speed, luck = st.luck,
					hearts = st.hearts, soul = st.soul, black = st.black or 0,
					bone = st.bone or 0, rotten = st.rotten or 0,
					coins = st.coins, bombs = st.bombs, keys = st.keys },
				altName = r.altName or "",
				altStats = r.altStats,
				items = r.items or {}, trinkets = r.trinkets or {}, bosses = bosses,
				finalTrinkets = r.finalTrinkets or {},
				finalActives = r.finalActives or {},
				finalItems = r.finalItems or {},
				rerolls = (r.rerollLog and #r.rerollLog) or 0,
				rerollLog = r.rerollLog or {},
			}
		end
		local body = encodeJson(list)
		if body == viewerCacheBody then
			-- 数据没变（F8 只重新打开浏览器时不走磁盘）
			local exists = false
			pcall(function()
				local rf = io.open(RECORD_DIR .. "records.js", "r")
				if rf then exists = true; rf:close() end
			end)
			if exists then return end
		end
		local f = io.open(RECORD_DIR .. "records.js", "w")
		if f then
			f:write("window.RECORDS = " .. tostring(body) .. ";")
			f:close()
			viewerCacheBody = body
		end
	end)
	if not ok then
		Isaac.DebugString("[RunArchive] writeViewerData failed: " .. tostring(err))
	end
end

local viewerHandle = nil

-- F8：io.popen('start ...') 每次要新起 cmd.exe（实测卡 250-600ms 还会闪黑框）。
-- 改成启动时拉起一个隐藏的 PowerShell 桥（只拉一次），桥监听一个本机命名管道；
-- 按 F8 只往管道写 1 个字节（约 0.1ms，不碰磁盘，避开之前 .f8_signal/.f8_alive 文件被
-- 轮询/安全扫描导致的数秒卡顿），桥收到字节后自己 Start-Process 打开浏览器。
-- 管道随游戏进程结束自动关闭 → 桥读到 EOF 立即退出，不会留下后台进程（Steam 不会显示「正在运行」）。
-- 成功路径不写任何日志，避免主线程刷盘拖慢按键响应。
local bridgeStarted = false
local bridgeTried = false
local bridgePipe = nil

local function recordsFileAbs(name)
	local abs = recordsAbsDir()
	if abs then return abs .. "\\" .. name end
	return RECORD_DIR .. name
end

-- 固定管道名：不依赖安装目录大小写/相对路径，换机器/换创意工坊目录名都能连上
local BRIDGE_PIPE_NAME = "RunArchiveF8Bridge"

local function bridgeSpawn()
	if bridgeTried then return end
	bridgeTried = true
	if not (hasIo() and hasOs()) then return end
	local script = recordsFileAbs("f8_bridge.ps1")
	local cmd = 'start "" /min powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass'
		.. ' -WindowStyle Hidden -File "' .. script .. '"'
	local okPipe, handle = false, nil
	if type(io) == "table" and io.popen then
		okPipe, handle = pcall(io.popen, cmd)
	end
	bridgeStarted = okPipe and handle ~= nil
end

-- 写一个字节给桥；第一次会连接命名管道（桥没起来时 io.open 会立刻失败 → 返回 false）
local function bridgeSignal()
	if not hasIo() then return false end
	if not bridgePipe then
		local okO, f = pcall(io.open, "\\\\.\\pipe\\" .. BRIDGE_PIPE_NAME, "wb")
		if not okO or not f then return false end
		bridgePipe = f
	end
	local ok = pcall(function()
		bridgePipe:write("1")
		bridgePipe:flush()
	end)
	if not ok then
		pcall(function() bridgePipe:close() end)
		bridgePipe = nil
		return false
	end
	return true
end

local function openViewer()
	if not hasOs() then
		return false
	end
	if bridgeSignal() then
		return true
	end
	-- 兜底：桥不在（刚启动还没监听 / 被杀 / 没权限）时直接 start，会卡一下但能打开
	local cmd = 'start "" "' .. viewerPath() .. '"'
	local okPipe, handle = false, nil
	if type(io) == "table" and io.popen then
		okPipe, handle = pcall(io.popen, cmd)
	end
	if okPipe and handle then
		if viewerHandle and viewerHandle.close then
			pcall(viewerHandle.close, viewerHandle)
		end
		viewerHandle = handle
	else
		pcall(function() os.execute(cmd) end)
	end
	return false
end

refreshEnabled = function()
	local value = mcmEnabled()
	if value == nil or value == state.enabled then
		return
	end
	state.enabled = value
	run = nil
	saveState()
	writeConfigFile()
	if value then
		local player = Isaac.GetPlayer(0)
		if player and Isaac.GetFrameCount() > 0 then
			beginRun()
		end
	end
end

-- ==================== 局内查看面板（F7） ====================
-- 只读 state.runs 里已结算的对局：不采集进行中的数据、不算实时统计。
-- 打开期间禁用角色操作并隐藏原版 HUD，同时把面板停留时间从「本局时长」里扣掉（记录不涨时间）。
-- F7 打开/关闭；A/D 切栏目（概览/路线/道具）；Tab 切到独立的「统计」界面；W/S 滚动；← → 或点右上角箭头换对局；Esc 关闭。
local PANEL_TABS = { "概览", "路线", "道具" }
local PANEL_S = 1.0          -- 正文（12px 整数缩放，清晰）
local PANEL_SM = 1.0         -- 次要文字也只用 1.0：BMFont 用 0.75 等小数缩放会被双线性采样糊掉，
                             -- 再叠上游戏非整数倍窗口缩放（如 2560x1600 = 5.33x）会特别模糊；
                             -- 层级改用颜色区分，不再靠缩字号
local PANEL_LINE = 15        -- 文本行高

local PANEL_C = {
	text   = { 0.93, 0.94, 0.97, 1 },
	dim    = { 0.72, 0.75, 0.84, 1 },
	muted  = { 0.48, 0.51, 0.63, 1 },
	alt    = { 0.46, 0.50, 0.64, 1 },   -- 第二份属性（以扫/另一形态）：明显比主值暗的灰蓝
	gold   = { 0.98, 0.78, 0.38, 1 },
	win    = { 0.45, 0.86, 0.56, 1 },
	lose   = { 0.96, 0.46, 0.44, 1 },
	quit   = { 0.70, 0.73, 0.84, 1 },
	panel  = { 0.048, 0.052, 0.086, 1 },
	header = { 0.072, 0.080, 0.126, 1 },
	card   = { 0.098, 0.108, 0.165, 1 },
	card2  = { 0.150, 0.165, 0.245, 1 },
	border = { 0.27, 0.29, 0.42, 1 },
	line   = { 0.19, 0.205, 0.30, 1 },
	q1     = { 0.28, 0.74, 0.44, 1 },   -- 1 级：绿
	q2     = { 0.24, 0.54, 0.94, 1 },   -- 2 级：蓝
	q3     = { 0.62, 0.38, 0.92, 1 },   -- 3 级：紫
	q4     = { 0.97, 0.72, 0.26, 1 },   -- 4 级：金
}

-- panel_icons.anm2 帧序号（与 tools/build_panel_icons.js 保持一致）
-- 双人/双形态分栏标题颜色（雅各&以扫 / 堕化拉撒路双形态）
local PANEL_OWNER_COLOR = {
	J = { 0.55, 0.74, 1.00, 1 },   -- 雅各：蓝
	E = { 0.52, 0.90, 0.64, 1 },   -- 以扫：绿
	L = { 1.00, 0.82, 0.45, 1 },   -- 存活形态：金
	D = { 0.78, 0.62, 1.00, 1 },   -- 死亡形态：紫
}
local PANEL_ICON = {
	damage = 0, tears = 1, range = 2, shotspeed = 3, speed = 4, luck = 5,
	coin = 6, bomb = 7, key = 8, arrowL = 9, arrowR = 10,
}
local PANEL_HEAD_BASE = 11      -- 11..27 普通角色，28..44 堕化角色
local PANEL_HEAD_COUNT = 17
-- charId -> 头像下标（0..16）。普通与堕化共用同一套下标，堕化角色额外 +17。
local PANEL_HEAD = {
	[0] = 0, [1] = 1, [2] = 2, [3] = 3, [4] = 5, [5] = 4, [6] = 6, [7] = 7,
	[8] = 8, [9] = 9, [10] = 10, [11] = 8, [12] = 3, [13] = 11, [14] = 12,
	[15] = 13, [16] = 14, [17] = 14, [18] = 15, [19] = 16, [20] = 16,
	[21] = 0, [22] = 1, [23] = 2, [24] = 3, [25] = 5, [26] = 4, [27] = 6, [28] = 7,
	[29] = 8, [30] = 9, [31] = 10, [32] = 11, [33] = 12, [34] = 13, [35] = 14,
	[36] = 15, [37] = 16, [38] = 8, [39] = 16, [40] = 14,
}

panel = { open = false, sel = 1, page = 0, stats = false, scroll = 0, maxScroll = 0,
	openedMs = nil, prevControls = true, hudWasVisible = nil, font = nil, white = nil,
	icons = nil, clickL = nil, clickR = nil, contentW = 0 }

do
	-- 贴图：fromMod=true 由引擎按「当前 mod」定位，不依赖安装目录名
	pcall(function()
		local s = Sprite()
		s:Load("gfx/ui/white.anm2", true)
		pcall(function() s:Play("idle", true) end)   -- 不播放的话 Frame 没内容，画不出来
		panel.white = s
		local ic = Sprite()
		ic:Load("gfx/ui/panel_icons.anm2", true)
		pcall(function() ic:Play("idle", true) end)
		panel.icons = ic
	end)

	-- 字体：Font:Load 需要「mod 目录/resources/...」的完整路径。
	-- 没加 --luadebug 的玩家没有 io/debug 权限，RECORD_DIR 只会落到默认的 mods/RunArchive/，
	-- 创意工坊目录实际叫 runarchive_3857195431 → 必须另找路径，否则中文会回退成默认字体（全是乱码）。
	local roots, seen = {}, {}
	local function addRoot(dir)
		if type(dir) ~= "string" or dir == "" then return end
		dir = dir:gsub("\\", "/")
		if dir:sub(-1) ~= "/" then dir = dir .. "/" end
		if not seen[dir] then seen[dir] = true; roots[#roots + 1] = dir end
	end
	-- 1) require 报错信息里的脚本路径（bisai/EID 同款，不依赖 debug 库）
	do
		local okR, errR = pcall(require, "")
		if not okR and type(errR) == "string" then
			local dir = errR:gsub("\\", "/"):match(".*no file '(.*/).lua'")
			addRoot(dir)
		end
	end
	-- 2) debug.getinfo 的脚本源路径（%s 可能带 @，可能是相对或绝对）
	if type(CHUNK_SOURCE) == "string" and CHUNK_SOURCE ~= "" then
		local src = CHUNK_SOURCE:gsub("^@", ""):gsub("\\", "/")
		addRoot(src:match("^(.*)/[^/]+$"))
	end
	-- 3) 记录目录倒推（有 io 权限时最准）
	addRoot(tostring(RECORD_DIR):gsub("\\", "/"):gsub("records/$", ""))
	-- 4) 固定兜底：创意工坊目录 <directory>_<id>、手动安装目录
	addRoot("mods/runarchive_3857195431")
	addRoot("mods/RunArchive")

	local loadedFont = nil
	for _, root in ipairs(roots) do
		local okF, f = pcall(function()
			local font = Font()
			font:Load(root .. "resources/font/runfont.fnt")
			if font.IsLoaded and not font:IsLoaded() then return nil end
			return font
		end)
		if okF and f then
			loadedFont = f
			break
		end
	end
	if loadedFont then
		panel.font = loadedFont
	else
		pcall(function()
			Isaac.DebugString("[RunArchive] panel font not loaded; tried: " .. table.concat(roots, " | "))
		end)
	end
end

local function panelRect(x, y, w, h, col)
	if not panel.white then return end
	if w <= 0 or h <= 0 then return end
	panel.white.Color = Color(col[1], col[2], col[3], col[4] or 1)
	panel.white.Scale = Vector(w / 4, h / 4)
	panel.white:Render(Vector(x + w / 2, y + h / 2))
end

-- 像素风圆角矩形：上下各 r 层阶梯，中间实心
local function panelRound(x, y, w, h, r, col)
	if not r or r < 1 or w < r * 2 + 1 or h < r * 2 + 1 then
		panelRect(x, y, w, h, col)
		return
	end
	for i = 0, r - 1 do
		local inset = r - i
		panelRect(x + inset, y + i, w - inset * 2, 1, col)
		panelRect(x + inset, y + h - 1 - i, w - inset * 2, 1, col)
	end
	panelRect(x, y + r, w, h - r * 2, col)
end

-- 带 1px 圆角描边的卡片
local function panelCard(x, y, w, h, r, fill, border)
	if border then
		panelRound(x, y, w, h, r, border)
		panelRound(x + 1, y + 1, w - 2, h - 2, math.max(1, r - 1), fill)
	else
		panelRound(x, y, w, h, r, fill)
	end
end

-- 画一个图标；col 为空保持素材原色
local function panelIcon(idx, x, y, col, scale)
	if not panel.icons or not idx then return end
	scale = scale or 1
	pcall(function()
		-- 引擎只支持 SetFrame(frame) / SetFrame(anim, frame)，没有三参数重载
		panel.icons:SetFrame("idle", idx)
		panel.icons.Scale = Vector(scale, scale)
		if col then
			panel.icons.Color = Color(col[1], col[2], col[3], col[4] or 1)
		else
			panel.icons.Color = Color(1, 1, 1, 1)
		end
		panel.icons:Render(Vector(x, y))
		panel.icons.Color = Color(1, 1, 1, 1)
	end)
end

local function panelText(x, y, text, col, scale)
	text = tostring(text or "")
	scale = scale or PANEL_S
	col = col or PANEL_C.text
	if panel.font then
		panel.font:DrawStringScaledUTF8(text, x, y, scale, scale,
			KColor(col[1], col[2], col[3], col[4] or 1), 0, false)
	elseif Isaac.RenderScaledText then
		Isaac.RenderScaledText(text, x, y, scale, scale, col[1], col[2], col[3], col[4] or 1)
	elseif Isaac.RenderText then
		Isaac.RenderText(text, x, y, scale, scale, col[1], col[2], col[3], col[4] or 1)
	end
end

local function panelTextW(text, scale)
	scale = scale or PANEL_S
	if panel.font and panel.font.GetStringWidthUTF8 then
		local ok, w = pcall(function() return panel.font:GetStringWidthUTF8(tostring(text)) end)
		if ok and w then return w * scale end
	end
	return #tostring(text) * 6 * scale
end

local function panelChars(s)
	local out = {}
	for ch in tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*") do out[#out + 1] = ch end
	return out
end

-- 超宽文字截断加省略号（卡片里用）
local function panelFit(text, maxW, scale)
	text = tostring(text or "")
	if panelTextW(text, scale) <= maxW then return text end
	local chars = panelChars(text)
	while #chars > 0 and panelTextW(table.concat(chars) .. "…", scale) > maxW do
		chars[#chars] = nil
	end
	return table.concat(chars) .. "…"
end

-- 按宽度把整段文字折成多行（提示语用，不截断）
local function panelWrapLines(text, maxW, scale)
	scale = scale or PANEL_S
	local lines, cur = {}, ""
	for _, ch in ipairs(panelChars(text)) do
		if ch == "\n" then
			lines[#lines + 1] = cur
			cur = ""
		elseif cur ~= "" and panelTextW(cur .. ch, scale) > maxW then
			lines[#lines + 1] = cur
			cur = ch
		else
			cur = cur .. ch
		end
	end
	if cur ~= "" then lines[#lines + 1] = cur end
	return lines
end

-- 「12月22日第3局」（不写「今日」）
local function panelDayText(r)
	local raw = r.date or ""
	if raw == "" then raw = tostring(r.time or ""):sub(1, 8) end
	local _, m, d = tostring(raw):match("^(%d%d%d%d)(%d%d)(%d%d)$")
	local clock = tostring(r.time or ""):match("^%d+-(%d%d:%d%d)") or ""
	local dayNum = tonumber(r.day) or 0
	if m then
		local base = tonumber(m) .. "月" .. tonumber(d) .. "日"
		if dayNum > 0 then return base .. "第" .. dayNum .. "局" end
		if clock ~= "" then return base .. " " .. clock end
		return base
	end
	return clock
end

local function panelDur(sec)
	sec = tonumber(sec) or 0
	if sec <= 0 then return "—" end
	sec = math.floor(sec)
	local m = math.floor(sec / 60)
	local s = sec % 60
	if m <= 0 then return s .. " 秒" end
	return m .. " 分 " .. (s < 10 and "0" or "") .. s .. " 秒"
end

local function panelBossParts(b)
	-- 名字@用时@实体类型@秒[@bossID]
	local name, _, _, sec = tostring(b):match("^([^@]*)@([%d:]+)@(%-?%d+)@(%-?%d+)")
	if name then
		return name, tonumber(sec) or 0
	end
	local n2, rest = tostring(b):match("^([^@]*)@(.*)$")
	if not n2 then return tostring(b), 0 end
	local s2 = tonumber(tostring(b):match("@(%d+)$")) or 0
	return n2, s2
end

local function panelResultColor(res)
	if res == "胜利" then return PANEL_C.win end
	if res == "失败" then return PANEL_C.lose end
	return PANEL_C.quit
end

local function panelIdSet(list)
	local set = {}
	for _, id in ipairs(list or {}) do
		set[tonumber(id) or -1] = true
	end
	return set
end

local function panelHeadFrame(charId)
	local id = tonumber(charId) or -1
	local idx = PANEL_HEAD[id]
	if not idx then return nil end
	if id >= 21 then return PANEL_HEAD_BASE + PANEL_HEAD_COUNT + idx end
	return PANEL_HEAD_BASE + idx
end

-- ==================== 行渲染（可滚动） ====================
-- 行类型：
--   head  标题行
--   text  普通文字
--   kv    左标签 + 右对齐值（可选底部分割线）
--   cards 网格卡片（每行 cols 个）
--   route 路线（楼层名 + 箭头图标，自动换行）
--   statcards 大数字卡片行

local function panelQualityColor(q)
	q = tonumber(q) or 0
	if q >= 4 then return PANEL_C.q4 end
	if q == 3 then return PANEL_C.q3 end
	if q == 2 then return PANEL_C.q2 end
	if q == 1 then return PANEL_C.q1 end
	return nil
end

-- 在已画好的卡片边框上挖出等距缺口 → 虚线边框（卡片都画在内容区底色上）
local function panelDashGaps(x, y, w, h, r, bgCol)
	if w < r * 2 + 8 or h < r * 2 + 4 then return end
	local x1, x2 = x + r + 2, x + w - r - 3
	local y1, y2 = y + r + 2, y + h - r - 3
	for gx = x1, x2, 5 do
		panelRect(gx, y, 2, 1, bgCol)
		panelRect(gx, y + h - 1, 2, 1, bgCol)
	end
	for gy = y1, y2, 5 do
		panelRect(x, gy, 1, 2, bgCol)
		panelRect(x + w - 1, gy, 1, 2, bgCol)
	end
end

local function panelDrawCell(c, x, y, w, h)
	-- 道具卡片：边框颜色 = 品质色；非最终持有 = 虚线，最终持有 = 实线
	local border = c.border or panelQualityColor(c.q) or PANEL_C.line
	panelCard(x, y, w, h, 3, c.fill or PANEL_C.card, border)
	if c.final == false then
		panelDashGaps(x, y, w, h, 3, PANEL_C.panel)
	end
	local maxTextW = w - 14
	local label = panelFit(c.label, maxTextW, PANEL_S)
	-- 字体视觉上偏下 1px，这里上移让文字在卡片里真正居中
	local ty = y + math.floor((h - 12) / 2) - 1
	panelText(x + 7, ty, label, c.col or PANEL_C.text, PANEL_S)
end

local function panelDrawRow(row, x, y, maxW)
	local t = row.t
	if t == "text" then
		panelText(x + (row.indent or 0), y, row.s, row.col or PANEL_C.text, row.sc or PANEL_S)
	elseif t == "subhead" then
		panelText(x + 2, y + 1, row.s, row.col or PANEL_C.dim, PANEL_S)
	elseif t == "head" then
		panelText(x, y + 2, row.s, PANEL_C.gold, PANEL_S)
	elseif t == "kv" then
		local lx = x + (row.indent or 0)
		panelText(lx, y, row.label, row.labelCol or PANEL_C.dim, row.sc or PANEL_S)
		if row.value and row.value ~= "" then
			local vsc = row.vsc or PANEL_S
			local vw = panelTextW(row.value, vsc)
			panelText(x + maxW - vw, y + math.floor(((row.sc or PANEL_S) - vsc) * 6), row.value,
				row.valueCol or PANEL_C.text, vsc)
		end
		if row.line then
			panelRect(lx, y + row.h - 2, maxW - (row.indent or 0), 1, PANEL_C.line)
		end
	elseif t == "cards" then
		local cols = row.cols or 3
		local gap = row.gap or 6
		local ch = row.ch or 18
		local cw = math.floor((maxW - gap * (cols - 1)) / cols)
		for i, c in ipairs(row.cells) do
			local col = (i - 1) % cols
			local rw = math.floor((i - 1) / cols)
			panelDrawCell(c, x + col * (cw + gap), y + rw * (ch + gap), cw, ch)
		end
	elseif t == "statcards" then
		local gap = 6
		local n = #row.cells
		local cw = math.floor((maxW - gap * (n - 1)) / n)
		local h = row.h or 46
		for i, c in ipairs(row.cells) do
			local cx = x + (i - 1) * (cw + gap)
			panelCard(cx, y, cw, h, 3, PANEL_C.card, PANEL_C.line)
			-- 数字用 2.0 整数倍（24px，像素清晰），说明文字放到下一行，避免和数字挤一起
			panelText(cx + 7, y + 4, tostring(c.v), c.col or PANEL_C.gold, 2.0)
			local lw = panelTextW(c.k, PANEL_SM)
			panelText(cx + cw - 6 - lw, y + 32, c.k, PANEL_C.muted, PANEL_SM)
		end
	elseif t == "route" then
		panelCard(x, y, maxW, row.h, 4, PANEL_C.card, PANEL_C.line)
		local lh = 16
		for li, line in ipairs(row.lines or {}) do
			local cx = x + 10
			local ly = y + 5 + (li - 1) * lh
			for _, tok in ipairs(line) do
				if tok.icon then
					panelIcon(tok.icon, cx, ly + 2, tok.col or PANEL_C.gold, 1.0)
				else
					panelText(cx, ly, tok.s, tok.col or PANEL_C.text, PANEL_S)
				end
				cx = cx + tok.w + 4
			end
		end
	end
end

-- 路线：楼层之间用箭头图标连接，按宽度自动换行
-- 箭头跟着下一层走：换行时箭头移到新行行首，不会出现「两层之间没箭头」
local function panelBuildRouteRow(route, maxW)
	local lines, cur, curW = {}, {}, 0
	local ARROW_W = 12
	local function pushLine()
		if #cur > 0 then lines[#lines + 1] = cur end
		cur = {}
		curW = 0
	end
	for i, name in ipairs(route) do
		local s = tostring(name)
		local nw = panelTextW(s, PANEL_S)
		if i > 1 then
			-- 当前行放不下「空隙 + 箭头 + 空隙 + 这一层名字」→ 换行，箭头带到新行
			if curW > 0 and curW + ARROW_W + 4 + nw > maxW then
				pushLine()
			end
			cur[#cur + 1] = { icon = PANEL_ICON.arrowR, w = ARROW_W, col = PANEL_C.gold }
			curW = curW + ARROW_W + 4
		end
		if curW > 0 and curW + nw > maxW then
			pushLine()
		end
		cur[#cur + 1] = { s = s, w = nw, col = PANEL_C.text }
		curW = curW + nw + 4
	end
	pushLine()
	if #lines == 0 then lines[1] = { { s = "无记录", w = 0, col = PANEL_C.muted } } end
	return { t = "route", lines = lines, h = math.max(1, #lines) * 16 + 10 }
end

-- 卡片网格拆成「每行一条」，滚动时不会因为整块放不下而整段空白
local function appendCards(rows, cells, cols, gap, ch)
	cols = cols or 3
	gap = gap or 6
	ch = ch or 18
	if #cells == 0 then return end
	local i = 1
	while i <= #cells do
		local line = {}
		for j = 1, cols do
			local c = cells[i + j - 1]
			if c then line[#line + 1] = c end
		end
		rows[#rows + 1] = { t = "cards", cells = line, cols = cols, gap = gap, ch = ch, h = ch + 4 }
		i = i + cols
	end
end

local function panelDrawRows(rows, x, y, contentH, maxW)
	local total = 0
	for _, row in ipairs(rows) do total = total + row.h end
	local maxScroll = 0
	if total > contentH then
		local acc = 0
		for i = 1, #rows do
			acc = acc + rows[i].h
			if total - acc <= contentH then maxScroll = i; break end
		end
	end
	if panel.scroll > maxScroll then panel.scroll = maxScroll end
	if panel.scroll < 0 then panel.scroll = 0 end
	panel.maxScroll = maxScroll

	local cy = y
	for i = panel.scroll + 1, #rows do
		local row = rows[i]
		if cy + row.h > y + contentH + 0.5 then break end
		panelDrawRow(row, x, cy, maxW)
		cy = cy + row.h
	end

	if maxScroll > 0 then
		local trackX = x + maxW + 7
		panelRound(trackX, y, 3, contentH, 1, PANEL_C.line)
		local thumbH = math.max(18, math.floor(contentH * contentH / total))
		local span = contentH - thumbH
		local ratio = panel.scroll / maxScroll
		panelRound(trackX, y + math.floor(span * ratio), 3, thumbH, 1, PANEL_C.gold)
	end
end

-- ==================== 各页内容行 ====================
local function panelRowsRoute(r, maxW)
	local rows = {}
	local route = r.route or {}
	rows[#rows + 1] = { t = "head", s = "本局路线", h = 18 }
	if #route > 0 then
		rows[#rows + 1] = panelBuildRouteRow(route, maxW - 20)
	else
		rows[#rows + 1] = { t = "text", s = "无记录", col = PANEL_C.muted, h = 16, indent = 2 }
	end
	rows[#rows + 1] = { t = "text", s = "", h = 8 }
	local bosses = r.bosses or {}
	rows[#rows + 1] = { t = "head", s = "击败的 Boss（" .. #bosses .. "）", h = 20 }
	if #bosses == 0 then
		rows[#rows + 1] = { t = "text", s = "无", col = PANEL_C.muted, h = 15, indent = 2 }
	else
		for _, b in ipairs(bosses) do
			local name, sec = panelBossParts(b)
			rows[#rows + 1] = { t = "kv", label = "· " .. name,
				value = sec > 0 and panelDur(sec) or "", valueCol = PANEL_C.dim, h = 15 }
		end
	end
	return rows
end

local PANEL_OWNER_LABELS = { J = "雅各", E = "以扫", L = "存活形态", D = "死亡形态" }

local function panelOwnerOrder(cid)
	if cid == 19 or cid == 20 then return { "J", "E" } end
	if cid == 29 or cid == 38 then return { "L", "D" } end
	return nil
end

-- 按归属分组：没有归属信息（普通角色或旧记录）返回 nil，保持原平铺
local function panelOwnerGroups(list, order)
	local hasOwner = false
	for _, it in ipairs(list) do
		if tostring(it.owner or "") ~= "" then hasOwner = true; break end
	end
	if not hasOwner then return nil end
	local buckets, seen = {}, {}
	for _, it in ipairs(list) do
		local code = tostring(it.owner or "")
		if not buckets[code] then buckets[code] = {}; seen[#seen + 1] = code end
		buckets[code][#buckets[code] + 1] = it
	end
	local groups, used = {}, {}
	for _, code in ipairs(order or {}) do
		if buckets[code] and #buckets[code] > 0 then
			groups[#groups + 1] = { code = code, list = buckets[code] }
			used[code] = true
		end
	end
	for _, code in ipairs(seen) do
		if not used[code] and buckets[code] and #buckets[code] > 0 then
			groups[#groups + 1] = { code = code, list = buckets[code] }
		end
	end
	return groups
end

local function panelRowsItems(r, maxW)
	local rows = {}
	local finalItems = panelIdSet(r.finalItems)
	local finalActives = panelIdSet(r.finalActives)
	local finalTrinkets = panelIdSet(r.finalTrinkets)

	local actives, passives = {}, {}
	for _, it in ipairs(r.items or {}) do
		if (tonumber(it.kind) or 0) == 3 then
			actives[#actives + 1] = it          -- ItemType.ITEM_ACTIVE = 3
		else
			passives[#passives + 1] = it
		end
	end
	local function toCells(list, marks, hideCount)
		local cells = {}
		for _, it in ipairs(list) do
			local name = tostring(it.name or ("#" .. tostring(it.id)))
			local cnt = tonumber(it.count or 1) or 1
			-- 主动道具不显示次数（只显示「拿过」）；旧记录里累计的 ×N 也一并忽略
			if not hideCount and cnt > 1 then name = name .. " ×" .. cnt end
			cells[#cells + 1] = {
				label = name,
				q = tonumber(it.quality) or 0,
				final = marks[tonumber(it.id) or -1] == true,
			}
		end
		return cells
	end

	local cid = tonumber(r.charId) or 0
	local order = panelOwnerOrder(cid)
	-- 一个栏目（主动/被动/饰品）：双人/双形态先按角色分栏（如「雅各（2）」再「以扫（1）」），
	-- 每张卡片不再单独标归属；没有归属信息则平铺展示
	local function section(title, list, marks, hideCount)
		rows[#rows + 1] = { t = "head", s = title .. "（" .. #list .. "）", h = 20 }
		if #list == 0 then
			rows[#rows + 1] = { t = "text", s = "无", col = PANEL_C.muted, h = 16, indent = 2 }
			return
		end
		local groups = panelOwnerGroups(list, order)
		if groups then
			for _, g in ipairs(groups) do
				local label = PANEL_OWNER_LABELS[g.code] or (g.code == "" and "其他" or g.code)
				rows[#rows + 1] = { t = "subhead", s = label .. "（" .. #g.list .. "）",
					col = PANEL_OWNER_COLOR[g.code] or PANEL_C.dim, h = 18 }
				appendCards(rows, toCells(g.list, marks, hideCount), 3, 6, 18)
			end
		else
			appendCards(rows, toCells(list, marks, hideCount), 3, 6, 18)
		end
	end

	rows[#rows + 1] = { t = "text", s = "虚线 = 非最终持有", col = PANEL_C.muted, sc = PANEL_SM, h = 17 }
	local rerolls = (r.rerollLog and #r.rerollLog) or 0
	if rerolls > 0 then
		rows[#rows + 1] = { t = "text", s = "本局重掷 " .. tostring(rerolls) .. " 次", col = PANEL_C.dim, sc = PANEL_SM, h = 17 }
	end
	section("主动道具", actives, finalActives, true)
	rows[#rows + 1] = { t = "text", s = "", h = 8 }
	-- 堕化以撒（21）道具栏反复交换：旧记录里的 ×N 次数也不显示（次数恒为 1）
	section("被动道具", passives, finalItems, cid == 21)
	rows[#rows + 1] = { t = "text", s = "", h = 8 }
	section("饰品", r.trinkets or {}, finalTrinkets, true)
	if rerolls > 0 then
		-- 重掷历史只放网页版（局内空间有限，折叠展示）
		rows[#rows + 1] = { t = "text", s = "", h = 8 }
		local tip = "鉴于空间有限，若需要查看本局重掷道具的历史，\n请打开 /mod/RunArchive/records/export.bat 查看详情"
		for _, line in ipairs(panelWrapLines(tip, maxW)) do
			rows[#rows + 1] = { t = "text", s = line, col = PANEL_C.muted, h = 16 }
		end
	end
	return rows
end

local panelEndBosses = { "祸兽", "精神错乱", "超级撒但", "羔羊", "???", "究极贪婪", "究极大贪婪" }
local panelEndAlias = { ["野兽"] = "祸兽", ["超级撒旦"] = "超级撒但" }

local function panelRowsStats(runs, maxW)
	local rows = {}
	local win, lose, quit = 0, 0, 0
	for _, r in ipairs(runs) do
		if r.result == "胜利" then win = win + 1
		elseif r.result == "失败" then lose = lose + 1
		elseif r.result == "中断" then quit = quit + 1 end
	end

	-- 顶部五张数字卡片（总对局 / 胜利 / 失败 / 中断 / 当前连胜）
	rows[#rows + 1] = { t = "statcards", h = 46, cells = {
		{ k = "总对局", v = #runs, col = PANEL_C.gold },
		{ k = "胜利", v = win, col = PANEL_C.win },
		{ k = "失败", v = lose, col = PANEL_C.lose },
		{ k = "中断", v = quit, col = PANEL_C.quit },
		{ k = "当前连胜", v = state.streak or 0, col = PANEL_C.gold },
	} }
	rows[#rows + 1] = { t = "text", s = "", h = 10 }

	-- 角色使用次数：卡片网格
	local chars, order = {}, {}
	for _, r in ipairs(runs) do
		local name = tostring(r.char or "?")
		if not chars[name] then
			chars[name] = 0
			order[#order + 1] = name
		end
		chars[name] = chars[name] + 1
	end
	table.sort(order, function(a, b)
		if chars[a] ~= chars[b] then return chars[a] > chars[b] end
		return a < b
	end)
	rows[#rows + 1] = { t = "head", s = "角色使用次数", h = 20 }
	if #order == 0 then
		rows[#rows + 1] = { t = "text", s = "无", col = PANEL_C.muted, h = 16, indent = 2 }
	else
		local cells = {}
		for _, name in ipairs(order) do
			cells[#cells + 1] = { label = name .. " ×" .. chars[name] }
		end
		appendCards(rows, cells, 3, 6, 18)
	end
	rows[#rows + 1] = { t = "text", s = "", h = 8 }

	-- 终局 Boss 击败次数：卡片网格
	local kills = {}
	for _, n in ipairs(panelEndBosses) do kills[n] = 0 end
	for _, r in ipairs(runs) do
		local seen = {}
		for _, b in ipairs(r.bosses or {}) do
			local name = panelBossParts(b)
			for part in tostring(name):gmatch("[^+＋]+") do
				part = part:gsub("^%s+", ""):gsub("%s+$", "")
				part = panelEndAlias[part] or part
				if kills[part] ~= nil and not seen[part] then
					kills[part] = kills[part] + 1
					seen[part] = true
				end
			end
		end
	end
	rows[#rows + 1] = { t = "head", s = "终局 Boss 击败次数", h = 20 }
	local bossCells = {}
	for _, n in ipairs(panelEndBosses) do
		bossCells[#bossCells + 1] = { label = n .. " ×" .. kills[n] }
	end
	appendCards(rows, bossCells, 3, 6, 18)
	rows[#rows + 1] = { t = "text", s = "", h = 8 }

	-- 最高记录：左右对齐的表格行
	rows[#rows + 1] = { t = "head", s = "最高记录", h = 20 }
	local function when(r)
		if not r then return "" end
		local t = panelDayText(r)
		return t ~= "" and ("（" .. t .. "）") or ""
	end
	local function bestStat(key)
		local best, bestV, bestR = nil, 0, nil
		for _, r in ipairs(runs) do
			local raw = (r.stats or {})[key]
			local v = tonumber(raw) or 0
			if v > bestV then
				bestV = v
				best = tostring(raw)
				bestR = r
			end
		end
		if not bestR then return "—" end
		return best .. when(bestR)
	end
	local function bestQuality(q)
		local best, bestR = 0, nil
		for _, r in ipairs(runs) do
			local n = 0
			for _, it in ipairs(r.items or {}) do
				if tonumber(it.quality) == q then n = n + 1 end
			end
			if n > best then best = n; bestR = r end
		end
		if not bestR then return "—" end
		return tostring(best) .. " 件" .. when(bestR)
	end
	local bestDur, bestR = nil, nil
	for _, r in ipairs(runs) do
		local d = tonumber(r.duration) or 0
		if r.result == "胜利" and d > 0 and (bestDur == nil or d < bestDur) then
			bestDur = d
			bestR = r
		end
	end
	local kv = {
		{ "攻击", bestStat("damage") }, { "射速", bestStat("tears") },
		{ "射程", bestStat("range") }, { "弹速", bestStat("shotspeed") },
		{ "移速", bestStat("speed") }, { "幸运", bestStat("luck") },
		{ "四级道具", bestQuality(4) }, { "三级道具", bestQuality(3) },
		{ "最快通关", bestR and (panelDur(bestDur) .. when(bestR)) or "—" },
	}
	for _, p in ipairs(kv) do
		rows[#rows + 1] = { t = "kv", label = p[1], value = p[2], h = 16, line = true }
	end
	return rows
end

-- ==================== 开关 / 输入 ====================
local function panelToggle(open)
	if open then
		if panel.open then return end
		local p = Isaac.GetPlayer(0)
		if not p then return end
		local dead = false
		pcall(function() dead = p:IsDead() == true end)
		if dead then return end
		local okP, paused = pcall(function() return Game():IsPaused() end)
		if okP and paused then return end
		panel.open = true
		panel.page = 0
		panel.stats = false
		panel.sel = 1
		panel.scroll = 0
		panel.maxScroll = 0
		panel.repeatDir = nil
		panel.repeatTimer = nil
		panel.openedMs = nowMs()
		local ok, cur = pcall(function() return p.ControlsEnabled end)
		panel.prevControls = (not ok) or cur ~= false
		pcall(function() p.ControlsEnabled = false end)
		do
			local okC, cd = pcall(function() return p.ControlsCooldown end)
			panel.prevCooldown = okC and tonumber(cd) or nil
		end
		-- 面板打开时藏起原版 HUD（心/道具/小地图等），关闭时恢复原状态
		pcall(function()
			local hud = Game():GetHUD()
			if hud then
				panel.hudWasVisible = (hud.IsVisible and hud:IsVisible()) or true
				hud:SetVisible(false)
			end
		end)
		Isaac.DebugString("[RunArchive] panel opened (runs=" .. tostring(#(state.runs or {})) .. ")")
		-- 清晰度排查用：Render 坐标系尺寸 / 窗口缩放档位 / Filter 是否开启
		pcall(function()
			local sw = Isaac.GetScreenWidth and tostring(Isaac.GetScreenWidth()) or "?"
			local sh = Isaac.GetScreenHeight and tostring(Isaac.GetScreenHeight()) or "?"
			local ps = (Isaac.GetScreenPointScale and tostring(Isaac.GetScreenPointScale())) or "?"
			local filt = (Options and tostring(Options.Filter)) or "?"
			local mrs = (Options and tostring(Options.MaxRenderScale)) or "?"
			Isaac.DebugString(string.format("[RunArchive] panel display: render=%sx%s pointScale=%s filter=%s maxRenderScale=%s",
				sw, sh, ps, filt, mrs))
		end)
	else
		if not panel.open then return end
		panel.open = false
		-- 面板停留时间从本局时长里扣掉
		if run and panel.openedMs then
			local dt = nowMs() - panel.openedMs
			if dt > 0 then
				run.pausedMs = (tonumber(run.pausedMs) or 0) + dt
			end
		end
		panel.openedMs = nil
		panel.repeatDir = nil
		panel.repeatTimer = nil
		local p = Isaac.GetPlayer(0)
		if p then
			pcall(function() p.ControlsEnabled = panel.prevControls end)
			pcall(function() p.ControlsCooldown = panel.prevCooldown or 0 end)
		end
		panel.prevCooldown = nil
		pcall(function()
			local hud = Game():GetHUD()
			if hud and panel.hudWasVisible ~= nil then
				hud:SetVisible(panel.hudWasVisible ~= false)
			end
		end)
		panel.hudWasVisible = nil
	end
end

local function panelInRect(mx, my, r)
	return r and mx and my and mx >= r.x and mx <= r.x + r.w and my >= r.y and my <= r.y + r.h
end

-- 鼠标左键点右上角箭头（可用性看引擎版本，失败就当没点）
local function panelClickArrow()
	if not (Input and Input.IsButtonTriggered and Input.GetMousePosition) then return nil end
	local okBtn, left = pcall(function() return Input.IsButtonTriggered(0, 0) end)
	if not okBtn or not left then return nil end
	local ok, pts = pcall(function()
		local mp = Input.GetMousePosition()
		if not mp then return nil end
		local list = { { mp.X, mp.Y } }
		if Isaac.WorldToScreen then
			local okS, v = pcall(Isaac.WorldToScreen, mp)
			if okS and v then list[2] = { v.X, v.Y } end
		end
		return list
	end)
	if not ok or not pts then return nil end
	for _, pt in ipairs(pts) do
		if panelInRect(pt[1], pt[2], panel.clickL) then return -1 end
		if panelInRect(pt[1], pt[2], panel.clickR) then return 1 end
	end
	return nil
end

local function panelChangeRun(delta)
	if panel.stats then return end
	local n = #(state.runs or {})
	if n <= 0 then panel.sel = 1; return end
	panel.sel = panel.sel + delta
	if panel.sel < 1 then panel.sel = n end
	if panel.sel > n then panel.sel = 1 end
	panel.scroll = 0
	panel.maxScroll = 0
end

local function panelSetPage(page)
	local count = #PANEL_TABS
	panel.stats = false
	panel.page = ((page % count) + count) % count
	panel.scroll = 0
	panel.maxScroll = 0
end

local function panelScrollBy(delta)
	local maxScroll = panel.maxScroll or 0
	local v = (panel.scroll or 0) + delta
	if v < 0 then v = 0 end
	if v > maxScroll then v = maxScroll end
	panel.scroll = v
end

local function panelTick()
	local function down(k)
		return k ~= nil and Input.IsButtonTriggered(k, 0)
	end
	-- 按住状态（用于 W/S 长按连续滚动；老版本没有这个接口就退化成只响应单次按下）
	local function held(k)
		if k == nil then return false end
		if not (Input and Input.IsButtonPressed) then return false end
		local ok, v = pcall(Input.IsButtonPressed, k, 0)
		return ok and v == true
	end
	if panel.open then
		local okP, paused = pcall(function() return Game():IsPaused() end)
		if okP and paused then panelToggle(false); return end
		if Input.IsButtonTriggered(Keyboard.KEY_F7, 0) or Input.IsButtonTriggered(Keyboard.KEY_ESCAPE, 0) then
			panelToggle(false)
			return
		end
		if down(Keyboard.KEY_A) then panelSetPage(panel.page - 1) end
		if down(Keyboard.KEY_D) then panelSetPage(panel.page + 1) end
		if Input.IsButtonTriggered(Keyboard.KEY_TAB, 0) then
			panel.stats = not panel.stats
			panel.scroll = 0
			panel.maxScroll = 0
		end
		if not panel.stats then
			if Input.IsButtonTriggered(Keyboard.KEY_LEFT, 0) then panelChangeRun(-1) end
			if Input.IsButtonTriggered(Keyboard.KEY_RIGHT, 0) then panelChangeRun(1) end
			local click = panelClickArrow()
			if click then panelChangeRun(click) end
		end
		-- W/S（含方向键）：按一下滚一行；按住约 0.3 秒后连续滚动（每 3 帧一行）
		local wTrig = down(Keyboard.KEY_W) or Input.IsButtonTriggered(Keyboard.KEY_UP, 0)
		local sTrig = down(Keyboard.KEY_S) or Input.IsButtonTriggered(Keyboard.KEY_DOWN, 0)
		local wHeld = held(Keyboard.KEY_W) or held(Keyboard.KEY_UP)
		local sHeld = held(Keyboard.KEY_S) or held(Keyboard.KEY_DOWN)
		if wTrig or sTrig then
			local dir = wTrig and -1 or 1
			panelScrollBy(dir)
			panel.repeatDir = dir
			panel.repeatTimer = 18          -- 先等约 0.3 秒再进入连续滚动
		elseif panel.repeatDir then
			local still = (panel.repeatDir == -1 and wHeld) or (panel.repeatDir == 1 and sHeld)
			if still then
				panel.repeatTimer = (panel.repeatTimer or 0) - 1
				if panel.repeatTimer <= 0 then
					panelScrollBy(panel.repeatDir)
					panel.repeatTimer = 3
				end
			else
				panel.repeatDir = nil
			end
		end
	elseif Input.IsButtonTriggered(Keyboard.KEY_F7, 0) then
		panelToggle(true)
	end
end

-- ==================== 概览页（固定布局，不用滚动） ====================
local function panelRenderOverview(r, x, y, w)
	local st = r.stats or {}
	local res = r.result or "?"
	local cy = y

	-- 头部卡片：头像 + 角色 / 结果 / 模式 / 日期 / 时长 / 种子
	local hh = 58
	panelCard(x, cy, w, hh, 4, PANEL_C.card, PANEL_C.line)
	panelRound(x + 3, cy + 7, 2, hh - 14, 1, panelResultColor(res))   -- 结果色左边条
	local frame = panelHeadFrame(r.charId)
	if frame then
		-- 头像 48px 原尺寸（之前 0.75 非整数缩放会糊）
		panelCard(x + 10, cy + 5, 48, 48, 3, PANEL_C.card2, PANEL_C.line)
		panelIcon(frame, x + 10, cy + 5, nil, 1.0)
	end
	local tx = x + 68
	local name = tostring(r.char or "?")
	panelText(tx, cy + 7, name, PANEL_C.text, PANEL_S)
	local nameW = panelTextW(name, PANEL_S)
	local badge = res
	local bw = panelTextW(badge, PANEL_SM) + 12
	panelRound(tx + nameW + 8, cy + 5, bw, 16, 3, PANEL_C.card2)
	panelText(tx + nameW + 14, cy + 7, badge, panelResultColor(res), PANEL_SM)
	local modeX = tx + nameW + 8 + bw + 8
	panelText(modeX, cy + 7, tostring(r.mode or "?"), PANEL_C.dim, PANEL_SM)

	local meta = {}
	local dayText = panelDayText(r)
	if dayText ~= "" then meta[#meta + 1] = dayText end
	meta[#meta + 1] = "时长 " .. panelDur(r.duration)
	if (tonumber(r.stage) or 0) > 0 then meta[#meta + 1] = "层数 " .. tostring(r.stage) end
	meta[#meta + 1] = "连胜 " .. tostring(r.streak or 0)
	panelText(tx, cy + 23, table.concat(meta, "   "), PANEL_C.dim, PANEL_SM)

	local seedLine
	if r.seedStr and r.seedStr ~= "" then
		seedLine = "种子  " .. tostring(r.seedStr)
	elseif tonumber(r.seed or 0) > 0 then
		seedLine = "种子  #" .. tostring(r.seed)
	else
		seedLine = "未记录种子"
	end
	panelText(tx, cy + 39, seedLine, PANEL_C.muted, PANEL_SM)
	-- 双人/双形态：第二份属性用灰字显示（/ 后面），这里标注灰字是哪一位
	local altStats = r.altStats
	local altName = tostring(r.altName or "")
	if type(altStats) == "table" and altName ~= "" then
		local legend = "灰字 = " .. altName
		local lw = panelTextW(legend, PANEL_SM)
		if tx + panelTextW(seedLine, PANEL_SM) + 10 <= x + w - 12 - lw then
			panelText(x + w - 12 - lw, cy + 39, legend, PANEL_C.muted, PANEL_SM)
		end
	end

	-- 属性条：一张卡片 6 列（图标 + 数值 + 名称）；
	-- 双人/双形态时数值显示为「主值/次值」（主白、次灰），卡片加高一点避免挤
	local sy = cy + hh + 8
	local hasAlt = type(altStats) == "table"
	local sh = hasAlt and 62 or 56
	panelCard(x, sy, w, sh, 4, PANEL_C.card, PANEL_C.line)
	local cells = {
		{ PANEL_ICON.damage, "伤害", st.damage, "damage" },
		{ PANEL_ICON.tears, "射速", st.tears, "tears" },
		{ PANEL_ICON.range, "射程", st.range, "range" },
		{ PANEL_ICON.shotspeed, "弹速", st.shotspeed, "shotspeed" },
		{ PANEL_ICON.speed, "移速", st.speed, "speed" },
		{ PANEL_ICON.luck, "幸运", st.luck, "luck" },
	}
	local colW = math.floor(w / 6)
	for i, c in ipairs(cells) do
		local cx = x + (i - 1) * colW
		local mid = cx + math.floor(colW / 2)
		if i > 1 then panelRect(cx, sy + 10, 1, sh - 20, PANEL_C.line) end
		if hasAlt then
			panelIcon(c[1], mid - 8, sy + 5, nil, 1.0)
			panelText(mid - math.floor(panelTextW(c[2], PANEL_SM) / 2), sy + 23, c[2], PANEL_C.muted, PANEL_SM)
			local pv = c[3] ~= nil and tostring(c[3]) or "—"
			local av = altStats[c[4]] ~= nil and tostring(altStats[c[4]]) or "—"
			local pw = panelTextW(pv, PANEL_S)
			local sw = panelTextW("/", PANEL_S)
			local aw = panelTextW(av, PANEL_S)
			local vx = mid - math.floor((pw + sw + aw) / 2)
			panelText(vx, sy + 41, pv, PANEL_C.text, PANEL_S)
			panelText(vx + pw, sy + 41, "/", PANEL_C.muted, PANEL_S)
			panelText(vx + pw + sw, sy + 41, av, PANEL_C.alt, PANEL_S)
		else
			panelIcon(c[1], mid - 8, sy + 7, nil, 1.0)
			local val = c[3] ~= nil and tostring(c[3]) or "—"
			panelText(mid - math.floor(panelTextW(val, PANEL_S) / 2), sy + 25, val, PANEL_C.text, PANEL_S)
			panelText(mid - math.floor(panelTextW(c[2], PANEL_SM) / 2), sy + 41, c[2], PANEL_C.muted, PANEL_SM)
		end
	end

	-- 硬币 / 炸弹 / 钥匙（图标 + 数量，靠左三列；右侧剩余空间给死因）
	local py2 = sy + sh + 8
	local ph2 = 30
	panelCard(x, py2, w, ph2, 4, PANEL_C.card, PANEL_C.line)
	local picks = {
		{ PANEL_ICON.coin, st.coins },
		{ PANEL_ICON.bomb, st.bombs },
		{ PANEL_ICON.key, st.keys },
	}
	local pickSlot = 58
	for i, p in ipairs(picks) do
		local cx = x + 12 + (i - 1) * pickSlot
		panelIcon(p[1], cx, py2 + 7, nil, 1.0)
		local txt = p[2] ~= nil and tostring(p[2]) or "—"
		panelText(cx + 20, py2 + 9, txt, PANEL_C.text, PANEL_S)
	end
	if r.killer and r.killer ~= "" then
		local kx0 = x + 12 + 3 * pickSlot + 6
		local maxKW = x + w - 12 - kx0
		if maxKW > 24 then
			local kt = panelFit("死因  " .. tostring(r.killer), maxKW, PANEL_SM)
			local kw = panelTextW(kt, PANEL_SM)
			panelText(x + w - 12 - kw, py2 + 9, kt, PANEL_C.lose, PANEL_SM)
		end
	end
end

-- ==================== 主渲染 ====================
local function panelRender()
	if not panel.open then return end
	local sw = tonumber(Isaac.GetScreenWidth()) or 480
	local sh = tonumber(Isaac.GetScreenHeight()) or 270
	panelRect(0, 0, sw, sh, { 0.01, 0.012, 0.025, 0.80 })

	local pw = math.min(468, sw - 8)
	local ph = math.min(258, sh - 8)
	local px = math.floor((sw - pw) / 2)
	local py = math.floor((sh - ph) / 2)

	-- 圆角外框 + 深蓝灰底 + 顶栏
	panelCard(px, py, pw, ph, 4, PANEL_C.panel, PANEL_C.border)
	panelRound(px + 1, py + 1, pw - 2, 34, 3, PANEL_C.header)
	panelRect(px + 1, py + 18, pw - 2, 17, PANEL_C.header)   -- 补齐顶栏下沿圆角
	panelRect(px + 1, py + 35, pw - 2, 1, PANEL_C.line)

	local runs = state.runs or {}
	local n = #runs

	-- ===== 标题栏 =====
	panelText(px + 14, py + 11, "对局档案", PANEL_C.gold, PANEL_S)
	local tw = panelTextW("对局档案", PANEL_S)
	panelText(px + 14 + tw + 8, py + 12, "RUN ARCHIVE", PANEL_C.muted, PANEL_SM)
	local runW = panelTextW("RUN ARCHIVE", PANEL_SM)
	panelText(px + 14 + tw + 8 + runW + 8, py + 12, "（打开网页版查看独特成就！）", PANEL_C.dim, PANEL_SM)

	if panel.stats then
		panel.clickL, panel.clickR = nil, nil
		local txt = "全部对局 · 统计"
		panelText(px + pw - 14 - panelTextW(txt, PANEL_SM), py + 12, txt, PANEL_C.muted, PANEL_SM)
	else
		-- 右上角：◀ 3 / 10 ▶（可点击，也可用 ← → 键）
		local posStr = n > 0 and string.format("%d / %d", panel.sel, n) or "0 / 0"
		local posW = panelTextW(posStr, PANEL_S)
		local arrowRx = px + pw - 14 - 12
		local posX = arrowRx - 6 - posW
		local arrowLx = posX - 6 - 12
		panel.clickL = { x = arrowLx - 4, y = py + 5, w = 20, h = 24 }
		panel.clickR = { x = arrowRx - 4, y = py + 5, w = 20, h = 24 }
		local canSwitch = n > 1
		local acol = canSwitch and PANEL_C.text or PANEL_C.muted
		panelIcon(PANEL_ICON.arrowL, arrowLx, py + 12, acol, 1.0)
		panelIcon(PANEL_ICON.arrowR, arrowRx, py + 12, acol, 1.0)
		panelText(posX, py + 11, posStr, canSwitch and PANEL_C.text or PANEL_C.muted, PANEL_S)
	end

	-- ===== 栏目页签：左侧三个随对局切换，右侧「统计」为全局界面（Tab 切换） =====
	local tabY = py + 41
	local tx = px + 14
	for i, name in ipairs(PANEL_TABS) do
		local active = (not panel.stats) and (panel.page == i - 1)
		local nw = panelTextW(name, PANEL_S)
		local tw2 = nw + 18
		if active then
			panelRound(tx, tabY, tw2, 18, 3, PANEL_C.card2)
		end
		panelText(tx + 9, tabY + 2, name, active and PANEL_C.gold or PANEL_C.dim, PANEL_S)
		tx = tx + tw2 + 4
	end
	do
		local name = "统计"
		local nw = panelTextW(name, PANEL_S)
		local tw2 = nw + 18
		local sx = px + pw - 14 - tw2
		if panel.stats then
			panelRound(sx, tabY, tw2, 18, 3, PANEL_C.card2)
		end
		panelText(sx + 9, tabY + 2, name, panel.stats and PANEL_C.gold or PANEL_C.dim, PANEL_S)
		local hw = panelTextW("Tab", PANEL_SM)
		panelText(sx - 5 - hw, tabY + 3, "Tab", PANEL_C.muted, PANEL_SM)
	end
	panelRect(px + 14, py + 62, pw - 28, 1, PANEL_C.line)

	-- ===== 内容区 =====
	local rx = px + 14
	local rw = pw - 28
	local contentY = py + 68
	local contentH = ph - 88          -- 到页脚分割线为止

	if panel.stats then
		panel.contentW = rw - 12
		panelDrawRows(panelRowsStats(runs, panel.contentW), rx, contentY, contentH, panel.contentW)
	elseif n == 0 then
		panel.maxScroll = 0
		panel.scroll = 0
		panelText(rx, contentY + 30, "暂无已结算对局", PANEL_C.dim, PANEL_S)
		panelText(rx, contentY + 50, "对局结束（胜利 / 失败 / 中断）后会自动记录到这里", PANEL_C.muted, PANEL_SM)
	else
		if panel.sel < 1 then panel.sel = 1 end
		if panel.sel > n then panel.sel = n end
		local r = runs[panel.sel]
		if panel.page == 0 then
			panel.maxScroll = 0
			panel.scroll = 0
			panel.contentW = rw
			panelRenderOverview(r, rx, contentY, rw)
		elseif panel.page == 1 then
			panel.contentW = rw - 12
			panelDrawRows(panelRowsRoute(r, panel.contentW), rx, contentY, contentH, panel.contentW)
		else
			panel.contentW = rw - 12
			panelDrawRows(panelRowsItems(r, panel.contentW), rx, contentY, contentH, panel.contentW)
		end
	end

	-- ===== 页脚操作提示 =====
	panelRect(px + 14, py + ph - 19, pw - 28, 1, PANEL_C.line)
	panelText(px + 14, py + ph - 15,
		"A/D 栏目   Tab 统计   W/S 滚动   ←→ 换对局   F7/Esc 关闭", PANEL_C.muted, PANEL_SM)
end

-- 打开面板时受伤 / 切层 / 结算 / 退出立即关闭，避免角色被锁住
mod:AddCallback(ModCallbacks.MC_PRE_GAME_EXIT, function() panelToggle(false) end)
mod:AddCallback(ModCallbacks.MC_POST_GAME_END, function() panelToggle(false) end)
mod:AddCallback(ModCallbacks.MC_POST_NEW_LEVEL, function() panelToggle(false) end)
mod:AddCallback(ModCallbacks.MC_ENTITY_TAKE_DMG, function(_, entity, amount, flags, source, countdown)
	-- 面板打开期间：原版没有暂停游戏接口，改成「不让角色受伤」+「锁死操作」（POST_UPDATE 里每帧重申），
	-- 效果上等同于看面板时暂停；关闭面板 / 切层 / 退出时自动恢复
	if panel.open and entity and entity:ToPlayer() then
		return false
	end
end)

local PANEL_PRIORITY = (CallbackPriority and CallbackPriority.LATE) or 100
mod:AddPriorityCallback(ModCallbacks.MC_POST_RENDER, PANEL_PRIORITY, function()
	panelTick()
	if panel.open then
		panelRender()
		return
	end
	if not Input.IsButtonTriggered(Keyboard.KEY_F8, 0) then
		return
	end
	if not hasIo() then
		-- 只有没加 --luadebug 时才走到这里，偶尔写一次日志没关系
		Isaac.DebugString("[RunArchive] no file access. Launch with --luadebug, or double-click records\\export.bat")
		return
	end
	-- 记一小份耗时到 records/.f8_stat（小文件，便于确认 F8 是否还有卡顿）
	local t0 = nowMs()
	writeViewerData()
	local t1 = nowMs()
	local pipeOk = false
	if hasOs() then
		pipeOk = openViewer()
	end
	local t2 = nowMs()
	pcall(function()
		local sf = io.open(recordsFileAbs(".f8_stat"), "w")
		if sf then
			sf:write(string.format("writeMs=%d openMs=%d pipe=%s at=%s epoch=%d",
				math.floor(t1 - t0), math.floor(t2 - t1), tostring(pipeOk),
				(os.date and os.date("%H:%M:%S")) or "?", (os.time and os.time()) or 0))
			sf:close()
		end
	end)
end)

-- Old records stored EID localization keys ("#DARK_MATTER_NAME"); resolve them by id.
local function fixRecordNames()
	local changed = false
	for _, r in ipairs(state.runs or {}) do
		for _, it in ipairs(r.items or {}) do
			if type(it.name) == "string" and it.name:sub(1, 1) == "#" then
				it.name = itemName(it.id)
				changed = true
			end
		end
		for _, t in ipairs(r.trinkets or {}) do
			if t.golden or (type(t.name) == "string" and t.name:sub(1, 1) == "#") then
				-- 旧记录金色饰品已还原基础 id 但名字还是 #KEY / 缺「（金色）」后缀
				t.name = trinketName(t.golden and (t.id + TRINKET_GOLDEN_FLAG) or t.id)
				t.golden = nil
				changed = true
			end
		end
		for _, entry in ipairs(r.rerollLog or {}) do
			for _, it in ipairs(entry) do
				if type(it.name) == "string" and it.name:sub(1, 1) == "#" then
					it.name = (tonumber(it.kind) == 9) and trinketName(it.id) or itemName(it.id)
					changed = true
				end
			end
		end
		-- 旧版没有给「无 bossID 的小 Boss」（七大罪等）查名字，记成了 Boss0 / Boss50：
		-- 按实体类型重新取名（贪婪、超级贪婪…）
		for i, b in ipairs(r.bosses or {}) do
			local nm, rest = tostring(b):match("^([^@]*)@(.*)$")
			if nm and nm:match("^Boss%d+$") then
				local kind = tonumber(tostring(rest):match("^[%d:]+@(%d+)@"))
				local newName = kind and bossLabelById(0, kind, 0)
				if newName and newName ~= nm then
					r.bosses[i] = newName .. "@" .. rest
					changed = true
				end
			end
		end
	end
	if changed then
		saveState()
		writeViewerData()
	end
end

-- ==================== Boot ====================
registerMCM()
fixRecordNames()
writeViewerData()
bridgeSpawn()   -- 拉起隐藏的 F8 桥（没有 io/os 权限时内部自动跳过）
