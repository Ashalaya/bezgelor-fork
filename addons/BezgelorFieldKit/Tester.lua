-----------------------------------------------------------------------------------------------
-- Bezgelor Field Kit: the tester page.
--
-- Pick a quest (by id, or from your quest log), tick the steps a tester needs and press Set it up:
-- the server runs them in order and says how each went. The same as typing
--   /c quest setup <id> [reset] [level [n]] [prep|add] [go|next]
-- Quick actions stand for /c why, /c loot pinata kill, /c death revive, /c tp next, /c tp npc and
-- /c character level. The server checks every request against your account's permissions.
-----------------------------------------------------------------------------------------------

require "Window"
require "GameLib"
require "QuestLib"

local FK = FieldKitCore
local Config = FK.Config
local FieldKit = FK.Addon

-- The quick action buttons and the request each one needs.
local ktQuickOps = {
	WhyBtn = "why",
	KillBtn = "target.kill",
	ReviveBtn = "death.revive",
	NextBtn = "tp.next",
	GoNpcBtn = "tp.npc",
	SetLevelBtn = "character.level",
}

function FieldKit:TesterInit()
	local wnd = self.wndTester
	self.wndQuestLog = wnd:FindChild("QuestLogList")
	self.wndQuestLog:Show(false)
	wnd:FindChild("TravelNone"):SetCheck(true)
	self:TesterShowCard(nil)
	self:TesterDrawRecent()
end

function FieldKit:TesterOnStatus(strState)
	local bOnline = strState == "online"
	local wnd = self.wndTester
	wnd:FindChild("RunBtn"):Enable(bOnline and self.link:Allows("quest.setup") and not self.bSetupRunning)
	wnd:FindChild("LookupBtn"):Enable(bOnline and self.link:Allows("quest.info"))
	for strButton, strOp in pairs(ktQuickOps) do
		wnd:FindChild(strButton):Enable(bOnline and self.link:Allows(strOp))
	end
end

local function questId(wndEdit)
	local nId = tonumber((wndEdit:GetText() or ""):match("^%s*(%d+)%s*$"))
	if nId and nId > 0 then
		return nId
	end
end

-----------------------------------------------------------------------------------------------
-- The quest
-----------------------------------------------------------------------------------------------

