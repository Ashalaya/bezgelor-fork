-----------------------------------------------------------------------------------------------
-- Bezgelor Field Kit: the window, its two pages, and how it is opened.
--
-- Opened from the Interface Menu, with /fk (or /fieldkit), and with Ctrl+Shift+F. The Tester page
-- (Tester.lua) is shown to accounts the server lets run tester commands; the bug wizard
-- (Wizard.lua) to everyone. Everything the window does can also be typed as a /c command.
-----------------------------------------------------------------------------------------------

require "Window"
require "GameLib"
require "Apollo"

local FK = FieldKitCore
local Config = FK.Config
local FieldKit = FK.Addon

local kcrGood = "ff7fffb9"
local kcrBad = "ffff6a6a"
local kcrInfo = "ff9fe2ff"
local kcrPlain = "ffd7d7d7"

local kStatusText = {
	connecting = "Connecting to the server...",
	online = "Connected",
	offline = "Not connected",
	outdated = "Needs an update",
}

function FieldKit:new(o)
	o = o or {}
	setmetatable(o, self)
	o.tRecent = {}
	o.strHotkey = Config.DefaultHotkey
	return o
end

function FieldKit:Init()
	Apollo.RegisterAddon(self, false, "", {})
end

-- The text of a ListItem (it sits in the item's Label, inset from the button's edge).
function FK.SetItemText(wndItem, strText)
	wndItem:FindChild("Label"):SetText(strText)
end

