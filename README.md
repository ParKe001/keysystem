# KeySystem v2 — 无服务器卡密系统

不需要服务器。卡密库就是一个 GitHub 仓库里的 JSON 文件，客户端直接读 raw 链接验证，你在手机上改文件就等于远程增删卡密。

```
ParKe001/keysystem
├── keys.json                    ← 卡密库（远程改这个）
├── client/KeySystem.lua         ← 客户端库 v2.0.0
├── build/KeySystem.enc.lua      ← 混淆版（可选，加密载荷）
├── admin/keyadmin.py            ← 管理 CLI
├── admin/panel.html             ← Web 管理面板（浏览器打开）
├── tools/obfuscate.py           ← 混淆打包器
├── examples/                    ← 接入示例
└── tests/                       ← 验证脚本
```

---

## 一、卡密库格式

```json
{
  "version": 1,
  "updated": 1767225600,
  "sig": "a1b2c3d4e5f60718",
  "keys": {
    "ABCDE-FGHJK-LMNPQ-RSTUV": {
      "plan": "premium",
      "expires": 1769817600,
      "hwid": "",
      "banned": false,
      "max_devices": 3,
      "created": 1767225600
    }
  }
}
```

| 字段 | 含义 |
|---|---|
| `plan` | 套餐名，客户端 `verify()` 返回 |
| `expires` | Unix 时间戳，`0` = 永久 |
| `hwid` | 强绑定的硬件 ID；空 = 走设备表自动绑定 |
| `banned` | `true` 立即失效 |
| `max_devices` | 最多几台机器能用（走设备表时生效） |
| `sig` | 防篡改签名（FNV1a×2 + 盐） |

**手动改 `keys.json` 记得删掉 `sig` 字段**，客户端会跳过校验。

---

## 二、客户端接入

### 最小接入

```lua
local KeySystem = loadstring(game:HttpGet(
    "https://raw.githubusercontent.com/ParKe001/keysystem/main/client/KeySystem.lua"))()

local ok, err = KeySystem.init({
    key = "XXXX-XXXX-XXXX-XXXX",
    onValid = function(info)
        print("授权通过", info.plan, info.days, info.devices .. "/" .. info.maxDevices)
    end,
    onInvalid = function(reason)
        warn("授权失败: " .. tostring(reason))
        game:Shutdown()
    end,
})
if not ok then return end
-- 你的脚本主体
```

### 带输入框

```lua
loadstring(game:HttpGet(
    "https://raw.githubusercontent.com/ParKe001/keysystem/main/examples/example_gui.lua"))()
```

### 用混淆版（推荐）

```lua
local KeySystem = loadstring(game:HttpGet(
    "https://raw.githubusercontent.com/ParKe001/keysystem/main/build/KeySystem.enc.lua"))()
```

混淆版是 XOR 加密载荷 + 自解密壳，明文里看不到 `sigSalt`、仓库地址、逻辑结构。

---

## 三、API

### `KeySystem.verify(key, opts)`

```lua
{
  valid      = true,
  key        = "ABCDE-FGHJK-...",
  plan       = "premium",
  expires    = 1769817600,   -- 0 = 永久
  days       = 29,           -- -1 = 永久
  hwid       = "ab12cd34...",
  source     = "REMOTE",     -- 或 "CACHE:NETWORK"
  bound      = true,
  devices    = 1,            -- 已绑设备数
  maxDevices = 3,
}
```

### 错误码

| 码 | 含义 |
|---|---|
| `KEY_MISSING` | 没传卡密 |
| `KEY_INVALID` | 卡密不存在 |
| `KEY_EXPIRED` | 已过期 |
| `KEY_BANNED` | 被封禁 |
| `HWID_MISMATCH` | 强绑定的 HWID 不匹配 |
| `DEVICE_LIMIT` | 设备数已达 `max_devices` 上限 |
| `CLOCK_ROLLBACK` | 系统时间被回拨 |
| `OFFLINE_EXPIRED` | 离线超过宽限期 |
| `NO_DB:NETWORK` | 断网且无本地缓存 |
| `NO_DB:SIGNATURE` | 签名校验失败 |

### 其他

