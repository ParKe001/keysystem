# KeySystem — 无服务器卡密系统

不需要服务器。卡密库就是一个 GitHub 仓库里的 JSON 文件，客户端直接读 raw 链接验证，你在手机上改文件就等于远程增删卡密。

```
ParKe001/keysystem
├── keys.json                 ← 卡密库（远程改这个）
├── client/KeySystem.lua      ← 客户端库（脚本 loadstring 它）
├── admin/keyadmin.py         ← 管理端 CLI（生成/封禁/续期）
└── examples/                 ← 接入示例
```

---

## 一、卡密库格式

`keys.json`：

```json
{
  "version": 1,
  "updated": 1767225600,
  "webhook": "",
  "sig": "a1b2c3d4e5f60718",
  "keys": {
    "ABCDE-FGHJK-LMNPQ-RSTUV": {
      "plan": "premium",
      "expires": 1769817600,
      "hwid": "",
      "banned": false,
      "max_devices": 1,
      "created": 1767225600
    }
  }
}
```

| 字段 | 含义 |
|---|---|
| `plan` | 套餐名，客户端 `verify()` 返回 |
| `expires` | Unix 时间戳，`0` = 永久 |
| `hwid` | 绑定的硬件 ID，空 = 首次验证自动绑定 |
| `banned` | `true` 立即失效 |
| `sig` | 防篡改签名（FNV1a×2 + 盐） |

签名由管理端自动生成。手动改 `keys.json` 后签名会失配 → 客户端拒收。**要手动改就删掉 `sig` 字段**，客户端会跳过校验。

---

## 二、客户端接入

### 最小接入

```lua
local KeySystem = loadstring(game:HttpGet(
    "https://raw.githubusercontent.com/ParKe001/keysystem/main/client/KeySystem.lua"))()

local ok, err = KeySystem.init({
    key = "XXXX-XXXX-XXXX-XXXX",
    onValid = function(info)
        print("授权通过", info.plan, info.days)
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

直接 load `examples/example_gui.lua`：

```lua
loadstring(game:HttpGet(
    "https://raw.githubusercontent.com/ParKe001/keysystem/main/examples/example_gui.lua"))()