-- Escape text for AML (MLWindow:SetAML).
function FK.Escape(str)
	str = tostring(str or "")
	return (str:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

-----------------------------------------------------------------------------------------------
-- Loading
-----------------------------------------------------------------------------------------------

function FieldKit:OnLoad()
	-- Heard from the start: the client fires CharacterCreated when ServerPlayerCreate arrives,
	-- which can be before our form has loaded (OnDocLoaded), and only once.
	Apollo.RegisterEventHandler("CharacterCreated", "OnCharacterCreated", self)
	-- Our own sprite (the title's logo) before the form that names it.
	self:LoadSprites()
	self.xmlDoc = XmlDoc.CreateFromFile("FieldKit.xml")
	self.xmlDoc:RegisterCallback("OnDocLoaded", self)
end

function FieldKit:OnDocLoaded()
	if self.xmlDoc == nil or not self.xmlDoc:IsLoaded() then
		return
	end

	self.wndMain = Apollo.LoadForm(self.xmlDoc, "FieldKitForm", nil, self)
	self.wndMain:Show(false, true)
	self.wndMain:FindChild("Title"):SetText(Config.DisplayName)
	if self.tLocation then
		self.wndMain:MoveToLocation(WindowLocation.new(self.tLocation))
	end

	self.wndTester = self.wndMain:FindChild("TesterPage")
	self.wndTesting = self.wndMain:FindChild("TestingPage")
	self.wndBug = self.wndMain:FindChild("BugPage")
	self.wndQuests = self.wndMain:FindChild("QuestsPage")
	self.wndNews = self.wndMain:FindChild("NewsPage")
	self.wndSettings = self.wndMain:FindChild("SettingsPage")

	for _, strCommand in ipairs(Config.SlashCommands) do
		Apollo.RegisterSlashCommand(strCommand, "OnSlashCommand", self)
	end

	Apollo.RegisterEventHandler("FieldKit_ToggleWindow", "OnToggle", self)
	Apollo.RegisterEventHandler("InterfaceMenuListHasLoaded", "OnInterfaceMenuListHasLoaded", self)
	Apollo.RegisterEventHandler("SystemKeyDown", "OnSystemKeyDown", self)
	Apollo.RegisterEventHandler("GameClickUnit", "OnGameClickUnit", self)
	Apollo.RegisterEventHandler("WindowManagementReady", "OnWindowManagementReady", self)
	-- The reward data arriving (Settings.lua): a definite 0 closes a Welcome window still open.
	Apollo.RegisterEventHandler("DailyLoginUpdate", "OnDailyLoginUpdate", self)
	-- The quest log changes: known issues are asked for again (Tracker.lua).
	Apollo.RegisterEventHandler("QuestInit", "OnQuestLogChanged", self)
	Apollo.RegisterEventHandler("QuestStateChanged", "OnQuestLogChanged", self)
	Apollo.RegisterEventHandler("QuestTrackedChanged", "OnQuestLogChanged", self)
	-- The objective tracker hands addons the window for their section.
	Apollo.RegisterEventHandler("ObjectiveTrackerLoaded", "OnObjectiveTrackerLoaded", self)
	self:OnInterfaceMenuListHasLoaded()

	if self.link then
		self.link:Stop() -- a link replaced here leaves no timer running, and the new one starts again
		self.bLinkStarted = false
	end
	self.link = FK.Link.New(self)
	-- Each part on its own: one that fails is reported (Errors.lua) and the rest, and the link,
	-- still start.
	local Errors = FK.Errors
	Errors.Call("OnDocLoaded: RetestInit", self.RetestInit, self)
	Errors.Call("OnDocLoaded: TesterInit", self.TesterInit, self)
	Errors.Call("OnDocLoaded: TestingInit", self.TestingInit, self)
	Errors.Call("OnDocLoaded: WizardInit", self.WizardInit, self)
	Errors.Call("OnDocLoaded: TrackerInit", self.TrackerInit, self)
	Errors.Call("OnDocLoaded: QuestsInit", self.QuestsInit, self)
	Errors.Call("OnDocLoaded: NewsInit", self.NewsInit, self)
	Errors.Call("OnDocLoaded: SettingsInit", self.SettingsInit, self)
	Errors.Call("OnDocLoaded: WelcomeWindow", self.WelcomeHook, self)
	Errors.Call("OnDocLoaded: WelcomeWindow applied", self.WelcomeApply, self)
	Errors.Call("OnDocLoaded: LogoInit", self.LogoInit, self)
	Errors.Call("OnDocLoaded: ShowPage", self.ShowPage, self, "bug")
	self:OnLinkStatus("connecting")
	if self.tShownError then
		self:DrawStatusLine()
	end
	self:LinkStartWhenReady()
end

-- Is the character in the world, so the channel can be joined? GameLib.IsCharacterLoaded() turns
-- true only when loading has finished (0x1406f6800: the connection state is 0x7f), seconds after
-- CharacterCreated; the shipped XPBar takes a player unit as the sign instead.
function FieldKit:IsCharacterReady()
	if self.bCharacterCreated then
		return true
	end
	if GameLib.IsCharacterLoaded and GameLib.IsCharacterLoaded() then
		return true
	end
	return GameLib.GetPlayerUnit ~= nil and GameLib.GetPlayerUnit() ~= nil
end

-- Start the link once the character is in: now, or on a one-second check until it is (so a
-- CharacterCreated that came before we were listening cannot leave the link unstarted).
function FieldKit:LinkStartWhenReady()
	if self.bLinkStarted or not self.link then
		return
	end
	if self:IsCharacterReady() then
		self.bLinkStarted = true
		if self.timerLinkWait then
			self.timerLinkWait:Stop()
			self.timerLinkWait = nil
		end
		self.link:Start()
	elseif not self.timerLinkWait then
		self.link:Note("Waiting for the character to enter the world.")
		self.timerLinkWait = ApolloTimer.Create(1.0, true, "OnLinkWaitTick", self)
	end
end

function FieldKit:OnLinkWaitTick()
	self:LinkStartWhenReady()
end

function FieldKit:OnCharacterCreated()
	self.bCharacterCreated = true
	if not self.link then
		return -- before OnDocLoaded: it starts the link
	end
	if not self.bLinkStarted then
		self:LinkStartWhenReady()
	else -- once started, Start joins again only when the link is offline (Link:Start)
		self.link:Start()
	end
	-- The stock tracker and menus may have loaded after us.
	self:TrackerHook()
	-- The Welcome window may be open already (it opens on this same event, possibly first).
	FK.Errors.Call("OnCharacterCreated: WelcomeWindow", self.WelcomeHook, self)
	FK.Errors.Call("OnCharacterCreated: WelcomeWindow applied", self.WelcomeApply, self)
end

function FieldKit:OnInterfaceMenuListHasLoaded()
	Event_FireGenericEvent("InterfaceMenuList_NewAddOn", Config.DisplayName, { "FieldKit_ToggleWindow", "", Config.MenuIcon })
end

function FieldKit:OnWindowManagementReady()
	Event_FireGenericEvent("WindowManagementRegister", { strName = Config.DisplayName })
	Event_FireGenericEvent("WindowManagementAdd", { wnd = self.wndMain, strName = Config.DisplayName })
end

-----------------------------------------------------------------------------------------------
-- Saved settings: recent setups per character, the window's place and the hotkey per account.
-- Nothing of this goes to the server.
-----------------------------------------------------------------------------------------------

function FieldKit:OnSave(eLevel)
	if eLevel == GameLib.CodeEnumAddonSaveLevel.Character then
		return { tRecent = self.tRecent, nVersion = 1 }
	elseif eLevel == GameLib.CodeEnumAddonSaveLevel.Account then
		local tLocation = self.wndMain and self.wndMain:GetLocation():ToTable() or self.tLocation
		-- Errors not yet sent (Errors.lua), for the next hello the server answers.
		return { tLocation = tLocation, strHotkey = self.strHotkey, tErrors = FK.Errors.Save(), tSettings = self:SettingsSave(), nVersion = 1 }
	end
end

function FieldKit:OnRestore(eLevel, tData)
	if type(tData) ~= "table" then
		return
	end
	if eLevel == GameLib.CodeEnumAddonSaveLevel.Character and type(tData.tRecent) == "table" then
		self.tRecent = tData.tRecent
		if self.wndTester then
			self:TesterDrawRecent()
		end
	elseif eLevel == GameLib.CodeEnumAddonSaveLevel.Account then
		self.tLocation = tData.tLocation
		if self.wndMain and self.tLocation then
			self.wndMain:MoveToLocation(WindowLocation.new(self.tLocation))
		end
		if type(tData.strHotkey) == "string" and #tData.strHotkey == 1 then
			self.strHotkey = tData.strHotkey
		end
		FK.Errors.Restore(tData.tErrors)
		self:SettingsRestore(tData.tSettings)
		if self.wndSettings then
			self:SettingsDraw()
		end
	end
end

-----------------------------------------------------------------------------------------------
-- Opening and closing
-----------------------------------------------------------------------------------------------

-- /fk opens the window; /fk bug the bug wizard; /fk test the tester page; /fk quests the Quests
-- page; /fk why asks about your target; /fk key <letter> sets the hotkey; /fk retry reconnects.
function FieldKit:OnSlashCommand(strCommand, strArgs)
	local strWord, strRest = (strArgs or ""):match("^%s*(%S*)%s*(.-)%s*$")
	strWord = (strWord or ""):lower()

	if strWord == "bug" then
		self:Open("bug")
	elseif strWord == "quests" or strWord == "quest" then
		self:Open("quests")
	elseif strWord == "why" then
		self:QuestsWhyTarget()
	elseif strWord == "test" or strWord == "tester" then
		self:Open("tester")
	elseif strWord == "plan" or strWord == "testing" then
		self:Open("testing")
	elseif strWord == "news" then
		self:Open("news")
	elseif strWord == "settings" or strWord == "set" then
		self:Open("settings")
	elseif strWord == "retry" then
		self.tShownError = nil
		self.link:Retry()
		self:Open()
	elseif strWord == "key" and strRest and #strRest == 1 and strRest:match("%a") then
		self.strHotkey = strRest:upper()
		self:Open()
		self:AddResult("info", "The Field Kit now opens with Ctrl+Shift+" .. self.strHotkey .. ".")
	else
		self:Toggle()
	end
end

function FieldKit:OnSystemKeyDown(nKey)
	if Apollo.IsControlKeyDown() and Apollo.IsShiftKeyDown() and nKey == string.byte(self.strHotkey) then
		self:Toggle()
	end
end

function FieldKit:OnToggle()
	self:Toggle()
end

function FieldKit:Toggle()
	if self.wndMain:IsShown() then
		self.wndMain:Close()
	else
		self:Open()
	end
end

function FieldKit:Open(strPage)
	self:LinkStartWhenReady()
	if strPage then
		self:ShowPage(strPage)
	elseif not self.bPageChosen then
		-- The window opens on News for everyone: the fixes and release notes first.
		self:ShowPage("news")
	end
	self.wndMain:Invoke()
	self.wndMain:ToFront()
end

function FieldKit:OnClose()
	self.wndMain:Close()
end

function FieldKit:OnWindowClosed()
	self:WizardStopPicking()
end

-- Does the server let this account run tester commands?
function FieldKit:IsTester()
	return self:TesterAccess() == "allowed"
end

-- What the server said about tester commands: "unknown" until it has answered the hello (the tab
-- shows, disabled, saying so), then "allowed" or "denied" (the tab is hidden).
function FieldKit:TesterAccess()
	local tHello = self.link and self.link:Hello()
	if tHello == nil then
		return "unknown"
	end
	return tHello.gm == true and "allowed" or "denied"
end

function FieldKit:ShowPage(strPage)
	if strPage == "tester" and not self:IsTester() then
		strPage = "bug"
	end
	if strPage == "testing" and not self:TestingAllowed() then
		strPage = "bug"
	end
	self.strPage = strPage
	self.wndTester:Show(strPage == "tester")
	self.wndTesting:Show(strPage == "testing")
	self.wndQuests:Show(strPage == "quests")
	self.wndBug:Show(strPage == "bug")
	self.wndNews:Show(strPage == "news")
	self.wndSettings:Show(strPage == "settings")
	self.wndMain:FindChild("TabTester"):SetCheck(strPage == "tester")
	self.wndMain:FindChild("TabTesting"):SetCheck(strPage == "testing")
	self.wndMain:FindChild("TabQuests"):SetCheck(strPage == "quests")
	self.wndMain:FindChild("TabBug"):SetCheck(strPage == "bug")
	self.wndMain:FindChild("TabNews"):SetCheck(strPage == "news")
	self.wndMain:FindChild("TabSettings"):SetCheck(strPage == "settings")
	if strPage == "quests" then
		self:QuestsDrawList()
	elseif strPage == "testing" then
		self:TestingOpen()
	elseif strPage == "news" then
		-- A fresh list each time the tab opens: a message from an earlier answer is not kept.
		self.strNewsMessage = nil
		self:NewsOpen()
	end
end

local kstrTesterWaiting = "Waiting for the server: testers' quest setup appears here once connected."
local kstrTesterTip = "Testers: set a quest up (reset, level, add, go to its giver) and the quick actions"

-- The tabs side by side: News, Tester and Testing (testers only), Quests, Report a bug, Settings. The Tester
-- tab shows, disabled and saying why, until the server has answered; it stays for testers and
-- goes for everyone else.
local kstrTabArt = { first = "BK3:btnMetal_TabMainLeft", middle = "BK3:btnMetal_TabMainMid", last = "BK3:btnMetal_TabMainRight" }

function FieldKit:LayoutTabs(strAccess)
	local bTesterTab = strAccess ~= "denied"
	local tTabs = { "TabNews", "TabQuests", "TabBug", "TabSettings" }
	if bTesterTab then
		table.insert(tTabs, 2, "TabTester")
	end
	-- Testing: only when the server's hello says tests.list is allowed (no waiting placeholder).
	local bTestingTab = self:TestingAllowed()
	if bTestingTab then
		table.insert(tTabs, bTesterTab and 3 or 2, "TabTesting")
	end
	local nCount = #tTabs
	local wndWait = self.wndMain:FindChild("TabTesterWaiting")
	for i, strName in ipairs(tTabs) do
		local tPoints = { (i - 1) / nCount, 0, i / nCount, 0 }
		local tOffsets = { i == 1 and 24 or 0, 100, i == nCount and -24 or 0, 146 } -- 46 px tall, as the pages below expect
		local wndTab = self.wndMain:FindChild(strName)
		wndTab:SetAnchorPoints(unpack(tPoints))
		wndTab:SetAnchorOffsets(unpack(tOffsets))
		-- Six tabs are narrower: a smaller font keeps "Report a bug" inside its tab.
		pcall(wndTab.SetFont, wndTab, nCount >= 6 and "CRB_Button" or "CRB_ButtonHeader")
		wndTab:ChangeArt(i == 1 and kstrTabArt.first or (i == nCount and kstrTabArt.last or kstrTabArt.middle))
		if strName == "TabTester" then
			-- Behind the tab: a disabled button may not show its own tooltip.
			wndWait:SetAnchorPoints(unpack(tPoints))
			wndWait:SetAnchorOffsets(unpack(tOffsets))
		end
	end
	self.wndMain:FindChild("TabTesting"):Show(bTestingTab)
	local wndTester = self.wndMain:FindChild("TabTester")
	wndTester:Show(bTesterTab)
	wndTester:Enable(strAccess == "allowed")
	wndTester:SetTooltip(strAccess == "allowed" and kstrTesterTip or kstrTesterWaiting)
	wndWait:Show(strAccess == "unknown")
end

function FieldKit:OnTabTester()
	self.bPageChosen = true
	self:ShowPage("tester")
end

function FieldKit:OnTabTesting()
	self.bPageChosen = true
	self:ShowPage("testing")
end

function FieldKit:OnTabBug()
	self.bPageChosen = true
	self:ShowPage("bug")
end

function FieldKit:OnTabNews()
	self.bPageChosen = true
	self:ShowPage("news")
end

function FieldKit:OnTabSettings()
	self.bPageChosen = true
	self:ShowPage("settings")
end

-----------------------------------------------------------------------------------------------
-- The link to the server
-----------------------------------------------------------------------------------------------

-- The client calls these for the link (Link:Handler): its one-second timer, the channel's join
-- result and the server's messages. They are the addon's own, so the client finds the addon by
-- the table (as for every event of every shipped addon), and guarded like every other call.
function FieldKit:OnLinkTick()
	if self.link then
		self.link:OnTick()
	end
end

function FieldKit:OnLinkJoinResult(channel, eResult)
	if self.link then
		self.link:OnJoinResult(channel, eResult)
	end
end

function FieldKit:OnLinkMessage(channel, strMessage, strSender)
	if self.link then
		self.link:OnMessage(channel, strMessage, strSender)
	end
end

function FieldKit:OnLinkStatus(strState, strDetail)
	self.strLinkState, self.strLinkDetail = strState, strDetail
	if strState == "online" then
		self:ErrorsSendSaved()
	end
	if not self.wndMain then
		return
	end
	local wndFooter = self.wndMain:FindChild("Footer")
	self:DrawStatusLine()
	wndFooter:FindChild("RetryBtn"):Show(strState == "offline" or strState == "outdated")

	local bTester = self:IsTester()
	self:LayoutTabs(self:TesterAccess())
	if not bTester and self.strPage == "tester" then
		self:ShowPage("bug")
	end
	if not self:TestingAllowed() and self.strPage == "testing" then
		self:ShowPage("bug")
	end
	self:TesterOnStatus(strState)
	self:TestingOnStatus(strState)
	self:WizardOnStatus(strState)
	self:QuestsOnStatus(strState)
	if strState == "online" then
		self:TrackerHook()
		self:TrackerRefreshKnown()
	end
end

function FieldKit:OnRetry()
	self.tShownError = nil
	self.link:Retry()
end

-- The footer's one status line: the state, and while connecting which attempt it is on. Every
-- step the link took is in its tooltip (Link:Note).
-- An error the addon caught (Errors.lua) takes the line, in red, until the next Retry; the state
-- is then in the tooltip, which always has the link's steps.
function FieldKit:DrawStatusLine()
	if not self.wndMain then
		return
	end
	local strState, strDetail = self.strLinkState or "connecting", self.strLinkDetail
	local strText = kStatusText[strState] or strState
	if strState == "online" and strDetail then
		strText = strText .. " as " .. strDetail
	elseif strDetail then
		strText = strText .. ": " .. strDetail
	elseif strState == "connecting" and self.link and (self.link.attempts or 0) > 0 then
		strText = string.format("%s (attempt %d of %d)", strText, self.link.attempts, Config.JoinAttempts)
	end
	local tTip = {}
	local tError = self.tShownError
	if tError then
		tTip[#tTip + 1] = FK.Errors.Line(tError)
		tTip[#tTip + 1] = "While: " .. tostring(tError.step) .. (tError.count > 1 and string.format(" (%d times)", tError.count) or "")
		if tError.stack then
			tTip[#tTip + 1] = tError.stack
		elseif not tError.debug then
			tTip[#tTip + 1] = "(no stack: this game has no debug.traceback)"
		end
		tTip[#tTip + 1] = tError.sent and "Sent to the server as report " .. tostring(tError.sent) .. "."
			or "Kept; it goes to the server once connected."
		tTip[#tTip + 1] = ""
		tTip[#tTip + 1] = "Connection: " .. strText
	end
	local tPace = self.link and self.link.pace
	if tPace then
		tTip[#tTip + 1] = string.format("Send budget: %d bytes, %d waiting", math.floor(tPace.capacity or 0), tPace.waiting or 0)
		if tPace.history and #tPace.history > 0 then
			tTip[#tTip + 1] = "Budget each second: " .. table.concat(tPace.history, ", ")
		end
	end
	tTip[#tTip + 1] = "What the link did:"
	for _, strNote in ipairs(self.tLinkNotes or {}) do
		tTip[#tTip + 1] = strNote
	end
	local wndStatus = self.wndMain:FindChild("Footer"):FindChild("StatusText")
	if tError then
		wndStatus:SetText(FK.Errors.Line(tError))
		wndStatus:SetTextColor(kcrBad)
	else
		wndStatus:SetText(strText)
		wndStatus:SetTextColor(strState == "online" and kcrGood or (strState == "connecting" and kcrInfo or kcrBad))
	end
	wndStatus:SetTooltip(table.concat(tTip, "\n"))
end

function FieldKit:OnLinkNote(strText, tNotes)
	self.tLinkNotes = tNotes
	self:DrawStatusLine()
end

-- Once a second, from the link's tick: the send budget line in the tooltip.
function FieldKit:OnLinkPace(tPace)
	self:LoadingTick()
	self:DrawStatusLine()
end

-----------------------------------------------------------------------------------------------
-- Loading lines: one helper for every place that waits for a request (the News page, My reports,
-- the report's send, the Quests and Tester answers). Each is a window of its page, hidden at rest
-- (FieldKit.xml, the *Loading windows: the stock spinner and a line of text). It shows from the request until its callback runs, so the
-- reply, an error and the timeout all clear it. The link's one-second tick (OnLinkPace) moves its
-- dots; when the head of the outbox has waited over kLoadingWaitAfter for the game's send budget, it
-- says how long the game is likely to take: the pacer's debt over the refill rate (Link.lua).
-----------------------------------------------------------------------------------------------

local kLoadingWaitAfter = 2000 -- ms
local kBytesPerSecond = 100 -- the game's upload refill (Link.lua, knBucketRate)

-- The text of one loading line now: its label with 1 to 3 dots, or the waiting wording.
function FieldKit:LoadingText(tLoad, nNow)
	local tPace = self.link and self.link.pace or {}
	if (tPace.waiting or 0) > 0 and tPace.since and nNow - tPace.since > kLoadingWaitAfter then
		local nSeconds = math.ceil(math.max(0, tPace.debt or 0) / kBytesPerSecond)
		return string.format("Waiting for the game to send (about %d s)...", nSeconds)
	end
	return tLoad.label .. string.rep(".", tLoad.dots)
end

-- A loading line is a window of the page: its stock spinner (LoadSpin) and its text (LoadText).
function FieldKit:LoadingDraw(tLoad)
	tLoad.wnd:FindChild("LoadText"):SetText(self:LoadingText(tLoad, FK.Now()))
	tLoad.wnd:Show(true)
end

-- Sends a request and shows strLabel (default "Loading") in wndLine until its callback runs.
-- fnDone(reply) is called after the line is cleared. Returns what Link:Request returns.
function FieldKit:RequestLoading(wndLine, strLabel, op, args, fnDone, nTimeout)
	local tLoad = { wnd = wndLine, label = strLabel or "Loading", dots = 1 }
	self.tLoads = self.tLoads or {}
	table.insert(self.tLoads, tLoad)
	self:LoadingDraw(tLoad)
	return self.link:Request(op, args, function(tReply)
		self:LoadingEnd(tLoad)
		if fnDone then
			fnDone(tReply)
		end
	end, nTimeout)
end

-- Forgets a finished request; its line is hidden unless another request still waits on it.
function FieldKit:LoadingEnd(tLoad)
	local tLoads = self.tLoads or {}
	for i, tOther in ipairs(tLoads) do
		if tOther == tLoad then
			table.remove(tLoads, i)
			break
		end
	end
	for _, tOther in ipairs(tLoads) do
		if tOther.wnd == tLoad.wnd then
			return
		end
	end
	tLoad.wnd:FindChild("LoadText"):SetText("")
	tLoad.wnd:Show(false)
end

-- Once a second: the dots move on every line still waiting.
function FieldKit:LoadingTick()
	for _, tLoad in ipairs(self.tLoads or {}) do
		tLoad.dots = tLoad.dots % 3 + 1
		self:LoadingDraw(tLoad)
	end
end

-----------------------------------------------------------------------------------------------
-- Errors (Errors.lua): shown on the status line, sent when online, else kept for the next hello
-----------------------------------------------------------------------------------------------

function FieldKit:ErrorsShow(tRecord)
	self.tShownError = tRecord
	self:DrawStatusLine()
end

-- Send one error to the server, if it is online and takes them; true when the request went.
function FieldKit:ErrorsSend(tRecord)
	if tRecord.sending or tRecord.sent or not (self.link and self.link:IsOnline() and self.link:Allows("client.error")) then
		return false
	end
	tRecord.sending = true
	-- A small record: a message over about 100 bytes overdraws the game's upload budget and holds
	-- every later request back (Link.lua, "Sending"). The whole stack stays in the footer tooltip.
	local function Cut(strText, nMax)
		strText = tostring(strText or "")
		if #strText > nMax then
			strText = strText:sub(1, nMax - 3) .. "..."
		end
		return strText
	end
	local tArgs = {
		version = tRecord.version,
		message = Cut(tRecord.message, 100),
		where = Cut(tRecord.where, 40),
		step = Cut(tRecord.step, 30),
		count = tRecord.count,
		debug = tRecord.debug,
		restored = tRecord.restored,
		trimmed = true,
	}
	while #FK.Json.Encode({ v = 1, id = 99999, op = "client.error", args = tArgs }) > 240 and #tArgs.message > 13 do
		tArgs.message = Cut(tArgs.message, #tArgs.message - 10)
	end
	local id = self.link:Request("client.error", tArgs, function(tReply)
		tRecord.sending = nil
		if tReply.ok then
			tRecord.sent = tReply.data and tReply.data.report_id or true
			FK.Errors.Sent(tRecord)
		end
		if tRecord == self.tShownError then
			self:DrawStatusLine()
		end
	end, nil, false, { background = true })
	return id ~= nil
end

-- After a hello the server answered: the errors kept since the last one.
function FieldKit:ErrorsSendSaved()
	for _, tRecord in ipairs(FK.Errors.Save()) do
		self:ErrorsSend(tRecord)
	end
end

function FieldKit:OnLinkPush(strEvent, tData)
	if strEvent == "setup.step" then
		self:TesterOnSetupStep(tData)
	elseif strEvent == "bug.status" then
		self:WizardOnStatusPush(tData)
		if not self.wndMain:IsShown() then
			Event_FireGenericEvent("InterfaceMenuList_AlertAddOn", Config.DisplayName, { true, "A bug report you sent has news.", 1 })
		end
	end
end

-----------------------------------------------------------------------------------------------
-- The results area (tester page): the server's answers, newest last.
-----------------------------------------------------------------------------------------------

-- strKind: "good", "bad", "info" or "plain".
function FieldKit:AddResult(strKind, strText)
	local wndList = self.wndMain:FindChild("Results")
	if not wndList then
		return
	end
	local crText = (strKind == "good" and kcrGood) or (strKind == "bad" and kcrBad) or (strKind == "info" and kcrInfo) or kcrPlain
	local wndLine = Apollo.LoadForm(self.xmlDoc, "ResultLine", wndList, self)
	wndLine:SetAML(string.format('<P Font="CRB_InterfaceSmall" TextColor="%s">%s</P>', crText, FK.Escape(strText)))
	wndLine:SetHeightToContentHeight()

	local tChildren = wndList:GetChildren()
	while #tChildren > Config.MaxResultLines do
		tChildren[1]:Destroy()
		table.remove(tChildren, 1)
	end
	wndList:ArrangeChildrenVert(0)
	wndList:SetVScrollPos(wndList:GetVScrollRange())
end

-- Show a reply: its lines in green, or its error in red.
function FieldKit:AddReply(tReply, strWhat)
	if tReply.ok then
		local tLines = tReply.lines or {}
		if #tLines == 0 then
			self:AddResult("good", (strWhat or "Done") .. ".")
		end
		for _, strLine in ipairs(tLines) do
			self:AddResult("good", strLine)
		end
	else
		local tError = tReply.error or {}
		local tLines = tError.lines
		if type(tLines) == "table" and #tLines > 0 then
			for _, strLine in ipairs(tLines) do
				self:AddResult("bad", strLine)
			end
		else
			self:AddResult("bad", (strWhat and (strWhat .. ": ") or "") .. (tError.message or "That did not work."))
		end
	end
end

function FieldKit:OnClearResults()
	self.wndMain:FindChild("Results"):DestroyChildren()
end

-----------------------------------------------------------------------------------------------
-- The title: our logo (FieldKitSprites.xml) in place of the words, upright, inside the window.
-- Apollo.DoesSpriteExist looks in this add-on's own sprites (0x14011b020) and says whether the
-- sprite file was read; it does not wait for the texture. (Apollo.IsSpriteLoaded is true only once
-- the texture has finished loading in the background (0x14011aeb0, 0x1400fe1f0), so asked as the
-- form loads it is false: the old corner badge asked it and hid itself.) Without our sprite the
-- title is the words, as before.
-----------------------------------------------------------------------------------------------

local kstrLogoSprite = "BezgelorFieldKit_Logo"

-- Read the sprite file: by its name in our folder, as the shipped NonCombatCastBar does (the client
-- tries the name, then the add-on's folder and the name); failing that, from the Addons folder.
function FieldKit:LoadSprites()
	pcall(Apollo.LoadSprites, "FieldKitSprites.xml")
	if not self:LogoSpriteExists() then
		pcall(Apollo.LoadSprites, "BezgelorFieldKit\\FieldKitSprites.xml")
	end
end

function FieldKit:LogoSpriteExists()
	if type(Apollo.DoesSpriteExist) ~= "function" then
		return false
	end
	local bOk, bExists = pcall(Apollo.DoesSpriteExist, kstrLogoSprite)
	return bOk and bExists == true
end

function FieldKit:LogoInit()
	self.bLogo = self:LogoSpriteExists()
	self.wndMain:FindChild("Logo"):Show(self.bLogo)
	self.wndMain:FindChild("Title"):Show(not self.bLogo)
end

-----------------------------------------------------------------------------------------------
-- The one instance
-----------------------------------------------------------------------------------------------

-- Every function the client calls by name is an On... method: run each through Errors.Call, so
-- an error is shown and reported instead of stopping the addon (Errors.lua).
FK.Errors.GuardHandlers(FieldKit)

local FieldKitInst = FieldKit:new()
FK.Errors.fnShow = function(tRecord)
	FieldKitInst:ErrorsShow(tRecord)
end
FK.Errors.fnSend = function(tRecord)
	return FieldKitInst:ErrorsSend(tRecord)
end
FieldKitInst:Init()