function FieldKit:TesterShowCard(tInfo)
	local wndCard = self.wndTester:FindChild("QuestCardText")
	if not tInfo then
		wndCard:SetText("Type a quest id, or pick one from your quest log, then Look up.")
		return
	end
	local tParts = {}
	tParts[#tParts + 1] = string.format("%s (quest %d)", tInfo.title or "Untitled", tInfo.id or 0)
	tParts[#tParts + 1] = string.format("Level %s, needs level %s", tostring(tInfo.level or "?"), tostring(tInfo.min_level or "?"))
	local strWhere = tInfo.zone or tInfo.world
	if strWhere then
		tParts[#tParts + 1] = "In " .. strWhere
	end
	if type(tInfo.givers) == "table" and #tInfo.givers > 0 then
		tParts[#tParts + 1] = "Given by " .. table.concat(tInfo.givers, " or ")
	end
	tParts[#tParts + 1] = "You: " .. tostring(tInfo.state or "?")
	wndCard:SetText(table.concat(tParts, "\n"))
end

function FieldKit:OnLookupQuest()
	local nId = questId(self.wndTester:FindChild("QuestId"))
	if not nId then
		self:AddResult("bad", "Type a quest id first.")
		return
	end
	self:RequestLoading(self.wndTester:FindChild("ResultsLoading"), "Looking up the quest", "quest.info", { quest_id = nId }, function(tReply)
		if tReply.ok then
			self.tQuestInfo = tReply.data
			self:TesterShowCard(tReply.data)
			self.wndTester:FindChild("LevelValue"):SetText(tostring(tReply.data.min_level or ""))
		else
			self.tQuestInfo = nil
			self:TesterShowCard(nil)
			self:AddReply(tReply, "Look up")
		end
	end)
end

-- The quests in the player's log, tracked ones first.
function FieldKit:TesterQuestsInLog()
	local tQuests, tSeen = {}, {}
	local bOk, tEpisodes = pcall(QuestLib.GetAllEpisodes, true, true)
	if not bOk or type(tEpisodes) ~= "table" then
		return tQuests
	end
	for _, epiCurr in ipairs(tEpisodes) do
		local tList = epiCurr:GetVisibleQuests(true, true, true, true) or {}
		for _, queCurr in ipairs(tList) do
			local nId = queCurr:GetId()
			if nId and not tSeen[nId] and queCurr:GetState() ~= Quest.QuestState_Unknown then
				tSeen[nId] = true
				tQuests[#tQuests + 1] = {
					id = nId,
					title = queCurr:GetTitle(),
					level = queCurr:GetConLevel(),
					tracked = queCurr:IsTracked(),
				}
			end
		end
	end
	table.sort(tQuests, function(a, b)
		if a.tracked ~= b.tracked then
			return a.tracked
		end
		return (a.title or "") < (b.title or "")
	end)
	return tQuests
end

function FieldKit:OnToggleQuestLog(wndHandler, wndControl)
	local bShow = wndControl:IsChecked()
	self.wndQuestLog:Show(bShow)
	if not bShow then
		return
	end
	local wndList = self.wndQuestLog:FindChild("QuestLogItems")
	wndList:DestroyChildren()
	local tQuests = self:TesterQuestsInLog()
	if #tQuests == 0 then
		local wndItem = Apollo.LoadForm(self.xmlDoc, "ListItem", wndList, self)
		FK.SetItemText(wndItem, "Your quest log is empty.")
		wndItem:Enable(false)
	end
	for _, tQuest in ipairs(tQuests) do
		local wndItem = Apollo.LoadForm(self.xmlDoc, "ListItem", wndList, self)
		FK.SetItemText(wndItem, string.format("%s%s  (%d, level %s)", tQuest.tracked and "* " or "", tQuest.title or "?", tQuest.id, tostring(tQuest.level or "?")))
		wndItem:SetData({ kind = "questlog", id = tQuest.id })
	end
	wndList:ArrangeChildrenVert(0)
end

-- A click on a list item (the quest log here; the wizard's lists in Wizard.lua).
function FieldKit:OnListItem(wndHandler, wndControl, eMouseButton)
	local tData = wndControl:GetData()
	if type(tData) ~= "table" then
		return
	end
	if tData.kind == "questlog" then
		self.wndTester:FindChild("QuestId"):SetText(tostring(tData.id))
		self.wndTester:FindChild("FromLogBtn"):SetCheck(false)
		self.wndQuestLog:Show(false)
		self:OnLookupQuest()
	elseif tData.kind == "recent" then
		wndControl:SetCheck(false)
		self:TesterApplyRecent(tData.entry)
	elseif tData.kind == "testcase" then
		self:TestingOnListItem(wndControl, tData)
	elseif tData.kind == "whyquest" then
		self:QuestsOnListItem(wndControl, tData, eMouseButton)
	else
		self:WizardOnListItem(wndControl, tData)
	end
end

-----------------------------------------------------------------------------------------------
-- Set it up
-----------------------------------------------------------------------------------------------

function FieldKit:TesterPlan()
	local wnd = self.wndTester
	local nId = questId(wnd:FindChild("QuestId"))
	if not nId then
		return nil, "Type a quest id first."
	end
	local tPlan = { quest_id = nId }
	tPlan.reset = wnd:FindChild("StepReset"):IsChecked()
	tPlan.prep = wnd:FindChild("StepPrep"):IsChecked()
	tPlan.add = wnd:FindChild("StepAdd"):IsChecked()
	if wnd:FindChild("StepLevel"):IsChecked() then
		local nLevel = tonumber(wnd:FindChild("LevelValue"):GetText())
		if nLevel then
			if nLevel < 1 or nLevel > 50 then
				return nil, "The level must be from 1 to 50."
			end
			tPlan.level = math.floor(nLevel)
		else
			tPlan.level = "min"
		end
	end
	if wnd:FindChild("TravelGiver"):IsChecked() then
		tPlan.travel = "giver"
	elseif wnd:FindChild("TravelNext"):IsChecked() then
		tPlan.travel = "next"
	else
		tPlan.travel = "none"
	end
	if not (tPlan.reset or tPlan.prep or tPlan.add or tPlan.level or tPlan.travel ~= "none") then
		return nil, "Tick at least one step."
	end
	return tPlan
end

-- The same setup typed in chat, shown so a tester can share or repeat it.
local function typed(tPlan)
	local tWords = { "/c quest setup", tostring(tPlan.quest_id) }
	if tPlan.reset then tWords[#tWords + 1] = "reset" end
	if tPlan.level == "min" then
		tWords[#tWords + 1] = "level"
	elseif tPlan.level then
		tWords[#tWords + 1] = "level " .. tPlan.level
	end
	if tPlan.prep then tWords[#tWords + 1] = "prep" end
	if tPlan.add then tWords[#tWords + 1] = "add" end
	if tPlan.travel == "giver" then tWords[#tWords + 1] = "go" end
	if tPlan.travel == "next" then tWords[#tWords + 1] = "next" end
	return table.concat(tWords, " ")
end

function FieldKit:OnRunSetup()
	local tPlan, strProblem = self:TesterPlan()
	if not tPlan then
		self:AddResult("bad", strProblem)
		return
	end
	self.bSetupRunning = true
	self.wndTester:FindChild("RunBtn"):Enable(false)
	self:AddResult("info", "Setting up quest " .. tPlan.quest_id .. " (" .. typed(tPlan) .. ")")

	self:RequestLoading(self.wndTester:FindChild("ResultsLoading"), "Setting up the quest", "quest.setup", tPlan, function(tReply)
		self.bSetupRunning = false
		self:TesterOnStatus(self.link.state)
		if tReply.ok then
			self:AddResult("good", "Ready: quest " .. tPlan.quest_id .. ".")
		elseif tReply.error and tReply.error.steps then
			self:AddResult("bad", tReply.error.message or "A step failed.")
		else
			self:AddReply(tReply, "Setup")
		end
		self:TesterRemember(tPlan)
	end, Config.SetupTimeout)
end

-- One step of a running setup, pushed by the server as soon as it is done.
function FieldKit:TesterOnSetupStep(tStep)
	local strLabel = tStep.label or tStep.step or "Step"
	if tStep.status == "skipped" then
		self:AddResult("plain", strLabel .. ": skipped.")
		return
	end
	local strKind = tStep.status == "done" and "good" or "bad"
	local tLines = tStep.lines or {}
	if #tLines == 0 then
		self:AddResult(strKind, strLabel .. (tStep.status == "done" and ": done." or ": failed."))
	end
	for _, strLine in ipairs(tLines) do
		self:AddResult(strKind, strLabel .. ": " .. strLine)
	end
end

-----------------------------------------------------------------------------------------------
-- Recent setups (kept in the client's saved settings for this character, never on the server)
-----------------------------------------------------------------------------------------------

function FieldKit:TesterRemember(tPlan)
	local tEntry = {}
	for k, v in pairs(tPlan) do
		tEntry[k] = v
	end
	tEntry.title = self.tQuestInfo and self.tQuestInfo.id == tPlan.quest_id and self.tQuestInfo.title or nil

	local tRecent = { tEntry }
	for _, tOld in ipairs(self.tRecent or {}) do
		if typed(tOld) ~= typed(tEntry) then
			tRecent[#tRecent + 1] = tOld
		end
	end
	self.tRecent = FK.Take(tRecent, Config.RecentSetups)
	self:TesterDrawRecent()
end

function FieldKit:TesterDrawRecent()
	local wndList = self.wndTester:FindChild("RecentList")
	wndList:DestroyChildren()
	for _, tEntry in ipairs(self.tRecent or {}) do
		local wndItem = Apollo.LoadForm(self.xmlDoc, "ListItem", wndList, self)
		local strTitle = tEntry.title and (" " .. tEntry.title) or ""
		local strSteps = typed(tEntry):gsub("^/c quest setup %d+ ?", "")
		FK.SetItemText(wndItem, string.format("%d%s: %s", tEntry.quest_id or 0, strTitle, strSteps))
		wndItem:SetData({ kind = "recent", entry = tEntry })
	end
	wndList:ArrangeChildrenVert(0)
end

function FieldKit:TesterApplyRecent(tEntry)
	local wnd = self.wndTester
	wnd:FindChild("QuestId"):SetText(tostring(tEntry.quest_id))
	wnd:FindChild("StepReset"):SetCheck(tEntry.reset == true)
	wnd:FindChild("StepPrep"):SetCheck(tEntry.prep == true)
	wnd:FindChild("StepAdd"):SetCheck(tEntry.add == true)
	wnd:FindChild("StepLevel"):SetCheck(tEntry.level ~= nil)
	wnd:FindChild("LevelValue"):SetText(type(tEntry.level) == "number" and tostring(tEntry.level) or "")
	wnd:FindChild("TravelNone"):SetCheck(tEntry.travel ~= "giver" and tEntry.travel ~= "next")
	wnd:FindChild("TravelGiver"):SetCheck(tEntry.travel == "giver")
	wnd:FindChild("TravelNext"):SetCheck(tEntry.travel == "next")
	self:OnLookupQuest()
end

-----------------------------------------------------------------------------------------------
-- Quick actions
-----------------------------------------------------------------------------------------------

function FieldKit:OnQuickWhy()
	local unitTarget = GameLib.GetTargetUnit()
	local strAbout = ""
	if unitTarget and unitTarget:IsValid() then
		strAbout = unitTarget:GetName() or ""
	else
		local nId = questId(self.wndTester:FindChild("QuestId"))
		strAbout = nId and tostring(nId) or ""
	end
	self:AddResult("info", "Why? " .. strAbout)
	self:RequestLoading(self.wndTester:FindChild("ResultsLoading"), nil, "why", { about = strAbout }, function(tReply) self:AddReply(tReply, "Why") end)
end

function FieldKit:OnQuickKill()
	self:RequestLoading(self.wndTester:FindChild("ResultsLoading"), nil, "target.kill", {}, function(tReply) self:AddReply(tReply, "Kill") end)
end

function FieldKit:OnQuickRevive()
	self:RequestLoading(self.wndTester:FindChild("ResultsLoading"), nil, "death.revive", {}, function(tReply) self:AddReply(tReply, "Revive") end)
end

function FieldKit:OnQuickNext()
	local nId = questId(self.wndTester:FindChild("QuestId"))
	self:RequestLoading(self.wndTester:FindChild("ResultsLoading"), nil, "tp.next", { quest_id = nId }, function(tReply) self:AddReply(tReply, "Next step") end)
end

function FieldKit:OnQuickNpc()
	local nId = questId(self.wndTester:FindChild("NpcId"))
	if not nId then
		self:AddResult("bad", "Type a creature id first.")
		return
	end
	self:RequestLoading(self.wndTester:FindChild("ResultsLoading"), nil, "tp.npc", { creature_id = nId }, function(tReply) self:AddReply(tReply, "Go to NPC") end)
end

function FieldKit:OnQuickLevel()
	local nLevel = questId(self.wndTester:FindChild("QuickLevel"))
	if not nLevel or nLevel > 50 then
		self:AddResult("bad", "Type a level from 1 to 50 first.")
		return
	end
	self:RequestLoading(self.wndTester:FindChild("ResultsLoading"), nil, "character.level", { level = nLevel }, function(tReply) self:AddReply(tReply, "Level") end)
end