| 方法 | 说明 |
|---|---|
| `KeySystem.init(opts)` | 自动读 `getgenv().KEY` / `SCRIPT_KEY`，验过后自动挂心跳 |
| `KeySystem.heartbeat(key, onFail)` | 每 5 分钟重验，返回取消函数 |
| `KeySystem.getHwid()` | 当前机器 HWID |
| `KeySystem.CFG` | 运行时改配置（`offlineGrace` / `heartbeatEvery` / `strictHwid` / `sigSalt`） |

---

## 四、Web 管理面板

`admin/panel.html` 用浏览器直接打开（本地 file:// 也行）。

1. 填仓库 `ParKe001/keysystem`、分支 `main`、GitHub Token
2. 点「连接并加载」
3. 生成 / 续期 / 封禁 / 改设备上限 / 绑 HWID 全在表格里点

Token 存在浏览器 localStorage，只发往 `api.github.com`。

**想在线用**：把 `panel.html` 传到仓库，开 GitHub Pages，直接访问。

---

## 五、管理 CLI

```bash
export GITHUB_TOKEN=ghp_xxxxxxxxxxxx
```

| 命令 | 作用 |
|---|---|
| `python3 keyadmin.py init` | 初始化空 `keys.json` |
| `python3 keyadmin.py gen -n 10 -d 30 -p premium -D 3` | 10 张 30 天，3 台设备 |
| `python3 keyadmin.py gen -n 5 -d 0` | 5 张永久卡 |
| `python3 keyadmin.py list` | 列表 |
| `python3 keyadmin.py info <KEY>` | 单卡详情 |
| `python3 keyadmin.py ban <KEY>` | 封禁 |
| `python3 keyadmin.py unban <KEY>` | 解封 |
| `python3 keyadmin.py del <KEY>` | 删除 |
| `python3 keyadmin.py renew <KEY> -d 30` | 续 30 天（`-d 0` 转永久） |
| `python3 keyadmin.py limit <KEY> <N>` | 设备上限 |
| `python3 keyadmin.py bind <KEY> <HWID>` | 强绑 HWID |
| `python3 keyadmin.py unbind <KEY>` | 解绑 HWID |

---

## 六、混淆打包

```bash
python3 tools/obfuscate.py --verify
# → build/KeySystem.enc.lua
```

每次打包随机生成 16 字节密钥。改了 `client/KeySystem.lua` 之后要重新打包。

---

## 七、七层防护

| 机制 | 说明 |
|---|---|
| **签名校验** | `sig` = FNV1a×2(盐 + 全表 manifest)。三端（Py/Lua/JS）算法一致 |
| **HWID 强绑** | `keys.json` 填了 `hwid` 就只认那一台 |
| **设备表** | 没填 `hwid` 时按 `max_devices` 记录多台设备，表带签名防手改 |
| **时间回拨检测** | 本地时间戳只增不减，倒拨 >5 分钟判 `CLOCK_ROLLBACK` |
| **离线宽限** | 断网可用 12 小时（可调），超时须联网 |
| **心跳重验** | 每 5 分钟。远程 ban 掉最多 5 分钟内失效 |
| **混淆载荷** | XOR 加密整份源码，盐和逻辑不在明文里 |

**注意**：`sigSalt` 和混淆密钥都在客户端侧。这套是「门槛」不是「绝对」。真遇上逆向高手，防线会被拆。够用就行。

---

## 八、验证记录

| 测试 | 结果 |
|---|---|
| Python / Lua / JS 三方签名 | 全部 `f98cdd78708cb5c8` |
| 无 `bit32` 环境回退 | 同值 |
| 混淆壳子解密 + 执行 + 签名 | 通过 |
| 设备上限 1 台 / 3 台 | 正确拒绝超限 |
| 设备表签名顺序无关 | 通过 |
| 语法检查（Lua×2 / Python） | 全通过 |

---

## 九、文件清单

| 文件 | 用途 |
|---|---|
| `keys.json` | 卡密库 |
| `client/KeySystem.lua` | 客户端库 v2.0.0 |
| `build/KeySystem.enc.lua` | 混淆版客户端 |
| `admin/keyadmin.py` | 管理 CLI（Python 标准库，零依赖） |
| `admin/panel.html` | Web 管理面板 |
| `tools/obfuscate.py` | 混淆打包器 |
| `examples/example_minimal.lua` | 最小接入 |
| `examples/example_gui.lua` | 带输入框的完整示例 |
| `tests/*` | 5 个验证脚本 |