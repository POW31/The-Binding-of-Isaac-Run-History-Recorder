# 对局档案 / RunArchive

《以撒的结合：忏悔+》的本地对局记录 mod。每局结束自动记下角色、面板、道具、Boss、路线、死因和连胜，
之后在浏览器里翻着看，按各种条件筛、解成就。

**不需要任何前置 mod**（Mod Config Menu 是可选的）。

## 功能

每局结束（胜利 / 死亡 / 中途退出）记一条：

| 项 | 说明 |
|---|---|
| 角色 / 模式 / 层数 | 起始角色、最终角色（堕化、角色变换都会体现）、普通/困难/贪婪/挑战/每日 |
| 最终面板 | 伤害、射速、射程、弹速、移速、幸运、红/魂/黑/骨/腐心、硬币、炸弹、钥匙 |
| 拾取的道具 | 含重复数量、品质；只记真正拿到手的（商店买不起不算） |
| 走过的 Boss | 中文名 + 该场耗时；被弹幕打死时能追到发射者 |
| 路线 | 楼层序列，如 `地下室1 › 地下室2 › 洞穴1` |
| 死亡原因 | 被谁打死；环境伤害记「陷阱 / 环境」 |
| 结果 / 连胜 | 胜利 / 失败 / 中断；只有胜利加连胜，失败清零，中断不影响 |

查看器（`records/viewer.html`）：按日期分组、看板、筛选、几十条自定义成就。

- 游戏内按 **F8** 导出并打开浏览器（需要 `--luadebug` 启动）
- 或者双击 `records\export.bat`（纯 PowerShell，不需要启动参数，适合普通启动的玩家）

## 安装

把整个文件夹放进：

```
...\The Binding of Isaac Rebirth\mods\RunArchive\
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
| `data\runarchive\save1.dat` | 游戏自己存的 Mod 存档，作为没有 io 权限时的兜底 |
| `records\config.txt` | 设置（见上） |

`viewer.html`、`export.bat` 等是静态文件，游戏不会改它们。

想清空记录：关掉游戏后双击 `records\清空记录.bat`（保留表头，即「记录对局」仍为开启）。

## 说明

- 只统计开启记录之后的对局；关闭期间打的局不进记录，也不影响连胜。
- 联机 / 多人局只记录 1P。
- 中途退出到主菜单记作「中断」：不加连胜，也不记死亡原因。
- 没有 `--luadebug` 时 mod 没有 io 权限，`runs.tsv` / `config.txt` 不生效，走 `save1.dat` + 默认设置。
- 死因里普通小怪目前只显示「敌人」（`EntityConfig` 需要 Repentogon，未装时拿不到小怪名；
  Boss 和 火焰/炸弹/激光/怪液/环境特效 都有名字）。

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
│   ├── 清空记录.bat
│   ├── icons/            # 查看器用的图标
│   ├── *.ttf             # Fusion Pixel 字体
│   ├── names_zh.json / items_meta.json
│   └── 说明.txt
├── resources/            # 游戏内字体/贴图（当前版本未使用）
└── tools/                # 开发用检查脚本，不参与运行
```

## 开发与测试

改完 `main.lua` 后先跑两条本地检查（**改代码后必须完全重启游戏才会加载新代码**）：

```bash
cd tools
npm install          # luaparse + fengari
node check.js ../main.lua   # Lua 5.1 语法校验
npx fengari smoke.lua       # 用假 API 跑一遍：开局/特殊房/切层/拾取/Boss/死亡
```

`smoke.lua` 会断言路线不串层、买不起的道具不记、拿到的必记、Boss 名、死因、胜负。

日志里可以确认当前跑的版本：

```
[RunArchive] v0.4.1 loaded
```

## 致谢

- 字体：[Fusion Pixel Font](https://github.com/TakWolf/fusion-pixel-font)（OFL-1.1，见 `NOTICE.txt` / `records/OFL.txt`）
- 中文资料：[以撒的结合中文 Wiki](https://isaac.huijiwiki.com/)
