# KeySystem v3 — 无服务器卡密系统 · Anti-HTTP-Spy

不需要服务器。卡密库在 GitHub 仓库里，客户端读 raw 链接验证。

**v3 的核心改动：抓包也拿不到任何东西。**

---

## 一、为什么 v2 会被 httpspy 打穿

v2 的 `keys.json` 长这样：

```json
{ "keys": { "U8G3J-RLH29-2X89Z-FMR43": { "plan": "premium", ... } } }
```

httpspy 挂钩 `game:HttpGet`，把 URL 和响应体整个 dump 出来 —— **所有卡密明文一览无余**。

---

## 二、v3 的三层防护

### 第 1 层：库里只存哈希，卡密永不上网

```
用户输入  U8G3J-RLH29-2X89Z-FMR43
           ↓ 本地 sha256(key + keySalt)
        6d1c4181de2182110296557d31d61a3ed00507241d73c5c2c35caff00edac730
           ↓ 拿这个哈希去 keys 表里查
```

- `keys.json` 里的键是 64 位哈希，不是卡密
- **用户输入的明文卡密从不经过网络** —— 抓包抓到的请求 URL 里只有 `?t=时间戳`
- 就算哈希泄露，也无法反推卡密

### 第 2 层：响应整体加密

```json
{
  "version": 3,
  "updated": 1798794170,
  "sig": "f51767083b82fb10",
  "keysEnc": "48da7d73297e57eb9f7067690414723766..."
}
```

- `keys` 对象 JSON 序列化 → XOR 流加密 → hex 编码 → 存进 `keysEnc`
- 抓到的就是 1500 多字节的随机 hex
- 里面看不到 `plan`、`expires`、`premium` 任何一个字

### 第 3 层：Hook 检测

```lua
KeySystem.detectSpy()  -- → true, {"game.HttpGet", "request"}
```

- httpspy 这类工具把 `game.HttpGet` / `request` 换成 Lua 包装函数
- 原生函数是 C 函数，`debug.info(fn, "s")` 返回 `"[C]"`
- 返回的不是 `"[C]"` → 说明被 Lua 层包了一层 → 有东西在偷看
- 还会对比 `game.HttpGet` 和 `getrenv().game.HttpGet` 是否同一引用

默认只检测不拦。要硬拦：

```lua
KeySystem.CFG.refuseOnSpy = true   -- 检测到就返回 SPY_DETECTED
```

### 第 4 层 · 反制（v3.1）

检测到抓包工具后**自动反制**，默认开启：

```lua
KeySystem.CFG.refuseOnSpy    = true   -- 检测到就拒绝验证
KeySystem.CFG.freezeOnSpy    = true   -- 卡死 + 删日志
KeySystem.CFG.spyScanEvery   = 3      -- 每 3 秒后台扫一次
```

触发后依次做：

1. **删日志** —— 递归扫 `listfiles()`，删掉所有匹配 `*log*.txt` / `*httpspy*` / `*http_spy*` / `*httplog*` 的文件，以及启动后新出现的文件（快照差集）
2. **`game:Shutdown()`**
3. **`LocalPlayer:Kick("spy")`**
4. **`while true do end`** —— 线程永久卡死

自己的文件绝不误删：`keysystem_cache.json` / `keysystem_hwid.txt` / `keysystem_time.txt` / `keysystem_dev_*` / `keysystem_bind_*`。

### 检测的维度（v3.3 精简后）

| # | 检测 | 说明 |
|---|---|---|
| 1 | `getrenv` 对比 | `game.HttpGet ~= getrenv().game.HttpGet`（最可靠） |
| 2 | `isfunctionhooked` | 执行器自带，只在真被 `hookfunction` 过才 true |
| 3 | 已知全局变量 | `HTTPSPY_DUMPER` / `HttpSpy` / `HttpLogger` / `Sniffer` 等 13 个精确名 |
| 4 | 环境函数名 | 函数名含 `httpspy`/`http_spy`/`httplogger`/`httpsniff`/`ccatspy` |
| 5 | 环境表名 | 表名含 `httpspy`/`ccatspy` |

### 五个误报源（v3.1/v3.2 的坑，v3.3 全部删除）

| 误报源 | 为什么必然命中 |
|---|---|
| `getmetatable(game) ~= nil` | Roblox 的 `game` **本来就有元表**（`__index` 提供 `GetService`） |
| `debug.info(fn,"n")` 有名字 | C 函数也有名字，`debug.info(print,"n")` → `"print"` |
| `isNative` 判函数非原生 | **执行器的 `request` / `HttpGet` 本来就是 Lua 包装函数** |
| `isfolder("CcatSPY")` | 上次跑 dumper 留下的空目录还在 |
| `loadstring` 被 hook | 执行器自己就包装了 `loadstring` |

