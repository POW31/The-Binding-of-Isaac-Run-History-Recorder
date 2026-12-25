-- RunArchive 冒烟测试：用假 API 把 main.lua 跑一遍
-- 目的不是验证游戏内表现，而是抓「nil 索引 / 调不存在的函数 / 数据字段丢失」这类
-- 只在运行时才炸的问题。用 fengari（Lua 5.3）执行。

local MOD_PATH = os.getenv("RA_MAIN") or "main.lua"

-- ==================== 假引擎 ====================
local callbacks = {}

ModCallbacks = setmetatable({}, { __index = function(_, k) return k end })

MODDATA_STORE = nil

function RegisterMod(name, version)
	local m = { Name = name }
	MOD = m
	m.AddCallback = function(_, id, fn)
		callbacks[id] = callbacks[id] or {}
		table.insert(callbacks[id], fn)
	end
	-- ModData 现在是 RA2 带目录标记的备份；CAPTURED 仍保持纯 TSV 方便旧断言
	m.SaveData = function(_, blob)
		MODDATA_STORE = blob
		CAPTURED = blob:match("^RA2\t[^\n]*\n(.*)$") or blob
	end
	m.AddPriorityCallback = function(_, id, prio, fn)
		callbacks[id] = callbacks[id] or {}
		table.insert(callbacks[id], fn)
	end
	m.LoadData = function() return MODDATA_STORE end
	m.HasData = function() return false end
	return m
end

Isaac = {}
local fakeTime = 0
function Isaac.GetTime() return fakeTime end
function Isaac.GetFrameCount() return math.floor(fakeTime / 16) end
function Isaac.GetPlayer() return PLAYER end
function Isaac.GetRoomEntities() return ENTITIES end
function Isaac.DebugString(s) print("[debug] " .. tostring(s)) end
function Isaac.GetItemConfig()
	return {
		GetCollectible = function(_, id)
			-- 真实游戏：原版 1..732（含空洞），mod 道具从 733 起连续追加
			if type(id) ~= "number" or id < 1 then return nil end
			if id <= 732 then
				if VANILLA_HOLES[id] then return nil end
			elseif not MOD_ITEM_IDS[id] then
				return nil
			end
			return { Quality = 2, Type = (ACTIVE_IDS[id] and 3) or 1, Name = "item" .. id }
		end,
		GetTrinket = function(_, id) return { Name = "trinket" .. id } end,
	}
end
-- 原版空洞 id（wiki/IsaacScript：CollectibleType 不连续）
VANILLA_HOLES = { [43]=true, [61]=true, [235]=true, [587]=true, [613]=true, [620]=true, [630]=true, [648]=true, [662]=true, [666]=true, [718]=true }
MOD_ITEM_IDS = {}
for i = 733, 1100 do MOD_ITEM_IDS[i] = true end   -- 模拟装了 mod：733 起连续追加正版 mod 道具
function Isaac.GetTrinketConfig()
	return { GetTrinket = function(_, id) return { Name = "trinket" .. id } end }
end
function Isaac.LoadModData() return "" end
function Isaac.SaveModData() end
CHALLENGE = 0
function Isaac.GetChallenge() return CHALLENGE end
function Isaac.GetPlayerTypeName(t) return "P" .. tostring(t) end

-- 玩家
local function playerObj()
	local p = {
		Damage = 5.0, MaxFireDelay = 10, TearRange = 260, MoveSpeed = 1.0,
		ShotSpeed = 1.0, Luck = 0.0,
		_type = 7,
	}
	function p:ToPlayer() return self end
	function p:GetPlayerType() return self._type end
	HEARTS_RED, SOUL_HALF, IS_DEAD = 6, 0, false
	function p:GetHearts() return self._hearts_red or HEARTS_RED end
	function p:GetSoulHearts() return self._soul_half or SOUL_HALF end
	function p:IsDead() if self._dead ~= nil then return self._dead end return IS_DEAD end
	function p:GetBlackHearts() return 0 end
	function p:GetBoneHearts() return 0 end
	function p:GetRottenHearts() return 0 end
	function p:GetNumCoins() return 3 end
	function p:GetNumBombs() return 1 end
	function p:GetNumKeys() return 0 end
	function p:GetTrinket(slot) return (self._trinkets or TRINKET_SLOTS)[slot] or 0 end
	function p:GetActiveItem(slot) return (self._actives or ACTIVE_SLOTS)[slot or 0] or 0 end
	function p:HasPlayerForm() return false end
	function p:GetEffects() return { HasCollectibleEffect = function() return false end } end
	function p:HasTrinket(id)
		for _, t in pairs(self._trinkets or TRINKET_SLOTS) do if t == id then return true end end
		return false
	end
	function p:GetOtherTwin() return self._twin end
	function p:HasCollectible(id)
		local own = self._owned or COLLECTIBLE_OWNED
		if (own[id] or 0) > 0 then return true end
		-- 复现真实游戏未定义行为：对不存在的 id（原版空洞 43/61/666 等、未注册区 2000+）随机返回 true
		if type(id) == "number" and (VANILLA_HOLES[id] or (id >= 2000 and id <= 2100)) then return true end
		return false
	end
	function p:GetCollectibleNum(id) return (self._owned or COLLECTIBLE_OWNED)[id] or 0 end
	p.ControlsEnabled = true
	return p
end
PLAYER = playerObj()
TRINKET_SLOTS = {}
ACTIVE_SLOTS = {}
ACTIVE_IDS = { [105] = true, [485] = true }
COLLECTIBLE_OWNED = {}
ENTITIES = {}

-- 房间
ROOM = {
	kind = 1,          -- RoomType.ROOM_DEFAULT
	backdrop = 1,      -- BackdropType.BASEMENT
	clear = false,
	bossId = 0,
	bossId2 = 0,
}
function ROOM.GetType(self) return self.kind end
function ROOM.GetBackdropType(self) return self.backdrop end
function ROOM.IsClear(self) return self.clear end
function ROOM.GetBossID(self) return self.bossId end
function ROOM.GetSecondBossID(self) return self.bossId2 end
function ROOM.GetFrameCount(self) return 100 end

LEVEL = { stage = 1 }
ROOM_INDEX = 0
function LEVEL.GetStage(self) return self.stage end
function LEVEL.GetAbsoluteStage(self) return self.stage end
function LEVEL.GetCurrentRoomIndex(self) return ROOM_INDEX end

GAME = { level = LEVEL }
function GAME.GetRoom() return ROOM end
function GAME.GetLevel() return LEVEL end
function GAME.GetSeeds(self)
	return { GetStartSeed = function() return 12345 end }
end
-- Seed2String 是静态方法（Seeds.Seed2String），实例上没有
Seeds = { Seed2String = function(x) return "TEST SEED" end }
function GAME.IsGreedMode() return false end
function GAME.IsPaused() return PAUSED == true end
HUD_VISIBLE = true
function GAME.GetHUD()
	return {
		IsVisible = function() return HUD_VISIBLE end,
		SetVisible = function(_, v) HUD_VISIBLE = v end,
	}
end
function GAME.Difficulty() return 1 end
GAME.Difficulty = 1
function Game() return GAME end

Difficulty = { DIFFICULTY_NORMAL = 1 }

-- 实体配置
EntityConfig = { GetEntity = function() return nil end, GetPlayer = function() return nil end }
PlayerType = setmetatable({}, { __index = function(_, k) return 999 end })
PickupVariant = { PICKUP_COLLECTIBLE = 100, PICKUP_TRINKET = 350 }
RoomType = { ROOM_DEFAULT = 1, ROOM_BOSS = 5, ROOM_SACRIFICE = 13, ROOM_DEVIL = 14 }
PlayerForm = { PLAYERFORM_BABY = 7 }
Keyboard = { KEY_F8 = 1, KEY_B = 2, KEY_UP = 3, KEY_DOWN = 4, KEY_LEFT = 5, KEY_RIGHT = 6, KEY_ESCAPE = 7, KEY_F7 = 8, KEY_TAB = 9, KEY_A = 65, KEY_D = 68, KEY_W = 87, KEY_S = 83 }
TRIGGERED = {}
HELD = {}
Input = {
	IsButtonTriggered = function(key) return TRIGGERED[key] == true end,
	IsButtonPressed = function(key) return HELD[key] == true or TRIGGERED[key] == true end,
}

