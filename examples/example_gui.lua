--=====================================================================
--  KeySystem  Example  —  带输入框的完整接入示例
--  把这个文件的内容贴到你脚本最顶部即可
--=====================================================================

local KeySystem = loadstring(game:HttpGet(
	"https://raw.githubusercontent.com/ParKe001/keysystem/main/client/KeySystem.lua"))()

--=====================================================================
--  UI：卡密输入框
--=====================================================================
local function promptKey(onSubmit)
	local CoreGui = cloneref and cloneref(game:GetService("CoreGui")) or game:GetService("CoreGui")
	local parent = CoreGui
	pcall(function()
		parent = (gethui or get_hidden_gui or function() return CoreGui end)() or CoreGui
	end)

	local gui = Instance.new("ScreenGui")
	gui.Name = "KeySystemUI"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 999999
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	pcall(function() gui.OnTopOfCoreBlur = true end)
	pcall(function()
		(protectgui or (syn and syn.protect_gui) or function() end)(gui)
	end)
	gui.Parent = parent

	local frame = Instance.new("Frame")
	frame.Size = UDim2.new(0, 420, 0, 220)
	frame.Position = UDim2.new(0.5, -210, 0.5, -110)
	frame.BackgroundColor3 = Color3.fromRGB(22, 22, 26)
	frame.BorderSizePixel = 0
	frame.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = frame

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, 0, 0, 44)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 17
	title.TextColor3 = Color3.fromRGB(240, 240, 245)
	title.Text = "卡密验证"
	title.Parent = frame

	local box = Instance.new("TextBox")
	box.Size = UDim2.new(1, -40, 0, 42)
	box.Position = UDim2.new(0, 20, 0, 54)
	box.BackgroundColor3 = Color3.fromRGB(34, 34, 40)
	box.BorderSizePixel = 0
	box.Font = Enum.Font.Code
	box.TextSize = 15
	box.TextColor3 = Color3.fromRGB(235, 235, 240)
	box.PlaceholderText = "XXXX-XXXX-XXXX-XXXX"
	box.PlaceholderColor3 = Color3.fromRGB(110, 110, 120)
	box.Text = ""
	box.ClearTextOnFocus = false
	box.Parent = frame
	Instance.new("UICorner", box).CornerRadius = UDim.new(0, 6)

	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, -40, 0, 40)
	btn.Position = UDim2.new(0, 20, 0, 108)
	btn.BackgroundColor3 = Color3.fromRGB(64, 132, 255)
	btn.BorderSizePixel = 0
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 15
	btn.TextColor3 = Color3.fromRGB(255, 255, 255)
	btn.Text = "验证"
	btn.Parent = frame
	Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)

	local status = Instance.new("TextLabel")
	status.Size = UDim2.new(1, -40, 0, 50)
	status.Position = UDim2.new(0, 20, 0, 154)
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.Gotham
	status.TextSize = 13
	status.TextColor3 = Color3.fromRGB(160, 160, 170)
	status.TextWrapped = true
	status.Text = "请输入卡密以继续"
	status.Parent = frame

	btn.MouseButton1Click:Connect(function()
		local k = box.Text:gsub("%s", ""):upper()
		if #k < 8 then
			status.Text = "卡密格式不正确"
			status.TextColor3 = Color3.fromRGB(255, 110, 110)
			return
		end

		btn.Text = "验证中..."
		status.Text = "正在连接服务器"
		status.TextColor3 = Color3.fromRGB(160, 160, 170)

		task.spawn(function()
			local res, err = KeySystem.verify(k)
			if res then
				status.Text = string.format("验证成功 · 套餐 %s · 剩余 %s",
					res.plan, res.days < 0 and "永久" or (res.days .. " 天"))
				status.TextColor3 = Color3.fromRGB(120, 230, 140)
				btn.Text = "已通过"
				btn.BackgroundColor3 = Color3.fromRGB(60, 160, 90)
				task.wait(0.8)
				gui:Destroy()
				onSubmit(k, res)
			else
				local msg = ({
					KEY_INVALID     = "卡密不存在",
					KEY_EXPIRED     = "卡密已过期",
					KEY_BANNED      = "卡密已被封禁",
					HWID_MISMATCH   = "卡密已绑定其他设备",
					CLOCK_ROLLBACK  = "检测到系统时间异常",
					OFFLINE_EXPIRED = "离线时间超限，请连接网络",
					KEY_MISSING     = "请输入卡密",
					DEVICE_LIMIT    = "该卡密设备数已满",
					SPY_DETECTED    = "检测到抓包工具",
					NETWORK         = "网络连接失败",
				})[err] or tostring(err)

				status.Text = msg
				status.TextColor3 = Color3.fromRGB(255, 110, 110)
				btn.Text = "验证"
			end
		end)
	end)
end

--=====================================================================
--  主流程
--=====================================================================
local function runScript(key, info)
	print(string.format("[KeySystem] 已授权 | 套餐: %s | 剩余: %s",
		info.plan, info.days < 0 and "永久" or (info.days .. " 天")))

	-- 启动心跳：被远程封禁/过期时立即中断
	KeySystem.heartbeat(key, function(reason)
		warn("[KeySystem] 授权失效: " .. tostring(reason))
		-- 这里放你的清理逻辑
	end)

	-- >>> 你的脚本主体写在这里 <<<
end

-- 先尝试自动验证（有缓存 / getgenv().KEY）
local existing = (getgenv and (getgenv().KEY or getgenv().SCRIPT_KEY)) or SCRIPT_KEY
if existing then
	local res, err = KeySystem.verify(existing)
	if res then
		runScript(existing, res)
		return
	end
end

promptKey(runScript)