local _, ns = ...
-- Welcome messages: your own list, and a prompt that offers one when someone joins. Nothing is sent without a click.
local L, UI = ns.L, ns.UI
local Welcome = {}
ns.Members.Welcome = Welcome

local NAME = "roster"
local MAX_NAMES, MAX_BYTES = 3, 255 -- a chat message's limit
local WIDTH, HEIGHT = 420, 172 -- room for three full names in the title and the longest message
local SECONDS = 30 -- how long the prompt waits for a click

local waiting = {} -- names to welcome, oldest first
local prompt, picked
local shows = 0 -- counts them, so an older one's time running out leaves a newer one alone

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

-- Every saved message, by its box in the settings; "" for an empty one.
function Welcome.Saved()
	local messages, out = ns.Core:ModuleDB(NAME).messages, {}
	for i = 1, table.maxn(messages) do
		out[i] = messages[i] or ""
	end
	return out
end

-- The messages that say something, in order.
function Welcome.Messages()
	local out = {}
	for _, message in ipairs(Welcome.Saved()) do
		local text = strtrim(message)
		if text ~= "" then
			out[#out + 1] = text
		end
	end
	return out
end

function Welcome.Save(i, text)
	local messages = Welcome.Saved()
	for empty = #messages + 1, i - 1 do
		messages[empty] = ""
	end
	messages[i] = text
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
	prompt.message = text() -- what a click sends: exactly what is shown, even if the messages change meanwhile
	prompt.text:SetText(prompt.message)
	prompt.other:SetShown(#Welcome.Messages() > 1)
end

local function done()
	wipe(waiting)
	prompt:Hide()
end

-- Kept only once it is whole, as a skin can fail half way: a broken one would stay on the screen with no button to close it.
local function build()
	local W = UI.Widgets
	local frame = CreateFrame("Frame", nil, UIParent, not UI.Skinned() and "InsetFrameTemplate" or nil)
	frame:Hide()
	frame:SetSize(WIDTH, HEIGHT)
	frame:SetPoint("TOP", UIParent, "TOP", 0, -140)
	frame:SetFrameStrata("DIALOG")
	frame:EnableMouse(true)
	UI.Skin("Shell", frame)
	local body = CreateFrame("Frame", nil, frame) -- the skin fades what is put on the panel itself
	body:SetAllPoints()
	frame.title = W.makeText(body, "GameFontNormal", 1, 0.82, 0)
	frame.title:SetPoint("TOPLEFT", body, "TOPLEFT", 14, -14)
	frame.title:SetPoint("RIGHT", body, "RIGHT", -14, 0)
	frame.title:SetWordWrap(true)
	frame.text = W.makeText(body, "GameFontHighlight", 1, 1, 1)
	frame.text:SetPoint("TOPLEFT", frame.title, "BOTTOMLEFT", 0, -10)
	frame.text:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -14, 46)
	frame.text:SetJustifyV("TOP")
	frame.text:SetWordWrap(true)
	frame.send = W.makeButton(body, L.WELCOME_SEND, 130, 24, "Button")
	frame.send:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 14, 12)
	frame.send:SetScript("OnClick", Welcome.Send)
	frame.other = W.makeButton(body, L.WELCOME_OTHER, 100, 24, "Button")
	frame.other:SetPoint("LEFT", frame.send, "RIGHT", 8, 0)
	frame.other:SetScript("OnClick", function()
		picked = picked % #Welcome.Messages() + 1
		draw()
	end)
	frame.dismiss = W.makeButton(body, L.WELCOME_DISMISS, 100, 24, "Button")
	frame.dismiss:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -14, 12)
	frame.dismiss:SetScript("OnClick", done)
	prompt = frame
end

-- Closes the prompt when its time is up, but not under the mouse. The list of who joined keeps a button for it.
local function expire(show)
	C_Timer.After(SECONDS, function()
		if show ~= shows or not prompt:IsShown() then
			return
		elseif prompt:IsMouseOver() then
			expire(show)
		else
			done()
		end
	end)
end

-- Shows the prompt for whoever is waiting. In combat it doesn't open until the end of the fight (Members.lua calls
-- again), but one that is already open takes the new names.
function Welcome.Show()
	if #waiting == 0 or (InCombatLockdown() and not (prompt and prompt:IsShown())) then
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
	shows = shows + 1
	expire(shows)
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
	C_ChatInfo.SendChatMessage(prompt.message, "GUILD")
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