EntityType = { ENTITY_PROJECTILE = 9, ENTITY_BOMB = 4 }
DRAW_LOG = {}
function Vector(x, y) return { X = x, Y = y } end
function KColor(r, g, b, a) return { R = r, G = g, B = b, A = a } end
function Color(r, g, b, a) return { R = r, G = g, B = b, A = a } end
function Font()
	local f = { _loaded = false }
	function f:Load(path) self._loaded = true; self.path = path end
	function f:IsLoaded() return self._loaded end
	function f:GetLineHeight() return 14 end
	function f:GetStringWidthUTF8(str)
		local w = 0
		for ch in tostring(str):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
			if #ch >= 3 then w = w + 12 else w = w + 6 end
		end
		return w
	end
	function f:DrawStringScaledUTF8(str, x, y, sx, sy, col, box, center)
		DRAW_LOG[#DRAW_LOG + 1] = tostring(str)
	end
	function f:DrawStringUTF8(str) DRAW_LOG[#DRAW_LOG + 1] = tostring(str) end
	return f
end
function Sprite()
	local sp = {}
	function sp:Load(path, fromMod) self.path = path end
	function sp:Play(name) self.playing = name end
	function sp:SetFrame(anim, layer, idx) self.frame = idx end
	function sp:Render(pos) end
	return sp
end
function Isaac.GetScreenWidth() return 480 end
function Isaac.GetScreenHeight() return 270 end
function Isaac.CountEnemies() return 0 end
function Isaac.CountBosses() return 0 end

-- 不碰真实文件
FILES = {}
io = {
	open = function(path, mode)
		if mode == "w" then
			local buf = {}
			FILES[path] = buf
			return { write = function(_, s) buf[#buf + 1] = s end, close = function() end }
		end
		return nil
	end,
	popen = function() return nil end,
}
os.getenv = os.getenv
os.date = os.date

-- ==================== 加载 mod ====================
dofile(MOD_PATH)

local function fire(id, ...)
	local list = callbacks[id]
	if not list then return end
	for _, fn in ipairs(list) do
		local ok, err = pcall(fn, MOD, ...)
		if not ok then
			error("回调 " .. id .. " 报错: " .. tostring(err), 0)
		end
	end
end

local function frames(n)
	for _ = 1, n do
		fakeTime = fakeTime + 16
		fire("MC_POST_UPDATE")
	end
end

print("== 开局 ==")
fakeTime = 1000
fire("MC_POST_GAME_STARTED", true)

-- 起始房：普通人房，地下室
ROOM.kind, ROOM.backdrop, ROOM.clear = 1, 1, true
frames(15)

-- 献祭房：背景是阴间(14)，绝对不能进路线
ROOM.kind, ROOM.backdrop = 13, 14
frames(20)

-- 回普通房
ROOM.kind, ROOM.backdrop = 1, 1
frames(20)

-- 下到地下室2
LEVEL.stage = 2
ROOM.kind, ROOM.backdrop = 1, 1
fire("MC_POST_NEW_LEVEL", 2, 1)
frames(15)

-- 洞穴 I / II：层号必须是 1、2（不能是 3、4）
LEVEL.stage = 3
ROOM.kind, ROOM.backdrop = 1, 4
fire("MC_POST_NEW_LEVEL", 3, 1)
frames(15)
LEVEL.stage = 4
fire("MC_POST_NEW_LEVEL", 4, 1)
frames(15)
-- 虚空：背景是随机的，只能靠 stage 认
LEVEL.stage = 12
ROOM.kind, ROOM.backdrop = 1, 16
fire("MC_POST_NEW_LEVEL", 12, 1)
frames(15)
-- 家
LEVEL.stage = 13
ROOM.kind, ROOM.backdrop = 1, 50
fire("MC_POST_NEW_LEVEL", 13, 1)
frames(15)

-- Boss 房：有 Boss、未清
ROOM.kind, ROOM.backdrop, ROOM.clear = 5, 1, false
ROOM.bossId = 1
ENTITIES = { { IsBoss = function() return true end, GetBossID = function() return 1 end, Type = 20, Variant = 0 } }
frames(5)

-- 拿一个道具：引擎 item queue 会拖 20 帧才真正加（旧逻辑只等 1 帧 → 漏记）
fire("MC_PRE_PICKUP_COLLISION", { Variant = 100, SubType = 122 }, PLAYER)
frames(20)
COLLECTIBLE_OWNED[122] = 1
frames(2)
-- 商店里买不起：碰撞了但永远拿不到，超时后必须被丢掉
fire("MC_PRE_PICKUP_COLLISION", { Variant = 100, SubType = 200 }, PLAYER)
frames(700)
-- 饰品
fire("MC_PRE_PICKUP_COLLISION", { Variant = 350, SubType = 13 }, PLAYER)
TRINKET_SLOTS[0] = 13
frames(2)

-- 清房 → 记 Boss
ROOM.clear = true
ENTITIES = {}
frames(2)

-- 结算时：妈妈挎包风格的 2 个饰品 + 书包风格的 2 个主动
TRINKET_SLOTS[0] = 13
TRINKET_SLOTS[1] = 66
ACTIVE_SLOTS[0] = 105
ACTIVE_SLOTS[1] = 485
COLLECTIBLE_OWNED[105] = 1
COLLECTIBLE_OWNED[485] = 1
-- 模拟"四面骰"：122 被洗掉了，另有一个没碰过台座的道具 456 直接出现在身上
COLLECTIBLE_OWNED[122] = 0
COLLECTIBLE_OWNED[456] = 1

-- 被 Boss 打死
ENTITIES = { { IsBoss = function() return true end, GetBossID = function() return 1 end, Type = 20, Variant = 0 } }
frames(2)
ENTITIES = {}
fire("MC_ENTITY_TAKE_DMG", PLAYER, 1.0, 0,
	{ Type = 20, Variant = 0, Entity = { GetBossID = function() return 1 end } }, 0)
frames(1)
fire("MC_POST_GAME_END", true)

print("== 结果 ==")
assert(CAPTURED, "没有抓到存档内容")
print(CAPTURED)
local f = {}
for field in (CAPTURED:gmatch("[^\n]+")) do f[#f + 1] = field end
local row = f[2]
local cols = {}
for field in (row .. "\t"):gmatch("(.-)\t") do cols[#cols + 1] = field end
print(string.format("结果=%s 路线=%s Boss=%s 道具=%s 饰品=%s 死因=%s 最终饰品=%s 最终主动=%s 最终道具=%s",
	cols[7], cols[29], cols[21], cols[20], cols[33], cols[30], cols[37], cols[38], cols[39]))
if cols[20]:find("122:", 1, true) == nil then error("道具 122 没记上") end
if cols[20]:find("200:", 1, true) ~= nil then error("买不起的道具不该记") end
if cols[21] == "" then error("Boss 没记上") end
if cols[30] == "" then error("死因没记上") end
local want = "地下室1>地下室2>洞穴1>洞穴2>虚空>家"
if cols[29] ~= want then error("路线不对：\n  期望 " .. want .. "\n  实际 " .. cols[29]) end
if cols[7] ~= "失败" then error("isGameOver=true 应该记失败，实际 " .. cols[7]) end
if cols[37] ~= "13,66" then error("最终饰品应为 13,66，实际 " .. cols[37]) end
if cols[38] ~= "105,485" then error("最终主动应为 105,485，实际 " .. cols[38]) end
if cols[39] ~= "456" then error("最终持有被动道具应为 456，实际 " .. cols[39]) end
if cols[40] ~= "TEST SEED" then error("种子串应为 TEST SEED，实际 " .. cols[40]) end
if cols[20]:find("456:", 1, true) == nil then error("没碰过台座但最终持有的 456 应该补进道具列表") end
local js = table.concat(FILES["mods/RunArchive/records/records.js"] or {}, "")
if js == "" then error("records.js 没写") end
for _, frag in ipairs({ '"finalTrinkets":[13,66]', '"finalActives":[105,485]', '"finalItems":[456]' }) do
	if not js:find(frag, 1, true) then error("records.js 缺字段 " .. frag) end
end
if not js:find('"seedStr":"TEST SEED"', 1, true) then error("records.js 缺 seedStr") end
print("records.js 字段校验通过")
print("全部断言通过")

-- ==================== 中断 / 重开 / 短局 ====================
print("== 中断与重开 ==")
local function rowCount(blob)
	local n = 0
	for _ in (blob or ""):gmatch("[^\n]+") do n = n + 1 end
	return n - 1                      -- 去掉表头
end
-- 存档里新→旧排列，第 2 行（表头后第一行）是最新一局
local function newestRow(blob)
	local lines = {}
	for line in (blob or ""):gmatch("[^\n]+") do lines[#lines + 1] = line end
	local f = {}
	for field in ((lines[2] or "") .. "\t"):gmatch("(.-)\t") do f[#f + 1] = field end
	return f
end

assert(rowCount(CAPTURED) == 1, "初始应 1 条记录")

-- 1) 长按 R 重开：只玩了 8 帧（<10s）→ 旧局不记，新局开始
fire("MC_POST_GAME_STARTED", false)
frames(8)
fire("MC_POST_GAME_STARTED", false)
if rowCount(CAPTURED) ~= 1 then error("不足 10 秒的中断不该记录，实际 " .. rowCount(CAPTURED)) end

-- 2) 打够 12 秒后回主菜单再开新局：旧局应记成「中断」，且不带死因
frames(800)                          -- 800 帧 ≈ 12.8s
ENTITIES = {}
fire("MC_POST_GAME_STARTED", false)
frames(2)
if rowCount(CAPTURED) ~= 2 then error("中断局应记录，实际 " .. rowCount(CAPTURED)) end
local r2 = newestRow(CAPTURED)
if r2[7] ~= "中断" then error("应为 中断，实际 " .. tostring(r2[7])) end
if r2[30] ~= "" then error("中断不该带死因，实际 " .. tostring(r2[30])) end

-- 3) 继续游戏（isContinued=true）：同一局接着算，不产生新记录
frames(800)
fire("MC_POST_GAME_STARTED", true)
frames(10)
fire("MC_POST_GAME_END", true)
if rowCount(CAPTURED) ~= 3 then error("继续游戏后结算应只多 1 条，实际 " .. rowCount(CAPTURED)) end
local r3 = newestRow(CAPTURED)
if r3[7] ~= "失败" then error("继续游戏后该死，实际 " .. tostring(r3[7])) end
if tonumber(r3[24]) < 10 then error("时长应 >= 10s，实际 " .. tostring(r3[24])) end
print("中断 / 重开 / 短局 校验通过")

-- 4) 中断清零连胜：先赢一局（连胜=1），再中途退出 → 连胜归零
fire("MC_POST_GAME_STARTED", false)     -- 新一局
frames(800)
fire("MC_POST_GAME_END", false)         -- 通关（IsGameOver=false）
local rWin = newestRow(CAPTURED)
if rWin[7] ~= "胜利" then error("应为 胜利，实际 " .. tostring(rWin[7])) end
if rWin[8] ~= "1" then error("胜利后连胜应为 1，实际 " .. tostring(rWin[8])) end
fire("MC_POST_GAME_STARTED", false)     -- 新一局
frames(800)
fire("MC_POST_GAME_STARTED", false)     -- 中途退出（改成开新局）
local rQuit = newestRow(CAPTURED)
if rQuit[7] ~= "中断" then error("应为 中断，实际 " .. tostring(rQuit[7])) end
if rQuit[8] ~= "0" then error("中断应清零连胜，实际 " .. tostring(rQuit[8])) end
local hdr = {}
for field in ((CAPTURED:match("^[^\n]+") or "") .. "\t"):gmatch("(.-)\t") do hdr[#hdr + 1] = field end
if hdr[3] ~= "0" then error("存档表头里的连胜应为 0，实际 " .. tostring(hdr[3])) end
print("中断清零连胜 校验通过")

-- 5) 中断用旧局快照：新局把 player 重置后，旧局的道具/主动/最终持有不能被新局污染
CHALLENGE = 0
COLLECTIBLE_OWNED = {}; TRINKET_SLOTS = {}; ACTIVE_SLOTS = {}
fire("MC_POST_GAME_STARTED", false)
frames(20)
COLLECTIBLE_OWNED[122] = 1
COLLECTIBLE_OWNED[223] = 1
ACTIVE_SLOTS[0] = 105
frames(20)                                    -- 周期快照抓到旧局状态
frames(700)                                   -- 玩够 10 秒，避免被短局丢弃
fire("MC_PRE_GAME_EXIT", true)                -- 退出（此时 player 还是旧局）
COLLECTIBLE_OWNED = { [721] = 1 }             -- 新局（挑战 45）重置玩家：只剩开局的错误技
ACTIVE_SLOTS = {}
CHALLENGE = 45
fire("MC_POST_GAME_STARTED", false)           -- 旧局结算为中断；新开的这局是挑战 45
frames(10)
local q = newestRow(CAPTURED)
if q[7] ~= "中断" then error("应为中断，实际 " .. tostring(q[7])) end
if not q[39]:find("122", 1, true) or not q[39]:find("223", 1, true) then
	error("旧局最终持有应为 122,223…，实际 " .. tostring(q[39]))
end
if q[39]:find("721", 1, true) then error("新局开局的错误技串进旧局最终持有：" .. tostring(q[39])) end
if q[20]:find("721", 1, true) then error("新局开局的错误技串进旧局道具列表：" .. tostring(q[20])) end
if q[26] ~= "105" then error("active 应为旧局的 105，实际 " .. tostring(q[26])) end
print("中断快照隔离 校验通过")

-- 6) 挑战 45：背景随机时路线按 stage 认；错误道具命名成 错误道具1/2
LEVEL.stage = 1
ROOM.kind, ROOM.backdrop, ROOM.clear = 1, 14, true   -- 背景被随机成「阴间」
CHALLENGE = 45
COLLECTIBLE_OWNED = {}
fire("MC_POST_NEW_LEVEL", 1, 1)
frames(15)
-- 同层重开（遗忘药 / 骰子房 5 点）：再触发一次切层，路线应多记一段
fire("MC_POST_NEW_LEVEL", 1, 1)
frames(15)
fire("MC_PRE_PICKUP_COLLISION", { Variant = 100, SubType = 4294967295 }, PLAYER)
COLLECTIBLE_OWNED[4294967295] = 1
frames(3)
fire("MC_PRE_PICKUP_COLLISION", { Variant = 100, SubType = 4294967294 }, PLAYER)
COLLECTIBLE_OWNED[4294967294] = 1
frames(3)
frames(800)
fire("MC_POST_GAME_END", true)
local c = newestRow(CAPTURED)
if not c[29]:find("地下室1>地下室1", 1, true) or c[29]:find("阴间", 1, true) then
	error("挑战45 路线应为 …地下室1>地下室1（同层重开记一段、不用随机背景），实际 " .. tostring(c[29]))
end
if not c[20]:find("错误道具1", 1, true) or not c[20]:find("错误道具2", 1, true) then
	error("错误道具应命名为 错误道具1/2，实际 " .. tostring(c[20]))
end
if c[2] ~= "0" or c[40] ~= "" then
	error("挑战局不该记种子，实际 seed=" .. tostring(c[2]) .. " seedStr=" .. tostring(c[40]))
end
print("挑战45 路线与错误道具命名 校验通过")

-- 7) 幽灵形态（下水道二白火）：活着但血量为 0，临时给的 313 神圣屏障不算道具
COLLECTIBLE_OWNED = { [313] = 1, [101] = 1 }
ACTIVE_SLOTS = {}; TRINKET_SLOTS = {}
HEARTS_RED, SOUL_HALF, IS_DEAD = 0, 0, false
fire("MC_POST_GAME_STARTED", false)
frames(20)                -- 周期快照抓到幽灵形态
frames(700)               -- 超过 10 秒
IS_DEAD = true            -- 死在幽灵形态里
fire("MC_POST_GAME_END", true)
local g = newestRow(CAPTURED)
if g[20]:find("313", 1, true) or g[20]:find("神圣屏障", 1, true) then
	error("幽灵形态的临时神圣屏障不该进道具列表：" .. tostring(g[20]))
end
if not g[39]:find("101", 1, true) then error("正常道具 101 应保留最终持有：" .. tostring(g[39])) end
if g[39]:find("313", 1, true) then error("幽灵形态的临时圣盾不该进最终持有：" .. tostring(g[39])) end
if g[32]:find("mantle", 1, true) then error("幽灵形态的临时圣盾不该标神圣屏障护盾：" .. tostring(g[32])) end
print("幽灵形态临时圣盾 校验通过")


-- ==================== 8) 创意工坊更新（mod 文件夹被重下）后从 ModData 恢复 ====================
print("== 工坊更新后恢复 ==")
local backup = MODDATA_STORE
if not backup or not backup:match("^RA2\tmods/RunArchive/records/\n") then
	error("ModData 应带 RA2 目录标记：" .. tostring(backup and backup:sub(1, 60)))
end
-- 统计备份里的记录数
local backupRuns = 0
for line in backup:gmatch("[^\n]+") do backupRuns = backupRuns + 1 end
backupRuns = backupRuns - 2     -- RA2 标记行 + RA1 表头行

local function reboot()
	for k in pairs(callbacks) do callbacks[k] = nil end
	FILES = {}
	MODDATA_STORE = backup
	dofile(MOD_PATH)
end

-- 8a) runs.tsv 不见了（工坊重下目录）、ModData 同一安装 → 恢复并写回 runs.tsv / records.js
reboot()
local js2 = table.concat(FILES["mods/RunArchive/records/records.js"] or {}, "")
local restored = 0
for _ in js2:gmatch('"seedStr":') do restored = restored + 1 end   -- 每局一次（boss 也有 time 字段，不能数 time）
if restored ~= backupRuns or restored == 0 then
	error("应从 ModData 恢复 " .. backupRuns .. " 条，实际 records.js 里 " .. restored)
