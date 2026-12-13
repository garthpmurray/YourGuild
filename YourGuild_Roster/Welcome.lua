local _, ns = ...
-- Welcome messages: your own list, and a prompt that offers one when someone joins. Nothing is sent without a click.
local L, UI = ns.L, ns.UI
local Welcome = {}
ns.Members.Welcome = Welcome

local NAME = "roster"
local MAX_NAMES, MAX_BYTES = 3, 255 -- a chat message's limit
local WIDTH, HEIGHT = 420, 132

local waiting = {} -- names to welcome, oldest first
local prompt, picked

-- "A", "A and B", "A, B and C", "A, B, C and 2 more".
function Welcome.Names(names)
	local n = #names
	if n > MAX_NAMES then
		return L.AND_MORE_FMT:format(table.concat(names, ", ", 1, MAX_NAMES), n - MAX_NAMES)
	elseif n > 1 then
		return L.AND_FMT:format(table.concat(names, ", ", 1, n - 1), names[n])
	end
	return names[1] or ""
end

-- Every saved message, in order. 0.4.0 kept a message per box, so a box never filled in left a gap.
local function saved()
	local messages, out = ns.Core:ModuleDB(NAME).messages, {}
	for i = 1, table.maxn(messages) do
		out[#out + 1] = messages[i]
	end
	return out
end

-- The messages that say something, in order.
function Welcome.Messages()
	local out = {}
	for _, message in ipairs(saved()) do
		local text = strtrim(message)
		if text ~= "" then
			out[#out + 1] = text
		end
	end
	return out
end

-- The list as it is edited: one message a line.
function Welcome.Text()
	return table.concat(saved(), "\n")
end

function Welcome.SetText(text)
	local messages = {}
	for line in (text .. "\n"):gmatch("(.-)\n") do
		messages[#messages + 1] = line
	end
	ns.Core:ModuleDB(NAME).messages = messages
end

-- "|" starts a code in chat text, and a bad one makes the game refuse the message.
function Welcome.Fill(message, names)
	local text = message:gsub("{name}", function()
		return Welcome.Names(names)
	end)
	text = text:gsub("|", "")
	if #text > MAX_BYTES then
		text = text:sub(1, MAX_BYTES):gsub("[\192-\255][\128-\191]*$", "") -- never half a letter
	end
	return text
end

local function text()
	return Welcome.Fill(Welcome.Messages()[picked] or L.WELCOME_DEFAULT, waiting)
end

local function draw()
	prompt.title:SetText(L.WELCOME_TITLE_FMT:format(Welcome.Names(waiting)))
	prompt.text:SetText(text())
	prompt.other:SetShown(#Welcome.Messages() > 1)
end

local function done()
	wipe(waiting)
	prompt:Hide()
end

local function build()
	local W = UI.Widgets
	prompt = CreateFrame("Frame", nil, UIParent, not UI.Skinned() and "InsetFrameTemplate" or nil)
	prompt:SetSize(WIDTH, HEIGHT)
	prompt:SetPoint("TOP", UIParent, "TOP", 0, -140)
	prompt:SetFrameStrata("DIALOG")
	prompt:EnableMouse(true)
	UI.Skin("Shell", prompt)
	local body = CreateFrame("Frame", nil, prompt) -- the skin fades what is put on the panel itself
	body:SetAllPoints()
	prompt.title = W.makeText(body, "GameFontNormal", 1, 0.82, 0)
	prompt.title:SetPoint("TOPLEFT", body, "TOPLEFT", 14, -14)
	prompt.title:SetPoint("RIGHT", body, "RIGHT", -14, 0)
	prompt.text = W.makeText(body, "GameFontHighlight", 1, 1, 1)
	prompt.text:SetPoint("TOPLEFT", body, "TOPLEFT", 14, -38)
	prompt.text:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -14, 46)
	prompt.text:SetJustifyV("TOP")
	prompt.text:SetWordWrap(true)
	prompt.send = W.makeButton(body, L.WELCOME_SEND, 130, 24, "Button")
	prompt.send:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 14, 12)
	prompt.send:SetScript("OnClick", Welcome.Send)
	prompt.other = W.makeButton(body, L.WELCOME_OTHER, 100, 24, "Button")
	prompt.other:SetPoint("LEFT", prompt.send, "RIGHT", 8, 0)
	prompt.other:SetScript("OnClick", function()
		picked = picked % #Welcome.Messages() + 1
		draw()
	end)
	prompt.dismiss = W.makeButton(body, L.WELCOME_DISMISS, 100, 24, "Button")
	prompt.dismiss:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -14, 12)
	prompt.dismiss:SetScript("OnClick", done)
	prompt:Hide()
end

-- Shows the prompt for whoever is waiting; in combat it waits for the end of the fight (Members.lua calls again).
function Welcome.Show()
	if #waiting == 0 or InCombatLockdown() then
		return
	end
	if not prompt then
		build()
	end
	if not prompt:IsShown() then
		picked = math.random(math.max(#Welcome.Messages(), 1))
	end
	draw()
	prompt:Show()
end

-- Adds these names to the prompt, opening it if need be.
function Welcome.Offer(names)
	local have = {}
	for _, name in ipairs(waiting) do
		have[name] = true
	end
	for _, name in ipairs(names) do
		if not have[name] then
			waiting[#waiting + 1] = name
		end
	end
	Welcome.Show()
end

function Welcome.Send()
	if C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then
		print(L.WELCOME_LOCKED)
		return
	end
	C_ChatInfo.SendChatMessage(text(), "GUILD")
	done()
end

function Welcome.Cancel()
	if prompt then
		done()
	end
	wipe(waiting)
end

function Welcome.Prompt()
	return prompt
end
