--=====================================================================
--  KeySystem  Example  —  最小接入（三行）
--=====================================================================

local KeySystem = loadstring(game:HttpGet(
	"https://raw.githubusercontent.com/ParKe001/keysystem/main/client/KeySystem.lua"))()

local ok, err = KeySystem.init({
	key = "XXXX-XXXX-XXXX-XXXX",   -- 你的卡密
	onValid = function(info)
		print("授权通过 | 套餐 " .. info.plan .. " | 剩余 " .. info.days .. " 天")
	end,
	onInvalid = function(reason)
		warn("授权失败: " .. tostring(reason))
		game:Shutdown()
	end,
})

if not ok then return end

-- >>> 你的脚本主体 <<<