end
local tsv2 = table.concat(FILES["mods/RunArchive/records/runs.tsv"] or {}, "")
if not tsv2:match("^RA1") then error("恢复后应写回 runs.tsv") end
print("ModData 恢复（同安装）校验通过，恢复 " .. restored .. " 条")

-- 8b) ModData 来自别的安装（本地 mods/RunArchive 的旧数据）→ 不导入
MODDATA_STORE = "RA2\tmods/other_install/records/\nRA1\t1\t0\nDATA\n"
for k in pairs(callbacks) do callbacks[k] = nil end
FILES = {}
dofile(MOD_PATH)
local js3 = table.concat(FILES["mods/RunArchive/records/records.js"] or {}, "")
if js3:find('"seedStr":', 1, true) then
	error("不同安装的 ModData 不该被导入：" .. js3:sub(1, 120))
end
print("ModData 跨安装隔离 校验通过")

-- 8c) 旧版（1.0.16 及以前）的 ModData 没 RA2 标记 → 也能救回（升级到 1.0.17 的玩家）
local legacy = backup:gsub("^RA2\t[^\n]*\n", "")
if legacy == backup then error("构造旧格式失败") end
for k in pairs(callbacks) do callbacks[k] = nil end
FILES = {}
MODDATA_STORE = legacy
dofile(MOD_PATH)
local js4 = table.concat(FILES["mods/RunArchive/records/records.js"] or {}, "")
local restored4 = 0
for _ in js4:gmatch('"seedStr":') do restored4 = restored4 + 1 end
if restored4 ~= backupRuns then
	error("旧版无标记 ModData 应恢复 " .. backupRuns .. " 条，实际 " .. restored4)
end
print("旧版 ModData 恢复 校验通过")


-- ==================== 9) 局内查看面板（F7） ====================
print("== 局内查看面板 ==")
TRIGGERED = {}
DRAW_LOG = {}
PAUSED = false
ROOM.kind, ROOM.backdrop, ROOM.clear = 1, 1, false   -- 不需要清场也能开
IS_DEAD = false
ENTITIES = {}
PLAYER.ControlsEnabled = true

TRIGGERED[Keyboard.KEY_F7] = true
fire("MC_POST_RENDER")
TRIGGERED = {}
if PLAYER.ControlsEnabled ~= false then error("打开面板应禁用玩家操作") end
if HUD_VISIBLE ~= false then error("打开面板应隐藏 HUD") end
local log = table.concat(DRAW_LOG, "|")
if not log:find("对局档案", 1, true) then error("面板标题没渲染：" .. log:sub(1, 160)) end
if not log:find("RUN ARCHIVE", 1, true) then error("面板副标没渲染") end
for _, word in ipairs({ "概览", "路线", "道具", "统计", "伤害", "射速", "种子", "时长", "A/D 栏目", "打开网页版查看独特成就" }) do
	if not log:find(word, 1, true) then error("概览页缺少内容：" .. word) end