**前三条 = 一执行就卡死。** 全部删掉。现在只用高置信度信号 —— **宁可漏报，不能误报卡死自己**。

### 代价：有些检测变弱了

删掉 `isNative` 之后，如果 httpspy 用 `hookfunction` 替换了 `request`，而执行器没提供 `isfunctionhooked`，就**检测不到**了。

剩下的可靠信号是：

- `getrenv` 对比 —— hook 后引用会变，这条最靠谱
- `HTTPSPY_DUMPER` 等全局变量 —— dumper 会挂
- `isfunctionhooked` —— 执行器给了就最准

如果还需要更激进，把 `KeySystem.CFG.freezeOnSpy` 保持 `true`，但别再加会误报的检测了。

### 复检确认

检测到后不立刻卡死，先**再扫 2 轮**：

```lua
for _ = 1, 2 do
    local still = KeySystem.detectSpy()
    if not still then return false end   -- 瞬时误报，放过
end
```

两轮都命中才执行反制。确认过一次后 `_spyConfirmed = true`，后续直接卡死不再复检。

### 反制的文件清理范围

| 删 | 不删 |
|---|---|
| `*log*.txt` / `*.log` | `keysystem_cache.json` |
| `*httpspy*` / `*http_spy*` / `*httplog*` | `keysystem_hwid.txt` |
| `*ccatspy*` / `*dumper*` / `*capture*` | `keysystem_time.txt` |
| 路径含 `CcatSPY` / `Dumper` / `HttpSpy` 的文件 | `keysystem_dev_*` / `keysystem_bind_*` |
| 启动后新出现的文件（快照差集） | |

### 后台扫描

`init()` 验证通过后自动调 `KeySystem.startSpyWatch()`，每 3 秒扫一次。想关掉：

```lua
KeySystem.CFG.spyScanEvery = 999   -- 或者
KeySystem.stopSpyWatch()
```

---

## 三、抓包对比

**v2 抓到的东西**：

```json
{"keys":{"U8G3J-RLH29-2X89Z-FMR43":{"plan":"premium","expires":1801382573,"banned":false}}}
```

**v3 抓到的东西**：

```json
{"version":3,"updated":1798794170,"sig":"f51767083b82fb10",
 "keysEnc":"48da7d73297e57eb9f7067690414723766ab2726962567cf18754dbb0c2521ebe5a9c4..."}
```

`U8G3J` → 不存在
`premium` → 不存在
`expires` → 不存在
`plan` → 不存在

实测确认（`tests/test_v3_e2e.py` 第 5 节）。

---

## 四、卡密库格式

```json
{
  "version": 3,
  "updated": 1798794170,
  "sig": "f51767083b82fb10",
  "keysEnc": "48da7d73297e57eb..."
}
```

解密 `keysEnc` 后：

```json
{
  "6d1c4181de2182110296557d31d61a3ed00507241d73c5c2c35caff00edac730": {
    "plan": "premium",
    "expires": 1801382573,
    "hwidHash": "",
    "banned": false,
    "max_devices": 3,
    "created": 1798790573
  }
}
```

| 字段 | 含义 |
|---|---|
| 键 | `sha256(卡密 + keySalt)` |
| `plan` | 套餐名 |
| `expires` | Unix 时间戳，`0` = 永久 |
| `hwidHash` | `sha256(HWID + hwidSalt)`，空 = 走设备表 |
| `banned` | `true` 立即失效 |
| `max_devices` | 设备上限 |

### 四个盐（三端必须一致）

| 常量 | 值 | 用途 |
|---|---|---|
| `SIG_SALT` | `kS7xQ2mV9pLzR4tB` | manifest 签名 |
| `KEY_SALT` | `vN8mK3pQxZ2wLrT6` | 卡密哈希 |
| `HWID_SALT` | `hR4tY9uI0oP7aS3d` | HWID 哈希 |
| `ENC_SALT` | `eW5xQ1zC6vB8nM4k` | 响应 XOR 加密 |

位置：`client/KeySystem.lua` 的 CFG、`admin/keyadmin.py` 顶部、`admin/panel.html` 的 `SALT_*`。

---

## 五、客户端接入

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
```

混淆版（推荐）：

```lua
loadstring(game:HttpGet(
    "https://raw.githubusercontent.com/ParKe001/keysystem/main/build/KeySystem.enc.lua"))()
