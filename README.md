# 对局档案 / RunArchive

《以撒的结合：忏悔+》的本地对局记录 mod。还在因为看不到自己的爽局记录而惋惜吗？还在因为没有动力游玩而遗憾离开吗？这个mod可以解决这个问题！加载后自动记录你的对局情况，生成报告，而且，最最最重要的是！我们拥有近百个（后续还会添加）各具特色的单局成就，既能记录你的辉煌时刻，也能激励你进行游玩！（而且这些成就都很有趣，待你们自己去发掘！）

**不需要任何前置 mod**（Mod Config Menu 是可选的）。

对应 Steam 创意工坊也已发布：[对局档案](https://steamcommunity.com/sharedfiles/filedetails/?id=3857195431)（工坊 ID：`3857195431`）

## 功能

每局结束（胜利 / 死亡 / 中途退出）记一条：

| 项 | 说明 |
|---|---|
| 角色 / 模式 / 层数 | 
| 最终面板 | 属性、硬币、炸弹、钥匙 |
| 拾取的道具 | 含重复数量、品质|
| 走过的 Boss | 中文名 + 该场耗时（超级撒但 / 精神错乱 / 祸兽 房只记本体，不记召唤的小 Boss；双 Boss 房记 `A+B`；回溯线的祸兽会在通关瞬间补记，教条不记；Boss Rush 不记；七大罪 / 乌列 / 加百列等无 bossID 的小 Boss 也有中文名与图标；空 Boss 房路过不会误记，但开了 debug/秒杀 0 秒打死的 Boss 照常记录） |
| 路线 | 楼层序列，如 `地下室1 › 地下室2 › 洞穴1` |
| 死亡原因 | 
| 结果 / 连胜 | 胜利 / 失败 / 中断；只有胜利加连胜，失败和中断都清零 |

## 局内查看面板（按 F7，不需要浏览器/前置）

游戏内按 **F7** 打开深蓝灰面板，查看**已结算**的对局记录；只读取结算后的历史数据，不统计进行中的实时状态。
面板打开期间锁死操作（每帧强制 `ControlsEnabled=false` + `ControlsCooldown` 兜底）、**玩家不会受伤**（原版没有暂停游戏接口，用「锁操作 + 免伤」等效暂停）、隐藏原版 HUD；关闭/切层/退出自动恢复；**面板停留的时间会从本局时长里扣掉**，不会让记录涨时间。
`W/S`（或方向键）按一下滚一行，**按住约 0.3 秒后连续滚动**

- **概览**：角色头像、角色/模式/结果、日期（`12月22日第3局`）、时长、层数、连胜、种子；
  六项属性条（伤害/射速/射程/弹速/移速/幸运，配游戏原版图标）；硬币/炸弹/钥匙（原版图标 + 数量）；死因
- **路线**：楼层路线放在圆角卡片里（楼层之间用居中箭头图标连接，过长自动换行）、击败的 Boss 与耗时（过长可滚动）
- **道具**：分「主动道具 / 被动道具 / 饰品」三栏，每个道具一张圆角小卡片、每行 3 个对齐排列（过长可滚动）；
  边框颜色 = 品质（1 级绿 / 2 级蓝 / 3 级紫 / 4 级金），**虚线边框 = 非最终持有**（实线即最终持有）
- **统计**（Tab 独立界面）：总对局/胜利/失败/中断/当前连胜数字卡片、角色使用次数卡片、终局 Boss 击败次数卡片、最高记录（六项属性、三四级道具、最快通关）
- 面板全部卡片为圆角描边；中文用自带的 Fusion Pixel 字体，**所有文字/图标只用整数倍缩放（1.0，统计大数字 2.0）**，不做小数缩放，不依赖 EID / MCM / io 权限；图标与角色头像取自游戏原版 UI 素材（打包在 `resources/gfx/ui/panel_icons.*`）；历史来自与查看器同一份 `state.runs`
- **特殊角色适配**：
  - 雅各&以扫：道具/饰品/主动/最终持有/血量合并两人（谁碰的都记，`GetOtherTwin` 读另一人）；概览属性显示 `主/次`（白=雅各、灰蓝=以扫），第二份属性单独保存并在查看器显示；道具/主动/饰品按角色分栏（面板与查看器均为彩色小标题「雅各（n）」「以扫（n）」，不再逐张卡片标归属）
  - 堕化拉撒路：未带长子名分时另一形态不在场，按形态分别缓存每次在场时的道具/饰品/主动/血量/属性，结算合并两形态；属性同样记录当前形态 + 另一形态（灰字，`存活形态`/`死亡形态`）；道具/主动/饰品按形态分栏（「存活形态（n）」「死亡形态（n）」）
  - 堕化以撒：8 格道具栏反复换道具，同一道具次数恒为 1（不显示 `×N`，旧记录读档时也纠正）
  - 店主 / 堕化店主：硬币心按红心容器读取（`GetHearts`），血量与生命统计正确；不会因为 0 血量读数被误判成幽灵形态；查看器用硬币心图标显示
- **属性类成就与双角色**：雅各&以扫 / 堕化拉撒路 的六项属性有两份（主角色 + 灰字副角色），属性阈值成就两份分别判定（任一方达标即可，如以扫攻击力 ≥ 10 也能拿「力大砖飞」）；组合条件（六边形战士）要求同一份全部达标；最高记录取两份里的较高值。道具/套装/血量/道具池类成就按双人合并数据判定
- **重掷类（D4 / D100 / D Infinity / 骰子房 / Missing No / 堕化伊甸受伤）**：被重掷换掉的旧道具从「拿过的道具」里折叠掉，
  单独记下每次重掷后的持有结果（TSV 第 43 列）；网页查看器的道具区有「本局重掷 N 次」折叠块，展开按【第 X 次道具重掷】列出每次的结果；
  局内面板只在道具页底部提示「鉴于空间有限……请打开 /mod/RunArchive/records/export.bat 查看详情」
- **金色饰品**：引擎里金色饰品 id 带 `0x8000` 标记（如 32826 = 58 的「参孙的发髻」），记录统一还原成基础 id 并显示「（金色）」后缀，图标/名字/最终持有不再对不上；旧记录读档时自动纠正
- **Boss 图标**：网页查看器改用官方 Boss 肖像生成的完整图标（`records/icons/bossid_<bossID>.png`，每个 Boss 一张，含祸兽、开膛姐妹等）；旧记录按实体类型的 `boss_<type>.png` 也同步重建
- **不同分辨率适配**：面板按 `Isaac.GetScreenWidth()/GetScreenHeight()` 自动居中（16:9 / 16:10 / 超宽屏均可）。
  若整体文字发糊，是游戏把 480×270 渲染画面按窗口非整数倍拉伸并开着滤镜导致，不是面板字体问题：
  可在游戏选项关闭 **Filter**，或改用整数倍分辨率（1920×1080、1920×1200、2880×1800 等），
  或在 `Documents\My Games\Binding of Isaac Repentance+\options.ini` 调大 `MaxRenderScale`（≥2，推荐 4）、`MaxScale`（99）；
  F7 打开时 `log.txt` 会记一行 `[RunArchive] panel display: render=.. pointScale=.. filter=.. maxRenderScale=..` 便于排查

## 重要内容
- （推荐）游戏内按 F8 导出记录并打开浏览器（需要steam启动选项里面加--luadebug）
- F8 不再卡顿：启动时拉起一个隐藏的 PowerShell 桥（`records/f8_bridge.ps1`）监听固定名的本机命名管道 `\\.\pipe\RunArchiveF8Bridge`（不依赖安装目录/大小写），按 F8 只往管道写 1 个字节、由桥 `Start-Process` 打开浏览器（不写文件/不等 cmd/不闪黑框；记录目录绝对路径启动时解析一次并缓存，不会每次 spawn cmd）；游戏退出时管道断开，桥立即退出；**即使整局从未按过 F8**，桥也会每秒检查游戏进程、游戏退出后 1 秒内自动结束，不会留下后台进程（Steam 不会一直显示「正在运行」）；管道没监听时自动退回直接 `start`（会卡一下但能打开）
- 或者双击 mod文件夹里面 `records\export.bat`（无需任何设置，适合普通启动的玩家）
- 不开 `--luadebug` 也能按 F7 用局内面板查看历史（F7 = 局内面板，F8 = 浏览器）

## 安装

把整个文件夹放进：

```
...\The Binding of Isaac Rebirth\mods\
```

确认 `mods\RunArchive\metadata.xml` 直接可见，然后启动游戏、在 MODS 菜单里启用。

> 从 GitHub 拉取也可以直接 `git clone <仓库地址> "...\mods\RunArchive"`（仓库根就是 mod 根）。

## 设置

优先级：**Mod Config Menu > `records\config.txt` > 默认值**。

- 装了 MCM：菜单里多一个「对局档案」分类，可开关「记录对局」、改「保留局数」
- 没装 MCM：直接改 `records\config.txt`（首次启动自动生成，改完重启生效）

```ini
# 对局档案 设置
enabled=1     # 1 记录 / 0 关闭
retain=2000   # 保留局数，50-10000
```

默认：开启记录、保留 2000 局。

## 数据

| 位置 | 说明 |
|---|---|
| `records\runs.tsv` | 全部记录，纯文本，每次结算整文件重写 |
| `records\records.js` | 给查看器用的同一份数据，每次结算 / F8 重写 |
| `data\runarchive\save1.dat` | 游戏自己存的 Mod 存档：始终保存一份完整镜像（带安装目录标记）。没有 io 权限时它是唯一存档；有 io 时若 `runs.tsv` 被删（创意工坊更新会重下整个 mod 文件夹），启动时自动从它恢复并重建 `runs.tsv` / `records.js` |
| `records\config.txt` | 设置（见上） |

`viewer.html`、`export.bat` 等是静态文件，游戏不会改它们。

想清空记录：关掉游戏后双击 `records\清空记录.bat`（保留表头，即「记录对局」仍为开启）。

## 说明

- 版本/平台：Windows 下的《忏悔》（Repentance）与《忏悔+》（Repentance+）均可，不依赖 Repentogon；
  F7 面板、F8 快速打开、网页查看器逻辑一致。F8 依赖系统自带的 `powershell`（Win10/11 默认都有），
  没有 `--luadebug` 时用 `records\export.bat`，F7 面板不受影响。
- 只统计开启记录之后的对局；关闭期间打的局不进记录，也不影响连胜。
- 联机 / 多人局只记录 1P。
- 中途退出到主菜单记作「中断」：清零连胜，也不记死亡原因。
- 没有 `--luadebug` 时 mod 没有 io 权限，`runs.tsv` / `config.txt` 不生效，走 `save1.dat` + 默认设置。
- 创意工坊更新会重下整个 mod 文件夹（`records/` 里的运行数据被删）：记录会从 `save1.dat` 自动恢复；`records\config.txt` 会重置为默认值。

## 目录结构

```
RunArchive/
├── main.lua              # 全部逻辑（单文件）
├── metadata.xml          # mod 元数据
├── CHANGELOG.md
├── NOTICE.txt            # 字体版权声明
├── README.md
├── records/
│   ├── viewer.html       # 查看器（静态页面）
│   ├── export.bat / .ps1 # 无 io 权限时的导出兜底
│   ├── f8_bridge.ps1     # F8 的隐藏浏览器桥（后台等信号，避免游戏卡顿）
│   ├── 清空记录.bat
│   ├── icons/            # 查看器用的图标
│   ├── fusion-pixel-12px-zh_hans.woff   # Fusion Pixel 字体（TTF 转 WOFF，体积约 1/4）
│   ├── names_zh.json / items_meta.json
│   └── 说明.txt
├── resources/            # 游戏内面板字体 + 贴图（white / panel_icons）
└── tools/                # 开发用检查脚本，不参与运行
```

## 开发与测试

改完 `main.lua` 后先跑两条本地检查：

```bash
cd tools
npm install                 # luaparse + fengari，只需一次
node check.js ../main.lua   # Lua 5.1 语法校验
npx fengari smoke.lua       # 假 API 跑一遍：开局/特殊房/切层/拾取/Boss/死亡
```

`smoke.lua` 会断言：路线不串层、买不起的道具不记、拿到的必记（含 item queue 延迟）、Boss 名、死因、胜负。

**改完必须完全退出游戏再启动**（mod 只在启动时加载一次），然后在
`文档\My Games\Binding of Isaac Repentance+\log.txt` 里确认：

```
[RunArchive] v0.4.2 loaded
```

---

## 维护与发布

> 给以后的自己看：发新版按下面清单走一遍，不会漏。

### 发版前检查

1. [ ] 改完代码，跑 `node check.js ../main.lua` + `npx fengari smoke.lua`，全部通过
2. [ ] 开一局实机验证（尤其动了拾取 / Boss / 路线 / 结算的代码）
3. [ ] 日志里确认版本号已生效、无 `Error in ... RunArchive/main.lua` 报错
4. [ ] 三处版本号同步递增：`main.lua` 的 `MOD_VERSION`、`metadata.xml` 的 `<version>`、`tools/package.json` 的 `version`
5. [ ] `CHANGELOG.md` 写一条（版本号 + 日期 + 改了什么、为什么）
6. [ ] `git commit` 之后 `git push`（本机 `git config http.proxy` 指向本地代理，push 前先开代理）

### 不该进仓库 / 不该进工坊包的东西

这些是运行时产物，仓库已用 `.gitignore` 排除，**上传工坊前也要确认没有**：

| 文件 | 为什么 |
|---|---|
| `records/runs.tsv` | 自己的真实对局记录 |
| `records/records.js` | 同上，查看器用的导出 |
| `records/config.txt` | 本机的开关/保留数设置 |
| `.git/` | 版本库，上传器可能把它一起打包 |
| `tools/node_modules/` | 依赖，几千个文件 |

### 改数据结构时注意

- `records/runs.tsv` 一行一局、按列号读取（`deserialize`）。**只能往后追加列**，
  前 36 列的顺序不能动；新列读取处统一写 `f[N] or 默认值`，老记录才不会被读坏
- `records.js` 的字段是查看器（`viewer.html`）在用的，加字段要同步给查看器默认值

---

## 致谢

- 字体：[Fusion Pixel Font](https://github.com/TakWolf/fusion-pixel-font)（OFL-1.1，见 `NOTICE.txt` / `records/OFL.txt`）
- 中文资料：[以撒的结合中文 Wiki](https://isaac.huijiwiki.com/)