end
if log:find("击败 Boss", 1, true) or log:find("颗", 1, true) then
	error("概览页不该再用「多少颗心 / 击败 Boss N 个」这类文字：" .. log:sub(1, 220))
end
if log:find("今日", 1, true) then error("日期不该再写「今日」：" .. log:sub(1, 220)) end
if not log:find("1 / ", 1, true) then error("面板缺少当前对局编号") end

-- A / D 在 路线 / 道具 / 概览 之间切换（统计已单列，靠 Tab）
local function press(k)
	TRIGGERED = {}
	TRIGGERED[k] = true
	DRAW_LOG = {}
	fire("MC_POST_RENDER")
	TRIGGERED = {}
	return table.concat(DRAW_LOG, "|")
end

DRAW_LOG = {}
local routeLog = press(Keyboard.KEY_D)
if not routeLog:find("本局路线", 1, true) or not routeLog:find("击败的 Boss", 1, true) then
	error("按 D 应切到路线页：" .. routeLog:sub(1, 160))
end
DRAW_LOG = {}
local itemLog = press(Keyboard.KEY_D)
for _, word in ipairs({ "主动道具", "被动道具", "饰品", "虚线 = 非最终持有" }) do
	if not itemLog:find(word, 1, true) then error("道具页缺少分区：" .. word) end
end
-- 再按 D 回到概览（不会进入统计）
DRAW_LOG = {}
local backLog = press(Keyboard.KEY_D)
if not backLog:find("伤害", 1, true) then error("按两次 D 后应回到概览页") end

-- Tab 切到独立统计界面
DRAW_LOG = {}
local statsLog = press(Keyboard.KEY_TAB)
for _, word in ipairs({ "全部对局", "总对局", "当前连胜", "角色使用次数", "终局 Boss 击败次数" }) do
	if not statsLog:find(word, 1, true) then error("统计页缺少内容：" .. word) end
end
if statsLog:find("1 / ", 1, true) then error("统计界面是全局的，不该显示当前对局编号") end
-- 统计页内容较长：S 滚动后能找到后面的内容
local scrolled = statsLog
for _ = 1, 24 do
	DRAW_LOG = {}
	scrolled = scrolled .. "|" .. press(Keyboard.KEY_S)
end
for _, word in ipairs({ "最高记录", "最快通关", "四级道具", "移速" }) do
	if not scrolled:find(word, 1, true) then error("统计页滚动后缺少内容：" .. word) end
end
-- W 往回滚
DRAW_LOG = {}
fire("MC_POST_RENDER")
local bottomLog = table.concat(DRAW_LOG, "|")
DRAW_LOG = {}
local upLog = press(Keyboard.KEY_W)
if upLog == bottomLog then error("按 W 应能往回滚") end
-- 统计界面里 ← → 不换局
DRAW_LOG = {}
local statsRight = press(Keyboard.KEY_RIGHT)
if statsRight:find("2 / ", 1, true) then error("统计界面不该响应换局箭头") end
-- 再按 Tab 回到原栏目（概览）
DRAW_LOG = {}
local back2 = press(Keyboard.KEY_TAB)
if not back2:find("伤害", 1, true) then error("再按 Tab 应回到对局栏目") end

-- ← → 换局
DRAW_LOG = {}
local rightLog = press(Keyboard.KEY_RIGHT)
if not rightLog:find("2 / ", 1, true) then
	error("按 → 应切到第 2 条记录：" .. rightLog:sub(1, 120))
end

-- F7 关闭恢复操作
press(Keyboard.KEY_F7)
if PLAYER.ControlsEnabled ~= true then error("关闭面板应恢复玩家操作") end
if HUD_VISIBLE ~= true then error("关闭面板应恢复 HUD") end

-- 打开后切层会自动关闭并恢复操作
press(Keyboard.KEY_F7)
if PLAYER.ControlsEnabled ~= false then error("应能再次打开面板") end
fire("MC_POST_NEW_LEVEL", 2, 1)
if PLAYER.ControlsEnabled ~= true then error("切层后应自动关闭面板并恢复操作") end

-- 面板打开期间不计入本局时长
print("== 面板计时 ==")
TRIGGERED = {}
PAUSED = false
PLAYER.ControlsEnabled = true
fire("MC_POST_GAME_STARTED", false)
frames(800)                       -- 12.8s
TRIGGERED[Keyboard.KEY_F7] = true
fire("MC_POST_RENDER")
TRIGGERED = {}
if PLAYER.ControlsEnabled ~= false then error("应能打开面板") end
for _ = 1, 200 do fakeTime = fakeTime + 16 end   -- 面板里停留 3.2s
TRIGGERED[Keyboard.KEY_F7] = true
fire("MC_POST_RENDER")
TRIGGERED = {}
fire("MC_POST_GAME_END", false)
local pr = newestRow(CAPTURED)
local dur = tonumber(pr[24]) or -1
if dur ~= 12 and dur ~= 13 then
	error("面板停留时间应从时长里扣掉（期望约 12s，实际 " .. tostring(dur) .. "s）")
end
print("局内查看面板 校验通过")

print("== 主动道具不累计次数 ==")
TRIGGERED = {}
PAUSED = false
COLLECTIBLE_OWNED = {}
ACTIVE_SLOTS = {}
CHALLENGE = 0
fire("MC_POST_GAME_STARTED", false)
frames(20)
for _ = 1, 2 do
	fire("MC_PRE_PICKUP_COLLISION", { Variant = 100, SubType = 105 }, PLAYER)
	COLLECTIBLE_OWNED[105] = 1
	frames(20)
end
for _ = 1, 2 do
	fire("MC_PRE_PICKUP_COLLISION", { Variant = 100, SubType = 122 }, PLAYER)
	COLLECTIBLE_OWNED[122] = 1
	frames(20)
end
frames(700)
fire("MC_POST_GAME_END", true)
local ar = newestRow(CAPTURED)
local itemsCol = tostring(ar[20])
if not itemsCol:find("105:.-:1:", 1) then error("主动 105 次数应恒为 1：" .. itemsCol) end
if not itemsCol:find("122:.-:2:", 1) then error("被动 122 拿两次应记 2：" .. itemsCol) end
print("主动道具不累计次数 校验通过")

print("== 不存在的道具 id 不得被记成假道具 ==")
-- 模拟真实游戏 UB：HasCollectible(800..900) 对不存在的 id 返回 true
COLLECTIBLE_OWNED = { [122] = 1 }
ACTIVE_SLOTS = {}; TRINKET_SLOTS = {}
CHALLENGE = 0
fire("MC_POST_GAME_STARTED", false)
frames(20)
frames(700)
fire("MC_POST_GAME_END", true)
local br = newestRow(CAPTURED)
local brItems = tostring(br[20])
for _, bogus in ipairs({ 43, 61, 235, 587, 613, 620, 630, 648, 662, 666, 718 }) do
	if brItems:find("道具" .. bogus, 1, true) or brItems:find(bogus .. ":", 1, true) then
		error("不存在的 id(" .. bogus .. ") 被记成假道具：" .. brItems)
	end
end
local fi = tostring(br[39])
for seg in fi:gmatch("%d+") do
	local n = tonumber(seg)
	if n and VANILLA_HOLES[n] then error("最终持有混入不存在的 id：" .. fi) end
end
if not fi:find("122", 1, true) then error("正常持有 122 应保留：" .. fi) end
print("不存在的道具 id 校验通过")

print("== mod 道具 id 从 733 起连续，超过 1024 也能识别 ==")
COLLECTIBLE_OWNED = { [733] = 1, [1100] = 1 }
ACTIVE_SLOTS = {}; TRINKET_SLOTS = {}
CHALLENGE = 0
fire("MC_POST_GAME_STARTED", false)
frames(20)
frames(700)
fire("MC_POST_GAME_END", true)
local mr = newestRow(CAPTURED)
local mi = tostring(mr[20])
if not mi:find("733:item733", 1, true) then error("mod 道具 733 应被记录：" .. mi) end
if not mi:find("1100:item1100", 1, true) then error("高编号 mod 道具 1100 应被记录：" .. mi) end
local mf = tostring(mr[39])
if not mf:find("733", 1, true) or not mf:find("1100", 1, true) then error("最终持有应含 mod 道具：" .. mf) end
print("mod 道具 id 校验通过")