```

### 新增 API

| 方法 | 说明 |
|---|---|
| `KeySystem.sha256(msg)` | 纯 Lua SHA-256 |
| `KeySystem.keyHash(key)` | 卡密 → 哈希 |
| `KeySystem.hwidHash(hwid)` | HWID → 哈希 |
| `KeySystem.detectSpy()` | → `bool, hitList` |
| `KeySystem.decryptBlob(hex)` | 解开 `keysEnc` |

### 错误码（新增）

| 码 | 含义 |
|---|---|
| `SPY_DETECTED` | 检测到 hook（需 `refuseOnSpy = true`） |
| `NO_DB:DECRYPT` | 响应解密失败 |

---

## 六、管理端

```bash
export GITHUB_TOKEN=ghp_xxxxxxxxxxxx
```

| 命令 | 作用 |
|---|---|
| `python3 keyadmin.py init` | 初始化 v3 空库 |
| `python3 keyadmin.py gen -n 10 -d 30 -p premium -D 3` | 生成 |
| `python3 keyadmin.py list` | 列表（显示哈希前缀） |
| `python3 keyadmin.py ban <KEY>` | 封禁（接受明文卡密或哈希前缀） |
| `python3 keyadmin.py renew <KEY> -d 30` | 续期 |
| `python3 keyadmin.py limit <KEY> <N>` | 设备上限 |
| `python3 keyadmin.py bind <KEY> <HWID>` | 绑 HWID（存哈希） |
| `python3 keyadmin.py migrate` | 旧明文库 → v3 |
| `python3 keyadmin.py export` | 说明：明文无法反推 |

### 设备管理（v3.4 新增）

设备表从客户端本地文件搬进了 `keys.json` 的 `entry.devices`，管理员可以查看和改：

| 命令 | 作用 |
|---|---|
| `python3 keyadmin.py devices <KEY>` | 看某张卡密绑了哪些设备（带序号） |
| `python3 keyadmin.py mydevices` | 所有卡密的设备绑定总览 |
| `python3 keyadmin.py adddev <KEY> <HWID>` | 手动加一台（可给 HWID 或 64 位哈希） |
| `python3 keyadmin.py deldev <KEY> <序号\|哈希前缀>` | 删一台 |
| `python3 keyadmin.py cleardev <KEY>` | 清空全部（换机用） |

`devices` 字段参与 manifest 签名 —— 改设备表必须重新签名，客户端才认。

Web 面板对应按钮：**看设备** / **加设备** / **清设备**。

**⚠ 卡密只在 `gen` 时显示一次**，库里只有哈希。忘了保存就只能重新生成。

---

## 七、Web 面板

```
https://parke001.github.io/keysystem/
```

v3 面板会自动识别 `keysEnc` 并解密显示。生成时用 `keyHash` 作键、`hwidHash` 存绑定。

---

## 八、验证记录

| 测试 | 结果 |
|---|---|
| SHA-256（5 个标准向量） | 5/5 通过 |
| Lua `keyHash` == Python `keyHash` | `6d1c4181de218211...` |
| Lua `hwidHash` == Python `hwidHash` | `030b2a9fee083102...` |
| JS `keyHash` == Python | 通过 |
| JS `encryptBlob` == Python 逐字节 | 通过（10/10） |
| JS 解 Python 密文 / Lua 解 Python 密文 | 通过 |
| 线上 `keys.json` 无明文卡密 | 确认 |
| 线上 `sig` 重算一致 | `f51767083b82fb10` |
| 4 张真卡密命中 / 假卡密未命中 | 通过 |
| 混淆壳子解出 v3.0.0 | 通过 |

---

## 九、文件清单

| 文件 | 用途 |
|---|---|
| `keys.json` | v3 加密卡密库 |
| `client/KeySystem.lua` | 客户端 v3.0.0（19022 字节） |
| `build/KeySystem.enc.lua` | 混淆版（68632 字节） |
| `admin/keyadmin.py` | 管理 CLI v3 |
| `admin/panel.html` | Web 面板 v3 |
| `tools/obfuscate.py` | 混淆打包器 |
| `examples/` | 接入示例 |
| `tests/` | 9 个验证脚本 |

---

## 十、边界说明

三个盐和加密密钥都在客户端明文里。有决心逆向的人能拿到，能自己解 `keysEnc`。

**这套防的是**：httpspy 这类抓包工具、随手翻 keys.json 的人、改文件作弊的人。

**这套不防**：把客户端完整逆向一遍的人。

真正不可绕过的是「服务端不可改」—— `keys.json` 在你自己的 GitHub 仓库，签名只有你本地能生成。

---

## 十一、迁移记录

线上库从 v2 迁移到 v3（4 张卡）：

```
U8G3J-RLH29-2X89Z-FMR43  -> 6d1c4181de218211..
5SUWB-C7M2D-V9P52-7XFDQ  -> e94553a72f2abfa5..
H57CT-SAV6K-MV27D-WFH29  -> 3c7ecd6b4a752ca1..
6GK6J-6CXSF-RE5SX-PDA4K  -> 1674f2450dfe60ca..
```

旧明文卡密照常能用 —— 客户端本地哈希后匹配。