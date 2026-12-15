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

> 给以后的自己看：发新版、上创意工坊按下面清单走一遍，不会漏。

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

### 上传 Steam 创意工坊

1. 把 mod 复制成一个**干净目录**（只留 `main.lua`、`metadata.xml`、`records/`、`resources/`、`README.md`、`CHANGELOG.md`、`NOTICE.txt`；去掉 `.git`、`tools`、上表三个文件）
2. 运行 `The Binding of Isaac Rebirth\tools\ModUploader\ModUploader.exe`
3. `Choose Mod` → 选干净目录里的 `metadata.xml`
4. 填标题 / 描述 / 缩略图 / 可见性（Public）→ `Upload Mod`
5. 上传成功后 `metadata.xml` 会自动多出 `<id>123456</id>`，把它提交回仓库
6. 以后更新：重复步骤 1–4 覆盖即可（**版本号必须比上次高**，否则订阅者不会更新）

注意事项：

- 需要本人拥有游戏；家庭共享号上传会报 error 2 / 9
- 描述是 Steam BBCode，**上限 8000 字符**，超了报 error 8
- 订阅者安装后文件夹名是 `runarchive_<工坊id>`，所以代码里不写死目录（见 `resolveRecordDir`），**别改回去**
- 工坊页的 `Change Notes` 建议不写，更新说明统一放 `CHANGELOG.md` 并链到仓库

### 工坊描述模板

```bbcode
[size=5]对局档案 / RunArchive[/size]

每局结束自动记录：角色、最终面板、拾取的道具、击败的 Boss（含耗时）、走过的楼层、死亡原因、胜负与连胜。
没有前置 mod 依赖；装了 Mod Config Menu 会在菜单里多一个「对局档案」分类，没装改 records/config.txt。

[h1]查看[/h1]
- 游戏内按 F8 导出并打开浏览器（需 --luadebug 启动）
- 或双击 records/export.bat

[h1]致谢[/h1]
- 字体：Fusion Pixel Font（作者 TakWolf，SIL OFL 1.1）
- 中文资料：以撒的结合中文 Wiki (isaac.huijiwiki.com)

源码 / 更新日志：[url=https://github.com/POW31/The-Binding-of-Isaac-Run-History-Recorder]GitHub[/url]
```

### 改数据结构时注意

- `records/runs.tsv` 一行一局、按列号读取（`deserialize`）。**只能往后追加列**，
  前 36 列的顺序不能动；新列读取处统一写 `f[N] or 默认值`，老记录才不会被读坏
- `records.js` 的字段是查看器（`viewer.html`）在用的，加字段要同步给查看器默认值

---

## 致谢

- 字体：[Fusion Pixel Font](https://github.com/TakWolf/fusion-pixel-font)（OFL-1.1，见 `NOTICE.txt` / `records/OFL.txt`）
- 中文资料：[以撒的结合中文 Wiki](https://isaac.huijiwiki.com/)