print("== 雅各和以扫：双人合并 ==")
COLLECTIBLE_OWNED = { [122] = 1 }
TRINKET_SLOTS = { [0] = 13 }
ACTIVE_SLOTS = { [0] = 105 }
HEARTS_RED, SOUL_HALF, IS_DEAD = 4, 0, false
PLAYER._type = 19
PLAYER.Damage = 5.0
local esau = playerObj()
HEARTS_RED, SOUL_HALF, IS_DEAD = 4, 0, false   -- playerObj() 会重置全局血量，重新设回雅各的
esau._type = 20
esau._owned = { [456] = 1 }
esau._trinkets = { [0] = 66 }
esau._actives = { [0] = 485 }
esau._hearts_red, esau._soul_half = 6, 2
esau.Damage = 7.0
PLAYER._twin = esau
esau._twin = PLAYER
CHALLENGE = 0
fire("MC_POST_GAME_STARTED", false)
frames(20)
-- 以扫（副玩家）碰的道具，必须归属到以扫并记进道具列表
fire("MC_PRE_PICKUP_COLLISION", { Variant = 100, SubType = 101 }, esau)
esau._owned[101] = 1
frames(5)
frames(700)
fire("MC_POST_GAME_END", true)
local jr = newestRow(CAPTURED)
local jItems = tostring(jr[20])
if not jItems:find("101:", 1, true) then error("以扫捡的 101 没记上：" .. jItems) end
if not jItems:find("101:[^|]-:E", 1) then error("以扫捡的 101 应标归属 E：" .. jItems) end
if not jItems:find("122:[^|]-:J", 1) then error("雅各的 122 应标归属 J：" .. jItems) end
if not jItems:find("456:[^|]-:E", 1) then error("以扫的 456 应标归属 E：" .. jItems) end
if not jItems:find("105:[^|]-:J", 1) then error("雅各主动 105 应标归属 J：" .. jItems) end
if not jItems:find("485:[^|]-:E", 1) then error("以扫主动 485 应标归属 E：" .. jItems) end
if not tostring(jr[33]):find("13:[^|]-:1:J", 1) or not tostring(jr[33]):find("66:[^|]-:1:E", 1) then
	error("饰品应标归属 13:J / 66:E，实际 " .. tostring(jr[33]))
end
if tostring(jr[37]) ~= "13,66" then error("最终饰品应合并 13,66，实际 " .. tostring(jr[37])) end
if tostring(jr[38]) ~= "105,485" then error("最终主动应合并 105,485，实际 " .. tostring(jr[38])) end
if tostring(jr[39]) ~= "122,101,456" then error("最终被动应合并 122,101,456（按 id 排序），实际 " .. tostring(jr[39])) end
if tostring(jr[28]) ~= "6" then error("血量应两人相加 6 颗，实际 " .. tostring(jr[28])) end
if tostring(jr[26]) ~= "105" then error("active 应取主角色 105，实际 " .. tostring(jr[26])) end
if tostring(jr[41]) ~= "以扫" then error("altName 应为以扫，实际 " .. tostring(jr[41])) end
local jAlt = tostring(jr[42]):match("^([^,]*)")
if jAlt ~= "7.0" then error("以扫伤害应为 7.0，实际 " .. tostring(jAlt)) end
local jsJ = table.concat(FILES["mods/RunArchive/records/records.js"] or {}, "")
if not jsJ:find('"altName":"以扫"', 1, true) then error("records.js 缺 altName") end
PLAYER._twin = nil; esau._twin = nil
PLAYER._type = 7; PLAYER.Damage = 5.0
print("雅各和以扫 校验通过")

print("== 堕化拉撒路：双形态合并 ==")
ACTIVE_SLOTS = { [0] = 711 }
TRINKET_SLOTS = { [0] = 13 }
COLLECTIBLE_OWNED = { [122] = 1 }
HEARTS_RED, SOUL_HALF, IS_DEAD = 6, 0, false
PLAYER._type = 29
PLAYER.Damage = 3.5
CHALLENGE = 0
fire("MC_POST_GAME_STARTED", false)
frames(20)   -- 缓存存活形态：122 / 饰品13 / 主动711 / 3 红心
PLAYER._type = 38
COLLECTIBLE_OWNED = { [456] = 1 }
TRINKET_SLOTS = { [0] = 66 }
ACTIVE_SLOTS = { [0] = 711 }
HEARTS_RED, SOUL_HALF = 0, 4   -- 死亡形态：2 魂心
PLAYER.Damage = 7.0
frames(20)   -- 当前为死亡形态：456 / 饰品66
frames(700)
fire("MC_POST_GAME_END", true)
local lr = newestRow(CAPTURED)
if tostring(lr[39]) ~= "456,122" then error("双形态最终被动应合并 456,122（当前形态在前），实际 " .. tostring(lr[39])) end
local lItems = tostring(lr[20])
if not lItems:find("456:[^|]-:D", 1) then error("死亡形态 456 应标归属 D：" .. lItems) end
if not lItems:find("122:[^|]-:L", 1) then error("存活形态 122 应标归属 L：" .. lItems) end
if not lItems:find("711:[^|]-:D", 1) then error("当前形态主动 711 应标归属 D：" .. lItems) end
if not tostring(lr[33]):find("66:[^|]-:1:D", 1) or not tostring(lr[33]):find("13:[^|]-:1:L", 1) then
	error("饰品应标归属 66:D / 13:L，实际 " .. tostring(lr[33]))
end
if tostring(lr[38]) ~= "711" then error("双形态最终主动应为 711，实际 " .. tostring(lr[38])) end
if tostring(lr[37]) ~= "66,13" then error("双形态最终饰品应合并 66,13，实际 " .. tostring(lr[37])) end
if tostring(lr[28]) ~= "5" then error("双形态血量应相加 5 颗，实际 " .. tostring(lr[28])) end
if tostring(lr[41]) ~= "存活形态" then error("altName 应为存活形态，实际 " .. tostring(lr[41])) end
local lAlt = tostring(lr[42]):match("^([^,]*)")
if lAlt ~= "3.5" then error("存活形态伤害应为 3.5，实际 " .. tostring(lAlt)) end
if tostring(lr[26]) ~= "711" then error("active 应取到次要槽的 711，实际 " .. tostring(lr[26])) end
PLAYER._type = 7; PLAYER.Damage = 5.0
HEARTS_RED, SOUL_HALF = 6, 0
print("堕化拉撒路 校验通过")

print("== 堕化以撒：换道具次数恒为 1 ==")
COLLECTIBLE_OWNED = {}
TRINKET_SLOTS = {}; ACTIVE_SLOTS = {}
HEARTS_RED, SOUL_HALF, IS_DEAD = 6, 0, false
PLAYER._type = 21
CHALLENGE = 0
fire("MC_POST_GAME_STARTED", false)
frames(20)
for i = 1, 4 do
	fire("MC_PRE_PICKUP_COLLISION", { Variant = 100, SubType = 122 }, PLAYER)
	COLLECTIBLE_OWNED[122] = 1
	frames(20)
	COLLECTIBLE_OWNED[122] = 0
	frames(20)
end
COLLECTIBLE_OWNED[122] = 1
frames(700)
fire("MC_POST_GAME_END", true)
local tr = newestRow(CAPTURED)
local tItems = tostring(tr[20])
local tCnt = tonumber(tItems:match("122:[^:]+:(%d+):"))
if tCnt ~= 1 then error("堕化以撒道具次数应恒为 1：" .. tItems) end
PLAYER._type = 7; COLLECTIBLE_OWNED = {}
print("堕化以撒 校验通过")

print("== 店主/堕化店主：硬币心血量 ==")
COLLECTIBLE_OWNED = { [313] = 1 }
TRINKET_SLOTS = {}; ACTIVE_SLOTS = {}
PLAYER._type = 14
HEARTS_RED, SOUL_HALF, IS_DEAD = 4, 0, false   -- 2 颗硬币心（半心单位=4）
CHALLENGE = 0
fire("MC_POST_GAME_STARTED", false)
frames(20)
frames(700)
fire("MC_POST_GAME_END", true)
local kr = newestRow(CAPTURED)
if tostring(kr[28]) ~= "2" then error("店主硬币心应记 2 颗，实际 " .. tostring(kr[28])) end
if not tostring(kr[39]):find("313", 1, true) then error("店主正常持有 313 不应被当幽灵排除") end
-- 硬币心读数为 0 时也不能把店主误判成幽灵形态（否则 313 会被当临时圣盾丢掉）
PLAYER._type = 33
HEARTS_RED, SOUL_HALF, IS_DEAD = 0, 0, false
fire("MC_POST_GAME_STARTED", false)
frames(20)
frames(700)
fire("MC_POST_GAME_END", true)
local kr2 = newestRow(CAPTURED)
if not tostring(kr2[39]):find("313", 1, true) then error("堕化店主 0 心读数不应触发幽灵形态：" .. tostring(kr2[39])) end
PLAYER._type = 7; HEARTS_RED, SOUL_HALF = 6, 0; COLLECTIBLE_OWNED = {}
print("店主硬币心 校验通过")

print("== 旧记录里的假道具读档清理 ==")
local tagLine = tostring(MODDATA_STORE):match("^(RA2\t[^\n]*\n)")
if not tagLine then error("读不到 ModData 目录标记") end
local cols = {
	"2026-12-01 10:00:00", "12345", "7", "以撒", "普通", "11", "胜利", "1",
	"5.0", "10.0", "260.0", "1.0", "1.0", "0.0", "6", "0", "3", "1", "0",
	"122:硫磺火:1:2:1|850:道具850:1:0:0|901:道具901:1:0:0",
	"妈妈|撒旦", "20261201", "1", "600", "7", "0", "0", "3",
	"地下室1>地下室2", "", "", "", "", "0", "0", "0", "13", "850", "122,850,901", "ABC123",
}
if #cols ~= 40 then error("测试行字段数应为 40，实际 " .. #cols) end
local cols2 = {
	"2026-12-22 10:00:00", "999", "19", "雅各&以扫", "普通", "3", "胜利", "1",
	"5.0", "2.7", "6.5", "1.00", "1.00", "0.0", "6", "0", "3", "1", "0",
	"122:弯勺:1:3:1:J|456:内眼:1:3:1:E",
	"妈妈", "20261222", "2", "100", "19", "105", "0", "6",
	"地下室1", "", "", "", "13:商店积分:1:J|66:懒懒虫:1:E", "0", "0", "0",
	"13,66", "105,485", "122,456", "TEST SEED", "以扫",
	"7.0,2.5,6.5,1.00,1.00,0.0,6,0,0,0,0",
}
if #cols2 ~= 42 then error("第二行字段数应为 42，实际 " .. #cols2) end
FILES = {}
MODDATA_STORE = tagLine .. "RA1\t1\t1\n" .. table.concat(cols, "\t") .. "\n" .. table.concat(cols2, "\t") .. "\n"
dofile(MOD_PATH)
local tsv = table.concat(FILES["mods/RunArchive/records/runs.tsv"] or {}, "")
if not tsv:find("硫磺火", 1, true) then error("旧记录正常道具应保留：" .. tsv) end
if tsv:find("850", 1, true) or tsv:find("901", 1, true) or tsv:find("道具8", 1, true) then
	error("旧记录假道具应被清理：" .. tsv)
