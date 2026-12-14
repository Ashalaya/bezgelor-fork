-----------------------------------------------------------------------------------------------
-- Bezgelor Field Kit: the Testing tab.
--
-- The test plan of the release (docs/design/field-kit-testing.md), for accounts the server lets
-- test. The list shows only the cases that still need your result, the most important first (P1).
-- Pick a case: its setup lines are listed, each with Set up (the server runs that line as if you
-- had typed it, with its own permission check), then Pass, Fail or Comment with a few words. A
-- case you have reported leaves your list. A Fail files a normal bug report with where you are and
-- your quests. The same as typing
--   /c test list | /c test setup <case> <step> <line> | /c test report <case> pass|fail|comment [words]
-- The add-on never sends a command and keeps nothing of the plan: the server holds it.
-----------------------------------------------------------------------------------------------

require "Window"

local FK = FieldKitCore
local FieldKit = FK.Addon

local kcrGood, kcrBad, kcrPlain = "ff7fff8c", "ffff6f6f", "ffd7d7d7"
local knFallbackNote = 500

function FieldKit:TestingInit()
	self.tTests = { cases = {}, byKey = {} }
	self.strTestKey = nil
	self.bTestBusy = false
end

-- Does the server let this account test? (The hello's op list; the server checks every request again.)
function FieldKit:TestingAllowed()
	return self.link ~= nil and self.link:Allows("tests.list")
end

function FieldKit:TestingOnStatus(strState)
	if strState ~= "online" then
		self.tTests = { cases = {}, byKey = {} }
		self.strTestKey = nil
	end
	self:TestingDrawButtons()
end

-- The page opened (or the tab pressed): ask the server for this account's list.
function FieldKit:TestingOpen()
	self:TestingReload()
end

-- The cases come sorted by priority from the server; sorted again here by priority, then key, so
-- the order does not depend on it.
local function sortedCases(tCases)
	local tList = {}
	for _, tCase in ipairs(tCases or {}) do
		tList[#tList + 1] = tCase
	end
	table.sort(tList, function(a, b)
		if (a.priority or 9) ~= (b.priority or 9) then
			return (a.priority or 9) < (b.priority or 9)
		end
		return tostring(a.key) < tostring(b.key)
	end)
	return tList
end

function FieldKit:TestingReload(strMessage)
	self:RequestLoading(self.wndTesting:FindChild("TestsLoading"), "Loading the test plan", "tests.list", {}, function(tReply)
		if not tReply.ok then
			self:TestingSetHint((tReply.error and tReply.error.message) or "The test plan could not be loaded. Try the tab again in a moment.")
			self.tTests = { cases = {}, byKey = {} }
			self:TestingDrawList()
			return
		end
		local tData = tReply.data or {}
		local tCases = sortedCases(tData.cases)
		local tByKey = {}
		for _, tCase in ipairs(tCases) do
			tByKey[tCase.key] = tCase
		end
		self.tTests = { cases = tCases, byKey = tByKey, plan = tData.plan, title = tData.title, maxNote = tData.max_note }
		if self.strTestKey and not tByKey[self.strTestKey] then
			self.strTestKey = nil
		end
		if not tData.plan then
			self:TestingSetHint("No test plan is active on this server.")
		elseif #tCases == 0 then
			self:TestingSetHint((tData.title or "The test plan") .. ": nothing needs your result. Thank you!")
		else
			self:TestingSetHint(string.format("%s: %d case%s need your result.", tData.title or "The test plan", #tCases, #tCases == 1 and "" or "s"))
		end
		self:TestingDrawList()
		self:TestingDrawSteps()
		if strMessage then
			self:TestingMessage("good", strMessage)
		end
	end)
end

function FieldKit:TestingSetHint(strText)
	self.wndTesting:FindChild("TestsHint"):SetText(strText or "")
end

-- One line under the buttons: the last answer, in green or red.
function FieldKit:TestingMessage(strKind, strText)
	local wnd = self.wndTesting:FindChild("TestsMessage")
	local crText = strKind == "good" and kcrGood or (strKind == "bad" and kcrBad or kcrPlain)
	wnd:SetAML(string.format('<P Font="CRB_InterfaceSmall" TextColor="%s">%s</P>', crText, FK.Escape(strText or "")))
end

-----------------------------------------------------------------------------------------------
-- The list and the picked case
-----------------------------------------------------------------------------------------------

function FieldKit:TestingDrawList()
	local wndList = self.wndTesting:FindChild("TestsList")
	wndList:DestroyChildren()
	for _, tCase in ipairs(self.tTests.cases) do
		local wndItem = Apollo.LoadForm(self.xmlDoc, "ListItem", wndList, self)
		FK.SetItemText(wndItem, string.format("P%s  %s  %s", tostring(tCase.priority or "?"), tostring(tCase.key), tostring(tCase.title or "")))
		wndItem:SetCheck(tCase.key == self.strTestKey)
		wndItem:SetData({ kind = "testcase", key = tCase.key })
	end
	wndList:ArrangeChildrenVert(0)
	self:TestingDrawButtons()
end

-- A click on a case (routed from OnListItem): that case is picked, the others are not.
function FieldKit:TestingOnListItem(wndControl, tData)
	for _, wndOther in ipairs(self.wndTesting:FindChild("TestsList"):GetChildren()) do
		wndOther:SetCheck(wndOther == wndControl)
	end
	self.strTestKey = tData.key
	self:TestingMessage("plain", "")
	self:TestingDrawSteps()
	self:TestingDrawButtons()
end

local function addText(wndList, xmlDoc, owner, strAML)
	local wndLine = Apollo.LoadForm(xmlDoc, "ResultLine", wndList, owner)
	wndLine:SetAML(strAML)
	wndLine:SetHeightToContentHeight()
	return wndLine
end

local function para(strText, strColor, bBold)
	return string.format('<P Font="%s" TextColor="%s">%s</P>', bBold and "CRB_InterfaceSmall_B" or "CRB_InterfaceSmall", strColor or kcrPlain, FK.Escape(strText))
end

-- The picked case: its words, then each step with a row per command line, then what to check.
function FieldKit:TestingDrawSteps()
	local wndList = self.wndTesting:FindChild("TestsSteps")
	wndList:DestroyChildren()
	local tCase = self.strTestKey and self.tTests.byKey[self.strTestKey]
	if not tCase then
		addText(wndList, self.xmlDoc, self, para("Pick a case above.", kcrPlain))
		wndList:ArrangeChildrenVert(0)
		return
	end
	local strHead = string.format("P%s  %s: %s", tostring(tCase.priority or "?"), tostring(tCase.key), tostring(tCase.title or ""))
	addText(wndList, self.xmlDoc, self, para(strHead, "ffffffff", true))
	if type(tCase.who) == "string" and tCase.who ~= "" then
		addText(wndList, self.xmlDoc, self, para("Who: " .. tCase.who))
	end
	for nStep, tStep in ipairs(tCase.steps or {}) do
		addText(wndList, self.xmlDoc, self, para(string.format("%d. %s", nStep, tostring(tStep.label or "")), "ffffffff", true))
		for nLine, strCommand in ipairs(tStep.commands or {}) do
			local wndRow = Apollo.LoadForm(self.xmlDoc, "TestLineRow", wndList, self)
			wndRow:FindChild("LineText"):SetAML(para("/c " .. tostring(strCommand)))
			wndRow:FindChild("LineBtn"):SetData({ key = tCase.key, step = nStep, line = nLine })
			wndRow:FindChild("LineBtn"):Enable(not self.bTestBusy)
		end
		if type(tStep.check) == "string" and tStep.check ~= "" then
			addText(wndList, self.xmlDoc, self, para("Check: " .. tStep.check))
		end
	end
	wndList:ArrangeChildrenVert(0)
end

function FieldKit:TestingDrawButtons()
	if not self.wndTesting then
		return
	end
	local bOnline = self.link ~= nil and self.link:IsOnline()
	local bPicked = bOnline and self.strTestKey ~= nil and not self.bTestBusy
	for _, strName in ipairs({ "TestPassBtn", "TestFailBtn", "TestCommentBtn" }) do
		self.wndTesting:FindChild(strName):Enable(bPicked)
	end
	for _, wndRow in ipairs(self.wndTesting:FindChild("TestsSteps"):GetChildren()) do
		local wndBtn = wndRow:FindChild("LineBtn")
		if wndBtn then
			wndBtn:Enable(bOnline and not self.bTestBusy)
		end
	end
end

-----------------------------------------------------------------------------------------------
-- Set up, and the result
-----------------------------------------------------------------------------------------------

-- Set up: the server runs the line as typed. Its answer is in the chat log, where the command's own
-- words appear; here the line that ran, or why it did not.
function FieldKit:OnTestLine(wndHandler, wndControl)
	local tData = wndControl:GetData()
	if type(tData) ~= "table" or self.bTestBusy then
		return
	end
	self.bTestBusy = true
	self:TestingDrawButtons()
	self:RequestLoading(self.wndTesting:FindChild("TestsLoading"), "Setting up", "tests.setup", { case = tData.key, step = tData.step, line = tData.line }, function(tReply)
		self.bTestBusy = false
		self:TestingDrawButtons()
		if tReply.ok then
			local strCommand = tReply.data and tReply.data.command or "the line"
			self:TestingMessage("good", "Ran " .. strCommand .. ". Its answer is in your chat log.")
		else
			self:TestingMessage("bad", (tReply.error and tReply.error.message) or "The setup failed.")
		end
	end, FK.Config.SetupTimeout)
end

local function noteText(self)
	local strNote = (self.wndTesting:FindChild("TestsNote"):GetText() or ""):match("^%s*(.-)%s*$")
	local nMax = self.tTests.maxNote or knFallbackNote
	if #strNote > nMax then
		strNote = strNote:sub(1, nMax)
	end
	return strNote
end

function FieldKit:TestingReport(strVerdict, bNeedsWords)
	local strKey = self.strTestKey
	if not strKey or self.bTestBusy then
		return
	end
	local strNote = noteText(self)
	if bNeedsWords and strNote == "" then
		self:TestingMessage("bad", strVerdict == "fail" and "Say what happened in a few words, then press Fail." or "Type your comment first.")
		return
	end
	self.bTestBusy = true
	self:TestingDrawButtons()
	self:RequestLoading(self.wndTesting:FindChild("TestsLoading"), "Saving your result", "tests.report", { case = strKey, verdict = strVerdict, note = strNote }, function(tReply)
		self.bTestBusy = false
		if not tReply.ok then
			self:TestingDrawButtons()
			self:TestingMessage("bad", (tReply.error and tReply.error.message) or "The result could not be saved.")
			return
		end
		local strSaid = (tReply.lines and tReply.lines[1]) or (strKey .. ": " .. strVerdict .. " recorded.")
		if tReply.lines and tReply.lines[2] then
			strSaid = strSaid .. " " .. tReply.lines[2]
		end
		-- A Pass or a Fail takes the case off this list; a Comment is not a result, the case stays.
		if strVerdict ~= "comment" then
			self.strTestKey = nil
			self.wndTesting:FindChild("TestsNote"):SetText("")
		end
		self:TestingReload(strSaid)
	end)
end

function FieldKit:OnTestPass()
	self:TestingReport("pass", false)
end

function FieldKit:OnTestFail()
	self:TestingReport("fail", true)
end

function FieldKit:OnTestComment()
	self:TestingReport("comment", true)
end