```

---

## 三、API

### `KeySystem.verify(key, opts)`

返回 `result, err`。

成功时：

```lua
{
  valid   = true,
  key     = "ABCDE-FGHJK-...",
  plan    = "premium",
  expires = 1769817600,   -- 0 = 永久
  days    = 29,           -- -1 = 永久
  hwid    = "ab12cd34...",
  source  = "REMOTE",     -- 或 "CACHE:NETWORK"
  bound   = true,
}
```

失败错误码：

| 码 | 含义 |
|---|---|
| `KEY_MISSING` | 没传卡密 |
| `KEY_INVALID` | 卡密不存在 |
| `KEY_EXPIRED` | 已过期 |
| `KEY_BANNED` | 被封禁 |
| `HWID_MISMATCH` | 绑定的是别的机器 |
| `CLOCK_ROLLBACK` | 系统时间被回拨 |
| `OFFLINE_EXPIRED` | 离线超过宽限期 |
| `NO_DB:NETWORK` | 断网且无本地缓存 |
| `NO_DB:SIGNATURE` | 签名校验失败（文件被改） |

### `KeySystem.init(opts)`

自动读 `getgenv().KEY` / `getgenv().SCRIPT_KEY` / `SCRIPT_KEY`，验证通过后自动挂心跳。

```lua
opts = {
  key       = "可选，不传就自动找",
  auto      = true,       -- false 则不启心跳
  skipHwid  = false,      -- true 跳过 HWID 检查
  onValid   = function(info) end,
  onInvalid = function(reason) end,
}
```

### `KeySystem.heartbeat(key, onFail)`

每 5 分钟重验一次。返回一个取消函数。

### `KeySystem.getHwid()`

拿当前机器 HWID。优先 `gethwid()` / `get_hwid()` / `syn.get_hwid()`，再退到 `RbxAnalyticsService:GetClientId()`，最后落到本地持久随机串。

### `KeySystem.CFG`

运行时改配置：

```lua
KeySystem.CFG.offlineGrace   = 24 * 3600   -- 离线宽限 24 小时
KeySystem.CFG.heartbeatEvery = 600         -- 10 分钟重验
KeySystem.CFG.strictHwid     = false       -- 关掉 HWID 绑定
KeySystem.CFG.sigSalt        = "..."       -- 签名盐
```

---

## 四、管理端

```bash
export GITHUB_TOKEN=ghp_xxxxxxxxxxxx
```

| 命令 | 作用 |
|---|---|
| `python3 keyadmin.py init` | 初始化空 `keys.json` |
| `python3 keyadmin.py gen -n 10 -d 30 -p premium` | 生成 10 张 30 天 premium |
| `python3 keyadmin.py gen -n 5 -d 0` | 生成 5 张永久卡 |
| `python3 keyadmin.py list` | 列表（状态/剩余天数/HWID） |
| `python3 keyadmin.py info <KEY>` | 单卡详情 |
| `python3 keyadmin.py ban <KEY>` | 封禁 |
| `python3 keyadmin.py unban <KEY>` | 解封 |
| `python3 keyadmin.py del <KEY>` | 删除 |
| `python3 keyadmin.py renew <KEY> -d 30` | 续 30 天（`-d 0` 转永久） |
| `python3 keyadmin.py bind <KEY> <HWID>` | 指定 HWID |
| `python3 keyadmin.py unbind <KEY>` | 解绑 HWID |
| `python3 keyadmin.py webhook <URL>` | 设置 Discord 上报 webhook |

`gen` 的 `-o keys.txt` 会把生成的卡密追加到本地文件。

---

## 五、不用 CLI 也能改

直接在 GitHub 网页打开 `keys.json` 点编辑就行：

- **加卡** → 在 `keys` 里加一条，删掉 `sig` 字段（不然签名失配）
- **封卡** → 把 `banned` 改 `true`
- **续期** → 改 `expires` 时间戳
- **删卡** → 整条删掉

改完提交，客户端下次心跳（≤5 分钟）自动生效。急的话重启脚本立刻生效。

---

## 六、安全机制

| 机制 | 说明 |
|---|---|
| **签名校验** | `keys.json` 的 `sig` 由盐 + 全表内容算 FNV1a 双哈希。别人改不了卡密库。 |
| **HWID 绑定** | 首次验证把 key 绑到当前机器，换机直接 `HWID_MISMATCH`。 |
| **时间回拨检测** | 本地存一个只增不减的时间戳，倒拨超过 5 分钟判 `CLOCK_ROLLBACK`。 |
| **离线宽限** | 断网可用 `offlineGrace` 秒（默认 12 小时），超时后必须联网。 |
| **心跳** | 每 5 分钟重验。你远程 ban 掉，对面最多 5 分钟内失效。 |
| **失败回落** | 断网时用本地缓存继续跑，不误伤正常用户。 |

**注意**：`sigSalt` 在客户端明文里，懂 Lua 的人能反推签名算法。这套系统的防线是「门槛」不是「绝对」。要更硬就自己换盐 + 把 `sigSalt` 混淆掉。

---

## 七、抓包改 hosts 的对抗

客户端缓存文件是 `keysystem_cache.json`，存在执行器的 workspace 目录。想再紧一层可以：

1. 把 `CFG.path` 指向一个不常见的文件名（`x9k2.json`），减少被猜到的概率
2. 把 `sigSalt` 换成自己的长随机串（**两边同时改**）
3. `offlineGrace` 调小到 1 小时，逼客户端常联网

---

## 八、文件清单

| 文件 | 用途 |
|---|---|
| `keys.json` | 卡密库 |
| `client/KeySystem.lua` | 客户端库，脚本 loadstring |
| `admin/keyadmin.py` | 管理 CLI，Python 3 标准库，零依赖 |
| `examples/example_minimal.lua` | 最小接入示例 |
| `examples/example_gui.lua` | 带卡密输入框的完整示例 |