end
if not tsv:find("122:弯勺:1:3:1:J", 1, true) or not tsv:find("456:内眼:1:3:1:E", 1, true) then
	error("读档后道具归属标记应保留：" .. tsv)
end
if not tsv:find("13:商店积分:1:J", 1, true) or not tsv:find("66:懒懒虫:1:E", 1, true) then
	error("读档后饰品归属标记应保留：" .. tsv)
end
if not tsv:find("以扫", 1, true) or not tsv:find("7.0,2.5,6.5,1.00,1.00,0.0,6,0,0,0,0", 1, true) then
	error("读档后 altName/altStats 应保留：" .. tsv)
end
print("旧记录假道具清理 校验通过")

-- 前面多次 dofile 过 main.lua，旧实例的回调还挂在 callbacks 上；先清空回调表再重载一个干净实例
for k in pairs(callbacks) do callbacks[k] = nil end
dofile(MOD_PATH)

print("== 重掷记录：D4 ==")
COLLECTIBLE_OWNED = {}
PLAYER._owned = nil; PLAYER._trinkets = nil; PLAYER._actives = nil; PLAYER._twin = nil
TRINKET_SLOTS = {}; ACTIVE_SLOTS = {}
HEARTS_RED, SOUL_HALF, IS_DEAD = 6, 0, false
PLAYER._type = 7; CHALLENGE = 0
fire("MC_POST_GAME_STARTED", false)
frames(20)
-- 先捡两个道具（碰撞入 items）
fire("MC_PRE_PICKUP_COLLISION", { Variant = 100, SubType = 1 }, PLAYER)
COLLECTIBLE_OWNED[1] = 1
frames(20)
fire("MC_PRE_PICKUP_COLLISION", { Variant = 100, SubType = 2 }, PLAYER)
COLLECTIBLE_OWNED[2] = 1
frames(20)
-- 使用 D4 → 两个被动被整批换成 3、4
fire("MC_USE_ITEM", 284, nil, PLAYER, 0, {}, true)
COLLECTIBLE_OWNED = { [3] = 1, [4] = 1 }
frames(20)
frames(700)
fire("MC_POST_GAME_END", true)
local function colIds(col)
	local set = {}
	for chunk in tostring(col):gmatch("[^|]+") do
		local cid = tonumber(chunk:match("^(%-?%d+):"))
		if cid then set[cid] = true end
	end
	return set
end
local rr = newestRow(CAPTURED)
local rids = colIds(rr[20])
if rids[1] or rids[2] then error("重掷前的旧道具应被折叠出 items：" .. tostring(rr[20])) end
if not rids[3] or not rids[4] then error("重掷后最终持有的 3、4 应补进 items：" .. tostring(rr[20])) end
local rlog = tostring(rr[43] or "")
if rlog == "" then error("D4 重掷应写入第 43 列") end
local rlogIds = colIds(rlog)
if not rlogIds[3] or not rlogIds[4] then error("重掷记录应含重掷后的 3、4：" .. rlog) end
if rlogIds[1] or rlogIds[2] then error("重掷记录不应含旧的 1、2：" .. rlog) end
if rlog:find("&", 1, true) then error("本局应只记 1 次重掷：" .. rlog) end
print("D4 重掷 校验通过")

print("== 重掷记录：堕化伊甸 ==")
COLLECTIBLE_OWNED = {}
PLAYER._owned = nil; PLAYER._trinkets = nil; PLAYER._actives = nil; PLAYER._twin = nil
TRINKET_SLOTS = {}; ACTIVE_SLOTS = {}
HEARTS_RED, SOUL_HALF, IS_DEAD = 6, 0, false
PLAYER._type = 30; CHALLENGE = 0
COLLECTIBLE_OWNED = { [5] = 1, [6] = 1 }
fire("MC_POST_GAME_STARTED", false)
frames(20)
COLLECTIBLE_OWNED = { [7] = 1, [8] = 1 }   -- 受伤重掷：整批被换
frames(20)
COLLECTIBLE_OWNED = { [9] = 1, [10] = 1 }  -- 再重掷一次 → 应记两条
frames(20)
frames(700)
fire("MC_POST_GAME_END", true)
local er = newestRow(CAPTURED)
local elog = tostring(er[43] or "")
if elog == "" then error("堕化伊甸重掷应写入第 43 列") end
local segCount = 0
for _ in elog:gmatch("[^&]+") do segCount = segCount + 1 end
if segCount ~= 2 then error("堕化伊甸应记 2 次重掷，实际 " .. segCount .. "：" .. elog) end
local elogIds = colIds((tostring(elog):gsub("&", "|")))
if not elogIds[9] or not elogIds[10] then error("第 2 次重掷结果应为 9、10：" .. elog) end
if elogIds[5] or elogIds[6] then error("重掷记录不应含更早的 5、6：" .. elog) end
PLAYER._type = 7
COLLECTIBLE_OWNED = {}
print("堕化伊甸重掷 校验通过")

print("== 面板重掷提示 ==")
PLAYER.ControlsEnabled = true
IS_DEAD = false; ENTITIES = {}; TRIGGERED = {}; DRAW_LOG = {}
TRIGGERED[Keyboard.KEY_F7] = true
fire("MC_POST_RENDER")
TRIGGERED = {}
if PLAYER.ControlsEnabled ~= false then error("应能打开面板") end
-- 面板默认选中最新一局（新记录插在数组最前）＝ 堕化伊甸（2 次重掷）
press(Keyboard.KEY_D)      -- 概览 → 路线
local itemsLog = press(Keyboard.KEY_D)   -- 路线 → 道具
local allItems = itemsLog
for _ = 1, 12 do allItems = allItems .. "|" .. press(Keyboard.KEY_S) end
if not allItems:find("本局重掷 2 次", 1, true) then
	error("道具页应显示重掷次数：" .. allItems:sub(1, 200))
end
if not allItems:find("鉴于空间有限", 1, true) then
	error("道具页应显示重掷提示：" .. allItems:sub(1, 200))
end
if not allItems:find("export.bat", 1, true) then
	error("重掷提示应包含 export.bat 路径")
end
-- 往后翻两局（旧记录，没有重掷）：不应出现重掷提示
press(Keyboard.KEY_RIGHT)
press(Keyboard.KEY_RIGHT)
local oldLog = ""
DRAW_LOG = {}
for _ = 1, 12 do oldLog = oldLog .. "|" .. press(Keyboard.KEY_S) end
if oldLog:find("本局重掷", 1, true) or oldLog:find("export.bat", 1, true) then
	error("没有重掷的对局不该显示重掷提示：" .. oldLog:sub(1, 200))
end
press(Keyboard.KEY_F7)
print("面板重掷提示 校验通过")

print("== 重掷记录读档回环 ==")
local savedBlob = MODDATA_STORE
FILES = {}
MODDATA_STORE = savedBlob
dofile(MOD_PATH)
local reTsv = table.concat(FILES["mods/RunArchive/records/runs.tsv"] or {}, "")
if not reTsv:find("9:", 1, true) or not reTsv:find("10:", 1, true) then
	error("读档后重掷记录应保留：" .. reTsv)
end
local ampCount = 0
for _ in reTsv:gmatch("&") do ampCount = ampCount + 1 end
if ampCount < 2 then error("读档回写后应保留重掷分隔符 &（实际 " .. ampCount .. "）") end
print("重掷记录读档回环 校验通过")

-- 上一个回环测试又 dofile 了一次 main.lua：先清空旧实例回调再重载，避免两套面板实例互相踩
for k in pairs(callbacks) do callbacks[k] = nil end
dofile(MOD_PATH)

print("== 面板：长按连续滚动 ==")
HELD = {}
PLAYER.ControlsEnabled = true
IS_DEAD = false; ENTITIES = {}; TRIGGERED = {}; DRAW_LOG = {}
TRIGGERED[Keyboard.KEY_F7] = true
fire("MC_POST_RENDER")
TRIGGERED = {}
press(Keyboard.KEY_TAB)      -- 统计页：内容较长可滚动
local startLog = ""
DRAW_LOG = {}
fire("MC_POST_RENDER")
startLog = table.concat(DRAW_LOG, "|")
-- 触发第一下（立即滚 1 行），之后一直按住（不再有 triggered）
TRIGGERED[Keyboard.KEY_S] = true
HELD[Keyboard.KEY_S] = true
DRAW_LOG = {}
fire("MC_POST_RENDER")
TRIGGERED = {}
local afterFirst = table.concat(DRAW_LOG, "|")
if afterFirst == startLog then error("按下 S 应立即滚动一行") end
local heldLog = ""
for _ = 1, 90 do
	DRAW_LOG = {}
	fire("MC_POST_RENDER")
	heldLog = table.concat(DRAW_LOG, "|")
end
if heldLog == afterFirst then error("按住 S 应连续滚动（不只一行）") end
for _, word in ipairs({ "最高记录", "最快通关", "四级道具" }) do
	if not heldLog:find(word, 1, true) then error("按住 S 滚到底应能看到：" .. word) end
end
-- 松开后不再滚动
HELD[Keyboard.KEY_S] = false
DRAW_LOG = {}
fire("MC_POST_RENDER")
local releasedLog = table.concat(DRAW_LOG, "|")
DRAW_LOG = {}
fire("MC_POST_RENDER")
if table.concat(DRAW_LOG, "|") ~= releasedLog then error("松开 S 后不该继续滚动") end
-- 按住 W 往回滚
TRIGGERED[Keyboard.KEY_W] = true
HELD[Keyboard.KEY_W] = true
DRAW_LOG = {}
fire("MC_POST_RENDER")
TRIGGERED = {}
for _ = 1, 90 do
	DRAW_LOG = {}
	fire("MC_POST_RENDER")
end
local backTop = table.concat(DRAW_LOG, "|")
if backTop == heldLog then error("按住 W 应能往回滚回顶部") end
HELD[Keyboard.KEY_W] = false
press(Keyboard.KEY_F7)   -- 关闭面板
print("长按连续滚动 校验通过")

print("== 面板：锁操作 + 免伤 ==")
HELD = {}
PLAYER.ControlsEnabled = true; PLAYER.ControlsCooldown = 0
IS_DEAD = false; ENTITIES = {}; TRIGGERED = {}; DRAW_LOG = {}
TRIGGERED[Keyboard.KEY_F7] = true
fire("MC_POST_RENDER")
TRIGGERED = {}
if PLAYER.ControlsEnabled ~= false then error("打开面板应禁用操作") end
-- 模拟被引擎/其他 mod 改回可操作：下一帧 POST_UPDATE 应重新压回
PLAYER.ControlsEnabled = true
fire("MC_POST_UPDATE")
if PLAYER.ControlsEnabled ~= false then error("POST_UPDATE 应每帧重新锁住操作") end
if (tonumber(PLAYER.ControlsCooldown) or 0) <= 0 then
	error("应同时设置 ControlsCooldown 兜底")
end
-- 面板打开时玩家受伤回调应返回 false（免伤）
local function playerDmgBlocked()
	for _, fn in ipairs(callbacks["MC_ENTITY_TAKE_DMG"] or {}) do
		local ok, r = pcall(fn, MOD, PLAYER, 1, 0, nil, 0)
		if ok and r == false then return true end
	end
	return false
end
if not playerDmgBlocked() then error("面板打开时应挡掉玩家受到的伤害") end
-- 关闭：恢复操作、恢复 cooldown、不再免伤
press(Keyboard.KEY_F7)
if PLAYER.ControlsEnabled ~= true then error("关闭面板应恢复操作") end
if (tonumber(PLAYER.ControlsCooldown) or 0) ~= 0 then error("关闭面板应恢复 ControlsCooldown") end
if playerDmgBlocked() then error("关闭面板后不该再免伤") end
print("面板锁操作+免伤 校验通过")

print("== Boss 房只记本体 Boss ==")
COLLECTIBLE_OWNED = {}
PLAYER._owned = nil; PLAYER._trinkets = nil; PLAYER._actives = nil; PLAYER._twin = nil
TRINKET_SLOTS = {}; ACTIVE_SLOTS = {}
HEARTS_RED, SOUL_HALF, IS_DEAD = 6, 0, false
PLAYER._type = 7; CHALLENGE = 0
ROOM.kind, ROOM.backdrop, ROOM.clear = 1, 1, false
ROOM.bossId, ROOM.bossId2 = 0, 0
ENTITIES = {}
fire("MC_POST_GAME_STARTED", false)
frames(20)
ROOM.kind, ROOM.clear = 5, false
ROOM.bossId = 55
ENTITIES = {
	{ IsBoss = function() return true end, GetBossID = function() return 55 end, Type = 10, Variant = 0 },
	{ IsBoss = function() return true end, GetBossID = function() return 11 end, Type = 20, Variant = 0 },
	{ IsBoss = function() return true end, GetBossID = function() return 12 end, Type = 20, Variant = 0 },
	{ IsBoss = function() return true end, GetBossID = function() return 38 end, Type = 20, Variant = 0 },
}
frames(30)
ROOM.clear = true
ENTITIES = {}
frames(5)
ROOM.kind = 1; ROOM.bossId = 0
frames(700)
fire("MC_POST_GAME_END", true)
local function bossNamesOf(row)
	local out = {}
	for chunk in tostring(row[21] or ""):gmatch("[^|]+") do
		out[#out + 1] = chunk:match("^([^@]*)") or chunk
	end
	return out
end
local bn = bossNamesOf(newestRow(CAPTURED))
if #bn ~= 1 or bn[1] ~= "超级撒但" then
	error("超级撒但房只应记本体，实际：" .. table.concat(bn, " / "))
end
-- 双 Boss 房：两个都是本体，两个都要留
fire("MC_POST_GAME_STARTED", false)
frames(20)
ROOM.kind, ROOM.clear = 5, false
ROOM.bossId, ROOM.bossId2 = 1, 2
ENTITIES = {
	{ IsBoss = function() return true end, GetBossID = function() return 1 end, Type = 16, Variant = 0 },
	{ IsBoss = function() return true end, GetBossID = function() return 2 end, Type = 16, Variant = 0 },
}
frames(30)
ROOM.clear = true
ENTITIES = {}
frames(5)
ROOM.kind = 1; ROOM.bossId, ROOM.bossId2 = 0, 0
frames(700)
fire("MC_POST_GAME_END", true)
local bn2 = bossNamesOf(newestRow(CAPTURED))
if #bn2 ~= 1 or bn2[1] ~= "萌死戳+拉里子虫" then
	error("双 Boss 房应保留两个本体（合并名 A+B），实际：" .. table.concat(bn2, " / "))
end
print("Boss 房本体优先 校验通过")

print("== 旧记录合并 Boss 名清理 ==")
local function mkBossRow(bossCol)
	local cols = {}
	for i = 1, 42 do cols[i] = "" end
	cols[1] = "2026-12-23 10:00:00"; cols[2] = "1"; cols[3] = "20"; cols[4] = "测试"
	cols[5] = "普通"; cols[6] = "5"; cols[7] = "胜利"; cols[8] = "1"
	cols[21] = bossCol
	return table.concat(cols, "\t")
end
local tagLine = tostring(MODDATA_STORE):match("^(RA2\t[^\n]*\n)")
if not tagLine then error("拿不到 ModData 目录标记") end
FILES = {}
MODDATA_STORE = tagLine .. "RA1\t1\t1\n" .. mkBossRow("精神错乱+饥荒骑士+死亡骑士@00:10@10@10") .. "\n"
for k in pairs(callbacks) do callbacks[k] = nil end
dofile(MOD_PATH)
local tsvB = table.concat(FILES["mods/RunArchive/records/runs.tsv"] or {}, "")
if not tsvB:find("精神错乱@00:10@10@10", 1, true) then
	error("旧记录合并 Boss 名应只留本体：" .. tsvB)
end
if tsvB:find("饥荒骑士", 1, true) or tsvB:find("死亡骑士", 1, true) then
	error("旧记录里的小 Boss 应被清掉：" .. tsvB)
end
print("旧记录合并 Boss 名清理 校验通过")

print("== 回溯：空 Boss 房不再记 0 秒幽灵 Boss ==")
for k in pairs(callbacks) do callbacks[k] = nil end
dofile(MOD_PATH)
COLLECTIBLE_OWNED = {}
PLAYER._owned = nil; PLAYER._trinkets = nil; PLAYER._actives = nil; PLAYER._twin = nil
TRINKET_SLOTS = {}; ACTIVE_SLOTS = {}
HEARTS_RED, SOUL_HALF, IS_DEAD = 6, 0, false
PLAYER._type = 7; CHALLENGE = 0
ROOM.kind, ROOM.backdrop, ROOM.clear = 1, 1, true
ROOM.bossId, ROOM.bossId2 = 0, 0
ROOM_INDEX = 10
ENTITIES = {}
fire("MC_POST_GAME_STARTED", false)
frames(20)
-- 回溯路线里路过一个已经打过的空 Boss 房：刚进房 IsClear 暂时 false、场上没有 Boss 实体，随后 clear
ROOM.kind, ROOM.clear = 5, false
ROOM.bossId = 45
ROOM_INDEX = 11
ENTITIES = {}
frames(2)
ROOM.clear = true
frames(30)
ROOM.kind = 1; ROOM.bossId = 0
ROOM_INDEX = 12
frames(700)
fire("MC_POST_GAME_END", true)
local er = newestRow(CAPTURED)
if tostring(er[21] or "") ~= "" then
	error("空 Boss 房不应产生 0 秒幽灵 Boss：[" .. tostring(er[21]) .. "]")
end
print("空 Boss 房不记幽灵 校验通过")

print("== 回溯：教条不记，只记祸兽（通关瞬间补记）==")
fire("MC_POST_GAME_STARTED", false)
frames(20)
-- 教条房：普通房间类型 + 教条实体（950）→ 不记录
ROOM.kind, ROOM.clear = 1, false
ROOM.bossId, ROOM.bossId2 = 99, 0
ROOM_INDEX = 20
ENTITIES = {
	{ IsBoss = function() return true end, GetBossID = function() return 99 end, Type = 950, Variant = 0 },
}
frames(60)
ROOM.clear = true
ENTITIES = {}
frames(30)
-- 祸兽房：祸兽本体（951.0） + 背景/超级四骑士变体（不该被记）；房间一直不 clear，打死直接通关
ROOM.kind, ROOM.clear = 1, false
ROOM.bossId = 0
ROOM_INDEX = 21
ENTITIES = {
	{ IsBoss = function() return true end, GetBossID = function() return 100 end, Type = 951, Variant = 0 },
	{ IsBoss = function() return true end, GetBossID = function() return 0 end, Type = 951, Variant = 100 },
	{ IsBoss = function() return true end, GetBossID = function() return 0 end, Type = 951, Variant = 10 },
}
frames(800)
fire("MC_POST_GAME_END", false)   -- 通关（IsGameOver=false → 胜利）
local hr = newestRow(CAPTURED)
local hb = tostring(hr[21] or "")
if hb:find("教条", 1, true) then error("教条不该记录：" .. hb) end
if not hb:find("祸兽@", 1, true) then error("祸兽应被补记进 Boss 列表：" .. hb) end
if hb:find("+", 1, true) then error("祸兽房只应记本体，不能拼小 Boss：" .. hb) end
if not hb:find("@951@%d+@100$", 1) then error("祸兽应带实体类型 951 与 bossID 100：" .. hb) end
print("教条跳过/祸兽记录 校验通过")

print("== 金色饰品：去掉 0x8000 标记 ==")
COLLECTIBLE_OWNED = {}
PLAYER._owned = nil; PLAYER._trinkets = nil; PLAYER._actives = nil; PLAYER._twin = nil
TRINKET_SLOTS = {}; ACTIVE_SLOTS = {}
HEARTS_RED, SOUL_HALF, IS_DEAD = 6, 0, false
PLAYER._type = 7; CHALLENGE = 0
ROOM.kind, ROOM.backdrop, ROOM.clear = 1, 1, true
ROOM.bossId, ROOM.bossId2 = 0, 0
ROOM_INDEX = 30
ENTITIES = {}
fire("MC_POST_GAME_STARTED", false)
frames(20)
-- 金色「参孙的发髻」：58 + 0x8000 = 32826
fire("MC_PRE_PICKUP_COLLISION", { Variant = 350, SubType = 32826 }, PLAYER)
TRINKET_SLOTS = { [0] = 32826 }
frames(20)
frames(700)
fire("MC_POST_GAME_END", true)
local gr = newestRow(CAPTURED)
local gt = tostring(gr[33] or "")
if not gt:find("^58:", 1) then error("金色饰品应按基础 id 58 记录：" .. gt) end
if gt:find("32826", 1, true) then error("饰品列不应再出现 32826：" .. gt) end
if gt:find("#", 1, true) then error("饰品名不应残留本地化键：" .. gt) end
if not gt:find("参孙", 1, true) then error("应为中文名 参孙的发髻：" .. gt) end
if not gt:find("金色", 1, true) then error("金色饰品名字应标（金色）：" .. gt) end
if tostring(gr[37]) ~= "58" then error("最终持有饰品应为基础 id 58：" .. tostring(gr[37])) end
print("金色饰品 校验通过")

print("== 金色饰品（未走碰撞拾取，仅结算快照持有）==")
TRINKET_SLOTS = {}; ACTIVE_SLOTS = {}
ROOM_INDEX = 31
fire("MC_POST_GAME_STARTED", false)
frames(20)
TRINKET_SLOTS = { [0] = 32826 }
frames(20)
frames(700)
fire("MC_POST_GAME_END", true)
local gr2 = newestRow(CAPTURED)
local gt2 = tostring(gr2[33] or "")
if not gt2:find("58:参孙的发髻（金色）:1", 1, true) then
	error("快照路径也应记基础 id 58 +（金色）：" .. gt2)
end
if tostring(gr2[37]) ~= "58" then error("快照路径最终持有应为 58：" .. tostring(gr2[37])) end
print("金色饰品快照路径 校验通过")

print("== 旧记录金色饰品 / 幽灵 Boss 读档清理 ==")
local function mkRowWith(trinketCol, finalTrinketCol, bossCol)
	local cols = {}
	for i = 1, 43 do cols[i] = "" end
	local base = { "2026-12-24 17:14:13", "1", "0", "以撒", "普通", "13", "胜利", "1",
		"5.0", "2.7", "6.5", "1.00", "1.00", "0.0", "6", "0", "3", "1", "0" }
	for i = 1, #base do cols[i] = base[i] end
	cols[21] = bossCol
	cols[33] = trinketCol
	cols[37] = finalTrinketCol
	return table.concat(cols, "\t")
end
local tagLine3 = tostring(MODDATA_STORE):match("^(RA2\t[^\n]*\n)")
if not tagLine3 then error("拿不到 ModData 目录标记") end
FILES = {}
MODDATA_STORE = tagLine3 .. "RA1\t1\t1\n" .. mkRowWith(
	"32826:#SAMSONS_LOCK_NAME:1",
	"32826",
	"无头骑士@00:00@82@0|肉山幼崽头目@00:00@237@0|妈妈@00:00@45@0|祸兽@00:35@951@35@100"
) .. "\n"
for k in pairs(callbacks) do callbacks[k] = nil end
dofile(MOD_PATH)
local tsvG = table.concat(FILES["mods/RunArchive/records/runs.tsv"] or {}, "")
if tsvG:find("32826", 1, true) then error("读档后金色饰品应还原为基础 id：" .. tsvG) end
if not tsvG:find("58:参孙的发髻（金色）:1", 1, true) then
	error("读档后饰品名应纠正为中文 +（金色）：" .. tsvG)
end
if not tsvG:find("\t58\t", 1, true) then error("读档后最终持有饰品应为 58：" .. tsvG) end
if not tsvG:find("无头骑士@00:00@82@0", 1, true) or not tsvG:find("妈妈@00:00@45@0", 1, true) then
	error("0 秒 Boss（debug 秒杀）是真实记录，读档时应保留：" .. tsvG)
end
if not tsvG:find("祸兽@00:35@951@35@100", 1, true) then
	error("旧记录里的祸兽应保留：" .. tsvG)
end
print("旧记录读档清理 校验通过")

print("== 无 bossID 的小 Boss：七大罪有中文名，暗黑以扫/假人不记 ==")
for k in pairs(callbacks) do callbacks[k] = nil end
dofile(MOD_PATH)
COLLECTIBLE_OWNED = {}
PLAYER._owned = nil; PLAYER._trinkets = nil; PLAYER._actives = nil; PLAYER._twin = nil
TRINKET_SLOTS = {}; ACTIVE_SLOTS = {}
HEARTS_RED, SOUL_HALF, IS_DEAD = 6, 0, false
PLAYER._type = 7; CHALLENGE = 0
ROOM.kind, ROOM.backdrop, ROOM.clear = 1, 1, true
ROOM.bossId, ROOM.bossId2 = 0, 0
ROOM_INDEX = 40
ENTITIES = {}
fire("MC_POST_GAME_STARTED", false)
frames(20)
-- 贪婪（实体 50，boss="1" 但 bossID 0）：应记成 贪婪 而不是 Boss0
ROOM.kind, ROOM.clear = 1, false
ROOM_INDEX = 41
ENTITIES = {
	{ IsBoss = function() return true end, GetBossID = function() return 0 end, Type = 50, Variant = 0 },
}
frames(30)
ROOM.clear = true
ENTITIES = {}
frames(20)
-- 超级贪婪（50.1）
ROOM.kind, ROOM.clear = 1, false
ROOM_INDEX = 42
ENTITIES = {
	{ IsBoss = function() return true end, GetBossID = function() return 0 end, Type = 50, Variant = 1 },
}
frames(30)
ROOM.clear = true
ENTITIES = {}
frames(20)
-- 暗黑以扫（866）/ 调试假人（964）：boss="1" 无 bossID 但不是 Boss，不该记
ROOM.kind, ROOM.clear = 1, false
ROOM_INDEX = 43
ENTITIES = {
	{ IsBoss = function() return true end, GetBossID = function() return 0 end, Type = 866, Variant = 0 },
	{ IsBoss = function() return true end, GetBossID = function() return 0 end, Type = 964, Variant = 0 },
}
frames(30)
ROOM.clear = true
ENTITIES = {}
ROOM_INDEX = 44
frames(700)
fire("MC_POST_GAME_END", true)
local sr = newestRow(CAPTURED)
local sb = tostring(sr[21] or "")
if sb:find("Boss0", 1, true) then error("不应再出现 Boss0：" .. sb) end
if not sb:find("贪婪@", 1, true) then error("应记录 贪婪：" .. sb) end
if not sb:find("超级贪婪@", 1, true) then error("应记录 超级贪婪：" .. sb) end
if sb:find("暗黑以扫", 1, true) then error("暗黑以扫不该被记成 Boss：" .. sb) end
if sb:find("Dummy", 1, true) then error("调试假人不该被记成 Boss：" .. sb) end
-- 贪婪没有 bossID → 第 5 段 bid 为 0，查看器退回 boss_50
if not sb:find("贪婪@%d%d:%d%d@50@%d+", 1) then error("贪婪记录应带实体类型 50：" .. sb) end
print("小 Boss 命名与过滤 校验通过")

print("== 旧记录 Boss0 读档改名 ==")
FILES = {}
MODDATA_STORE = tagLine3 .. "RA1\t1\t1\n" .. mkRowWith("", "", "Boss0@00:02@50@2") .. "\n"
for k in pairs(callbacks) do callbacks[k] = nil end
dofile(MOD_PATH)
local tsvN = table.concat(FILES["mods/RunArchive/records/runs.tsv"] or {}, "")
if not tsvN:find("贪婪@00:02@50@2", 1, true) then error("旧记录的 Boss0 应改名为 贪婪：" .. tsvN) end
if tsvN:find("Boss0", 1, true) then error("不应残留 Boss0：" .. tsvN) end
print("旧记录 Boss0 改名 校验通过")
