# Server feature guide

[← Index](index.md) · [Events](events.md)

For server-emulator developers: per gameplay feature, how the retail UI drives it — what the player does, which Lua API calls send which client messages, which server messages the client handler turns into which Lua events, and what the window needs before it works. Message names follow NexusForever's `GameMessageOpcode` where known; unnamed ids appear as `Msg_0xNNN`. Throughout, "NF" means [NexusForever](https://github.com/NexusForever/NexusForever): its message names and models are what this guide builds on, and a note such as "NF ClientFoo" credits the NexusForever name for a message.

Tables marked "(depth)" come from static analysis of the shipped 64-bit client (see [README](README.md#method)). Depth 0–1 means the handler fires the event itself or in its direct callee; 2–3 means through helper calls.

## Contents

- [NPC interactions (how service windows open and close)](#npc-interactions)
- [Mail (mailbox, inbox, compose, attachments, COD)](#mail)
- [Housing (residence, decor, plugs, remodel, neighbors, communities, visiting)](#housing)
- [Guilds, Circles, Communities, Warparties and Arena Teams (GuildLib)](#guilds)
- [Crafting (tradeskills, schematics, circuit and coordinate crafting, talents, trainer, runecrafting)](#crafting)
- [Marketplace (commodity exchange, item auction house, CREDD exchange, listings)](#marketplace)
- [Matchmaking: queues, role check, ready/join, match lifecycle, vote kick/surrender, replacements](#matchmaking)
- [Duels](#duels)
- [Storefront: catalog, purchase, currencies, history, loyalty and signature](#storefront)
- [Account items: account inventory, pending claims, gifts, entitlements, CREDD redeem, service tokens, daily login](#account-items)
- [Costumes: holo-wardrobe, mannequins, dyes, unlock and forget](#costumes)
- [Achievements](#achievements)
- [Challenges](#challenges)
- [Contracts (PvE/PvP contract board)](#contracts)
- [Reward tracks (RewardTrackLib): Loyalty, Challenge, Contract tracks](#reward-track)
- [Public events: trackers, stats, votes, dungeon medals](#public-events)
- [Loot: need-vs-greed rolls, master loot, bind-on-pickup confirm, loot notifications](#loot)
- [Friends, Rivals, Ignore, Account Friends and /who](#friends)
- [Groups: invites, join requests, ready check, roles, leadership, loot/instance settings](#groups)
- [Player-to-player trading](#trading)
- [NPC Vendor (buy, sell, buyback, repair)](#vendor)
- [NPC dialog flow and quest accept/complete/share](#quests-dialog)
- [Character progression: titles, paths, abilities/AMPs, Primal Matrix, level-up unlocks, reputation](#character-progression)

<a id="npc-interactions"></a>
## NPC interactions: how service windows open and close

The client owns the interaction state. When the player activates an NPC, the client's interaction dispatcher `SetInteraction(unit, type, sendToServer)` closes whatever interaction was open (firing its close event), sends `ClientEntityInteract` (0x7EA) `{unitId, type}` to the server, and then **opens the window itself** by firing the open event below. The server does not have to send anything for these windows to appear. It only has to supply the data the window reads (bank contents, mail list, commodity info, and so on) and answer the window's requests.

`ServerInteractionChange` (0x237, a single unit id) makes the client call the dispatcher with type 0x65 (none) **if that unit is the current interaction**. It closes the window. The same close path is also reached from: `ServerShowInstanceGameModeDialog` (0x164), `ServerDialogStart` (0x357), `ServerDialogEnd` (0x358), `ServerMarketplaceStatus` (0x640), `ServerEntityDeathState` (0x88C), `ServerVendorItemsUpdated` (0x90B).

Types with no open event (vendor, quest/talk-to dialogs, crafting station, settler improvement) wait for a server reply before anything opens. Vendors open on `ServerVendorItemsUpdated` (`InvokeVendorWindow`), dialogs on `ServerDialogStart` (`Dialog_ShowState`).

Closing from the UI goes through Lua globals such as `Event_CancelMail()` (the window's close button or Escape). Each checks that the current interaction has its type and then calls the dispatcher with type 0x65 and sendToServer set. The close event fires and the client sends **`ClientEntityInteract` with unit id 0 and type 0x65**. A server should treat that as "interaction ended" rather than as an interaction with unit 0.

| Type | NexusForever `InteractionType` | Open event (fired by client) | Close event | Lua close function |
|---|---|---|---|---|
| 0x08 | HousingGuildBroker | *(server reply opens it)* | [HousingGuildNeighborhoodBrokerClose](events/H.md#ev-housingguildneighborhoodbrokerclose) |  |
| 0x0B | QuestReward | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x0C | QuestInstant | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x0D | QuestNewMain | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x0E | QuestNewMain2 | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x0F | QuestNewMain3 | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x10 | QuestNew | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x11 | QuestNewTradeskill | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x12 | QuestNewPVP | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x13 | QuestNewRepeatable | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x1D | ScientistActivate | *(server reply opens it)* |  | [`Event_CancelExperimentation`](libraries/Global.md#fn-event-cancelexperimentation) |
| 0x1E | SettlerImprovement | *(server reply opens it)* | [SettlerHubClose](events/S.md#ev-settlerhubclose) | [`Event_CancelSettlerHub`](libraries/Global.md#fn-event-cancelsettlerhub) |
| 0x24 | InstancePortal | *(server reply opens it)* | [HideInstanceGameModeDialog](events/H.md#ev-hideinstancegamemodedialog) |  |
| 0x25 | TalkTo | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x28 | ConvertItem | [ResourceConversionOpen](events/R.md#ev-resourceconversionopen) | [ResourceConversionClose](events/R.md#ev-resourceconversionclose) | [`Event_CancelConverting`](libraries/Global.md#fn-event-cancelconverting) |
| 0x29 | ConvertRep | [ResourceConversionOpen](events/R.md#ev-resourceconversionopen) | [ResourceConversionClose](events/R.md#ev-resourceconversionclose) |  |
| 0x2A | Trainer | [ToggleAbilitiesWindow](events/T.md#ev-toggleabilitieswindow) | [AbilitiesWindowClose](events/A.md#ev-abilitieswindowclose) | [`Event_CancelTraining`](libraries/Global.md#fn-event-canceltraining) |
| 0x2B | TradeskillTrainer | [InvokeTradeskillTrainerWindow](events/I.md#ev-invoketradeskilltrainerwindow) | [CloseTradeskillTrainerWindow](events/C.md#ev-closetradeskilltrainerwindow) | [`Event_CloseTradeskillTrainerWindow`](libraries/Global.md#fn-event-closetradeskilltrainerwindow), [`Event_CancelTradeskillTraining`](libraries/Global.md#fn-event-canceltradeskilltraining) |
| 0x2C | CraftingStation | *(server reply opens it)* | [CraftingStationClose](events/C.md#ev-craftingstationclose) | [`Event_CancelCrafting`](libraries/Global.md#fn-event-cancelcrafting) |
| 0x2D | Shuttle | [InvokeShuttlePrompt](events/I.md#ev-invokeshuttleprompt) | [ShuttlePromptClose](events/S.md#ev-shuttlepromptclose) |  |
| 0x2E | FlightPathSettler | *(server reply opens it)* | [TaxiWindowClose](events/T.md#ev-taxiwindowclose) |  |
| 0x2F | FlightPathNew | [InvokeTaxiWindow](events/I.md#ev-invoketaxiwindow) | [TaxiWindowClose](events/T.md#ev-taxiwindowclose) |  |
| 0x30 | FlightPath | [InvokeTaxiWindow](events/I.md#ev-invoketaxiwindow) | [TaxiWindowClose](events/T.md#ev-taxiwindowclose) | [`Event_CancelTaxiVendor`](libraries/Global.md#fn-event-canceltaxivendor) |
| 0x31 | Vendor | *(server reply opens it)* | [CloseVendorWindow](events/C.md#ev-closevendorwindow) | [`Event_CloseVendorWindow`](libraries/Global.md#fn-event-closevendorwindow), [`Event_CancelVending`](libraries/Global.md#fn-event-cancelvending) |
| 0x33 | QuestGiving | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x3D | QuestReceiving | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x3E | QuestGivingTradeskill | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x3F | QuestReceivingTradeskill | *(server reply opens it)* | [Dialog_Close](events/D.md#ev-dialog-close) |  |
| 0x41 | Mannequin | [MannequinWindowOpen](events/M.md#ev-mannequinwindowopen) | [MannequinWindowClose](events/M.md#ev-mannequinwindowclose) |  |
| 0x42 | Bank | [ShowBank](events/S.md#ev-showbank) | [HideBank](events/H.md#ev-hidebank) | [`Event_CloseBankWindow`](libraries/Global.md#fn-event-closebankwindow), [`Event_CancelBanking`](libraries/Global.md#fn-event-cancelbanking) |
| 0x43 | SharedRealmBank | [ShowRealmBank](events/S.md#ev-showrealmbank) | [HideRealmBank](events/H.md#ev-hiderealmbank) | [`Event_CloseRealmBankWindow`](libraries/Global.md#fn-event-closerealmbankwindow), [`Event_CancelRealmBanking`](libraries/Global.md#fn-event-cancelrealmbanking) |
| 0x44 | Mail | [MailBoxActivate](events/M.md#ev-mailboxactivate) | [MailBoxDeactivate](events/M.md#ev-mailboxdeactivate) | [`Event_CancelMail`](libraries/Global.md#fn-event-cancelmail) |
| 0x45 | Dye | [ShowDye](events/S.md#ev-showdye) | [HideDye](events/H.md#ev-hidedye) | [`Event_CancelDyeWindow`](libraries/Global.md#fn-event-canceldyewindow) |
| 0x46 | GuildRegistrar | [GuildRegistrarOpen](events/G.md#ev-guildregistraropen) | [GuildRegistrarClose](events/G.md#ev-guildregistrarclose) | [`Event_CancelGuildRegistration`](libraries/Global.md#fn-event-cancelguildregistration) |
| 0x47 | WarPartyRegistrar | [WarPartyRegistrarOpen](events/W.md#ev-warpartyregistraropen) | [WarPartyRegistrarClose](events/W.md#ev-warpartyregistrarclose) |  |
| 0x48 | GuildBank | [GuildBankerOpen](events/G.md#ev-guildbankeropen) | [GuildBankerClose](events/G.md#ev-guildbankerclose) | [`Event_CancelGuildBank`](libraries/Global.md#fn-event-cancelguildbank) |
| 0x49 | WarPartyBank | [WarPartyBankerOpen](events/W.md#ev-warpartybankeropen) | [WarPartyBankerClose](events/W.md#ev-warpartybankerclose) | [`Event_CancelWarpartyBank`](libraries/Global.md#fn-event-cancelwarpartybank) |
| 0x4B | CommodityMarketplace | [ToggleMarketplaceWindow](events/T.md#ev-togglemarketplacewindow) | [MarketplaceWindowClose](events/M.md#ev-marketplacewindowclose) | [`Event_CancelCommodities`](libraries/Global.md#fn-event-cancelcommodities) |
| 0x4C | ItemAuctionhouse | [ToggleAuctionWindow](events/T.md#ev-toggleauctionwindow) | [AuctionWindowClose](events/A.md#ev-auctionwindowclose) | [`Event_CancelAuctionhouse`](libraries/Global.md#fn-event-cancelauctionhouse) |
| 0x4F | EngravingStation | [TradeskillEngravingStationOpen](events/T.md#ev-tradeskillengravingstationopen) | [TradeskillEngravingStationClose](events/T.md#ev-tradeskillengravingstationclose) | [`Event_CancelEngravingStation`](libraries/Global.md#fn-event-cancelengravingstation) |
| 0x50 | HousingMannequin | [HousingMannequinOpen](events/H.md#ev-housingmannequinopen) | [HousingMannequinClose](events/H.md#ev-housingmannequinclose) | [`Event_CancelHousingMannequin`](libraries/Global.md#fn-event-cancelhousingmannequin) |
| 0x51 | CityDirections | *(server reply opens it)* | [CityDirectionsClose](events/C.md#ev-citydirectionsclose) | [`Event_CancelCityDirections`](libraries/Global.md#fn-event-cancelcitydirections) |
| 0x52 | CREDDExchange | [ToggleCREDDExchangeWindow](events/T.md#ev-togglecreddexchangewindow) | [CREDDExchangeWindowClose](events/C.md#ev-creddexchangewindowclose) | [`Event_CancelCREDDExchange`](libraries/Global.md#fn-event-cancelcreddexchange) |
| 0x54 | CommunityRegistrar | [CommunityRegistrarOpen](events/C.md#ev-communityregistraropen) | [CommunityRegistrarClose](events/C.md#ev-communityregistrarclose) | [`Event_CancelCommunityRegistration`](libraries/Global.md#fn-event-cancelcommunityregistration) |
| 0x55 | ContractBoard | [ContractBoardOpen](events/C.md#ev-contractboardopen) | [ContractBoardClose](events/C.md#ev-contractboardclose) | [`Event_CancelContractBoard`](libraries/Global.md#fn-event-cancelcontractboard) |
| 0x56 | Barber | [BarberOpen](events/B.md#ev-barberopen) | [BarberClose](events/B.md#ev-barberclose) | [`Event_CancelBarber`](libraries/Global.md#fn-event-cancelbarber) |
| 0x57 | MasterCraftsman | [MasterCraftsmanOpen](events/M.md#ev-mastercraftsmanopen) | [MasterCraftsmanClose](events/M.md#ev-mastercraftsmanclose) | [`Event_CancelMasterCraftsman`](libraries/Global.md#fn-event-cancelmastercraftsman) |

<a id="mail"></a>
## Mail (mailbox, inbox, compose, attachments, COD)

*API:* [MailSystemLib](libraries/MailSystemLib.md)
*Addons:* [Mail](addons/Mail.md)

### UI flow

1. Login/zone: server pushes mail list (ServerMailAvailable) -> client fills MailSystemLib inbox and fires AvailableMail(arMail, bIsNewMail) (inferred; trace shows only ItemDeprecationAlert, depth 3, for ServerMailAvailable) -> Mail plays new-mail sound if bIsNewMail and updates unread badge (counts GetMessageInfo().bIsRead == false)
2. Player opens the window remotely with the ToggleMailWindow keybind -> PopulateList() from GetInbox(). Taking anything, COD and attachments stay disabled because AtMailbox() is false.
3. Player right-clicks a mailbox NPC (interaction type 0x44) -> client sends ClientEntityInteract and fires MailBoxActivate itself (traced) -> Mail:OpenMailWindow -> PopulateList()
4. Player opens a message -> MailReceived window -> messages queued in timer and MailSystemLib.MarkMultipleMessagesAsRead(arMail) called (client message presumably ClientMailOpen, inferred; msg:MarkAsRead is traced to ClientMailOpen) -> MailRead(strMailId) refreshes the row
5. Take single attachment -> msg:TakeAttachment(nServerIndex) -> ClientMailTakeAttachment (traced) -> server replies ServerMailTakeAttachment -> MailResult(eResult) + RefreshMail(strMailId) (traced) -> row and open message refresh
6. Take money -> msg:TakeMoney() -> ClientMailTakeCash (traced) -> ServerMailResult -> MailResult + RefreshMail (traced)
7. Take all (one message) -> msg:TakeAllAttachments(); bulk -> MailSystemLib.TakeAllAttachmentsFromMultipleMessages(arMail) after confirm dialog (presumably ClientMailTakeAllFromSelection, inferred from NF name)
8. COD: message with monCod > 0 and attachments shows COD frame; Accept enabled only if cash >= monCod and AtMailbox() -> msg:PayCoD() -> ClientMailPayCod (traced) -> RefreshMail clears Mail.strPendingCOD; Reject -> msg:ReturnToSender() -> ClientMailReturn (traced)
9. Return -> msg:ReturnToSender() -> ClientMailReturn (traced) (enabled only when bIsReturnable)
10. Delete -> msg:DeleteMessage() or bulk MailSystemLib.DeleteMultipleMessages(arMail) after confirm (presumably ClientMailDelete, inferred) -> server sends ServerMailUnavailable -> UnavailableMail(arMailIds) (traced) -> rows destroyed
11. Compose -> fill To/Realm(prefilled GameLib.GetRealmName())/Subject/Body, optionally drag tradeable items (locks inventory slot) and set gift or COD money and delivery speed -> Send button is an ActionConfirmButton with CodeEnumConfirmButtonType.SendMail(to, realm, subject, body, arAttachments, eSpeed, monCoD, monGift); the client sends the request itself (presumably ClientMailSend, inferred)
12. Send result -> button fires EmailSent(bSuccess) -> compose window closes only when bSuccess; failures come back as MailResult(eResult) -> error popup with the GenericError_Mail_* string
13. Reply (character mail only) -> opens compose prefilled with sender, 'Re:' subject and quoted body
14. Walking away/interacting elsewhere -> ServerInteractionChange -> MailBoxDeactivate (traced) -> compose UpdateControls() disables attachments/COD/money since AtMailbox() is now false

### Implementation notes

- Result codes for MailResult are GameLib.CodeEnumGenericError values: Mail_CannotFindPlayer, Mail_FailedToCreate, Mail_InsufficientFunds, Mail_MailBoxOutOfRange, Mail_UniqueExists, Mail_NoAttachment, Player_CannotWhileInCombat, Mail_Busy, Mail_DoesNotExist, Mail_CannotDelete, Mail_InvalidInventorySlot, Mail_CannotTransferItem, Mail_InvalidText, Mail_CanNotHaveCoDAndGift, Mail_CannotMailSelf, Mail_CannotReturn, Item_InventoryFull, MissingEntitlement, Mail_Squelched, Mail_LevelRequirement, Mail_CannotSendAttachments; unknown codes are silently ignored
- After every take/pay operation send ServerMailTakeAttachment or ServerMailResult so the client fires RefreshMail; the UI relies on it (timer comment: 'UpdateControl handles changes to message if it occurs') and on updated GetMessageInfo() data (attachment removed, monGift zeroed, monCod zeroed)
- Attachment take uses the attachment's nServerIndex, not its UI position; keep indexes stable per message
- Client-side gates (server must still validate): attachments only at a mailbox; max 10 attachments; only IsAlwaysTradeable/IsAccountTradeable items; COD requires attachments; gift vs COD are mutually exclusive in the UI (radio); body and subject must be non-empty and pass profanity filter; sender must afford GetSendCost; VIP money limited by GetMoneyTradeLimit; Chat privilege restriction blocks sending
- Delivery speeds are MailSystemLib.MailDeliverySpeed_Instant / _Hour / _Day (default Hour); speeds are only selectable when there are attachments
- fExpirationTime is days remaining as a float (UI shows minutes/hours under 1 day, warns under 16/11 days, 'Expired' when negative); bNoExpiry hides it
- eSenderType controls icons and reply: EmailType_GMMail (sorted first), EmailType_Creature (NPC), EmailType_Character (only one that can be replied to)
- Delete button on an individual message is enabled only with zero attachments (and hidden gift); bulk delete only for mail without gift, attachments or COD - server should still reject deleting mail with contents (Mail_CannotDelete)
- Mailbox proximity is purely the interaction state: send MailBoxDeactivate trigger (ServerInteractionChange) when the player leaves range so the UI re-disables at-mailbox actions

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerMailItemDeprecation` (0x566) | [ItemDeprecationAlert](events/I.md#ev-itemdeprecationalert) (2) |
| `ServerMailResult` (0x5A2) | [MailResult](events/M.md#ev-mailresult) (1), [RefreshMail](events/R.md#ev-refreshmail) (2) |
| `ServerMailAvailable` (0x5A3) | [ItemDeprecationAlert](events/I.md#ev-itemdeprecationalert) (3) |
| `ServerMailUnavailable` (0x5A7) | [UnavailableMail](events/U.md#ev-unavailablemail) (1) |
| `ServerMailTakeAttachment` (0x5A8) | [MailResult](events/M.md#ev-mailresult) (1), [RefreshMail](events/R.md#ev-refreshmail) (2) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientMailDelete` (0x11E) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientMailOpen` (0x122) | `MailSystemLib:MarkAsRead` (1) |
| `ClientMailPayCod` (0x123) | `MailSystemLib:PayCoD` (1) |
| `ClientMailReturn` (0x124) | `MailSystemLib:ReturnToSender` (1) |
| `ClientMailTakeAllFromSelection` (0x125) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientMailTakeAttachment` (0x126) | `MailSystemLib:TakeAttachment` (1) |
| `ClientMailTakeCash` (0x127) | `MailSystemLib:TakeMoney` (1) |
| `ClientMailSend` (0x168) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [AlertMailInfo](events/A.md#ev-alertmailinfo) | Fires when the player gets new mail. | client-internal |  |
| [AvailableMail](events/A.md#ev-availablemail) | Fires mail is added to the player's inbox. | inferred from naming | (inferred) ServerMailAvailable |
| [GenericEvent_ReportPlayerMail](events/G.md#ev-genericevent-reportplayermail) | *(not in the client docs)* | addon (Lua generic event) |  |
| [MailAddAttachment](events/M.md#ev-mailaddattachment) | Fires whenever the player right clicks an item in their inventory to attach it to a mail message. | client-internal |  |
| [MailBoxActivate](events/M.md#ev-mailboxactivate) | Fires whenever the player interacts with a mailbox. | client (NPC interaction) | NPC interaction Mail open |
| [MailBoxDeactivate](events/M.md#ev-mailboxdeactivate) | Fires whenever the player is interacting with a mailbox and interacts with another targets or moves far enough away from the mailbox. | client (NPC interaction) | NPC interaction Mail close |
| [MailRead](events/M.md#ev-mailread) | Fires whenever the player opens a piece of mail that was previously unread. | client-internal |  |
| [MailResult](events/M.md#ev-mailresult) | Fires whenever an error is thrown when the player attempts to perform a mail action | traced (direct) | ServerMailResult, ServerMailTakeAttachment |
| [MailWindowHasBeenClosed](events/M.md#ev-mailwindowhasbeenclosed) | *(not in the client docs)* | addon (Lua generic event) |  |
| [MailWindowHasBeenToggled](events/M.md#ev-mailwindowhasbeentoggled) | *(not in the client docs)* | addon (Lua generic event) |  |
| [RefreshMail](events/R.md#ev-refreshmail) | Fires whenever the player removes money or items attached to a piece of mail. | traced (indirect) | ServerMailResult, ServerMailTakeAttachment |
| [ToggleMailWindow](events/T.md#ev-togglemailwindow) | Fires whenever the player presses the key bound to Mail. This event is only handled by the player who pressed the key. | client-internal |  |
| [UnavailableMail](events/U.md#ev-unavailablemail) | Fires whenever a piece of mail is deleted or the player reports a piece of mail as spam. | traced (direct) | ServerMailUnavailable |

### What the UI waits for

- MailBoxActivate: opens the window in 'at mailbox' mode (client-fired on interaction 0x44)
- MailBoxDeactivate: re-evaluates compose controls (fired by ServerInteractionChange)
- AvailableMail(arMail, bIsNewMail): new/updated messages present in GetInbox(); repopulates list or just updates badge when hidden
- UnavailableMail(arMailIds): removes messages (deleted/returned/expired)
- RefreshMail(strMailId): a message changed (attachment/money taken, COD paid); refreshes row and open read window
- MailRead(strMailId): message marked read; refreshes row
- MailResult(eResult): error popup; eResult is a GameLib.CodeEnumGenericError Mail_* value
- EmailSent(bSuccess): fired on the SendMail confirm button; closes compose on success
- MailAddAttachment(nInventoryLoc): add an item (e.g. from bag right-click) to the open compose window
- PlayerCurrencyChanged / MoneyTradeLimitChanged / AccountPrivilegeRestrictionUpdate: recompute send button state

### Player actions

- MailSystemLib.GetInbox(): client cache of mail objects
- MailSystemLib.AtMailbox(): true while a mailbox interaction is active
- MailSystemLib.MarkMultipleMessagesAsRead(arMail): mark read (ClientMailOpen, inferred; msg:MarkAsRead is traced to it)
- MailSystemLib.DeleteMultipleMessages(arMail) / msg:DeleteMessage(): delete (ClientMailDelete, inferred)
- MailSystemLib.TakeAllAttachmentsFromMultipleMessages(arMail) / msg:TakeAllAttachments(): take all (ClientMailTakeAllFromSelection, inferred)
- msg:TakeAttachment(nServerIndex): ClientMailTakeAttachment (traced)
- msg:TakeMoney(): ClientMailTakeCash (traced)
- msg:PayCoD(): ClientMailPayCod (traced)
- msg:ReturnToSender(): ClientMailReturn (traced)
- ActionConfirmButton SetActionData(CodeEnumConfirmButtonType.SendMail, ...): sends the mail (ClientMailSend, inferred)
- MailSystemLib.GetSendCost(eSpeed, arAttachments): client-side cost preview used to gate Send
- MailSystemLib.GetNameCharacterLimit / GetRealmCharacterLimit / GetSubjectCharacterLimit / GetMessageCharacterLimit / GetAttachmentMaxCount: input limits
- MailSystemLib.GetItemFromInventoryId(loc), unit:LockInventorySlot / UnlockInventorySlot: attachment bookkeeping

<a id="housing"></a>
## Housing (residence, decor, plugs, remodel, neighbors, communities, visiting)

*API:* [HousingLib](libraries/HousingLib.md), [Residence](libraries/Residence.md), [Decor](libraries/Decor.md), [HousingPlot](libraries/HousingPlot.md)
*Addons:* [Housing](addons/Housing.md), [HousingAlerts](addons/HousingAlerts.md), [NeighborList](addons/NeighborList.md)

### UI flow

1. Player enters a housing world -> server sends residence data (ServerHousingResidences -> HousingPropertiesRecieved, ServerHousingPlots -> HousingPlotsRecieved, ServerHousingBasics -> HousingBasicsUpdated/HousingPrivacyUpdated; all traced) -> client fires HousingPanelControlOpen(idPropertyInfo, idZone, bPlayerIsInside) (traced from ServerHousingOwnership, depth 2) -> Decorate/Landscape/Remodel/List record zone and inside/outside state; HousingRemodel shows header with property name, Settings (owner) or TeleportHome (visitor)
2. Residence has no name -> HousingNamePropertyOpen -> rename popup (free first time) -> residence:RenameProperty(name) (ClientHousingRenameProperty, traced) -> HousingResult
3. Edit mode: HUD toggle -> HousingLib.SetEditMode(true) (ClientHousingEditMode, traced); HousingEnterEditMode / HousingExitEditMode keep buttons in sync
4. Decor from crate: HousingButtonCrate -> list from GetResidence():GetDecorCrateList() -> select -> PreviewCrateDecor(idLow, idHi) spawns a local preview -> move/rotate (decor:Translate/Rotate, HousingLib.SetControlMode) -> HousingFreePlaceDecorPlaced/HousingHookDecorPlaced validate (ValidatePlacement, decor limit) -> Place -> decor:Place() -> ClientHousingDecorUpdate (traced) -> server applies and sends decor update -> HousingMyResidenceDecorChanged(decor) -> list refresh, or HousingResult(name, eResult) on failure
5. Decor from vendor: HousingButtonVendor -> GetDecorCatalogList() -> preview with optional colour shift (GetDecorColorOptions/GetDecorColorPrice) -> Buy places directly via decor:Place(), or 'buy to crate' via HousingLib.PurchaseDecorIntoCrate(idInfo) (message not traced)
6. Existing decor: select placed decor -> move -> Place (ClientHousingDecorUpdate); Crate -> decor:Crate() (ClientHousingDecorUpdate, traced); Link/Unlink for decor hierarchies (Link traced to ClientHousingDecorUpdate); delete -> decor:DestroyDecor() or residence:DestroyDecorFromCrate(idLow, idHi); donate -> residence:DonateDecorToCommunityFromCrate (ClientHousingCommunityDonate, inferred)
7. Drag inventory decor item onto Decorate window -> HousingLib.AddItemToCrate(invLoc) -> ClientHousingAddItemToCrate (traced)
8. Decor list: HousingButtonList -> GetResidence():GetPlacedDecorList() -> Recall All (if HousingLib.CanCrateAllDecor()) -> HousingLib.CrateAllDecor() -> ClientHousingCrateAllDecor (traced)
9. Plugs: HousingButtonLandscape -> HousingLib.RequestVendorList() -> ClientHousingVendorList (traced) -> ServerHousingVendorList -> HousingVendorListRecieved (traced) -> GetVendorList() populates; select plot -> plot:PlacePlug(idItem, false) -> if occupied client fires HousingConfirmReplace(idPlot, idPlug, bFromCrate) -> confirm -> PlacePlug(idItem, true) (ClientHousingPlugUpdate, traced) -> HousingBuildStarted(nPlot) -> HousingPlotsRecieved / HousingBuildComplete(nPlot)
10. Plug maintenance: plot:RemovePlug(), plot:RepairPlug() (enabled when NeedsRepair or inactive with costs met), HousingLib.SetPlugRotation(iPlot, eFacing) (all traced to ClientHousingPlugUpdate)
11. Remodel exterior: HousingButtonRemodel -> tabs from GetRemodelRoofList/WallpaperExterior/Entry/Door/SkyExterior/MusicExterior/Ground -> preview via residence:PreviewResidenceBakedDecor -> Accept -> residence:ModifyResidenceDecor(roof, wall, entry, door, sky, music, ground) (ClientHousingRemodel, inferred) -> HousingPropertiesRecieved refreshes
12. Remodel interior: residence:PurchaseInteriorWallpaper(wallpaper, floor, ceiling, trim, lighting, music) / RemoveInteriorWallpaper(eType) (ClientHousingChangeInteriorWallpaper, traced)
13. Property settings (owner): SetResidencePrivacyLevel(level) -> ClientHousingResidencePrivacyLevel (traced) -> ServerHousingBasics -> HousingPrivacyUpdated/HousingBasicsUpdated (traced); SetGroundClutterHidden / SetSkyplotsHidden -> ClientHousingFlagsUpdate (traced); SetNeighborHarvestSplit / SetNeighborGardenSplit (not traced)
14. Visiting: Random list -> RequestRandomResidenceList() -> ClientHousingRequestRandomResidenceList (traced) -> ServerHousingRandomResidenceList -> HousingRandomResidenceListRecieved (traced) -> GetRandomResidenceList(); communities -> RequestRandomCommunityList() -> ClientHousingRequestRandomCommunityList (traced) -> ServerHousingRandomCommunityList -> HousingRandomCommunityListReceived (traced) -> GetRandomCommunityList()
15. Visit actions RequestVisitPlayer(name) / RequestRandomVisit(nId) / RequestVisitCommunityByName(name) / RequestRandomCommunityVisit(nId) / RequestCommunityVisit() -> ClientHousingVisit (traced); RequestTakeMeHome() -> ClientHousingTakeMeHome (traced) -> server moves player (ServerChangeWorld -> HousingPanelControlClose, traced) -> new residence -> HousingPanelControlOpen; failures -> HousingResult Visit_Private / Visit_Ignored / Visit_InvalidWorld / Visit_Failed
16. Neighbors: Social panel Neighbors tab -> GetNeighborList(); NeighborInviteByName(name) -> opcode 0x512 (traced) -> target gets HousingNeighborInviteRecieved(strInviter) (traced from ServerHousingNeighbourInviteReceived) -> NeighborInviteAccept()/NeighborInviteDecline() -> opcode 0x513 (traced) -> ServerHousingResult -> HousingNeighborInviteAccepted/Declined (traced) + ServerHousingNeighbourUpdate -> HousingNeighborUpdate/HousingNeighborsLoaded (traced)
17. Neighbor management: NeighborSetPermission(nId, Roommate|Normal) -> ClientHousingNeighbourSetPermission (traced); NeighborEvict(nId) (context menu) -> ClientHousingNeighbourEvict (traced); VisitNeighborResidence(nId) (message not traced)
18. Community: create at Community Registrar (interaction 0x54 -> CommunityRegistrarOpen) -> service-token prompt CodeEnumConfirmButtonType.PurchaseCommunity -> GuildResult; then Remodel 'Community settings' -> guild:RequestMembers() + RequestCommunityPlacedResidencesList() -> ClientHousingRequestCommunityPlacedResidencesList (traced) -> HousingCommunityPlacedResidencesListRecieved(tList) (inferred from ServerHousingPlacedResidencesList)
19. Community plots: ReserveCommunityPlot(idx) / ReserveCommunityPlot(-1) / RemoveCommunityPlotReservation(name) -> ClientGuildOperation op 41 / op 42 (traced); RequestCommunityPlacement(idx) -> ClientHousingRequestCommunityPlacement (traced); RequestCommunityRemoveResidence() -> ClientHousingCommunityRemoval (traced); SetCommunityPrivacyLevel(Private|Public) -> ClientHousingCommunityPrivacyLevel (traced); rename via service-token prompt RenameCommunity -> ServerHousingCommunityRename -> CommunityRenameResult(nResult) (traced)
20. Every failure/notification -> ServerHousingResult -> HousingResult(strName, eResult) (traced) -> HousingAlerts posts to System chat unless a window intercepted it (NeighborList, via HousingResultInterceptRequest)

### Implementation notes

- HousingLib.GetResidence() must be valid whenever the client fires HousingPanelControlOpen in a housing world; HousingDecorate:PrepUi dereferences it unguarded (GetResidence():IsWarplotResidence())
- Result enum is HousingLib.HousingResult_*: Decor_* (PrereqNotMet, CannotCreateDecor, CannotModifyDecor, CannotDeleteDecor, InvalidDecor, InvalidPosition, CannotAfford, ExceedsDecorLimit, CouldNotValidate, MustBeUnique, CannotOwnMore), Plug_* (PrereqNotMet, InvalidPlug, CannotAfford, ModifyFailed, MustBeUnique, NotActive, CannotRotate), Neighbor_* (Success, RequestTimedOut, RequestAccepted, RequestDeclined, PlayerNotFound, PlayerNotOnline, PlayerNotAHomeowner, PlayerDoesntExist, InvalidNeighbor, AlreadyNeighbors, NoPendingInvite, InvitePending, PlayerWrongFaction, Full, PlayerIsIgnored, IgnoredByPlayer, MissingEntitlement, PrivilegeRestricted), Visit_* (Private, Ignored, InvalidWorld, Failed), plus Success, Failed, InvalidPermissions, InvalidResidence, InvalidResidenceName, MustHaveResidenceName, InsufficientFunds, CommunityNotFound, Mannequin_NotEmpty
- Every decor/plug/remodel window resets its preview on any HousingResult, so always send ServerHousingResult (or a decor/plot update) in response to edits, including successes
- Client-side gates (server must still validate): decor placement validity (ValidatePlacement), placed-decor caps GetCurrentMaxPlacedDecorExterior/Interior, owned-decor cap GetMaxOwnedDecor (affected by reward property ExtraDecorSlots), vendor affordability, Renown for property rename (HousingLib.PropertyRenameCost, free when unnamed), name validity IsTextValid(HousingResidenceName)
- Remodel/landscape buttons are disabled for non-owners on non-warplot residences (HousingLib.IsOnMyResidence()); Remodel also needs plot 1 not building and GetBakedDecorDetails() non-empty
- Decor ids are 64-bit split into nDecorId/nDecorIdHi (crate entries tDecorItems[]); PreviewCrateDecor/DestroyDecorFromCrate take (idLow, idHi)
- Neighbor invites are stateful on the server: NeighborInviteAccept/Decline carry no target, so keep one pending invite per player; HousingResult Neighbor_* uses strName for the other party
- fLastOnline == 0 means online for neighbors (same convention as friends and guild roster); otherwise it is days as a float
- NeighborPermissionLevel: Normal, Roommate, Account; Account-level entries cannot be modified in the UI
- Neighbors tab in Social panel only appears for HousingLib.IsResidenceOwner() players
- Community plots are 5 per community (UI loops Plot1..Plot5); tPlotInfo.strReservedBy drives reserve/revoke buttons together with guild rank permissions bCanReserveCommunityPlot / bCanRemoveCommunityPlotReservation
- Teleport home is disabled when the player is already on their community and their residence is placed there (IsOnMyCommunity() and IsMyResidenceOnCommunity())
- HousingDatachron depends on the legacy Datachron_LoadHousingContent event and g_wndDatachron; the active HUD uses HousingButton* generic events

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerHousingBasics` (0x10E) | [HousingBasicsUpdated](events/H.md#ev-housingbasicsupdated) (1), [HousingPrivacyUpdated](events/H.md#ev-housingprivacyupdated) (1) |
| `ServerHousingCommunityRename` (0x24D) | [CommunityRenameResult](events/C.md#ev-communityrenameresult) (1) |
| `ServerHousingPlacedResidencesList` (0x4DD) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerHousingResidenceDecor` (0x4DE) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerHousingResidences` (0x4DF) | [HousingPropertiesRecieved](events/H.md#ev-housingpropertiesrecieved) (1) |
| `ServerHousingPlots` (0x4E1) | [HousingPlotsRecieved](events/H.md#ev-housingplotsrecieved) (1) |
| `ServerHousingHarvestItemsSentToOwner` (0x4FE) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerHousingDefaultResidenceNameUpdate` (0x501) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerHousingNeighbourhoods` (0x506) | [HousingNeighborhoodRecieved](events/H.md#ev-housingneighborhoodrecieved) (1) |
| `ServerHousingNeighbours` (0x507) | [HousingNeighborsLoaded](events/H.md#ev-housingneighborsloaded) (1) |
| `ServerHousingVendorList` (0x508) | [HousingVendorListRecieved](events/H.md#ev-housingvendorlistrecieved) (1) |
| `ServerHousingNeighbourInviteReceived` (0x514) | [HousingNeighborInviteRecieved](events/H.md#ev-housingneighborinviterecieved) (1) |
| `ServerHousingNeighbourUpdate` (0x519) | [HousingNeighborUpdate](events/H.md#ev-housingneighborupdate) (1), [HousingNeighborsLoaded](events/H.md#ev-housingneighborsloaded) (1), [HousingPanelControlClose](events/H.md#ev-housingpanelcontrolclose) (2), [HousingPanelControlOpen](events/H.md#ev-housingpanelcontrolopen) (3), [WarPartyBattleClose](events/W.md#ev-warpartybattleclose) (3) |
| `ServerHousingCrateAllDecorOnPlot` (0x51F) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerHousingRandomCommunityList` (0x526) | [HousingRandomCommunityListReceived](events/H.md#ev-housingrandomcommunitylistreceived) (1) |
| `ServerHousingRandomResidenceList` (0x527) | [HousingRandomResidenceListRecieved](events/H.md#ev-housingrandomresidencelistrecieved) (1) |
| `ServerHousingOwnership` (0x533) | [HousingPanelControlClose](events/H.md#ev-housingpanelcontrolclose) (1), [HousingPanelControlOpen](events/H.md#ev-housingpanelcontrolopen) (2), [WarPartyBattleClose](events/W.md#ev-warpartybattleclose) (2) |
| `ServerHousingResult` (0x536) | [HousingNeighborInviteAccepted](events/H.md#ev-housingneighborinviteaccepted) (1), [HousingNeighborInviteDeclined](events/H.md#ev-housingneighborinvitedeclined) (1), [HousingResult](events/H.md#ev-housingresult) (1), [GenericError](events/G.md#ev-genericerror) (2) |
| `ServerHousingAttachUnitToDecorItem` (0x53A) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerHousingBuildState` (0x53B) | [HousingBuildStarted](events/H.md#ev-housingbuildstarted) (2) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientHousingResidencePrivacyLevel` (0x0C9) | `Residence:SetResidencePrivacyLevel` (0) |
| `ClientHousingPlaceDecor` (0x4E6) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientHousingAddItemToCrate` (0x4E7) | `HousingLib.AddItemToCrate` (1) |
| `ClientHousingCommunityRemoval` (0x4EA) | `HousingLib.RequestCommunityRemoveResidence` (1) |
| `ClientHousingCrateAllDecor` (0x4EC) | `HousingLib.CrateAllDecor` (0) |
| `ClientHousingCommunityDonate` (0x4F5) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientHousingRemodel` (0x50A) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientHousingDecorUpdate` (0x50B) | `HousingLib.SetMannequinPose` (1), `Decor:Crate` (1), `Decor:DestroyDecor` (1), `Decor:Place` (1), `Decor:Link` (1) |
| `ClientHousingChangeInteriorWallpaper` (0x50D) | `Residence:PurchaseInteriorWallpaper` (1), `Residence:RemoveInteriorWallpaper` (1) |
| `ClientHousingFlagsUpdate` (0x50E) | `Residence:SetGroundClutterHidden` (0), `Residence:SetSkyplotsHidden` (0) |
| `ClientHousingPlugUpdate` (0x510) | `HousingPlot:RemovePlug` (1), `HousingPlot:PlacePlug` (1), `HousingPlot:RepairPlug` (1), `HousingPlot:SetPlugRotation` (1) |
| `ClientHousingNeighbourInviteResponse` (0x511) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientHousingNeighbourEvict` (0x515) | `HousingLib.NeighborEvict` (0) |
| `ClientHousingNeighbourSetPermission` (0x518) | `HousingLib.NeighborSetPermission` (0) |
| `ClientHousingVendorList` (0x525) | `HousingLib.RequestVendorList` (0) |
| `ClientHousingRenameProperty` (0x529) | `Residence:RenameProperty` (1) |
| `ClientHousingRequestCommunityPlacedResidencesList` (0x52A) | `HousingLib.RequestCommunityPlacedResidencesList` (0) |
| `ClientHousingRequestCommunityPlacement` (0x52B) | `HousingLib.RequestCommunityPlacement` (1) |
| `ClientHousingRequestRandomCommunityList` (0x52C) | `HousingLib.RequestRandomCommunityList` (0) |
| `ClientHousingRequestRandomResidenceList` (0x52D) | `HousingLib.RequestRandomResidenceList` (0) |
| `ClientHousingTakeMeHome` (0x52E) | `HousingLib.RequestTakeMeHome` (0) |
| `ClientHousingDoorInteraction` (0x52F) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientHousingVisit` (0x531) | `HousingLib.RequestRandomVisit` (0), `HousingLib.RequestRandomCommunityVisit` (0), `HousingLib.RequestVisitPlayer` (0), `HousingLib.RequestVisitCommunityByName` (0), `HousingLib.RequestCommunityVisit` (0) |
| `ClientHousingCommunityPrivacyLevel` (0x538) | `HousingLib.SetCommunityPrivacyLevel` (0) |
| `ClientHousingEditMode` (0x53C) | `HousingLib.SetEditMode` (1) |
| `ClientHousingCommunityRename` (0x788) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [CommunityRegistrarClose](events/C.md#ev-communityregistrarclose) |  | client (NPC interaction) | NPC interaction CommunityRegistrar close |
| [CommunityRegistrarOpen](events/C.md#ev-communityregistraropen) |  | client (NPC interaction) | NPC interaction CommunityRegistrar open |
| [CommunityRenameResult](events/C.md#ev-communityrenameresult) | *(not in the client docs)* | traced (direct) | ServerHousingCommunityRename |
| [DatachronDecorateBtn](events/D.md#ev-datachrondecoratebtn) | *(not in the client docs)* | addon (Lua generic event) |  |
| [DatachronHousingListBtn](events/D.md#ev-datachronhousinglistbtn) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Datachron_LoadHousingContent](events/D.md#ev-datachron-loadhousingcontent) | *(not in the client docs)* | unknown |  |
| [DecorPreviewClose](events/D.md#ev-decorpreviewclose) | Fires whenever a decor or plug preview window closes. | unknown |  |
| [DecorPreviewOpen](events/D.md#ev-decorpreviewopen) | Fires whenever the player opens the decor or plug preview window. | client-internal |  |
| [GenericEvent_DestroyNeighbors](events/G.md#ev-genericevent-destroyneighbors) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_InitializeNeighbors](events/G.md#ev-genericevent-initializeneighbors) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_LoadDecorPreview](events/G.md#ev-genericevent-loaddecorpreview) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_OpenNeighborsPanel](events/G.md#ev-genericevent-openneighborspanel) | *(not in the client docs)* | unknown |  |
| [GenericEvent_ReportPlayerNeighborInvite](events/G.md#ev-genericevent-reportplayerneighborinvite) | *(not in the client docs)* | addon (Lua generic event) |  |
| [HousingActivateDecorIcon](events/H.md#ev-housingactivatedecoricon) | *(not in the client docs)* | addon (Lua generic event) |  |
| [HousingBasicsUpdated](events/H.md#ev-housingbasicsupdated) | Fires whenever the player changes the visitor rules for their housing plot. | traced (direct) | ServerHousingBasics |
| [HousingBuildComplete](events/H.md#ev-housingbuildcomplete) | Fires whenever a housing plug starts building. | client-internal |  |
| [HousingBuildStarted](events/H.md#ev-housingbuildstarted) | Fires whenever the player starts to build a plug on a housing plot. | traced (indirect) | ServerHousingBuildState |
| [HousingButtonCrate](events/H.md#ev-housingbuttoncrate) |  | addon (Lua generic event) |  |
| [HousingButtonLandscape](events/H.md#ev-housingbuttonlandscape) |  | unknown |  |
| [HousingButtonList](events/H.md#ev-housingbuttonlist) |  | unknown |  |
| [HousingButtonRemodel](events/H.md#ev-housingbuttonremodel) |  | unknown |  |
| [HousingButtonVendor](events/H.md#ev-housingbuttonvendor) |  | unknown |  |
| [HousingCommunityPlacedResidencesListRecieved](events/H.md#ev-housingcommunityplacedresidenceslistrecieved) | *(not in the client docs)* | client-internal |  |
| [HousingConfirmReplace](events/H.md#ev-housingconfirmreplace) | *(not in the client docs)* | client-internal |  |
| [HousingContributionsOpen](events/H.md#ev-housingcontributionsopen) | *(not in the client docs)* | client-internal |  |
| [HousingDeactivateDecorIcon](events/H.md#ev-housingdeactivatedecoricon) | *(not in the client docs)* | addon (Lua generic event) |  |
| [HousingDestroyDecorControlOpen](events/H.md#ev-housingdestroydecorcontrolopen) | *(not in the client docs)* | unknown |  |
| [HousingDestroyDecorControlOpen2](events/H.md#ev-housingdestroydecorcontrolopen2) | *(not in the client docs)* | addon (Lua generic event) |  |
| [HousingEditModeChanged](events/H.md#ev-housingeditmodechanged) |  | client-internal |  |
| [HousingEnterEditMode](events/H.md#ev-housingentereditmode) | *(not in the client docs)* | addon (Lua generic event) |  |
| [HousingExitEditMode](events/H.md#ev-housingexiteditmode) |  | client-internal |  |
| [HousingFreePlaceControlClose](events/H.md#ev-housingfreeplacecontrolclose) | *(not in the client docs)* | addon (Lua generic event) |  |
| [HousingFreePlaceDecorCancelled](events/H.md#ev-housingfreeplacedecorcancelled) | *(not in the client docs)* | client-internal |  |
| [HousingFreePlaceDecorMoveBegin](events/H.md#ev-housingfreeplacedecormovebegin) | *(not in the client docs)* | client-internal |  |
| [HousingFreePlaceDecorMoveEnd](events/H.md#ev-housingfreeplacedecormoveend) | *(not in the client docs)* | client-internal |  |
| [HousingFreePlaceDecorMoving](events/H.md#ev-housingfreeplacedecormoving) | *(not in the client docs)* | client-internal |  |
| [HousingFreePlaceDecorPlaced](events/H.md#ev-housingfreeplacedecorplaced) | *(not in the client docs)* | client-internal |  |
| [HousingFreePlaceDecorQuery](events/H.md#ev-housingfreeplacedecorquery) | *(not in the client docs)* | client-internal |  |
| [HousingFreePlaceDecorSelected](events/H.md#ev-housingfreeplacedecorselected) | *(not in the client docs)* | client-internal |  |
| [HousingGuildNeighborhoodBrokerClose](events/H.md#ev-housingguildneighborhoodbrokerclose) | *(not in the client docs)* | client (NPC interaction) | NPC interaction HousingGuildBroker close |
| [HousingGuildNeighborhoodBrokerOpen](events/H.md#ev-housingguildneighborhoodbrokeropen) | *(not in the client docs)* | client-internal |  |
| [HousingHookDecorPlaced](events/H.md#ev-housinghookdecorplaced) | *(not in the client docs)* | client-internal |  |
| [HousingMannequinClose](events/H.md#ev-housingmannequinclose) | Fires when the player is interacting with a mannequin and either interacts with another NPC or moves too far away from the mannequin. | client (NPC interaction) | NPC interaction HousingMannequin close |
| [HousingMannequinOpen](events/H.md#ev-housingmannequinopen) | Fires whenever the player interacts with a Mannequin. | client (NPC interaction) | NPC interaction HousingMannequin open |
| [HousingMyResidenceDecorChanged](events/H.md#ev-housingmyresidencedecorchanged) | *(not in the client docs)* | client-internal |  |
| [HousingNamePropertyOpen](events/H.md#ev-housingnamepropertyopen) | Fires when a player enters their housing plot when it does not have a name. It is meant to inform the UI that the player needs to name thei… | client-internal |  |
| [HousingNeighborInviteAccepted](events/H.md#ev-housingneighborinviteaccepted) | Fires whenever a player is added to the Neighbors list. | traced (direct) | ServerHousingResult |
| [HousingNeighborInviteDeclined](events/H.md#ev-housingneighborinvitedeclined) | Fired whenever a player declines a neighbor invite that they received. This event is sent to both the person who sent the invite and the pe… | traced (direct) | ServerHousingResult |
| [HousingNeighborInviteRecieved](events/H.md#ev-housingneighborinviterecieved) | Fires whenever a player is sent an invite from another player. | traced (direct) | ServerHousingNeighbourInviteReceived |
| [HousingNeighborUpdate](events/H.md#ev-housingneighborupdate) | Fires whenever a player is added as a neighbor, a neighbor goes offline or comes online, or a player is set as a roommate. | traced (direct) | ServerHousingNeighbourUpdate |
| [HousingNeighborhoodRecieved](events/H.md#ev-housingneighborhoodrecieved) | *(not in the client docs)* | traced (direct) | ServerHousingNeighbourhoods |
| [HousingNeighborsLoaded](events/H.md#ev-housingneighborsloaded) | Fires whenever a player is removed from the Neighbors list. | traced (direct) | ServerHousingNeighbours, ServerHousingNeighbourUpdate |
| [HousingOwnershipRecieved](events/H.md#ev-housingownershiprecieved) | *(not in the client docs)* | inferred from naming | (inferred) ServerHousingOwnership |
| [HousingPanelControlClose](events/H.md#ev-housingpanelcontrolclose) | *(not in the client docs)* | traced (direct) | ServerHousingOwnership, ServerChangeWorld, ServerHousingNeighbourUpdate |
| [HousingPanelControlOpen](events/H.md#ev-housingpanelcontrolopen) | *(not in the client docs)* | traced (indirect) | ServerHousingOwnership, ServerHousingNeighbourUpdate |
| [HousingPlotsRecieved](events/H.md#ev-housingplotsrecieved) | *(not in the client docs)* | traced (direct) | ServerHousingPlots |
| [HousingPrivacyUpdated](events/H.md#ev-housingprivacyupdated) | Fires whenever a player changes their housing plot's visiter rules to or from Private. | traced (direct) | ServerHousingBasics |
| [HousingPropertiesRecieved](events/H.md#ev-housingpropertiesrecieved) | *(not in the client docs)* | traced (direct) | ServerHousingResidences |
| [HousingPropertyUpkeepOpen](events/H.md#ev-housingpropertyupkeepopen) | *(not in the client docs)* | client-internal |  |
| [HousingRandomCommunityListReceived](events/H.md#ev-housingrandomcommunitylistreceived) | *(not in the client docs)* | traced (direct) | ServerHousingRandomCommunityList |
| [HousingRandomResidenceListRecieved](events/H.md#ev-housingrandomresidencelistrecieved) | Fires in response to HousingLib.RequestRandomResidenceList(). | traced (direct) | ServerHousingRandomResidenceList |
| [HousingRealtorOpen](events/H.md#ev-housingrealtoropen) |  | unknown |  |
| [HousingResult](events/H.md#ev-housingresult) | Fires whenever an error is thrown due to a housing operation. | traced (direct) | ServerHousingResult |
| [HousingResultInterceptRequest](events/H.md#ev-housingresultinterceptrequest) | *(not in the client docs)* | addon (Lua generic event) |  |
| [HousingResultInterceptResponse](events/H.md#ev-housingresultinterceptresponse) | *(not in the client docs)* | addon (Lua generic event) |  |
| [HousingSelectHook](events/H.md#ev-housingselecthook) | *(not in the client docs)* | unknown |  |
| [HousingSelectIvalidHook](events/H.md#ev-housingselectivalidhook) | *(not in the client docs)* | unknown |  |
| [HousingStorageListRecieved](events/H.md#ev-housingstoragelistrecieved) | *(not in the client docs)* | unknown |  |
| [HousingTheseResourcesRequired](events/H.md#ev-housingtheseresourcesrequired) | *(not in the client docs)* | client-internal |  |
| [HousingVendorListRecieved](events/H.md#ev-housingvendorlistrecieved) | *(not in the client docs)* | traced (direct) | ServerHousingVendorList |
| [InvokeNeighborsList](events/I.md#ev-invokeneighborslist) | *(not in the client docs)* | unknown |  |
| [PlugPreviewClose](events/P.md#ev-plugpreviewclose) | *(not in the client docs)* | unknown |  |
| [PlugPreviewOpen](events/P.md#ev-plugpreviewopen) | *(not in the client docs)* | unknown |  |

### What the UI waits for

- HousingPanelControlOpen(idPropertyInfo, idZone, bPlayerIsInside): on-property master switch; every housing module needs it before its buttons work
- HousingPanelControlClose: leaving property; fired via ServerChangeWorld (traced)
- HousingPropertiesRecieved: residence data refresh (ServerHousingResidences, traced)
- HousingPlotsRecieved: plot/plug state (ServerHousingPlots, traced)
- HousingVendorListRecieved / HousingStorageListRecieved: plug catalogue (HousingVendorListRecieved traced from ServerHousingVendorList; HousingStorageListRecieved inferred)
- HousingMyResidenceDecorChanged(decor): decor placed/moved/crated; Decorate cancels matching preview and refreshes
- HousingResult(strName, eResult): success/failure of any housing op (ServerHousingResult, traced)
- HousingBuildStarted(nPlot) / HousingBuildComplete(nPlot): plug construction; plot 1 disables/enables Remodel
- HousingConfirmReplace(idPlot, idPlug, bFromCrate): client asks UI to confirm replacing an existing plug
- HousingNamePropertyOpen: residence needs a name
- HousingRandomResidenceListRecieved (traced) / HousingRandomCommunityListReceived (traced): visit list data
- HousingCommunityPlacedResidencesListRecieved(tList): community plot occupancy
- CommunityRenameResult(nResult): community rename outcome (HousingLib.HousingResult_Success/Failed/InvalidPermissions/InvalidResidenceName/InsufficientFunds)
- HousingNeighborsLoaded / HousingNeighborUpdate(idNeighbor) / HousingNeighborInviteRecieved / HousingNeighborInviteAccepted / HousingNeighborInviteDeclined / HousingPrivacyUpdated(bIsPrivate)
- HousingFreePlaceDecorPlaced/Selected/Cancelled/Moving, HousingHookDecorPlaced, HousingSelectHook: client-side placement feedback (no server involvement)

### Player actions

- decor:Place() / decor:Crate() / decor:Link(): ClientHousingDecorUpdate (traced)
- HousingLib.CrateAllDecor(): ClientHousingCrateAllDecor (traced)
- HousingLib.AddItemToCrate(invLoc): ClientHousingAddItemToCrate (traced)
- HousingLib.PurchaseDecorIntoCrate(idDecorInfo): buy vendor decor to crate (not traced)
- residence:DestroyDecorFromCrate(idLow, idHi), decor:DestroyDecor(): delete decor (DestroyDecor -> ClientHousingDecorUpdate, traced; DestroyDecorFromCrate not traced)
- residence:DonateDecorToCommunityFromCrate(idLow, idHi): ClientHousingCommunityDonate (inferred)
- HousingLib.SetEditMode(bool): ClientHousingEditMode (traced)
- plot:PlacePlug(idItem, bConfirmed) / RemovePlug() / RepairPlug(), HousingLib.SetPlugRotation(iPlot, eFacing): ClientHousingPlugUpdate (traced)
- HousingLib.RequestVendorList(): ClientHousingVendorList (traced)
- residence:ModifyResidenceDecor(roof, wallpaper, entry, door, sky, music, ground): ClientHousingRemodel (inferred)
- residence:PurchaseInteriorWallpaper(...) / RemoveInteriorWallpaper(eType): ClientHousingChangeInteriorWallpaper (traced)
- residence:RenameProperty(name): ClientHousingRenameProperty (traced)
- residence:SetResidencePrivacyLevel(level): ClientHousingResidencePrivacyLevel (traced)
- residence:SetGroundClutterHidden(b) / SetSkyplotsHidden(b): ClientHousingFlagsUpdate (traced)
- HousingLib.RequestRandomResidenceList(): ClientHousingRequestRandomResidenceList (traced)
- HousingLib.RequestRandomCommunityList(): ClientHousingRequestRandomCommunityList (traced)
- HousingLib.RequestVisitPlayer / RequestRandomVisit / RequestVisitCommunityByName / RequestRandomCommunityVisit / RequestCommunityVisit: ClientHousingVisit (traced)
- HousingLib.RequestTakeMeHome(): ClientHousingTakeMeHome (traced)
- HousingLib.NeighborInviteByName(name): opcode 0x512 (traced, unnamed)
- HousingLib.NeighborInviteAccept() / NeighborInviteDecline(): opcode 0x513 (traced, unnamed; NF ClientHousingNeighbourInviteResponse, inferred)
- HousingLib.NeighborSetPermission(nId, eLevel): ClientHousingNeighbourSetPermission (traced)
- HousingLib.NeighborEvict(nId): ClientHousingNeighbourEvict (traced)
- HousingLib.VisitNeighborResidence(nId): visit neighbor (not traced; presumably ClientHousingVisit, inferred)
- HousingLib.RequestCommunityPlacedResidencesList(): ClientHousingRequestCommunityPlacedResidencesList (traced)
- HousingLib.RequestCommunityPlacement(idx): ClientHousingRequestCommunityPlacement (traced)
- HousingLib.RequestCommunityRemoveResidence(): ClientHousingCommunityRemoval (traced)
- HousingLib.ReserveCommunityPlot(idx) / RemoveCommunityPlotReservation(name): ClientGuildOperation op 41 / op 42 (traced)
- HousingLib.SetCommunityPrivacyLevel(level): ClientHousingCommunityPrivacyLevel (traced)
- HousingLib.RefreshUI(): asks client to re-fire housing UI state (called on addon load)

<a id="guilds"></a>
## Guilds, Circles, Communities, Warparties and Arena Teams (GuildLib)

*API:* [GuildLib](libraries/GuildLib.md), [GuildTypeLib](libraries/GuildTypeLib.md), [Guild](libraries/Guild.md), [RecruitmentGuildTypeLib](libraries/RecruitmentGuildTypeLib.md)
*Addons:* [Guild](addons/Guild.md), [GuildAlerts](addons/GuildAlerts.md), [GuildBank](addons/GuildBank.md), [GuildContentInfo](addons/GuildContentInfo.md), [GuildContentPerks](addons/GuildContentPerks.md), [GuildContentRoster](addons/GuildContentRoster.md), [GuildDesigner](addons/GuildDesigner.md), [GuildRegistration](addons/GuildRegistration.md), [Communities](addons/Communities.md), [Warparty](addons/Warparty.md), [WarpartyBank](addons/WarpartyBank.md), [ArenaTeam](addons/ArenaTeam.md), [Circles](addons/Circles.md)

### UI flow

1. Login -> server sends guild membership (ServerGuildInit -> GuildChange + GuildMessageOfTheDay, traced) -> GuildLib.GetGuilds() populated; GuildAlerts posts MOTD to guild channel; GuildRegistration 5.5 s later checks GetFlags().bRename for forced renames
2. Player opens Social panel Guild tab -> GenericEvent_InitializeGuild -> if no GuildType_Guild or GuildLib:IsLoading() show 'join' view and retry every 1 s; else Guild_ToggleInfo -> GuildInfo calls guild:RequestMembers() + guild:RequestEventLogList() (ClientGuildOperation op 11 RosterRequest / op 32 RequestEventLog, traced)
3. Server replies roster (ServerGuildRoster) -> GuildRoster(arMembers, guild) (traced, depth 2) -> Info pane populates only once a member with nRank == 1 exists; Roster tab draws grid (requires GetRanks() non-nil); event log (ServerGuildEventLog) -> GuildEventLogChange (traced)
4. Create guild: right-click Guild Registrar (interaction 0x46) -> client fires GuildRegistrarOpen (traced) -> if already in guild with bEmblemAndStandard open GuildDesigner instead -> fill name + 3 rank names + holomark -> GuildResultInterceptRequest registered -> GuildLib.Create(name, GuildType_Guild, master, council, member, tHolomark) (ClientGuildRegister, inferred) -> server replies ServerGuildResult -> GuildResult -> intercepted -> GuildResultInterceptResponse -> success (Success/YouCreated/YouJoined) or error message; plus ServerGuildJoin -> GuildChange (traced)
5. Create circle: Social panel 'add circle' -> EventGeneric_OpenCircleRegistrationPanel -> GuildLib.Create(name, GuildType_Circle, master, council, member); create community at Community Registrar (0x54) via service-token prompt (PurchaseCommunity); create warparty/arena from MatchMaker -> GenericEvent_RegisterWarparty / GenericEvent_RegisterArenaTeam -> GuildLib.Create(name, eType)
6. Invite: roster Add -> guild:Invite(name) (ClientGuildOperation op 8 MemberInvite, traced) -> invitee receives ServerGuildInvite -> GuildInvite(strGuildName, strInvitorName, eGuildType, tFlags) (traced) -> type-specific popup (Guild/Warparty/Communities/ArenaTeam addons) -> GuildLib.Accept() / GuildLib.Decline() -> ClientGuildInviteResponse (traced) -> ServerGuildJoin -> GuildChange (traced); inviter gets GuildResult InviteSent/InviteAccepted/InviteDeclined; expiry -> GuildResult_PendingInviteExpired closes popup
7. Member changes: Promote/Demote/Kick/PromoteMaster/SetMemberNoteSelf (ClientGuildOperation ops 6/7/9/21/28, traced) -> ServerGuildMemberChange / ServerGuildMemberRemove -> GuildMemberChange (traced) -> roster calls RequestMembers() again -> GuildRoster
8. Leave: guild:Leave(), or guild:Disband() when GetMyRank() == 1 -> ServerGuildRemove -> GuildChange (traced) -> Guild window closes/rebuilds
9. Ranks: AddRank(id, name) / RenameRank / ModifyRank(id, tRankInfo) / RemoveRank(id) (ClientGuildOperation op 2 RankAdd / 15 RankRename / 4 RankPermissions / 3 RankDelete, traced) -> ServerGuildRankChange -> GuildRankChange (traced)
10. Info edits: SetMessageOfTheDay(text) / SetInfoMessage(text) / SetFlags({bTax}) -> ServerGuildMotdUpdate / ServerGuildInfoMessageUpdate / ServerGuildFlagsUpdate -> GuildMessageOfTheDay / GuildInfoMessage / GuildFlags (traced)
11. Perks: guild:PurchasePerk(id) / guild:ActivatePerk(id) (ClientGuildOperation op 25 PurchasePerk / ClientGuildPerkActivate, traced) -> ServerGuildPerkUnlocked -> GuildPerkUnlocked, ServerGuildPerkActivated -> GuildPerkActivated (traced); influence changes -> GuildInfluenceAndMoney (not traced; trace maps ServerGuildInfluenceAndMoney to GuildWarCoinsChanged)
12. Holomark: GuildDesigner commit -> guild:Modify(tHolomark) (ClientGuildStandardModify, traced) -> GuildResult intercepted (InvalidStandard, InsufficientInfluence, ...) -> GuildStandard (ServerGuildStandard, no event traced)
13. Guild bank: right-click guild bank (0x48) -> GuildBankerOpen (traced) -> check tab -> guild:OpenBankTab(n) (ClientGuildBankTabOpen, inferred) -> GuildBankTab(guild, nTab) -> GetBankTab(n) cache -> drag item: BeginBankItemTransfer(item, n) + EndBankItemTransfer(tab, slot) (ClientGuildBankTransaction / ClientGuildBankTransaction2, traced, depth 2) -> GuildBankItem (traced via ServerGuildBankInventoryCount) / GuildBankWithdraw (traced)
14. Guild bank cash: DepositMoney/WithdrawMoney (ClientGuildBankMoneyTransaction, traced) -> GuildInfluenceAndMoney / GuildBankWithdraw; logs RequestBankLogs/RequestMoneyLogs/RequestRepairLogs -> GuildBankLog(guild, arLogs); tab rename -> GuildBankTabRename (traced)
15. Warparty bank (0x49 -> WarPartyBankerOpen, traced) uses the same tab protocol and shows GetWarCoins(); warplot battle crate: WarPartyBattleOpen -> guild:ListBossTokens() (ClientWarPartyBossTokensRequest, traced) -> ServerWarPartyBossTokens -> WarPartyBossTokensUpdated (traced) -> GetBossTokens()
16. PvP teams: ServerGuildPvpStatsUpdate -> GuildPvp (traced) -> Warparty/ArenaTeam re-read GetPvpRatings().nRating; match end -> ServerWarPartyMatchResults -> WarPartyMatchResults (traced)
17. Community residence ops (plot reservation) go through ClientGuildOperation (traced: op 41 ReserveCommunityPlot / op 42 RemoveCommunityPlotReservation); see housing feature

### Implementation notes

- Guild types: GuildLib.GuildType_Guild, _Circle, _ArenaTeam_2v2, _ArenaTeam_3v3, _ArenaTeam_5v5, _WarParty, _Community; each addon filters events by guild:GetType()
- GetRanks() is a 1-based array (slots carry bValid); rank 1 = guild master/leader, 2 = council; GetMyRank() indexes it; ContextMenuPlayer assumes the lowest rank is 10; guild event log nOldRank/nNewRank are 0-based (UI adds 1)
- Never send a guild with an empty rank table: GuildAlerts reads GetRanks()[1].strName on every GuildResult and GetRanks()[nRank] when nRank ~= 0
- Rank permission flags (from GuildBank reference comment): bRankCreate, bChangeRankPermissions, bSpendInfluence, bRankRename, bVote, bChangeMemberRank, bInvite, bKick, bEmblemAndStandard, bMemberChat, bCouncilChat, bBankTabRename, bMessageOfTheDay, bRecruit, bBankTabLog, bCanActivatePlugs, bCanAddDeployablesHousing, bCanAddPlugHousing, bCanUpgradePlugWarplot, bCanRemovePlugHousing, bCanPayUpkeepPlugsHousing, bCanRepairPlugsInMatch, bCanIssueASurrenderVoteForAWarplot, bCanQueueTheWarparty, bCanUseWarplotVehicles, bCanKickPlayersFromWarplot, bCanDecorateCommunity, bCanChangeCommunityRemodelOptions, bCanReserveCommunityPlot, bCanRemoveCommunityPlotReservation; plus arBankTab[n] {bVisible, bDeposit, idWithdrawLimit}
- Result enum is GuildLib.GuildResult_* (e.g. Success, YouCreated, YouJoined, YouQuit, KickedYou, GuildDisbanded, InviteSent, InviteAccepted, InviteDeclined, PendingInviteExpired, MemberOnline, MemberOffline, AtMaxGuildCount, AtMaxCircleCount, AtMaxCommunityCount, MaxArenaTeamCount, MaxWarPartyCount, InvalidGuildName, GuildNameUnavailable, NotEnoughCredits, NotEnoughRenown, InsufficientInfluence, NotHighEnoughLevel, VendorOutOfRange, RankLacksSufficientPermissions, BankTab*, ExceededMoneyWithdrawLimitToday, Cannot*WithActiveGame, Vote*); unknown codes print Guild_UnknownResult
- Registration forms disable the Register button until a GuildResult arrives - always answer GuildLib.Create with a ServerGuildResult (success or error), and on success also ServerGuildJoin/Init so GuildChange fires
- GuildMemberChange causes every open roster (Guild, Communities, Warparty, ArenaTeam) to call RequestMembers again; expect roster requests after each member update and answer with the full roster
- Roster member fields: strName, nRank, nLevel, strClass, ePathType, fLastOnline (0 = online), strNote; Info pane needs at least the nRank == 1 member present
- Guild bank requires the player to be in a GuildType_Guild with valid rank data; Warparty bank Lua errors if the player has no warparty - don't open interaction 0x49 for non-members
- Bank tab content is only drawn after GuildBankTab arrives in response to OpenBankTab; GetBankTab() itself never queries the server
- No addon in this set handles WarPartyRegistrarOpen (interaction 0x47); warparty creation is driven from the MatchMaker UI
- Client-side gates: name/rank/note/MOTD validity via GameLib.IsTextValid (GuildName, GuildRankName, GuildMemberNote, GuildMessageOfTheDay, GuildInfoMessage), level >= GuildLib.GetMinimumLevel(type), CanCreate (entitlement), credit/influence affordability, rank permissions for every button; server must re-validate
- Forced rename: set guild flag bRename for a guild whose leader should rename; UI prompts the rank-1 member and calls guild:Rename(name)
- Circles: max 5 shown in Social panel; free accounts can use one circle slot (others shown locked)

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerGuildBankInventoryAdd` (0x46F) | [ItemModified](events/I.md#ev-itemmodified) (3) |
| `ServerGuildBankInventoryRemove` (0x470) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerGuildBankInventoryCount` (0x476) | [GuildBankItem](events/G.md#ev-guildbankitem) (2) |
| `ServerGuildBankTabCount` (0x478) | [GuildBankTabCount](events/G.md#ev-guildbanktabcount) (1) |
| `ServerGuildBankTabRename` (0x479) | [GuildBankTabRename](events/G.md#ev-guildbanktabrename) (1) |
| `ServerGuildBankTabInventory` (0x47A) | [GuildResult](events/G.md#ev-guildresult) (1) |
| `ServerGuildClassification` (0x480) | [GuildClassification](events/G.md#ev-guildclassification) (1) |
| `ServerGuildEventLogChange` (0x487) | [GuildEventLogChange](events/G.md#ev-guildeventlogchange) (1) |
| `ServerGuildEventLog` (0x489) | [GuildBankLog](events/G.md#ev-guildbanklog) (1), [GuildEventLogChange](events/G.md#ev-guildeventlogchange) (1) |
| `ServerGuildEventLogDeleteEntry` (0x48A) | [GuildEventLogChange](events/G.md#ev-guildeventlogchange) (1) |
| `ServerGuildFlagsUpdate` (0x48B) | [GuildFlags](events/G.md#ev-guildflags) (1) |
| `ServerGuildInfluenceAndMoney` (0x48D) | [GuildWarCoinsChanged](events/G.md#ev-guildwarcoinschanged) (1) |
| `ServerGuildInfoMessageUpdate` (0x48F) | [GuildInfoMessage](events/G.md#ev-guildinfomessage) (1) |
| `ServerGuildInvite` (0x491) | [GuildInvite](events/G.md#ev-guildinvite) (1) |
| `ServerGuildJoin` (0x493) | [GuildChange](events/G.md#ev-guildchange) (1), [GuildMessageOfTheDay](events/G.md#ev-guildmessageoftheday) (1) |
| `ServerGuildRemove` (0x495) | [GuildChange](events/G.md#ev-guildchange) (0) |
| `ServerGuildInit` (0x497) | [GuildChange](events/G.md#ev-guildchange) (1), [GuildMessageOfTheDay](events/G.md#ev-guildmessageoftheday) (1) |
| `ServerGuildRecruitmentAvailability` (0x49F) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerGuildRoster` (0x4A0) | [GuildRoster](events/G.md#ev-guildroster) (2) |
| `ServerGuildBankWithdraw` (0x4A1) | [GuildBankWithdraw](events/G.md#ev-guildbankwithdraw) (1) |
| `ServerGuildMemberRemove` (0x4A2) | [GuildMemberChange](events/G.md#ev-guildmemberchange) (1) |
| `ServerGuildMemberChange` (0x4A3) | [GuildMemberChange](events/G.md#ev-guildmemberchange) (1) |
| `ServerGuildMotdUpdate` (0x4A5) | [GuildMessageOfTheDay](events/G.md#ev-guildmessageoftheday) (1) |
| `ServerGuildNameplateChange` (0x4AC) | [GuildNameplateChange](events/G.md#ev-guildnameplatechange) (1) |
| `ServerUnitGuildNameplateChanged` (0x4AE) | [UnitGuildNameplateChanged](events/U.md#ev-unitguildnameplatechanged) (0) |
| `ServerGuildRename` (0x4AF) | [GuildName](events/G.md#ev-guildname) (1) |
| `ServerGuildPerkActivated` (0x4B6) | [GuildPerkActivated](events/G.md#ev-guildperkactivated) (1) |
| `ServerGuildPerkDeactivated` (0x4BA) | [GuildPerkDeactivated](events/G.md#ev-guildperkdeactivated) (1) |
| `ServerGuildPerkUnlocked` (0x4BD) | [GuildPerkUnlocked](events/G.md#ev-guildperkunlocked) (1) |
| `ServerGuildPvpStatsUpdate` (0x4C1) | [GuildPvp](events/G.md#ev-guildpvp) (1) |
| `ServerGuildQueueStateChanged` (0x4C3) | [GuildQueueStateChanged](events/G.md#ev-guildqueuestatechanged) (1) |
| `ServerGuildRankChange` (0x4C5) | [GuildRankChange](events/G.md#ev-guildrankchange) (1) |
| `ServerGuildResult` (0x4C9) | [GuildResult](events/G.md#ev-guildresult) (1) |
| `ServerGuildResult2` (0x4CA) | [GuildResult](events/G.md#ev-guildresult) (1) |
| `ServerGuildStandard` (0x4D0) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerUnitMemberOfGuildChange` (0x4D4) | [UnitMemberOfGuildChange](events/U.md#ev-unitmemberofguildchange) (1) |
| `ServerRecruitmentGuildsList` (0x767) | [RecruitmentGuildsList](events/R.md#ev-recruitmentguildslist) (1) |
| `ServerRecruitmentGuildDemands` (0x768) | [RecruitmentDemands](events/R.md#ev-recruitmentdemands) (1) |
| `ServerRecruitmentGuildDescription` (0x769) | [RecruitmentDescription](events/R.md#ev-recruitmentdescription) (1) |
| `ServerRecruitmentGuildDetails` (0x76A) | [RecruitmentDetailedGuildInfo](events/R.md#ev-recruitmentdetailedguildinfo) (2) |
| `ServerRecruitmentGuildsUpdate` (0x76B) | [RecruitmentGuildsUpdated](events/R.md#ev-recruitmentguildsupdated) (1) |
| `ServerRecruitmentGuildMinLevel` (0x76C) | [RecruitmentMinLevel](events/R.md#ev-recruitmentminlevel) (1) |
| `ServerRecruitmentGuildsRecruiters` (0x76D) | [RecruitmentGuildsUpdated](events/R.md#ev-recruitmentguildsupdated) (1) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientGuildHolomarkUpdate` (0x10C) | `GameLib.ShowGuildHolomark` (1) |
| `ClientGuildBankTransaction` (0x471) | `GuildTypeLib:MoveBankItemToInventory` (1), `GuildTypeLib:EndBankItemTransfer` (2) |
| `ClientGuildBankTransaction2` (0x473) | `GuildTypeLib:MoveBankItemToInventory` (1), `GuildTypeLib:EndBankItemTransfer` (2) |
| `ClientGuildBankTabOpen` (0x477) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientGuildRegister` (0x481) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientGuildInviteResponse` (0x490) | `GuildLib.Accept` (0), `GuildLib.Decline` (0) |
| `ClientGuildStandardModify` (0x4A6) | `GuildTypeLib:Modify` (1) |
| `ClientGuildBankMoneyTransaction` (0x4A8) | `GuildTypeLib:DepositMoney` (1), `GuildTypeLib:WithdrawMoney` (1) |
| `ClientGuildOperation` (0x4B1) | `GuildTypeLib:SetGuildClassification [op 37 GuildClassification]` (0), `GuildTypeLib:SetRecruitmentMinLevel [op 38 RecruitmentMinLevel]` (0), `GuildTypeLib:SetMyRecruitmentAvailability [op 39 SetMyRecruitmentAvailability]` (0), `HousingLib.ReserveCommunityPlot [op 41 PlotReservation]` (1), `HousingLib.RemoveCommunityPlotReservation [op 42 PlotReservationRemoval]` (1), `GuildTypeLib:Kick [op 9 MemberRemove]` (1), `GuildTypeLib:Invite [op 8 MemberInvite]` (1), `GuildTypeLib:Leave [op 10 MemberQuit]` (1), `GuildTypeLib:Promote [op 6 MemberPromote]` (1), `GuildTypeLib:PromoteMaster [op 21 MakeLeader]` (1), `GuildTypeLib:Demote [op 7 MemberDemote]` (1), `GuildTypeLib:AddRank [op 2 RankAdd]` (1), `GuildTypeLib:ModifyRank [op 4 RankPermissions]` (1), `GuildTypeLib:RenameRank [op 15 RankRename]` (1), `GuildTypeLib:RemoveRank [op 3 RankDelete]` (1), `GuildTypeLib:Vote [op 5 NominateOrVote]` (1), `GuildTypeLib:Nominate [op 5 NominateOrVote]` (1), `GuildTypeLib:Disband [op 1 Disband]` (1), `GuildTypeLib:SetFlags [op 29 TaxUpdate]` (1), `GuildTypeLib:RequestMembers [op 11 RosterRequest]` (1), `GuildTypeLib:SetAsNameplate [op 16 SetNameplateAffiliation]` (1), `GuildTypeLib:SetRankBankMoneyLimit [op 24 WithdrawalLimitChange]` (1), `GuildTypeLib:SetRankBankMoneyLimitToAll [op 24 WithdrawalLimitChange]` (1), `GuildTypeLib:SetRankBankRepairLimit [op 30 RepairLimitChange]` (1), `GuildTypeLib.SetRankBankRepairLimitToAll [op 30 RepairLimitChange]` (1), `GuildTypeLib:PurchasePerk [op 25 PurchasePerk]` (1), `GuildTypeLib:SetMessageOfTheDay [op 27 MessageOfTheDay]` (1), `GuildTypeLib:SetMemberNoteSelf [op 28 EditPlayerNote]` (1), `GuildTypeLib:RequestEventLogList [op 32 RequestEventLog]` (1), `GuildTypeLib:RequestRepairLogs [op 31 RequestBankLog]` (1), `GuildTypeLib:RequestMoneyLogs [op 31 RequestBankLog]` (1), `GuildTypeLib:RequestBankLogs [op 31 RequestBankLog]` (1), `GuildTypeLib:SetRecruitmentDemand` (1), `MatchingGame:DoesGroupMeetRequirements [op 11 RosterRequest]` (2) |
| `ClientGuildPerkActivate` (0x4B2) | `GuildTypeLib:ActivatePerk` (1) |
| `ClientGuildBankTabRename` (0x4B3) | `GuildTypeLib:RenameBankTab` (1) |
| `ClientGuildSetStandard` (0x4CF) | `GuildTypeLib:SetStandard` (0) |
| `ClientRecruitmentGuildSubscribe` (0x76F) | `GuildLib.RecruitmentSubscribe` (0), `GuildLib.RecruitmentUnsubscribe` (0) |
| `ClientCastGuildBossToken` (0x94F) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientRecruitmentGuildGetDetailedGuildInfo` (0x776E) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [EventGeneric_OpenCircleRegistrationPanel](events/E.md#ev-eventgeneric-opencircleregistrationpanel) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Event_GuildDesignerOn](events/E.md#ev-event-guilddesigneron) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Event_ShowWarpartyInfo](events/E.md#ev-event-showwarpartyinfo) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_ClearGuild](events/G.md#ev-genericevent-clearguild) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_DestroyCircles](events/G.md#ev-genericevent-destroycircles) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_DestroyGuild](events/G.md#ev-genericevent-destroyguild) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_InitializeCircles](events/G.md#ev-genericevent-initializecircles) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_InitializeGuild](events/G.md#ev-genericevent-initializeguild) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_OpenGuildPanel](events/G.md#ev-genericevent-openguildpanel) | *(not in the client docs)* | unknown |  |
| [GenericEvent_RegisterArenaTeam](events/G.md#ev-genericevent-registerarenateam) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_RegisterWarparty](events/G.md#ev-genericevent-registerwarparty) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_ReportPlayerCircleInvite](events/G.md#ev-genericevent-reportplayercircleinvite) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_ReportPlayerGuildInvite](events/G.md#ev-genericevent-reportplayerguildinvite) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_ReportPlayerWarpartyInvite](events/G.md#ev-genericevent-reportplayerwarpartyinvite) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GuildBankItem](events/G.md#ev-guildbankitem) | Fires whenever an item is added or removed from the guild bank, or moved to a different slot within the bank. | traced (indirect) | ServerGuildBankInventoryCount |
| [GuildBankLog](events/G.md#ev-guildbanklog) | Returns the results from Guild:RequestBankLogs(), Guild:RequestMoneyLogs(), and Guild:RequestRepairLogs(). | traced (direct) | ServerGuildEventLog |
| [GuildBankTab](events/G.md#ev-guildbanktab) | Fires in response to Guild:OpenBankTab(), verifying that the tab was successfully opened. | inferred from naming | (inferred) ServerGuildBankTabCount, ServerGuildBankTabRename |
| [GuildBankTabCount](events/G.md#ev-guildbanktabcount) | Fires whenever a Bank Tab perk is purchased for the guild. | traced (direct) | ServerGuildBankTabCount |
| [GuildBankTabRename](events/G.md#ev-guildbanktabrename) | Fires whenever the player successfully renames a guild bank tab. To actually get the new tab names, Guild:GetBankTabName() will have to be… | traced (direct) | ServerGuildBankTabRename |
| [GuildBankWithdraw](events/G.md#ev-guildbankwithdraw) | Fires whenever a player successfully withdraws money or items from the guild bank. This only fires for the player who performed the withdra… | traced (direct) | ServerGuildBankWithdraw |
| [GuildBank_ShowPersonalInventory](events/G.md#ev-guildbank-showpersonalinventory) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GuildBankerClose](events/G.md#ev-guildbankerclose) | Fires whenever the player interacts with another target or moves away from a guild bank while interacting with it. | client (NPC interaction) | NPC interaction GuildBank close |
| [GuildBankerOpen](events/G.md#ev-guildbankeropen) | Fires whenever the player interacts with a guild bank. | client (NPC interaction) | NPC interaction GuildBank open |
| [GuildChange](events/G.md#ev-guildchange) | Fired whenever the player is added to or removed from a guild, circle, arena team, or warparty. | traced (direct) | ServerGuildRemove, ServerGuildJoin, ServerGuildInit |
| [GuildClassification](events/G.md#ev-guildclassification) |  | traced (direct) | ServerGuildClassification |
| [GuildEmblem](events/G.md#ev-guildemblem) |  | unknown |  |
| [GuildEventLogChange](events/G.md#ev-guildeventlogchange) | Fires whenever a player joins the guild, a player leaves the guild, the guild unlocks a perk, activates a perk, or calls Guild:RequestEvent… | traced (direct) | ServerGuildEventLogChange, ServerGuildEventLog, ServerGuildEventLogDeleteEntry |
| [GuildFlags](events/G.md#ev-guildflags) | Fires whenever the guild turns taxes or recruitment on or off. | traced (direct) | ServerGuildFlagsUpdate |
| [GuildInfluenceAndMoney](events/G.md#ev-guildinfluenceandmoney) | Fires whenever a guild's credits or influence are gained, withdrawn, or spent. | inferred from naming | (inferred) ServerGuildInfluenceAndMoney |
| [GuildInfoMessage](events/G.md#ev-guildinfomessage) | Fires whenever a guild's Info Message is updated. | traced (direct) | ServerGuildInfoMessageUpdate |
| [GuildInvite](events/G.md#ev-guildinvite) | Fired whenever the player receives an invitation to a guild. | traced (direct) | ServerGuildInvite |
| [GuildLoaded](events/G.md#ev-guildloaded) | *(not in the client docs)* | unknown |  |
| [GuildMainLoaded](events/G.md#ev-guildmainloaded) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GuildMemberChange](events/G.md#ev-guildmemberchange) | Fires whenever information about a guild member has changed. This includes coming online, going offline, leveling up, having their guild ra… | traced (direct) | ServerGuildMemberRemove, ServerGuildMemberChange |
| [GuildMessageOfTheDay](events/G.md#ev-guildmessageoftheday) | Fires whenever the guild's Message of the Day has been updated and when the player logs in on a character. | traced (direct) | ServerGuildJoin, ServerGuildInit, ServerGuildMotdUpdate |
| [GuildName](events/G.md#ev-guildname) | Fires whenever the guild's name is changed. This is only done when a player or GM sets up a new guild name after a forced name change. | traced (direct) | ServerGuildRename |
| [GuildNameplateChange](events/G.md#ev-guildnameplatechange) | Fires whenever a player changes the guild name on their nameplate. This event only fires for the character that changed the nameplate. | traced (direct) | ServerGuildNameplateChange |
| [GuildPerkActivated](events/G.md#ev-guildperkactivated) | Fires whenever a limited duration guild perk has been activated. | traced (direct) | ServerGuildPerkActivated |
| [GuildPerkDeactivated](events/G.md#ev-guildperkdeactivated) | Fires whenever a guild perk is turned off or runs out of time. | traced (direct) | ServerGuildPerkDeactivated |
| [GuildPerkUnlocked](events/G.md#ev-guildperkunlocked) |  | traced (direct) | ServerGuildPerkUnlocked |
| [GuildPvp](events/G.md#ev-guildpvp) | Fires whenever an Arena Team's or Warparty's win/loss record or rating has updated. | traced (direct) | ServerGuildPvpStatsUpdate |
| [GuildQueueStateChanged](events/G.md#ev-guildqueuestatechanged) | Fires whenever the arena team's or warparty's enters a queue, leaves a queue, enters a match, or leaves a match. | traced (direct) | ServerGuildQueueStateChanged |
| [GuildRankChange](events/G.md#ev-guildrankchange) | Fires whenever a guild, circle, or warparty adds a rank, removes a rank, renames a rank, or changes a rank's permissions. | traced (direct) | ServerGuildRankChange |
| [GuildRegistrarClose](events/G.md#ev-guildregistrarclose) | Fires whenever the player was interacting with a Guild Registrar and either interacts with another NPC or moves too far from the Registrar | client (NPC interaction) | NPC interaction GuildRegistrar close |
| [GuildRegistrarOpen](events/G.md#ev-guildregistraropen) | Fires whenever the player interacts with a Guild Registrar NPC. | client (NPC interaction) | NPC interaction GuildRegistrar open |
| [GuildRegistrationWindowChange](events/G.md#ev-guildregistrationwindowchange) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GuildResult](events/G.md#ev-guildresult) | Fires the result of various guild operations. These can be error messages, operation types, or success messages | traced (direct) | ServerGuildBankTabInventory, ServerGuildResult, ServerGuildResult2 |
| [GuildResultInterceptRequest](events/G.md#ev-guildresultinterceptrequest) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GuildResultInterceptResponse](events/G.md#ev-guildresultinterceptresponse) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GuildRoster](events/G.md#ev-guildroster) | Fires in response to Guild:RequestMembers(). This returns a list of the guild's members. | traced (indirect) | ServerGuildRoster |
| [GuildStandard](events/G.md#ev-guildstandard) | Fires whenever the guild's holomark is updated. | inferred from naming | (inferred) ServerGuildStandard |
| [GuildWarCoinsChanged](events/G.md#ev-guildwarcoinschanged) | Fires whenever the Warparty gains or spends warcoins. | traced (direct) | ServerGuildInfluenceAndMoney |
| [GuildWindowHasBeenClosed](events/G.md#ev-guildwindowhasbeenclosed) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Guild_TabChanged](events/G.md#ev-guild-tabchanged) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Guild_ToggleInfo](events/G.md#ev-guild-toggleinfo) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Guild_TogglePerks](events/G.md#ev-guild-toggleperks) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Guild_ToggleRoster](events/G.md#ev-guild-toggleroster) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Guild_WindowLoaded](events/G.md#ev-guild-windowloaded) | *(not in the client docs)* | addon (Lua generic event) |  |
| [HousingGuildNeighborhoodBrokerClose](events/H.md#ev-housingguildneighborhoodbrokerclose) | *(not in the client docs)* | client (NPC interaction) | NPC interaction HousingGuildBroker close |
| [HousingGuildNeighborhoodBrokerOpen](events/H.md#ev-housingguildneighborhoodbrokeropen) | *(not in the client docs)* | client-internal |  |
| [RecruitmentDemands](events/R.md#ev-recruitmentdemands) |  | traced (direct) | ServerRecruitmentGuildDemands |
| [RecruitmentDescription](events/R.md#ev-recruitmentdescription) |  | traced (direct) | ServerRecruitmentGuildDescription |
| [RecruitmentDetailedGuildInfo](events/R.md#ev-recruitmentdetailedguildinfo) |  | traced (indirect) | ServerRecruitmentGuildDetails |
| [RecruitmentDetailedInfoRequestsUnblocked](events/R.md#ev-recruitmentdetailedinforequestsunblocked) |  | unknown |  |
| [RecruitmentGuildsList](events/R.md#ev-recruitmentguildslist) |  | traced (direct) | ServerRecruitmentGuildsList |
| [RecruitmentGuildsUpdated](events/R.md#ev-recruitmentguildsupdated) |  | traced (direct) | ServerRecruitmentGuildsUpdate, ServerRecruitmentGuildsRecruiters |
| [RecruitmentMinLevel](events/R.md#ev-recruitmentminlevel) |  | traced (direct) | ServerRecruitmentGuildMinLevel |
| [RecruitmentUnsubscribed](events/R.md#ev-recruitmentunsubscribed) |  | client-internal |  |
| [ToggleGuild](events/T.md#ev-toggleguild) | Fired whenever the player presses the keybinding tied to the Guild UI. This event is only handled by the player who pressed the keybinding. | client-internal |  |
| [UnitGuildNameplateChanged](events/U.md#ev-unitguildnameplatechanged) | Fires whenever a nearby player updates their guild tag on their nameplate. | traced (direct) | ServerUnitGuildNameplateChanged |
| [UnitMemberOfGuildChange](events/U.md#ev-unitmemberofguildchange) | Fires whenever a nearby player is added or removed from a guild. | traced (direct) | ServerUnitMemberOfGuildChange |
| [WarPartyBankerClose](events/W.md#ev-warpartybankerclose) | Fires whenever the player interacts with another NPC or moves too far away while interacting with the warparty bank, or whenever the UI cal… | client (NPC interaction) | NPC interaction WarPartyBank close |
| [WarPartyBankerOpen](events/W.md#ev-warpartybankeropen) | Fires whenever the player interacts with the Warparty Bank. | client (NPC interaction) | NPC interaction WarPartyBank open |
| [WarPartyBattleClose](events/W.md#ev-warpartybattleclose) | Fires whenever the player's UI reloads and they are not on a warplot or in a warplot match. | traced (indirect) | ServerHousingOwnership, ServerHousingNeighbourUpdate |
| [WarPartyBattleOpen](events/W.md#ev-warpartybattleopen) | Fires whenever the player presses the Warparty Crate button in the Warplot UI. | unknown |  |
| [WarPartyBossTokensUpdated](events/W.md#ev-warpartybosstokensupdated) | Fires whenever a player uses a boss token during a Warplot match or the player adds a boss token to the Warparty Bank. | traced (direct) | ServerWarPartyBossTokens |
| [WarPartyMatchResults](events/W.md#ev-warpartymatchresults) | Fires when a Warplot match ends. This event is sent to every player involved in the match. | traced (direct) | ServerWarPartyMatchResults |
| [WarPartyRegistrarClose](events/W.md#ev-warpartyregistrarclose) |  | client (NPC interaction) | NPC interaction WarPartyRegistrar close |
| [WarPartyRegistrarOpen](events/W.md#ev-warpartyregistraropen) |  | client (NPC interaction) | NPC interaction WarPartyRegistrar open |

### What the UI waits for

- GuildChange: added to/removed from any guild type (ServerGuildInit/Join/Remove, traced); windows rebuild
- GuildRoster(arMembers, guild): reply to RequestMembers (traced from ServerGuildRoster, depth 2); roster and info panes draw from it
- GuildMemberChange(guild[, tMember]): member online/offline/level/rank/note/join/leave (traced); triggers re-request of roster
- GuildRankChange(guild): rank table changed (traced)
- GuildResult(guild, strName, nRank, eResult): outcome of every operation (traced); registration/designer forms block until it arrives
- GuildInvite(strGuildName, strInvitorName, eGuildType, tFlags): invitation popup (traced from ServerGuildInvite)
- GuildMessageOfTheDay / GuildInfoMessage / GuildFlags / GuildName / GuildNameplateChange / GuildEventLogChange / GuildStandard: info pane refresh
- GuildInfluenceAndMoney(guild, nInfluence, monCash, nBonusInfluenceRemaining) / GuildWarCoinsChanged: currency refresh
- GuildPerkUnlocked / GuildPerkActivated(guild, idPerk): perk state (traced)
- GuildBankerOpen(unitBank) / GuildBankerClose / WarPartyBankerOpen: bank window lifecycle (client-fired on interaction 0x48/0x49, closed by ServerInteractionChange)
- GuildBankTab(guild, nTab) / GuildBankItem(guild, nTab, nSlot, item, bRemoved) / GuildBankTabCount / GuildBankTabRename / GuildBankWithdraw / GuildBankLog(guild, arLogs): bank data
- GuildRegistrarOpen / GuildRegistrarClose / CommunityRegistrarOpen / CommunityRegistrarClose: registrar NPC windows (client-fired on interaction 0x46/0x54)
- GuildPvp(guild), WarPartyBossTokensUpdated(guild), WarPartyBattleOpen/Close, WarPartyMatchResults: warparty/arena state
- GuildResultInterceptResponse: Lua-side routed GuildResult for forms that registered GuildResultInterceptRequest

### Player actions

- GuildLib.GetGuilds() / GuildLib:IsLoading(): client cache of memberships
- GuildLib.Accept() / GuildLib.Decline(): ClientGuildInviteResponse (traced)
- GuildLib.Create(name, eType[, master, council, member, tHolomark]): ClientGuildRegister (inferred)
- guild:RequestMembers(): roster request (ClientGuildOperation op 11 RosterRequest, traced)
- guild:RequestEventLogList(): event log (ClientGuildOperation op 32 RequestEventLog, traced)
- guild:Invite / Kick / Promote / Demote / PromoteMaster / Leave / Disband: ClientGuildOperation op 8 MemberInvite / 9 MemberRemove / 6 MemberPromote / 7 MemberDemote / 21 MakeLeader / 10 MemberQuit / 1 Disband (traced)
- guild:AddRank / RemoveRank / RenameRank / ModifyRank: ClientGuildOperation op 2 RankAdd / 3 RankDelete / 15 RankRename / 4 RankPermissions (traced)
- guild:SetMessageOfTheDay / SetInfoMessage / SetFlags / SetMemberNoteSelf / Rename: ClientGuildOperation op 27 MessageOfTheDay / AdditionalInfo / op 29 TaxUpdate / op 28 EditPlayerNote / GuildRename (traced for SetMessageOfTheDay, SetFlags, SetMemberNoteSelf; SetInfoMessage and Rename inferred)
- guild:PurchasePerk(id) / ActivatePerk(id): ClientGuildOperation op 25 PurchasePerk / ClientGuildPerkActivate (traced)
- guild:Modify(tHolomark): ClientGuildStandardModify (traced)
- guild:OpenBankTab(n) / CloseBankTab(): ClientGuildBankTabOpen (inferred)
- guild:BeginBankItemTransfer(item, count) + EndBankItemTransfer(tab, slot) / MoveBankItemToInventory(item): ClientGuildBankTransaction / ClientGuildBankTransaction2 (traced; depth 2 for EndBankItemTransfer)
- guild:DepositMoney(mon) / WithdrawMoney(mon): ClientGuildBankMoneyTransaction (traced)
- guild:RenameBankTab / SetBankTabPermissions / SetRankBankMoneyLimit(ToAll) / SetRankBankRepairLimit(ToAll): ClientGuildBankTabRename / ClientGuildOperation BankTabPermissions / op 24 WithdrawalLimitChange / op 30 RepairLimitChange (traced except SetBankTabPermissions, inferred)
- guild:RequestBankLogs / RequestMoneyLogs / RequestRepairLogs: ClientGuildOperation op 31 RequestBankLog (traced)
- guild:ListBossTokens(): ClientWarPartyBossTokensRequest (traced)
- HousingLib.ReserveCommunityPlot / RemoveCommunityPlotReservation: ClientGuildOperation op 41 / op 42 (traced)
- GameLib ShowGuildHolomark: ClientGuildHolomarkUpdate (traced; not used by these addons)
- GuildLib.GetPermissions(eType), GetCreateCost(eType), GetAlternateCreateCost(eType), CanCreate(eType), CanInvite(eType), GetMinimumLevel(eType), GetHolomarkModifyCost(), GetBankWithdrawLimits(), GetBanner*Icons(): static/config data used for client-side gating

<a id="crafting"></a>
## Crafting (tradeskills, schematics, circuit and coordinate crafting, talents, trainer, runecrafting)

*API:* [CraftingLib](libraries/CraftingLib.md)
*Addons:* [Crafting](addons/Crafting.md), [CraftingGrid](addons/CraftingGrid.md), [CraftingResume](addons/CraftingResume.md), [CraftingSummaryScreen](addons/CraftingSummaryScreen.md), [Tradeskills](addons/Tradeskills.md), [TradeskillTrainer](addons/TradeskillTrainer.md), [MasterCraftsman](addons/MasterCraftsman.md), [Runecrafting](addons/Runecrafting.md), [RuneSets](addons/RuneSets.md)

### UI flow

1. Learning: player interacts with a tradeskill trainer NPC (interaction 0x2b) -> client sends ClientEntityInteract and itself fires InvokeTradeskillTrainerWindow(unitTrainer) -> TradeskillTrainer lists unitTrainer:GetTrainerTradeskills().
2. Player clicks Learn/Swap -> CraftingLib.LearnTradeskill(id[, idDropped]) -> ClientTradeskillLearn (traced) -> UI fires TradeskillLearnedFromTHOR locally (non-harvesting) and closes; server is expected to update tradeskill/schematic state (ServerProfessionUpdate 0x860 -> ProfessionUpdated, traced; ServerSchematicAddLearned 0x85f, no Lua event traced) and ProfessionUpdated / TradeSkills_Learned (inferred) refresh Tradeskills.
3. Opening a station: player interacts with a crafting station (interaction 0x2c, 'server reply opens it' per trace; server message not traced) -> InvokeCraftingWindow -> CraftingResume: if GetCurrentCraft() has nSchematicId != 0 -> GenericEvent_CraftFromPL(resume) else AlwaysShowTradeskills (Tradeskills schematic list).
4. Player picks a schematic and clicks Craft -> GenericEvent_CraftFromPL(id) -> CraftingResume -> GenericEvent_StartCircuitCraft (bIsCircuitBoardCrafting) or GenericEvent_StartCraftingGrid (bIsCoordinateCrafting); if a different craft is in progress a Finish Old / Abandon popup appears first.
5. Circuit craft: Crafting window shows preview; player clicks Begin -> CraftingLib.CraftItem(idSchematic) -> NF ClientCraftingCraftItem (inferred) -> server starts the attempt and sends current-craft state (NF ServerCraftingCurrentCraft 0x854, no event traced) -> CraftingUpdateCurrent (inferred) -> InitCraftAttempt draws sockets from GetCurrentCraft().arStats, budget and fail cap.
6. Player selects power core, socket properties, charge levels and AP/SP split; all of this is local (tSocketInfo) and previewed with GetCurrentCraft(tSocketInfo) / GetPreviewInfo; Craft enabled when tResult.bIsValidCraft and a bag slot is free.
7. Player clicks Craft -> CraftingLib.CompleteCraft(tSocketInfo) -> ClientCraftingComplexCraft (ApSpSplitDelta, ChargeCounts, CraftStats) (traced, depth 2) -> GenericEvent_StartCraftCastBar starts the client-side cast bar.
8. Server finishes -> ServerCraftingFinish (0x853) -> CraftingDiscoveryHotCold (d1) and CraftingSchematicComplete (d2) (traced) -> CraftingSummaryScreen shows pass/fail, XP, returned materials; ServerItemAdd delivers the item (ItemAdded / ChannelUpdate_Crafting traced).
9. Coordinate craft: CraftingGrid; player optionally picks a catalyst and clicks start -> CraftingLib.CraftItem(idSchematic, itemCatalyst) -> CraftingUpdateCurrent (inferred) -> grid redraw.
10. Player buys/places additives -> CraftingLib.AddAdditive(item) -> NF ClientCraftingAdditive (inferred) -> server moves the craft vector and sends current craft -> CraftingUpdateCurrent -> marker drawn at GetCurrentCraft().fVectorX/Y; repeat up to nMaxAdditives.
11. Player clicks Craft -> CraftingLib.CompleteCraft() -> ClientCraftingSimpleCraft (traced, depth 2) -> ServerCraftingFinish -> CraftingDiscoveryHotCold(eHotCold, eDirection) (Cold/Warm/Hot/Success + 8-way direction, printed as a hint) and CraftingSchematicComplete; landing in an undiscovered circle -> CraftingSchematicLearned (server likely ServerSchematicAddLearned, event mapping inferred) -> grid rebuilds and summary lists the new schematic.
12. Auto/simple crafts (bIsAutoCraft): Tradeskills Simple Craft button (only at a crafting station) -> CraftingLib.CraftItem(id) only, no CompleteCraft -> NF ClientCraftingCraftItemAutoCraft (inferred) -> CraftingSchematicComplete.
13. Abandon: CraftingResume ActionConfirmButton CraftingAbandon -> NF ClientCraftingAbandon (inferred) -> GenericEvent_BotchCraft closes crafting windows.
14. Interruption: moving/leaving -> CraftingInterrupted (summary closes with movement message, post-craft blockers removed) and CraftingStationClose (Crafting window calls Event_CancelCrafting and closes).
15. Talents: Tradeskills Talents tab -> PickTradeskillTalent(idTradeskill, nTier, idTalent) -> ClientTradeskillPickTalent (traced); Reset -> ResetTradeskillTalents(id) -> ClientTradeskillResetTalents (traced); UI redraws after a fixed 1s timer from GetTradeskillTalents/GetTradeskillInfo.
16. Tech tree: crafting progress -> ServerAchievementUpdate (0x0af) -> ProfessionAchievementUpdated / TradeskillAchievementUpdate (traced) -> TradeskillTree redraw and summary progress lines.
17. Master Craftsman: interaction 0x57 -> client fires MasterCraftsmanOpen -> list GetUniversalSchematicsOwned items -> CraftItem(item) -> CraftingUpdateCurrent -> GenericEvent_StartCircuitCraft (universal schematics need no power core and can be crafted at the Master Craftsman).
18. Runecrafting: engraving station interaction 0x4f -> client fires TradeskillEngravingStationOpen -> CraftingResume -> GenericEvent_CraftingResume_OpenEngraving -> Runecrafting; rune creation uses CraftingLib.CraftItem(schematicId) then CraftingSchematicComplete.
19. Rune install: drop equipment -> pick rune -> CraftingLib.InstallRuneIntoSlot(item, full rune id array) -> ClientCraftingRuneInstall (traced) -> server modifies item -> ItemModified -> slots redrawn; ServerTradeskillSigilResult -> TradeSkillSigilResult(CraftingLib.CodeEnumTradeskillResult) (traced, not consumed by the stock addon).
20. Rune slot add/reroll/clear: ActionConfirmButtons RuneSlotAdd / RuneSlotReroll / RuneSlotClear (gold or service token) -> NF ClientCraftingRuneSlotAdd/Reroll/Clear (inferred) -> ItemModified.

### Implementation notes

- The current craft is server state that persists across window closes: every crafting entry point (station, schematic list, Master Craftsman, engraving) first checks GetCurrentCraft() and resumes it; the server must report it accurately (NF ServerCraftingCurrentCraft carries CraftStats, SchematicCount, AdditiveCount, DiscoveryRadiusMultiplier).
- CraftItem only starts the attempt for circuit/coordinate crafts; without a current-craft update -> CraftingUpdateCurrent the Crafting window stays in preview mode with no sockets, and Master Craftsman never hands off.
- CraftingSummaryScreen depends solely on CraftingSchematicComplete; if it never arrives (or idItemCrafted is 0) the cast bar remains and the post-craft blocker is not cleared (CraftingGrid only clears its mouse blocker after 3.25s).
- NF ServerCraftingFinish carries Pass, HotOrCold, Direction, EarnedXp, MaterialReturnedIds; the schematic/item ids in CraftingSchematicComplete appear to be filled client-side from current-craft state (inferred).
- The summary XP bar adds nEarnedXP to GetTradeskillInfo().nXp, so profession XP should be updated after (or at least not before) the finish message to avoid double counting on screen.
- Client-side checks are display-only: materials nNeeded vs nOwned, monMaxCraftingCost vs credits, free bag slot, station range, schematic bIsKnown/bIsOneUse, power core presence, additive affordability, max additives, tResult.bIsValidCraft and fail cap; the server must re-validate all of them.
- Universal schematics (bIsUniversal) need no power core and may be crafted at a Master Craftsman instead of a crafting station.
- Coordinate discovery results use CraftingLib.CodeEnumCraftingDiscoveryHotCold (Cold, Warm, Hot, Success) and CraftingLib.CodeEnumCraftingDirection (None, N, NE, E, SE, S, SW, W, NW); direction None suppresses the hint text.
- Talent pick/reset have no awaited reply: the UI redraws after 1s, so updated nTalentPoints / talent bActive (NF ServerProfessionUpdate) should arrive within that window or the tab shows stale data until reopened.
- Trainer allows 2 active (non-hobby) tradeskills (knMaxTradeskills); swaps pass the dropped tradeskill id; GetRelearnCooldown > 0 blocks swapping. ServerTradeskillRelearnCooldown (0x861) fires ProfessionUpdated (traced).
- Rune install sends the complete desired rune layout, not a single slot; runecrafting result codes are CraftingLib.CodeEnumTradeskillResult (Success, InsufficentFund, InvalidItem, InvalidSlot, MissingEngravingStation, ... RuneSlotLimit).
- Starting a P2P trade (P2PTradeInvite/P2PTradeWithTarget) closes in-progress crafting windows, and opening crafting UIs cancels trades.
- Interaction close: ServerInteractionChange (and death/instance dialogs) close the current NPC window; for crafting stations the close event is CraftingStationClose.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerCraftingFinish` (0x853) | [CraftingDiscoveryHotCold](events/C.md#ev-craftingdiscoveryhotcold) (1), [CraftingSchematicComplete](events/C.md#ev-craftingschematiccomplete) (2) |
| `ServerCraftingCurrentCraft` (0x854) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerTradeskillSigilResult` (0x85D) | [TradeSkillSigilResult](events/T.md#ev-tradeskillsigilresult) (0) |
| `ServerTradeskillRelearnCooldown` (0x861) | [ProfessionUpdated](events/P.md#ev-professionupdated) (0) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientCraftingAdditive` (0x84A) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientCraftingAbandon` (0x84D) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientTradeskillPickTalent` (0x84E) | `CraftingLib.PickTradeskillTalent` (0) |
| `ClientCraftingComplexCraft` (0x84F) | `CraftingLib.CompleteCraft` (2) |
| `ClientCraftingSimpleCraft` (0x850) | `CraftingLib.CompleteCraft` (2) |
| `ClientCraftingCraftItem` (0x851) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientCraftingCraftItemAutoCraft` (0x852) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientTradeskillLearn` (0x857) | `CraftingLib.LearnTradeskill` (0) |
| `ClientTradeskillResetTalents` (0x858) | `CraftingLib.ResetTradeskillTalents` (0) |
| `ClientCraftingRuneSlotAdd` (0x859) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientCraftingRuneSlotClear` (0x85A) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientCraftingRuneInstall` (0x85B) | `CraftingLib.InstallRuneIntoSlot` (0) |
| `ClientCraftingRuneSlotReroll` (0x85C) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [AlwaysHideTradeskills](events/A.md#ev-alwayshidetradeskills) | *(not in the client docs)* | addon (Lua generic event) |  |
| [AlwaysShowTradeskills](events/A.md#ev-alwaysshowtradeskills) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ChannelUpdate_Crafting](events/C.md#ev-channelupdate-crafting) |  | traced (indirect) | ServerItemAdd, ServerItemStackCountUpdate |
| [CloseCraftingWindow](events/C.md#ev-closecraftingwindow) | Fired when the UI explicity calls the Event_CloseCraftingWindow() function. | client-internal |  |
| [CloseTradeskillTrainerWindow](events/C.md#ev-closetradeskilltrainerwindow) | Fired if the player interacts with another unit while interacting with a tradeskill trainer. It's also fired when the Event_CloseTradeskill… | client (NPC interaction) | NPC interaction TradeskillTrainer close |
| [CombatLogCrafting](events/C.md#ev-combatlogcrafting) | Fires when the player finishes crafting an item using a non-simple craft schematic. | inferred from naming | (inferred) ServerCombatLog |
| [CraftingBotched](events/C.md#ev-craftingbotched) |  | unknown |  |
| [CraftingDiscoveryHotCold](events/C.md#ev-craftingdiscoveryhotcold) | Fires whenever the player completes a coordinate crafting session inside a discovery area. | traced (direct) | ServerCraftingFinish |
| [CraftingExtractItem](events/C.md#ev-craftingextractitem) |  | unknown |  |
| [CraftingInterrupted](events/C.md#ev-craftinginterrupted) | Fires whenever a crafting attempt is interrupted by the player moving or other external source. | traced (direct) | ServerSpellInterrupted1, ServerSpellInterrupted2 |
| [CraftingModItem](events/C.md#ev-craftingmoditem) | Fires when the player is holding ALT and clicks on an item. This fires when the mouse button is raised. | client-internal |  |
| [CraftingSchematicComplete](events/C.md#ev-craftingschematiccomplete) | Fires when the player finishes crafting an item. | traced (indirect) | ServerCraftingFinish |
| [CraftingSchematicInfoReceived](events/C.md#ev-craftingschematicinforeceived) |  | unknown |  |
| [CraftingSchematicLearned](events/C.md#ev-craftingschematiclearned) | Fires when the player learns a new crafting schematic. | client-internal |  |
| [CraftingSchematicList](events/C.md#ev-craftingschematiclist) |  | unknown |  |
| [CraftingStationClose](events/C.md#ev-craftingstationclose) | Fired when the player stops interacting with or moves too far away from a crafting station. | client (NPC interaction) | NPC interaction CraftingStation close |
| [CraftingUpdateCurrent](events/C.md#ev-craftingupdatecurrent) | Fires whenever the current crafting schematic is updated. This includes starting/resuming a schematic, adding additives and catalysts, addi… | unknown |  |
| [GenericEvent_BotchCraft](events/G.md#ev-genericevent-botchcraft) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_ClearCraftSummary](events/G.md#ev-genericevent-clearcraftsummary) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_CraftFromPL](events/G.md#ev-genericevent-craftfrompl) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_CraftSummaryMsg](events/G.md#ev-genericevent-craftsummarymsg) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_CraftingResume_CloseCraftingWindows](events/G.md#ev-genericevent-craftingresume-closecraftingwindows) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_CraftingResume_CloseEngraving](events/G.md#ev-genericevent-craftingresume-closeengraving) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_CraftingResume_OpenEngraving](events/G.md#ev-genericevent-craftingresume-openengraving) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_CraftingSummaryIsFinished](events/G.md#ev-genericevent-craftingsummaryisfinished) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_CraftingSummary_Closed](events/G.md#ev-genericevent-craftingsummary-closed) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_InitializeSchematicsTree](events/G.md#ev-genericevent-initializeschematicstree) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_InitializeTradeskillTalents](events/G.md#ev-genericevent-initializetradeskilltalents) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_InterfaceMenu_OpenEngraving](events/G.md#ev-genericevent-interfacemenu-openengraving) | *(not in the client docs)* | unknown |  |
| [GenericEvent_InterfaceMenu_ToggleEngraving](events/G.md#ev-genericevent-interfacemenu-toggleengraving) | *(not in the client docs)* | unknown |  |
| [GenericEvent_OpenToSearchSchematic](events/G.md#ev-genericevent-opentosearchschematic) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_OpenToSpecificSchematic](events/G.md#ev-genericevent-opentospecificschematic) | *(not in the client docs)* | unknown |  |
| [GenericEvent_RightClick_OpenEngraving](events/G.md#ev-genericevent-rightclick-openengraving) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_StartCircuitCraft](events/G.md#ev-genericevent-startcircuitcraft) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_StartCraftCastBar](events/G.md#ev-genericevent-startcraftcastbar) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_StartCraftingGrid](events/G.md#ev-genericevent-startcraftinggrid) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_StopCircuitCraft](events/G.md#ev-genericevent-stopcircuitcraft) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_StopCraftingGrid](events/G.md#ev-genericevent-stopcraftinggrid) | *(not in the client docs)* | addon (Lua generic event) |  |
| [InvokeCraftingWindow](events/I.md#ev-invokecraftingwindow) | Fires whenever the player interacts with a crafting station. | client-internal |  |
| [InvokeTradeskillTrainerWindow](events/I.md#ev-invoketradeskilltrainerwindow) | Fires whenever the player interacts with a tradeskill trainer. | client (NPC interaction) | NPC interaction TradeskillTrainer open |
| [LootStackItemSentToTradeskillBag](events/L.md#ev-lootstackitemsenttotradeskillbag) | *(not in the client docs)* | addon (Lua generic event) |  |
| [MasterCraftsmanClose](events/M.md#ev-mastercraftsmanclose) |  | client (NPC interaction) | NPC interaction MasterCraftsman close |
| [MasterCraftsmanOpen](events/M.md#ev-mastercraftsmanopen) |  | client (NPC interaction) | NPC interaction MasterCraftsman open |
| [ServiceTokenClosed_RuneCrafting](events/S.md#ev-servicetokenclosed-runecrafting) | *(not in the client docs)* | unknown |  |
| [ToggleTradeskillInventoryFromBag](events/T.md#ev-toggletradeskillinventoryfrombag) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ToggleTradeskills](events/T.md#ev-toggletradeskills) | Fires whenever the player presses the key bound to Tradeskills. This only fires for the player that pressed the key. | client-internal |  |
| [TradeSkills_Crafting](events/T.md#ev-tradeskills-crafting) |  | unknown |  |
| [TradeskillAchievementComplete](events/T.md#ev-tradeskillachievementcomplete) | Fires whenever the player finishes an entry on a tradeskill's tech tree. | traced (direct) | ServerAchievementInit, ServerAchievementUpdate |
| [TradeskillAchievementUpdate](events/T.md#ev-tradeskillachievementupdate) | Fires whenever progress is made on an entry in the player's tech tree. | traced (direct) | ServerAchievementInit, ServerAchievementUpdate |
| [TradeskillEngravingStationClose](events/T.md#ev-tradeskillengravingstationclose) | Fires whenever the player interacts with another NPC or moves away from the Engraving Station while they are interacting with it. | client (NPC interaction) | NPC interaction EngravingStation close |
| [TradeskillEngravingStationOpen](events/T.md#ev-tradeskillengravingstationopen) | Fires whenever the player interacts with an Engraving Station NPC. | client (NPC interaction) | NPC interaction EngravingStation open |
| [TradeskillLearnedFromTHOR](events/T.md#ev-tradeskilllearnedfromthor) | *(not in the client docs)* | addon (Lua generic event) |  |

### What the UI waits for

- InvokeCraftingWindow: crafting station opened (routes to resume or schematic list).
- InvokeTradeskillTrainerWindow(unitTrainer) / CloseTradeskillTrainerWindow: trainer open/close.
- CraftingUpdateCurrent: after CraftItem/AddAdditive/CompleteCraft; Crafting draws sockets only on this, CraftingGrid redraws (or reopens if the current craft became nil), MasterCraftsman hands off to the Crafting window.
- CraftingSchematicComplete(idSchematic, bPass, nEarnedXP, arMaterialReturnedIds, idSchematicCrafted, idItemCrafted): the only trigger for the result panel; ignored if idItemCrafted == 0.
- CraftingDiscoveryHotCold(eHotCold, eDirection): coordinate craft hint and attempt-marker history.
- CraftingSchematicLearned(eTradeskill, idSchematic): rebuild grid / schematic list, summary line.
- CraftingInterrupted: cancels cast bar and post-craft blockers.
- CraftingStationClose: closes Crafting window (with Event_CancelCrafting).
- TradeSkills_Learned / TradeskillLearnedFromTHOR: open/refresh Tradeskills window.
- ProfessionAchievementUpdated / TradeskillAchievementUpdate: tech tree and summary progress.
- TradeskillEngravingStationOpen / TradeskillEngravingStationClose: runecrafting window.
- MasterCraftsmanOpen / MasterCraftsmanClose: universal crafting.
- ItemModified: runecrafting slot redraw after install/add/reroll/clear.
- UpdateInventory / PlayerCurrencyChanged: material, cost and core availability re-checks.
- TradeSkillFloater(unit, strMessage): extra summary text.

### Player actions

- CraftingLib.LearnTradeskill(eTradeskill[, eDropped]): learn or swap a tradeskill -> ClientTradeskillLearn (traced).
- CraftingLib.PickTradeskillTalent(eTradeskill, nTier, idTalent) -> ClientTradeskillPickTalent (traced).
- CraftingLib.ResetTradeskillTalents(eTradeskill) -> ClientTradeskillResetTalents (traced).
- CraftingLib.CraftItem(idSchematic[, itemCatalyst]) / CraftItem(item) at Master Craftsman: begin a craft attempt (or perform an auto craft) -> NF ClientCraftingCraftItem / ClientCraftingCraftItemAutoCraft (inferred).
- CraftingLib.AddAdditive(itemAdditive): add one additive to the coordinate craft -> NF ClientCraftingAdditive (inferred).
- CraftingLib.CompleteCraft(tSocketInfo): finish circuit craft with chosen power core/charges/AP-SP -> ClientCraftingComplexCraft (traced, depth 2).
- CraftingLib.CompleteCraft(): finish coordinate craft -> ClientCraftingSimpleCraft (traced, depth 2).
- ActionConfirmButton CodeEnumConfirmButtonType.CraftingAbandon: abandon current craft -> NF ClientCraftingAbandon (inferred).
- CraftingLib.InstallRuneIntoSlot(itemSource, arRuneItemIds) -> ClientCraftingRuneInstall (traced).
- ActionConfirmButton RuneSlotAdd / RuneSlotReroll / RuneSlotClear(item, nSlot, bExtract, bServiceToken) -> NF ClientCraftingRuneSlotAdd / ClientCraftingRuneSlotReroll / ClientCraftingRuneSlotClear (inferred).
- Event_CancelCrafting / Event_CancelMasterCraftsman / Event_CancelEngravingStation / Event_CancelTradeskillTraining: deselect the interaction target and fire the matching close event (no message traced).
- Read-only (client data/state): GetSchematicInfo, GetSchematicList, GetKnownTradeskills, GetTradeskillInfo, GetTradeskillTalents, GetTradeskillTalentRespecCost, GetRelearnCooldown, GetRelearnCost, GetAvailablePowerCores, GetAvailableProperties, GetAvailableAdditives, GetAvailableCatalysts, GetPreviewInfo, GetCurrentCraft, IsAtCraftingStation, IsAtMasterCraftsman, IsAtEngravingStation, GetUniversalSchematicsOwned, GetEngravingInfo, GetValidRuneItems, GetRunecrafting* / GetRuneSet*.

<a id="marketplace"></a>
## Marketplace (commodity exchange, item auction house, CREDD exchange, listings)

*API:* [MarketplaceLib](libraries/MarketplaceLib.md), [CommodityOrder](libraries/CommodityOrder.md), [ItemAuction](libraries/ItemAuction.md), [CREDDExchangeLib](libraries/CREDDExchangeLib.md), [CREDDExchangeOrder](libraries/CREDDExchangeOrder.md)
*Addons:* [MarketplaceAuction](addons/MarketplaceAuction.md), [MarketplaceCommodity](addons/MarketplaceCommodity.md), [MarketplaceCREDD](addons/MarketplaceCREDD.md), [MarketplaceListings](addons/MarketplaceListings.md)

### UI flow

1. Commodity: player interacts with a commodities NPC (interaction 0x4b) -> ClientEntityInteract; client fires ToggleMarketplaceWindow itself -> MarketplaceCommodity checks EconomyParticipation entitlement and opens.
2. On open -> MarketplaceLib.RequestOwnedCommodityOrders -> ClientRequestOwnedCommodityOrders (traced) -> ServerOwnedCommodityOrders (0x64c) -> OwnedCommodityOrders(arOrders) (traced) -> order-slot counter.
3. Category/search/tab change -> rows built hidden and MarketplaceLib.RequestCommodityInfo(itemId) per item -> ClientRequestCommodityInfo (traced) -> ServerCommodityInfoResults (0x24c) -> CommodityInfoResults(nItemId, tStats, tOrders) (traced) -> row shown with top 1/10/50 buy/sell prices.
4. Player enters qty/price and confirms -> CommodityOrder.newBuyOrder/newSellOrder + SetCount/SetPrices/SetForceImmediate, posted by ActionConfirmButton MarketplaceCommoditiesSubmit -> NF ClientCommoditySellOrderSubmit (carries the CommodityOrder; buy-side message name inferred) -> ServerCommodityOrderResult (0x6db) -> PostCommodityOrderResult(eResult, order, nActualCost) (traced) -> 4s result banner, re-request CommodityInfo, slot count +1 if IsPosted().
5. Order filled partly by others -> ServerCommodityAuctionFilledPartial (0x24a) -> CommodityAuctionFilledPartial(nFilledCount, order) (traced) -> Listings merge; order removed/filled/expired -> ServerCommodityAuctionRemoved (0x24b, no event traced) -> CommodityAuctionRemoved(eAuctionEventType, order) (inferred) -> slot count -1, Listings drop row.
6. Auction house: interaction 0x4c -> client fires ToggleAuctionWindow -> MarketplaceAuction opens -> RequestOwnedItemAuctions -> ClientRequestOwnedItemAuctions (traced) -> ServerOwnedItemAuctions (0x64d) -> OwnedItemAuctions (traced) -> auction/bid slot counter.
7. Browse/search -> local SearchAuctionableItems resolves item ids (no server hit) -> RequestItemAuctionsByItems/ByFamily/ByCategory/ByType(id(s), nPage, eAuctionSort, bReverse, arFilters, ..., nPropertySort) -> NF ClientAuctionsByFilterRequest (inferred) -> ServerAuctionSearchResults (0x563) -> ItemAuctionSearchResults(nPage, nTotalResults, arAuctions) (traced) -> list + paging, WaitScreen hidden.
8. Bid/Buyout -> ActionConfirmButton MarketplaceAuctionBuySubmit(auction, bBuyout, monBid) -> NF ClientAuctionBuyOrderSubmit (inferred) -> ServerAuctionBidResult (0x560) -> ItemAuctionBidResult(eResult, auction) (traced) -> banner; Ok or NotFound re-runs last search.
9. Post auction -> select bag item (similar listings fetched via RequestItemAuctionsByItems) -> ActionConfirmButton MarketplaceAuctionSellSubmit(item, monBid, monBuyout) -> NF ClientAuctionSellOrderSubmit (inferred) -> ServerAuctionPostResult (0x6dd) -> PostItemAuctionResult(eResult, auction) (traced) -> banner + RequestOwnedItemAuctions.
10. Async auction notifications: ServerAuctionWon (0x564) -> ItemAuctionWon (sold/won loot message), ServerAuctionOutbid (0x562) -> ItemAuctionOutbid, ServerAuctionExpired (0x561) -> ItemAuctionExpired, ServerAuctionBidPosted (0x55f) -> ItemAuctionBidPosted (all traced); each triggers RequestOwnedItemAuctions.
11. CREDD: interaction 0x52 -> client fires ToggleCREDDExchangeWindow -> CREDDExchangeLib.RequestExchangeInfo -> ClientCreddExchangeInfoRequest (traced) -> ServerCreddExchangeInfo (0x26a) -> CREDDExchangeInfoResults(arMarketStats, arOrders) (traced) -> prices, refresh re-enabled.
12. CREDD trade -> ActionConfirmButton CREDDExchangeSubmit(bBuy, monAmount, bNow) -> NF ClientCreddExchangeBuyOrderSubmit / ClientCreddExchangeSellOrderSubmit (inferred) -> WaitingScreen -> AccountOperationResults(eOperation, eResult) (ServerAccountOperationResult 0x970, traced) -> result banner; UI also re-sends RequestExchangeInfo.
13. CREDD log tab -> CREDDExchangeLib.GetCREDDHistory -> ClientCreddHistoryRequest (traced) -> NF ServerCreddOperationHistory -> CREDDOperationHistoryResults(tHistory) (inferred).
14. Listings: opened from menu or from any exchange -> RequestOwnedCommodityOrders + RequestOwnedItemAuctions + RequestExchangeInfo -> three result events -> grouped lists (also requested at addon load for the menu alert).
15. Cancel: ItemAuction:Cancel() -> ClientAuctionCancel (traced) -> ServerAuctionCancelResult (0x565) -> ItemCancelResult(eResult, auction) (traced); CommodityOrder:Cancel() -> ClientCommodityOrderCancel (traced) -> CommodityAuctionRemoved (inferred); CREDDExchangeLib.CancelOrder(order) -> ClientCreddExchangeOrderCancel (traced) then full re-request.
16. Server disables a market -> ServerMarketplaceStatus (0x640) -> ItemAuctionsDisabled / CommodityAuctionsDisabled (traced) and closes the current NPC interaction window.
17. Leaving range -> ServerInteractionChange closes -> MarketplaceWindowClose / AuctionWindowClose / CREDDExchangeWindowClose; closing from UI calls Event_CancelCommodities / Event_CancelAuctionhouse / Event_CancelCREDDExchange.

### Implementation notes

- Commodity rows are hidden until CommodityInfoResults with the matching nItemId arrives; a server that ignores ClientRequestCommodityInfo makes the exchange look empty. Reply once per requested item, including items with no orders (zero prices are shown as 'no data').
- tStats must provide arBuyOrderPrices and arSellOrderPrices with at least 3 entries (indexed 1..3, each with monPrice and nCount) and nSellOrderCount; the UI indexes them unconditionally. CREDD stats use the same shape.
- The auction search WaitScreen and CREDD WaitingScreen only clear on ItemAuctionSearchResults / AccountOperationResults respectively; always reply, even with zero results or an error.
- Result enum for commodity and auction posts/bids/cancels is MarketplaceLib.AuctionPostResult (Ok, DbFailure, Item_BadId, NotReady, CannotFillOrder, TooManyOrders, OrderTooBig, NotFound, BidTooLow, OwnItem, BidTooHigh, AlreadyHasBid, NotEnoughToFillQuantity, NotEnoughCash, ItemAuctionDisabled, CommodityDisabled, TooManyBids); CREDD uses CREDDExchangeLib.CodeEnumAccountOperationResult.
- Buy Now / Sell Now are normal orders with ForceImmediate set; CannotFillOrder is the expected reply when no matching order can fill them.
- Client-side commodity checks (display only): price >= 1 copper, 1 <= qty <= MarketplaceLib.kMaxCommodityOrder, buy cost includes max(total*kfCommodityBuyOrderTaxMultiplier, knCommodityBuyOrderTaxMinimum), sell shows kCommodityAuctionRake cut, CommodityAccess reward property, order slot limit from CommodityOrders reward property.
- Client-side auction checks: item IsAuctionable and an instance; bid >= 1; bid <= buyout when buyout > 0; bid >= max(minBid, currentBid) and <= cash; cannot bid on own or when already top bidder; AuctionAccess reward property; listing duration kItemAuctionListTimeDays; deposit from GetItemAuctionCost.
- Auction search paging is 0-based (nPage), page size MarketplaceLib.kAuctionSearchPageSize; nTotalResults drives page buttons.
- Cancelling an auction with bids is expected to fail with AlreadyHasBid (MarketplaceListings shows a dedicated message).
- All three exchanges plus Listings require the EconomyParticipation entitlement (guests are refused client-side); Listings polls owned orders/auctions/CREDD at login.
- Partial fills and posts are matched to cached orders by object identity, so order ids in update messages should be stable.
- ItemAuctionWon is used both for won and sold auctions (aucCurrent:IsOwned() picks the message).
- CREDD submit passes the pre-tax amount; the UI adds kfCREDDExchangeBuyTaxMultiplier and kCREDDExchangeBuyRake for display. Bound CREDD comes from AccountItemLib CREDD account currency; escrow from pending account item groups.
- **Where the constants live** (found in the client binary, `MarketplaceLib` registration at RVA `0x761170`): GameFormula 1074 (list times, 7 days), 1075 (rake, 12), 1081 (max order, 200), 1130 (buy tax 0.02 and minimum 500), 1049 (the fee `GetItemAuctionCost` shows: 25% of the item's sell price, per item times the stack, at least 100 copper), 1056 (the 300/1800/7200/43200 s limits of `GetTimeRemainingEnum`); the slot limits `GetMaxCommodityOrders`, `GetMaxBids`, `GetMaxAuctions` are reward properties 15, 16, 17.
- `ClientAuctionCancel` packs the item (18 bits) before the auction id. An auction's `ExpirationTime` is the seconds left, a commodity order's list and expiration times are FILETIMEs.
- `ClientCommoditySellOrderSubmit` carries buy orders too (`IsBuyOrder`); there is no separate buy message. The order limit is checked per side.
- A reference implementation of all of this (Elixir): `docs/research/2026-10-12-marketplace.md`.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerCommodityAuctionFilledPartial` (0x24A) | [CommodityAuctionFilledPartial](events/C.md#ev-commodityauctionfilledpartial) (0) |
| `ServerCommodityAuctionRemoved` (0x24B) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerCommodityInfoResults` (0x24C) | [CommodityInfoResults](events/C.md#ev-commodityinforesults) (1) |
| `ServerCreddExchangeInfo` (0x26A) | [CREDDExchangeInfoResults](events/C.md#ev-creddexchangeinforesults) (1) |
| `ServerAuctionBidPosted` (0x55F) | [ItemAuctionBidPosted](events/I.md#ev-itemauctionbidposted) (0) |
| `ServerAuctionBidResult` (0x560) | [ItemAuctionBidResult](events/I.md#ev-itemauctionbidresult) (0) |
| `ServerAuctionExpired` (0x561) | [ItemAuctionExpired](events/I.md#ev-itemauctionexpired) (0) |
| `ServerAuctionOutbid` (0x562) | [ItemAuctionOutbid](events/I.md#ev-itemauctionoutbid) (0) |
| `ServerAuctionSearchResults` (0x563) | [ItemAuctionSearchResults](events/I.md#ev-itemauctionsearchresults) (1) |
| `ServerAuctionWon` (0x564) | [ItemAuctionWon](events/I.md#ev-itemauctionwon) (0) |
| `ServerAuctionCancelResult` (0x565) | [ItemCancelResult](events/I.md#ev-itemcancelresult) (0) |
| `ServerMarketplaceStatus` (0x640) | [ItemAuctionsDisabled](events/I.md#ev-itemauctionsdisabled) (1), [CommodityAuctionsDisabled](events/C.md#ev-commodityauctionsdisabled) (2) · closes the current NPC interaction window |
| `ServerOwnedCommodityOrders` (0x64C) | [OwnedCommodityOrders](events/O.md#ev-ownedcommodityorders) (1) |
| `ServerOwnedItemAuctions` (0x64D) | [OwnedItemAuctions](events/O.md#ev-owneditemauctions) (1) |
| `ServerCommodityOrderResult` (0x6DB) | [PostCommodityOrderResult](events/P.md#ev-postcommodityorderresult) (1) |
| `ServerAuctionPostResult` (0x6DD) | [PostItemAuctionResult](events/P.md#ev-postitemauctionresult) (0) |
| `ServerCreddOperationHistory` (0x978) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerCreddRedeemResult` (0x97B) | [CREDDRedeemResult](events/C.md#ev-creddredeemresult) (1) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientCommodityOrderCancel` (0x093) | `CommodityOrder:Cancel` (0) |
| `ClientAuctionCancel` (0x094) | `ItemAuction:Cancel` (0) |
| `ClientCreddExchangeBuyOrderSubmit` (0x265) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientCreddExchangeOrderCancel` (0x267) | `CREDDExchangeLib.CancelOrder` (0) |
| `ClientCreddExchangeInfoRequest` (0x269) | `CREDDExchangeLib.RequestExchangeInfo` (0) |
| `ClientCreddExchangeSellOrderSubmit` (0x26B) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientRequestCommodityInfo` (0x3E6) | `MarketplaceLib.RequestCommodityInfo` (0) |
| `ClientCreddHistoryRequest` (0x3E7) | `CREDDExchangeLib.GetCREDDHistory` (0) |
| `ClientRequestOwnedCommodityOrders` (0x3EC) | `MarketplaceLib.RequestOwnedCommodityOrders` (0) |
| `ClientRequestOwnedItemAuctions` (0x3ED) | `MarketplaceLib.RequestOwnedItemAuctions` (0) |
| `ClientAuctionBuyOrderSubmit` (0x55E) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientCommoditySellOrderSubmit` (0x6DA) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientAuctionSellOrderSubmit` (0x6DC) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientCreddRedeem` (0x770) | `AccountItemLib.RedeemCREDD` (0) |
| `ClientAuctionsByFilterRequest` (0x7DC) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [AccountCREDDRedeemed](events/A.md#ev-accountcreddredeemed) |  | unknown |  |
| [AuctionWindowClose](events/A.md#ev-auctionwindowclose) | Fires whent he player moves out of range of an Auctioneer NPC. | client (NPC interaction) | NPC interaction ItemAuctionhouse close |
| [CREDDExchangeInfoResults](events/C.md#ev-creddexchangeinforesults) | Returns results for the CREDDExchangeLib.RequestExchangeInfo() call from the server. | traced (direct) | ServerCreddExchangeInfo |
| [CREDDExchangeOperationResults](events/C.md#ev-creddexchangeoperationresults) |  | unknown |  |
| [CREDDExchangeOrderSubmitted](events/C.md#ev-creddexchangeordersubmitted) |  | unknown |  |
| [CREDDExchangeWindowClose](events/C.md#ev-creddexchangewindowclose) | Fires when the player changes their interaction target from a CREDD Exchange to another NPC, when a player moves far enough away from a CRE… | client (NPC interaction) | NPC interaction CREDDExchange close |
| [CREDDOperationHistoryResults](events/C.md#ev-creddoperationhistoryresults) | Returns the results of the CREDDExchangeLib.GetCREDDHistory() call. | inferred from naming | (inferred) ServerCreddOperationHistory |
| [CREDDRedeemResult](events/C.md#ev-creddredeemresult) |  | traced (direct) | ServerCreddRedeemResult |
| [CommodityAuctionFilledPartial](events/C.md#ev-commodityauctionfilledpartial) | Fires whenever a buy or sell order on the Commodities Exchange is partially filled by another player. | traced (direct) | ServerCommodityAuctionFilledPartial |
| [CommodityAuctionRemoved](events/C.md#ev-commodityauctionremoved) | Fires whenever a buy or sell order is removed from the Commodities Exchange. | inferred from naming | (inferred) ServerCommodityAuctionRemoved |
| [CommodityAuctionsDisabled](events/C.md#ev-commodityauctionsdisabled) | Fired when the Commodity Exchange gets disabled or enabled. | traced (indirect) | ServerMarketplaceStatus |
| [CommodityInfoResults](events/C.md#ev-commodityinforesults) | Fires for each item returned by MarketplaceLib.RequestCommodityInfo(). It contains information on all of the buy and sell orders out for th… | traced (direct) | ServerCommodityInfoResults |
| [InterfaceMenu_ToggleMarketplaceListings](events/I.md#ev-interfacemenu-togglemarketplacelistings) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ItemAuctionBidPosted](events/I.md#ev-itemauctionbidposted) | Fires whenever someone places a bid on an item that the player has posted on the Auction House. This does not apply for items where the per… | traced (direct) | ServerAuctionBidPosted |
| [ItemAuctionBidResult](events/I.md#ev-itemauctionbidresult) | Fires whenever the player places a bid or selects the "Buy Now" option for an item on the auction house. | traced (direct) | ServerAuctionBidResult |
| [ItemAuctionBuyOrderSubmitted](events/I.md#ev-itemauctionbuyordersubmitted) |  | unknown |  |
| [ItemAuctionExpired](events/I.md#ev-itemauctionexpired) | Fires whenever an auction's listing expires. | traced (direct) | ServerAuctionExpired |
| [ItemAuctionOutbid](events/I.md#ev-itemauctionoutbid) | Fires whenever someone else places a higher bid or buys an auction that the player had bid on. | traced (direct) | ServerAuctionOutbid |
| [ItemAuctionSearchResults](events/I.md#ev-itemauctionsearchresults) | Returns results from the the MarketplaceLib.SearchAuctionableItems() function. | traced (direct) | ServerAuctionSearchResults |
| [ItemAuctionSellOrderSubmitted](events/I.md#ev-itemauctionsellordersubmitted) |  | unknown |  |
| [ItemAuctionWon](events/I.md#ev-itemauctionwon) | Fires whenever the player wins an auction. | traced (direct) | ServerAuctionWon |
| [ItemAuctionsDisabled](events/I.md#ev-itemauctionsdisabled) | Fires if the Auction House is disabled or re-enabled by the server. | traced (direct) | ServerMarketplaceStatus |
| [MarketplaceCommoditiesSubmitted](events/M.md#ev-marketplacecommoditiessubmitted) |  | unknown |  |
| [MarketplaceWindowClose](events/M.md#ev-marketplacewindowclose) | Fires whenever the player is interacting with the Commodities Exchange NPC, then interacts with another NPC or moves too far from the Commo… | client (NPC interaction) | NPC interaction CommodityMarketplace close |
| [OwnedCommodityOrders](events/O.md#ev-ownedcommodityorders) | Fires in response to MarketplaceLib.RequestOwnedCommodityOrders(). | traced (direct) | ServerOwnedCommodityOrders |
| [OwnedItemAuctions](events/O.md#ev-owneditemauctions) | Fires in response to the MarketplaceLib.RequestOwnedItemAuctions() function. | traced (direct) | ServerOwnedItemAuctions |
| [PostCommodityOrderResult](events/P.md#ev-postcommodityorderresult) | Fires whenever the player attempts to post a buy or sell order on the commodities exchange. Informs the player if the order was successfull… | traced (direct) | ServerCommodityOrderResult |
| [PostItemAuctionResult](events/P.md#ev-postitemauctionresult) | Fires when the player attempts to post an auction on the Auction House. | traced (direct) | ServerAuctionPostResult |
| [ToggleAuctionList](events/T.md#ev-toggleauctionlist) | Fires whenever the player presses the keybinding tied to the Marketplace Listings. This event is only fired for the player who presses the… | client-internal |  |
| [ToggleAuctionWindow](events/T.md#ev-toggleauctionwindow) | Fires when the player interacts with an auctioneer NPC. This is only fired for the player who pressed the keybinding. | client (NPC interaction) | NPC interaction ItemAuctionhouse open |
| [ToggleCREDDExchangeWindow](events/T.md#ev-togglecreddexchangewindow) | Fires when the player interacts with a CREDD Exchange NPC. | client (NPC interaction) | NPC interaction CREDDExchange open |
| [ToggleListingsFromAuctionHouse](events/T.md#ev-togglelistingsfromauctionhouse) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ToggleListingsFromCREDD](events/T.md#ev-togglelistingsfromcredd) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ToggleMarketplaceWindow](events/T.md#ev-togglemarketplacewindow) | Fires whenever the player interacts with a Commodities Marketplace NPC. This is only handled by the player who triggered the event. | client (NPC interaction) | NPC interaction CommodityMarketplace open |

### What the UI waits for

- ToggleMarketplaceWindow / ToggleAuctionWindow / ToggleCREDDExchangeWindow: client-fired on NPC interaction; open the windows.
- CommodityInfoResults: one per requested item id; rows stay invisible until it arrives.
- OwnedCommodityOrders / OwnedItemAuctions: slot counters and Listings content.
- PostCommodityOrderResult(eResult, order, nActualCost): commodity post feedback.
- CommodityAuctionRemoved / CommodityAuctionFilledPartial: keep counts and Listings current.
- ItemAuctionSearchResults(nPage, nTotalResults, arAuctions): fills buy list or sell-side similar listings; WaitScreen waits on it.
- PostItemAuctionResult / ItemAuctionBidResult / ItemCancelResult: auction feedback.
- ItemAuctionWon / ItemAuctionOutbid / ItemAuctionExpired / ItemAuctionBidPosted: async notifications.
- CREDDExchangeInfoResults(arMarketStats, arOrders): CREDD prices and the player's CREDD orders.
- AccountOperationResults(eOperation, eResult): CREDD transaction result (clears WaitingScreen).
- CREDDOperationHistoryResults(tHistory): CREDD log.
- ItemAuctionsDisabled / CommodityAuctionsDisabled: market availability.
- MarketplaceWindowClose / AuctionWindowClose / CREDDExchangeWindowClose: range/interaction close.
- PlayerCurrencyChanged / UpdateInventory / AccountInventoryUpdate: affordability and sellable lists.

### Player actions

- MarketplaceLib.RequestOwnedCommodityOrders() -> ClientRequestOwnedCommodityOrders (traced).
- MarketplaceLib.RequestCommodityInfo(idItem) -> ClientRequestCommodityInfo (traced).
- MarketplaceLib.RequestOwnedItemAuctions() -> ClientRequestOwnedItemAuctions (traced).
- MarketplaceLib.RequestItemAuctionsByItems / ByFamily / ByCategory / ByType(..., nPage, eAuctionSort, bReverse, arFilters, nil, nil, nPropertySort) -> NF ClientAuctionsByFilterRequest (inferred).
- CommodityOrder.newBuyOrder / newSellOrder(idItem), :SetCount, :SetPrices, :SetForceImmediate, :CanPost: client-side order construction/validation.
- ActionConfirmButton MarketplaceCommoditiesSubmit(order) -> NF ClientCommoditySellOrderSubmit (inferred).
- ActionConfirmButton MarketplaceAuctionSellSubmit(item, monBid, monBuyout) -> NF ClientAuctionSellOrderSubmit (inferred).
- ActionConfirmButton MarketplaceAuctionBuySubmit(auction, bBuyout, monBid) -> NF ClientAuctionBuyOrderSubmit (inferred).
- ItemAuction:Cancel() -> ClientAuctionCancel (traced); CommodityOrder:Cancel() -> ClientCommodityOrderCancel (traced).
- CREDDExchangeLib.RequestExchangeInfo() -> ClientCreddExchangeInfoRequest (traced).
- CREDDExchangeLib.GetCREDDHistory() -> ClientCreddHistoryRequest (traced).
- CREDDExchangeLib.CancelOrder(order) -> ClientCreddExchangeOrderCancel (traced).
- ActionConfirmButton CREDDExchangeSubmit(bBuy, monAmount, bNow) -> NF ClientCreddExchangeBuyOrderSubmit / ClientCreddExchangeSellOrderSubmit (inferred).
- Local only: GetCommodityFamilies/Categories/Types, SearchCommodityItems, GetAuctionableFamilies/Categories/Types, SearchAuctionableItems, GetItemProperties, GetItemAuctionCost, GetMaxCommodityOrders, GetMaxAuctions, GetMaxBids.
- Event_CancelCommodities / Event_CancelAuctionhouse / Event_CancelCREDDExchange: end the NPC interaction (no message traced).

<a id="matchmaking"></a>
## Matchmaking: queues, role check, ready/join, match lifecycle, vote kick/surrender, replacements

*API:* [MatchingGame](libraries/MatchingGame.md), [MatchingGameLib](libraries/MatchingGameLib.md), [MatchMakingLib](libraries/MatchMakingLib.md), [LeaderboardLib](libraries/LeaderboardLib.md)
*Addons:* [MatchMaker](addons/MatchMaker.md), [MatchTracker](addons/MatchTracker.md), [PvPKillBoard](addons/PvPKillBoard.md), [Warplots](addons/Warplots.md), [InstanceSettings](addons/InstanceSettings.md), [Leaderboards](addons/Leaderboards.md), [DungeonMedals](addons/DungeonMedals.md)

### UI flow

1. Player opens the Content Finder (ToggleGroupFinder). MatchMaker builds the match list client-side from MatchMakingLib.GetMatchMakingEntries and reads penalties, eligible roles and guild teams. It sends GameLib.RequestRewardUpdate per reward content type, traced to ClientRewardRotationsRequestUpdate.
2. Player selects matches and roles and clicks Solo Queue, which calls MatchMakingLib.Queue(arMatches, tOptions), or Join as Group, which calls MatchMakingLib.QueueAsGroup(arMatches, tOptions). tOptions is {bVeteran, bFindOthers, arRoles} for PvE and {bAsMercenary, arRoles} for PvP. Both are traced to ClientMatchingQueue / ClientMatchingQueueRandom; NexusForever's ClientMatchingQueueParty is not traced.
3. Group queue: the server starts a role check. Traced: 0x5f1 ServerMatchingRoleCheckStarted -> MatchingRoleCheckStarted(bRolesRequired). ConfirmRole.lua opens RoleConfirm, and MatchMaker shows a 'queue pending' blocker if grouped.
4. Each member answers with MatchingGameLib.ConfirmRole(tRoles) (traced: ClientMatchingRoleCheckResponse) or MatchingGameLib.DeclineRoleCheck() (traced: ClientMatchingRoleCheckResponse).
5. Role check aborted: traced 0x5e1 ServerMatchingQueueResultAnnounce -> MatchingRoleCheckCanceled (also MatchingCancelPendingGame and MatchLeft). The RoleConfirm popup and blocker close.
6. Queue joined: traced 0x5df ServerMatchingQueueJoin -> MatchingJoinQueue(eMatchType). MatchMaker.OnJoinQueue opens the queue-status window from MatchMakingLib.GetQueuedEntries and starts its 1-second timer.
7. While queued: traced 0x628 ServerMatchingAverageWaitTimeUpdate -> MatchingAverageWaitTimeUpdated, and 0x5d9 ServerMatchingPenaltyUpdated (also 0x436) -> MatchingPenaltyUpdated, which triggers CheckQueuePenalties. ServerMatchingEligibilityChanged is presumably behind MatchingEligibilityChanged (inferred), which triggers RecalculateContents.
8. Leaving the queue: the Leave All button calls MatchMakingLib.LeaveAllQueues() (traced: ClientMatchingQueueLeaveAll). The per-type button calls entry:LeaveQueue() (traced: ClientMatchingQueueLeave) or entry:LeaveQueueAsGroup() (traced: ClientMatchingQueueLeaveAsGroup). Then MatchingLeaveQueue(tQueuesLeft) fires, which removes those rows and destroys the window when nothing remains queued. It is traced (depth 3) from 0x5e1 ServerMatchingQueueResultAnnounce and 0x5e3 ServerMatchingQueueStatus.
9. Match found: traced 0x5ca ServerMatchingMatchReady -> MatchingGameReady(bInProgress). For a match already in progress: 0x5c4 ServerMatchingMatchInProgressReady -> MatchingGamePendingUpdate and MatchingGameReady. The JoinGame popup opens with a type-specific sound, a 'Found X' title and a rated warning for rated PvP types.
10. Player clicks Yes/No. These are action-confirm buttons with GameLib.CodeEnumConfirmButtonType.MatchingGameRespondToPending true/false (inferred: ClientMatchingMatchReadyResponse or ClientMatchingGameReadyResponse in NexusForever). The popup closes, and so does the Content Finder.
11. Waiting for others: traced 0x5cc ServerMatchingMatchParticipantCountUpdate -> MatchingGamePendingUpdate(bCompleted). MatchMaker reads MatchingGameLib.GetPendingInfo (nAcceptedAllies/nTotalAllies, nAcceptedEnemies/nTotalEnemies) and shows a WaitingOnAllies or WaitingOnAlliesAndEnemies window until bCompleted.
12. Someone declined or timed out: traced 0x5bc ServerMatchingMatchReadyCancel -> MatchingCancelPendingGame. Pending windows close, and if MatchMakingLib.IsQueuedForMatching() is still true the queue window re-opens.
13. Joined and entered: traced 0x5c6 ServerMatchingMatchJoined -> MatchJoined, and 0x5bf ServerMatchingMatchEntered -> MatchEntered. MatchMaker destroys all its windows. MatchTracker, PvPKillBoard and Warplots initialise for PvP games.
14. In the instance, the Content Finder shows InstanceOptions: Leave calls MatchingGameLib.LeaveGame() (traced: ClientMatchingMatchLeave). Teleport calls MatchingGameLib.TransferIntoMatch() (traced: ClientMatchingTransferIntoMatch), enabled only when not IsInGameInstance. Find Replacements calls MatchingGameLib.LookForReplacements() (traced: ClientMatchingMatchInitiateLookingForReplacements). Cancel calls MatchingGameLib.StopLookingForReplacements() (traced: ClientMatchingStopLookingForReplacements), leader only.
15. Replacement search state: traced 0x5f2 ServerMatchingGroupIsQueued -> MatchLookingForReplacements, and 0x604 ServerMatchingLeftQueue -> MatchStoppedLookingForReplacements. Both refresh the in-match controls and cancel any role-check popup.
16. Vote kick: the group-member context menu calls MatchingGameLib.InitiateVoteToKick(nGroupMemberId) (traced: ClientMatchingMatchInitiateVoteToKick). It is offered only while in an unfinished matching game and disabled while IsVoteKickActive().
17. Traced: 0x614 ServerMatchingMatchVoteKickBegin -> MatchVoteKickBegin(tPlayerInfo). The VoteKick popup shows tPlayerInfo.strCharacterName. Yes/No call MatchingGameLib.CastVoteKick(bool) (traced: ClientMatchingMatchCastVoteKick).
18. Vote kick ends: traced 0x61a ServerMatchingMatchVoteKickSucceeded, 0x612 ServerMatchingMatchVoteKickFailed and 0x60d ServerMatchingMatchVoteKickCancelled all lead to MatchVoteKickEnd, which closes the popup. A kicked member shows up in GroupFrame as Group_Remove with GroupLib.RemoveReason.VoteKicked.
19. Vote surrender (PvP) or disband (PvE): started from the Content Finder VoteDisband button (enabled by CanVoteSurrender), the PublicEventStats surrender button, or the context menu (hidden when eRules is DeathmatchPool). It calls MatchingGameLib.InitiateVoteToSurrender() (traced: ClientMatchingMatchInitiateVoteToSurrender).
20. Traced: 0x621 ServerMatchingMatchVoteSurrenderBegin -> MatchVoteSurrenderBegin. The popup is titled Surrender if IsInPvpGame and Disband otherwise. Yes/No call MatchingGameLib.CastVoteSurrender(bool) (traced: ClientMatchingMatchCastVoteSurrender).
21. Surrender ends: traced 0x61f ServerMatchingMatchVoteSurrenderFailed -> MatchVoteSurrenderEnd. No message is traced for a successful surrender. Presumably the match ends with PVPMatchFinished and MatchEndReason.Forfeit (inferred).
22. Match over and exit: traced 0x5be ServerMatchingMatchFinished -> MatchFinished, 0x5c0 ServerMatchingMatchExited -> MatchExited (MatchMaker.CleanUpAll, MatchTracker teardown, Death force-close), and 0x5dc ServerMatchingMatchLeft -> MatchLeft (MatchMaker.UpdateInMatchControls).

### Implementation notes

- Most queue UI reads client-held state (GetQueuedEntries, IsQueuedForMatching, GetPendingInfo, GetPenalizedPartyMembers). Those caches must be kept current by server messages. The trace confirms only the event side for some of them (0x5b8 ServerMatchingEligibilityChanged has no traced event).
- Client-side validation exists but is not authoritative: role selection, arena team membership, warparty rank permission bCanQueueTheWarparty, entry:CanQueue() / CanQueueAsGroup() returning MatchMakingLib.MatchQueueResult, no queuing inside an unfinished matching game, no solo queue while group-queued, group leave-all for the leader only, and CanLeaveQueueAsGroup per type. The server should repeat these checks.
- PvP options carry bAsMercenary (true is a mercenary queue, false is a warparty queue). PvE options carry bFindOthers, which is forced off when a PrimeLevelExpedition non-random entry is selected, and bVeteran.
- Penalties: fPenaltyDuration is in seconds. The UI shows minutes as fPenaltyDuration/60 + 0.5 and turns the queue title red while the penalty exceeds the time in queue.
- The accept popup does not close itself on timeout. It closes when the player responds, on MatchingCancelPendingGame, on MatchingLeaveQueue (when no queues remain) or on MatchEntered. The server must send a cancel or result, or the popup hangs.
- If MatchingGamePendingUpdate arrives with bCompleted false while GetPendingInfo() returns nil, DisplayPendingInfo raises a Lua error because it reads tPendingInfo fields without a nil check. Keep the pending info populated until completion.
- Role-check semantics: bRolesRequired true means at least one role must be checked before Accept is enabled, limited to MatchMakingLib.GetEligibleRoles (class-based). ConfirmRole is still sent with the saved roles even when bRolesRequired is false.
- Vote kick target: the Lua reads tPlayerInfo.strCharacterName from MatchVoteKickBegin. data.xml documents the parameter as unitMember. Follow the Lua.
- Vote-to-disband is hidden for DeathmatchPool rules (arenas), so arenas offer no surrender from the context menu.
- Enums used: MatchMakingLib.MatchType (Dungeon, Adventure, Shiphand, WorldStory, Battleground, RatedBattleground, Arena, OpenArena, Warplot, PrimeLevelDungeon/Expedition/Adventure, ScaledPrimeLevel*), MatchMakingLib.Roles, MatchMakingLib.MatchQueueResult, MatchMakingLib.RatingType, MatchingGameLib.Rules.
- data.xml lists no parameters for several events whose Lua handlers do take arguments: MatchingGameReady(bInProgress) is documented, but MatchingRoleCheckStarted(bRolesRequired), MatchingGamePendingUpdate(bCompleted), MatchingJoinQueue(eMatchType) and MatchingLeaveQueue(tQueuesLeft) are not. The Lua argument lists are authoritative for what the UI expects.
- The client keeps the queue windows across UI reloads only if IsQueuedForMatching() or IsPendingGame() is true at load.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerInstanceSettings` (0x0F1) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPvpCooldownClear` (0x13D) | [UnitPvpFlagsChanged](events/U.md#ev-unitpvpflagschanged) (0) |
| `ServerPvpCooldownUpdate` (0x13E) | [UnitPvpFlagsChanged](events/U.md#ev-unitpvpflagschanged) (0) |
| `ServerPvpRatingUpdate` (0x140) | [PvpRatingUpdated](events/P.md#ev-pvpratingupdated) (1) |
| `ServerGuildPvpStatsUpdate` (0x4C1) | [GuildPvp](events/G.md#ev-guildpvp) (1) |
| `ServerLeaderboardPvp` (0x57A) | [LeaderboardUpdate](events/L.md#ev-leaderboardupdate) (1) |
| `ServerMatchingManager0x5B0` (0x5B0) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerMatchingEligibilityChanged` (0x5B8) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerMatchingMatchReadyCancel` (0x5BC) | [MatchingCancelPendingGame](events/M.md#ev-matchingcancelpendinggame) (1) |
| `ServerMatchingMatchFinished` (0x5BE) | [MatchFinished](events/M.md#ev-matchfinished) (0) |
| `ServerMatchingMatchEntered` (0x5BF) | [MatchEntered](events/M.md#ev-matchentered) (0) |
| `ServerMatchingMatchExited` (0x5C0) | [MatchExited](events/M.md#ev-matchexited) (0) |
| `ServerMatchingMatchInProgressReady` (0x5C4) | [MatchingGamePendingUpdate](events/M.md#ev-matchinggamependingupdate) (1), [MatchingGameReady](events/M.md#ev-matchinggameready) (1) |
| `ServerMatchingMatchJoined` (0x5C6) | [MatchJoined](events/M.md#ev-matchjoined) (1) |
| `ServerMatchingMatchReady` (0x5CA) | [MatchingGameReady](events/M.md#ev-matchinggameready) (1) |
| `ServerMatchingMatchParticipantCountUpdate` (0x5CC) | [MatchingGamePendingUpdate](events/M.md#ev-matchinggamependingupdate) (1) |
| `ServerMatchingPenaltyUpdated` (0x5D9) | [MatchingPenaltyUpdated](events/M.md#ev-matchingpenaltyupdated) (1) |
| `ServerMatchingMatchLeft` (0x5DC) | [MatchLeft](events/M.md#ev-matchleft) (1) |
| `ServerMatchingQueueJoin` (0x5DF) | [MatchingJoinQueue](events/M.md#ev-matchingjoinqueue) (1) |
| `ServerMatchingQueueResultAnnounce` (0x5E1) | [MatchLeft](events/M.md#ev-matchleft) (1), [MatchingCancelPendingGame](events/M.md#ev-matchingcancelpendinggame) (1), [MatchingRoleCheckCanceled](events/M.md#ev-matchingrolecheckcanceled) (1), [MatchingLeaveQueue](events/M.md#ev-matchingleavequeue) (3) |
| `ServerMatchingQueueStatus` (0x5E3) | [MatchLeft](events/M.md#ev-matchleft) (1), [MatchingLeaveQueue](events/M.md#ev-matchingleavequeue) (3) |
| `ServerMatchingMatchPvpPoolUpdated` (0x5E5) | [PVPDeathmatchPoolUpdated](events/P.md#ev-pvpdeathmatchpoolupdated) (0) |
| `ServerMatchingPvpInactivityAlert` (0x5E6) | [MatchingPvpInactivityAlert](events/M.md#ev-matchingpvpinactivityalert) (0) |
| `ServerMatchingPvpKillNotification` (0x5E7) | [PvpKillNotification](events/P.md#ev-pvpkillnotification) (1) |
| `ServerMatchingMatchPvpStateInitial` (0x5E8) | [PVPMatchStateUpdated](events/P.md#ev-pvpmatchstateupdated) (1) |
| `ServerMatchingMatchPvpFinished` (0x5E9) | [PVPMatchFinished](events/P.md#ev-pvpmatchfinished) (1) |
| `ServerMatchingMatchPvpStateUpdated` (0x5EA) | [PVPMatchStateUpdated](events/P.md#ev-pvpmatchstateupdated) (1) |
| `ServerMatchingPvpRatingUpdated` (0x5ED) | [PvpRatingUpdated](events/P.md#ev-pvpratingupdated) (1) |
| `ServerMatchingPvpTeamInfoUpdate` (0x5EE) | [PVPMatchTeamInfoUpdated](events/P.md#ev-pvpmatchteaminfoupdated) (1) |
| `ServerMatchingRoleCheckStarted` (0x5F1) | [MatchingRoleCheckStarted](events/M.md#ev-matchingrolecheckstarted) (1) |
| `ServerMatchingGroupIsQueued` (0x5F2) | [MatchLookingForReplacements](events/M.md#ev-matchlookingforreplacements) (1) |
| `ServerMatchingGroupMemberRoleSelection` (0x600) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerMatchingLeftQueue` (0x604) | [MatchStoppedLookingForReplacements](events/M.md#ev-matchstoppedlookingforreplacements) (1) |
| `ServerMatchingListPlayersQueuedForMap` (0x60A) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerMatchingMatchVoteKickCancelled` (0x60D) | [MatchVoteKickEnd](events/M.md#ev-matchvotekickend) (1) |
| `ServerMatchingMatchVoteKickFailed` (0x612) | [MatchVoteKickEnd](events/M.md#ev-matchvotekickend) (1) |
| `ServerMatchingMatchVoteKickBegin` (0x614) | [MatchVoteKickBegin](events/M.md#ev-matchvotekickbegin) (1) |
| `ServerMatchingMatchKickCooldownUpdate` (0x616) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerMatchingMatchVoteKickSucceeded` (0x61A) | [MatchVoteKickEnd](events/M.md#ev-matchvotekickend) (1) |
| `ServerMatchingMatchVoteSurrenderFailed` (0x61F) | [MatchVoteSurrenderEnd](events/M.md#ev-matchvotesurrenderend) (1) |
| `ServerMatchingMatchVoteSurrenderBegin` (0x621) | [MatchVoteSurrenderBegin](events/M.md#ev-matchvotesurrenderbegin) (1) |
| `ServerMatchingMatchOperationResult` (0x623) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerMatchingAverageWaitTimeUpdate` (0x628) | [MatchingAverageWaitTimeUpdated](events/M.md#ev-matchingaveragewaittimeupdated) (1) |
| `ServerUnitPvpStateChange` (0x8BD) | [UnitPvpFlagsChanged](events/U.md#ev-unitpvpflagschanged) (1) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientClosedInstanceSettings` (0x0D2) | `GameLib.OnClosedInstanceSettings` (0) |
| `ClientSetInstanceSettings` (0x163) | `GameLib.SetInstanceSettings` (0) |
| `ClientPvpToggleFlags` (0x173) | `GameLib.TogglePvpFlags` (0) |
| `ClientMatchingRoleCheckResponse` (0x5B2) | `MatchingGameLib.DeclineRoleCheck` (0), `MatchingGameLib.ConfirmRole` (1) |
| `ClientMatchingQueueLeaveAll` (0x5B4) | `MatchMakingLib.LeaveAllQueues` (0) |
| `ClientMatchingQueueLeave` (0x5B5) | `MatchingGame.LeaveQueue` (1) |
| `ClientMatchingQueueLeaveAsGroup` (0x5B6) | `MatchingGame.LeaveQueueAsGroup` (1) |
| `ClientMatchingMatchReadyResponse` (0x5C8) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientMatchingMatchInitiateVoteToKick` (0x5D1) | `MatchingGameLib.InitiateVoteToKick` (1) |
| `ClientMatchingMatchInitiateVoteToSurrender` (0x5D3) | `MatchingGameLib.InitiateVoteToSurrender` (1) |
| `ClientMatchingMatchInitiateLookingForReplacements` (0x5D5) | `MatchingGameLib.LookForReplacements` (0) |
| `ClientMatchingMatchLeave` (0x5DA) | `MatchingGameLib.LeaveGame` (0) |
| `ClientMatchingQueue` (0x5EF) | `MatchMakingLib.Queue` (1), `MatchMakingLib.QueueAsGroup` (1) |
| `ClientMatchingQueueParty` (0x5F3) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientMatchingQueueRandom` (0x5F8) | `MatchMakingLib.Queue` (1), `MatchMakingLib.QueueAsGroup` (1) |
| `ClientMatchingQueueRandomParty` (0x5F9) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientMatchingStopLookingForReplacements` (0x602) | `MatchingGameLib.StopLookingForReplacements` (0) |
| `ClientMatchingTransferIntoMatch` (0x606) | `MatchingGameLib.TransferIntoMatch` (0) |
| `ClientMatchingMatchCastVoteKick` (0x617) | `MatchingGameLib.CastVoteKick` (0) |
| `ClientMatchingMatchCastVoteSurrender` (0x624) | `MatchingGameLib.CastVoteSurrender` (0) |
| `ClientLeaderboardPvpRequest` (0x799) | `LeaderboardLib.GetLeaderboard` (1) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [Dialog_ShowPvpFlagWarningChanged](events/D.md#ev-dialog-showpvpflagwarningchanged) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_ReportPlayerPvP](events/G.md#ev-genericevent-reportplayerpvp) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Generic_MatchMaker_ToggleCombatRole](events/G.md#ev-generic-matchmaker-togglecombatrole) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GuildPvp](events/G.md#ev-guildpvp) | Fires whenever an Arena Team's or Warparty's win/loss record or rating has updated. | traced (direct) | ServerGuildPvpStatsUpdate |
| [HideInstanceGameModeDialog](events/H.md#ev-hideinstancegamemodedialog) | Fires whenever the the player moves away from an instance portal or teleporter after receiving a ShowInstanceGameModeDialog event. | traced (direct) | ServerHideInstanceGameModeDialog |
| [MatchEntered](events/M.md#ev-matchentered) | Fired whenever the player enters a PvP Match. | traced (direct) | ServerMatchingMatchEntered |
| [MatchExited](events/M.md#ev-matchexited) | Fires whenever the player leaves a PvP Match. | traced (direct) | ServerMatchingMatchExited |
| [MatchFinished](events/M.md#ev-matchfinished) | Fires when the PvP Match ends. | traced (direct) | ServerMatchingMatchFinished |
| [MatchJoined](events/M.md#ev-matchjoined) | Fires when the player initially joins a match. | traced (direct) | ServerMatchingMatchJoined |
| [MatchLeft](events/M.md#ev-matchleft) | Fires whenever the player leaves the matching game. | traced (direct) | ServerMatchingMatchLeft, ServerMatchingQueueResultAnnounce, ServerMatchingQueueStatus |
| [MatchLookingForReplacements](events/M.md#ev-matchlookingforreplacements) | Fires when an existing group starts looking for replacements. This event is the result of the MatchingGame:LookForReplacements() function s… | traced (direct) | ServerMatchingGroupIsQueued |
| [MatchStoppedLookingForReplacements](events/M.md#ev-matchstoppedlookingforreplacements) | Fires whenever a group that is looking for replacements fills or in response to MatchingGame:StopLookingForReplacements() | traced (direct) | ServerMatchingLeftQueue |
| [MatchVoteKickBegin](events/M.md#ev-matchvotekickbegin) | Fires in response to someone in the group starting a vote to kick another player from the group using the MatchingGame:InitiateVoteToKick()… | traced (direct) | ServerMatchingMatchVoteKickBegin |
| [MatchVoteKickEnd](events/M.md#ev-matchvotekickend) | Fires when the server determines that a vote to kick a player has finished or was canceled. | traced (direct) | ServerMatchingMatchVoteKickCancelled, ServerMatchingMatchVoteKickFailed, ServerMatchingMatchVoteKickSucceeded |
| [MatchVoteSurrenderBegin](events/M.md#ev-matchvotesurrenderbegin) | Fires whenever a call to MatchingGame:InitiateVoteToSurrender() is successfully called by someone on the player's team during a PvP match. | traced (direct) | ServerMatchingMatchVoteSurrenderBegin |
| [MatchVoteSurrenderEnd](events/M.md#ev-matchvotesurrenderend) | Fires when the server determines that a vote to surrender a PvP match has finished or was canceled. | traced (direct) | ServerMatchingMatchVoteSurrenderFailed |
| [MatchingAverageWaitTimeUpdated](events/M.md#ev-matchingaveragewaittimeupdated) | Fires whenever the server recognizes a change in the average wait time for the Match the player is queued for. | traced (direct) | ServerMatchingAverageWaitTimeUpdate |
| [MatchingCancelPendingGame](events/M.md#ev-matchingcancelpendinggame) | Fires whenever a player fails to respond to a pending Match notification before it times out or a member of the group declines to join the… | traced (direct) | ServerMatchingMatchReadyCancel, ServerMatchingQueueResultAnnounce |
| [MatchingEligibilityChanged](events/M.md#ev-matchingeligibilitychanged) | Fires whenever a group member's eligibility for the dungeon that the group is queued for changes. | inferred from naming | (inferred) ServerMatchingEligibilityChanged |
| [MatchingGamePendingUpdate](events/M.md#ev-matchinggamependingupdate) | Fires whenever players that were sent the pending game notification accept or decline to join the match. | traced (direct) | ServerMatchingMatchInProgressReady, ServerMatchingMatchParticipantCountUpdate |
| [MatchingGameReady](events/M.md#ev-matchinggameready) | Fires whenever the player is able to join a matching game. | traced (direct) | ServerMatchingMatchInProgressReady, ServerMatchingMatchReady |
| [MatchingGameRespondedToPending](events/M.md#ev-matchinggamerespondedtopending) |  | unknown |  |
| [MatchingJoinQueue](events/M.md#ev-matchingjoinqueue) | Fires whenever the player successfully joins a matching queue. | traced (direct) | ServerMatchingQueueJoin |
| [MatchingLeaveQueue](events/M.md#ev-matchingleavequeue) | Fires whenever the player successfully leaves a matching queue, declines to join a pending match, or allows a pending match notification to… | traced (indirect) | ServerMatchingQueueResultAnnounce, ServerMatchingQueueStatus |
| [MatchingPenaltyUpdated](events/M.md#ev-matchingpenaltyupdated) | *(not in the client docs)* | traced (direct) | Msg_0x436, ServerMatchingPenaltyUpdated |
| [MatchingPvpInactivityAlert](events/M.md#ev-matchingpvpinactivityalert) | Fires at regular intervals if the player is AFK in a PvP match. This is triggered when the player has 2 minutes, 1 minute, 30 seconds, and… | traced (direct) | ServerMatchingPvpInactivityAlert |
| [MatchingRoleCheckCanceled](events/M.md#ev-matchingrolecheckcanceled) |  | traced (direct) | ServerMatchingQueueResultAnnounce |
| [MatchingRoleCheckHidden](events/M.md#ev-matchingrolecheckhidden) | Fires if the player is the one who joined the queue for a dungeon or adventure. If the player is part of a group that joined the queue toge… | unknown |  |
| [MatchingRoleCheckStarted](events/M.md#ev-matchingrolecheckstarted) | Fires when a group queues for a dungeon or adventure or when they look for new members from the queue. | traced (direct) | ServerMatchingRoleCheckStarted |
| [OptionsInterface_ShowPvpFlagWarningChanged](events/O.md#ev-optionsinterface-showpvpflagwarningchanged) | *(not in the client docs)* | addon (Lua generic event) |  |
| [PvP_CTF_FlagCollected](events/P.md#ev-pvp-ctf-flagcollected) | *(not in the client docs)* | server (ServerQuestLuaEvent by id) | (inferred) ServerQuestLuaEvent |
| [PvP_CTF_FlagDropped](events/P.md#ev-pvp-ctf-flagdropped) | *(not in the client docs)* | server (ServerQuestLuaEvent by id) | (inferred) ServerQuestLuaEvent |
| [PvP_CTF_FlagRecovered](events/P.md#ev-pvp-ctf-flagrecovered) | *(not in the client docs)* | server (ServerQuestLuaEvent by id) | (inferred) ServerQuestLuaEvent |
| [PvP_CTF_FlagSocketed](events/P.md#ev-pvp-ctf-flagsocketed) | *(not in the client docs)* | server (ServerQuestLuaEvent by id) | (inferred) ServerQuestLuaEvent |
| [PvP_CTF_FlagSpawned](events/P.md#ev-pvp-ctf-flagspawned) | *(not in the client docs)* | server (ServerQuestLuaEvent by id) | (inferred) ServerQuestLuaEvent |
| [PvP_CTF_FlagStolen](events/P.md#ev-pvp-ctf-flagstolen) | *(not in the client docs)* | server (ServerQuestLuaEvent by id) | (inferred) ServerQuestLuaEvent |
| [PvP_CTF_FlagStolenDroppedCollected](events/P.md#ev-pvp-ctf-flagstolendroppedcollected) | *(not in the client docs)* | server (ServerQuestLuaEvent by id) | (inferred) ServerQuestLuaEvent |
| [PvP_CTF_NeutralDespawned](events/P.md#ev-pvp-ctf-neutraldespawned) | *(not in the client docs)* | server (ServerQuestLuaEvent by id) | (inferred) ServerQuestLuaEvent |
| [PvP_HTL_CaptureModifier](events/P.md#ev-pvp-htl-capturemodifier) | *(not in the client docs)* | server (ServerQuestLuaEvent by id) | (inferred) ServerQuestLuaEvent |
| [PvP_HTL_PrepPhase](events/P.md#ev-pvp-htl-prepphase) | *(not in the client docs)* | server (ServerQuestLuaEvent by id) | (inferred) ServerQuestLuaEvent |
| [PvP_HTL_Respawn](events/P.md#ev-pvp-htl-respawn) | *(not in the client docs)* | server (ServerQuestLuaEvent by id) | (inferred) ServerQuestLuaEvent |
| [PvP_HTL_TimeToBeat](events/P.md#ev-pvp-htl-timetobeat) | *(not in the client docs)* | server (ServerQuestLuaEvent by id) | (inferred) ServerQuestLuaEvent |
| [PvpKillNotification](events/P.md#ev-pvpkillnotification) | Fires when a player is killed in PvP. | traced (direct) | ServerMatchingPvpKillNotification |
| [PvpRatingUpdated](events/P.md#ev-pvpratingupdated) | Fires whenever a player's or PvP team's rating changes. | traced (direct) | ServerPvpRatingUpdate, ServerMatchingPvpRatingUpdated |
| [RequestShowPvpFlagWarningState](events/R.md#ev-requestshowpvpflagwarningstate) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ShowInstanceGameModeDialog](events/S.md#ev-showinstancegamemodedialog) | Fires whenever a player should be shown the instance difficulty window. This is primarily used when a player attempts to enter an adventure… | traced (indirect) | ServerShowInstanceGameModeDialog |
| [SuggestedContent_ShowMatch](events/S.md#ev-suggestedcontent-showmatch) | *(not in the client docs)* | addon (Lua generic event) |  |
| [UnitPvpFlagsChanged](events/U.md#ev-unitpvpflagschanged) | Fires whenever a nearby player changes their PvP flag state. | traced (direct) | ServerPvpCooldownClear, ServerPvpCooldownUpdate, ServerUnitPvpStateChange |
| [WarPartyMatchResults](events/W.md#ev-warpartymatchresults) | Fires when a Warplot match ends. This event is sent to every player involved in the match. | traced (direct) | ServerWarPartyMatchResults |
| [WarplotBattleStateChanged](events/W.md#ev-warplotbattlestatechanged) | Fires when the player enters the warplot or when one of the warparty's plugs is destroyed. | unknown |  |

### What the UI waits for

- MatchingJoinQueue(eMatchType): the only trigger that opens the queue-status window and starts the queue timer. Without it the player gets no queue feedback.
- MatchingLeaveQueue(tQueuesLeft): removes queue rows. The window and timer go away only when IsQueuedForMatching() turns false.
- MatchingRoleCheckStarted(bRolesRequired) / MatchingRoleCheckCanceled: open and close the role-confirm popup. bRolesRequired false turns it into a plain 'confirm queue' prompt with the role buttons hidden.
- MatchingGameReady(bInProgress): opens the accept/decline popup. It is ignored while a popup is already open.
- MatchingGamePendingUpdate(bCompleted): drives the allies/enemies accept counter. bCompleted true hides it.
- MatchingCancelPendingGame: closes all pending windows and re-shows the queue window if still queued.
- MatchEntered / MatchExited / MatchLeft / MatchJoined: match lifecycle. MatchEntered and MatchExited wipe the MatchMaker windows. MatchLeft refreshes the in-match buttons.
- MatchLookingForReplacements / MatchStoppedLookingForReplacements: toggle between Find and Cancel replacements, and cancel role checks.
- MatchVoteKickBegin(tPlayerInfo) / MatchVoteKickEnd and MatchVoteSurrenderBegin / MatchVoteSurrenderEnd: open and close the vote popups. Without the End events the popups stay open until the player answers.
- MatchingPenaltyUpdated, MatchingEligibilityChanged and MatchingAverageWaitTimeUpdated: refresh penalties, eligibility and the wait estimate.
- Group_Join / Group_Left / Group_Add / Group_Remove: re-validate the queue buttons, because queuing as a group depends on group state.

### Player actions

- MatchMakingLib.Queue(arMatches, tOptions): solo queue (traced: ClientMatchingQueue / ClientMatchingQueueRandom).
- MatchMakingLib.QueueAsGroup(arMatches, tOptions): group queue (traced: ClientMatchingQueue / ClientMatchingQueueRandom, the same messages as solo; NexusForever's ClientMatchingQueueParty is not traced). ClientMatchingQueueRandom is presumably used when a random entry is selected (inferred).
- MatchMakingLib.LeaveAllQueues(): traced ClientMatchingQueueLeaveAll.
- MatchMakingEntry:LeaveQueue() / LeaveQueueAsGroup(): traced ClientMatchingQueueLeave / ClientMatchingQueueLeaveAsGroup.
- MatchingGameLib.ConfirmRole(tRoles): role-check accept. tRoles is keyed by MatchMakingLib.Roles (Tank, Healer, DPS). (traced: ClientMatchingRoleCheckResponse)
- MatchingGameLib.DeclineRoleCheck(): traced ClientMatchingRoleCheckResponse.
- Action button GameLib.CodeEnumConfirmButtonType.MatchingGameRespondToPending (true/false): accept or decline a found match (inferred: ClientMatchingMatchReadyResponse / ClientMatchingGameReadyResponse).
- MatchingGameLib.TransferIntoMatch(): traced ClientMatchingTransferIntoMatch.
- MatchingGameLib.LeaveGame(): traced ClientMatchingMatchLeave.
- MatchingGameLib.LookForReplacements() / StopLookingForReplacements(): traced ClientMatchingMatchInitiateLookingForReplacements / ClientMatchingStopLookingForReplacements.
- MatchingGameLib.InitiateVoteToKick(nMemberIdx) / CastVoteKick(bool): traced ClientMatchingMatchInitiateVoteToKick / ClientMatchingMatchCastVoteKick.
- MatchingGameLib.InitiateVoteToSurrender() / CastVoteSurrender(bool): traced ClientMatchingMatchInitiateVoteToSurrender / ClientMatchingMatchCastVoteSurrender.
- GameLib.RequestRewardUpdate(nContentType): traced ClientRewardRotationsRequestUpdate. Fires once per GameLib.CodeEnumRewardRotationContentType on load and when the Featured tab opens.

<a id="duels"></a>
## Duels

*Addons:* [MatchMaker](addons/MatchMaker.md)

### UI flow

1. Player right-clicks a same-faction or grouped player. ContextMenuPlayer offers Duel unless GameLib.GetCurrentZonePvpRules() is GameLib.CodeEnumZonePvpRules.Sanctuary. It offers Forfeit Duel instead when GameLib.GetDuelOpponent(player) is that target and GameLib.GetDuelState() is CodeEnumDuelState.Dueling.
2. Duel calls GameLib.InitiateDuel(unitTarget) (traced: ClientDuelInitate).
3. The server notifies the target (0x896 ServerDuelChallenge -> DuelStateChanged, traced, depth 2). The target's client fires DuelStateChanged(eNewState, unitOpponent) with GameLib.CodeEnumDuelState.WaitingToAccept. Duel.lua opens DuelRequest with the opponent's name.
4. Target clicks Accept, which calls GameLib.AcceptDuel() (traced: ClientDuelAccept), or Decline, which calls GameLib.DeclineDuel() (traced: ClientDuelDecline). The popup is destroyed locally.
5. Countdown: traced 0x893 ServerDuelCountdown -> DuelStateChanged and DuelAccepted(fCountdownTime). Duel.lua posts a starting message to ChatChannel_ZonePvP and counts down once a second, ending with a 'begin' line.
6. Start: traced 0x895 ServerDuelStart -> DuelStateChanged. Any state other than WaitingToAccept destroys the request popup and any out-of-area warning.
7. Leaving the area: traced 0x114 ServerDuelLeftArea -> DuelLeftArea(fTimeRemaining). A DuelWarning window counts down locally once a second.
8. Returning to the area: traced 0x0c1 ServerDuelCancelWarning -> DuelCancelWarning, which destroys the warning.
9. Forfeit: the context menu calls GameLib.ForfeitDuel(unitTarget) (traced: ClientDuelForfeit).
10. End: 0x894 ServerDuelResult -> DuelStateChanged (traced, depth 2). The client's handler itself sets the duellists' state back to None (any receiver's on Reason 5) and prints the result line to chat (decompiled: Reason 0 defeated, 4 declined, 5 'Duel canceled.', other values the forfeit lines; onlookers get a line too, except for 4). 0x0eb ServerDuelFailure fires no Lua event: its handler prints one of 18 refusal lines (Reason 1-18, NexusForever DuelFailureReason).

### Implementation notes

- State enum is GameLib.CodeEnumDuelState: None, Pending, WaitingToAccept, Dueling. Only the challenged player should be put in WaitingToAccept. That state alone opens the prompt.
- The accept prompt has no client timeout. It closes only on a button press or a DuelStateChanged to another state. The server must change the state on expiry or cancel, or the prompt stays open.
- The countdown and the area warning are both local 1-second timers seeded from the server's value. The server should enforce the real timing and forfeit.
- The client hides the Duel menu entry in Sanctuary zones and offers it only for targets of the same faction or in the player's group. The server must still validate.
- Duel.lua shows no result, but the client's ServerDuelChallenge, ServerDuelResult and ServerDuelFailure handlers print their lines to chat themselves (decompiled), so the server only sends the message. ServerDuelCountdown fires DuelAccepted for every receiver, so send it to the duellists only; ServerDuelResult with Reason 5 clears any receiver's duel state, so send cancels to the duellists only. The state values are None 0, WaitingToAccept 1, Pending 2, Dueling 3 (GameLib.DuelStateDuelState order). The countdown and the out-of-area time come from GameFormula 896 and 953 (dataint0, ms).

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerDuelCancelWarning` (0x0C1) | [DuelCancelWarning](events/D.md#ev-duelcancelwarning) (0) |
| `ServerDuelFailure` (0x0EB) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerDuelLeftArea` (0x114) | [DuelLeftArea](events/D.md#ev-duelleftarea) (1) |
| `ServerDuelCountdown` (0x893) | [DuelAccepted](events/D.md#ev-duelaccepted) (1), [DuelStateChanged](events/D.md#ev-duelstatechanged) (1) |
| `ServerDuelResult` (0x894) | [DuelStateChanged](events/D.md#ev-duelstatechanged) (2) |
| `ServerDuelStart` (0x895) | [DuelStateChanged](events/D.md#ev-duelstatechanged) (1) |
| `ServerDuelChallenge` (0x896) | [DuelStateChanged](events/D.md#ev-duelstatechanged) (2) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientDuelAccept` (0x0E8) | `GameLib.AcceptDuel` (0) |
| `ClientDuelDecline` (0x0E9) | `GameLib.DeclineDuel` (0) |
| `ClientDuelForfeit` (0x0EA) | `GameLib.ForfeitDuel` (0) |
| `ClientDuelInitate` (0x0EC) | `GameLib.InitiateDuel` (0) |
| `ClientSetIgnoreDuelRequests` (0x170) | `GameLib.SetIgnoreDuelRequests` (0) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [DuelAccepted](events/D.md#ev-duelaccepted) | Fires whenever a player accepts a duel request. | traced (direct) | ServerDuelCountdown |
| [DuelCancelWarning](events/D.md#ev-duelcancelwarning) | Fires whenever a player re-enters the dueling area while the "Left Area" warning is displayed. | traced (direct) | ServerDuelCancelWarning |
| [DuelLeftArea](events/D.md#ev-duelleftarea) | Fires whenever the player leaves the dueling area. | traced (direct) | ServerDuelLeftArea |
| [DuelStateChanged](events/D.md#ev-duelstatechanged) | Fires whenever the player's duel state changes. | traced (direct) | ServerDuelCountdown, ServerDuelStart, ServerDuelResult … |

### What the UI waits for

- DuelStateChanged(eNewState, unitOpponent): WaitingToAccept opens the accept prompt. Any other state closes it and clears the area warning. The Lua argument order is (eNewState, unitOpponent). data.xml lists (unitDueling, eDuelState).
- DuelAccepted(fCountdownTime): starts the chat countdown. The duration comes from the server.
- DuelLeftArea(fTimeRemaining): shows the 'return to area' countdown.
- DuelCancelWarning: hides the countdown.

### Player actions

- GameLib.InitiateDuel(unit): traced ClientDuelInitate.
- GameLib.AcceptDuel(): traced ClientDuelAccept.
- GameLib.DeclineDuel(): traced ClientDuelDecline.
- GameLib.ForfeitDuel(unit): traced ClientDuelForfeit.
- GameLib.SetIgnoreDuelRequests(bool): traced ClientSetIgnoreDuelRequests. It is not called by the addons covered here.
- GameLib.GetDuelState() / GameLib.GetDuelOpponent(unit): client-side state readers used to choose between the Duel and Forfeit menu entries.

<a id="storefront"></a>
## Storefront: catalog, purchase, currencies, history, loyalty and signature

*API:* [StorefrontLib](libraries/StorefrontLib.md)
*Addons:* [ProtectedAddons/Storefront](addons/ProtectedAddons-Storefront.md), [ProtectedAddons/Gacha](addons/ProtectedAddons-Gacha.md)

### UI flow

1. Player opens the store (client fires OpenStore) -> Storefront:OnOpenStore -> UpdateCurrency reads StorefrontLib.GetBalance(premium) and GetBalance(alternative).
2. If not StorefrontLib.IsStoreReady() or IsStoreCatalogDirty(): full-screen spinner -> StorefrontLib.RequestCatalog() -> ClientStorefrontRequestCatalog (traced) -> server sends catalog data (ServerStoreCategories 0x988 and ServerStoreOffers 0x98B, no event traced; ServerStoreFinalise 0x987 -> StoreCatalogReady, traced) -> StoreCatalogReady -> blocker hidden, BuildNavigation, Featured shown.
3. If ready: StorefrontLib.RequestBanners() (message not traced) -> StoreBannersReady -> Featured page rebuilt from GetBanners() (Rotating / UpperRight / LowerRight locations) and GetOfferGroupsForCategory(GetFeaturedCategoryId()).
4. BuildNavigation -> GetCategoryTree(); empty tree -> OnStoreError(CatalogUnavailable). Signature category (StorefrontLib.kSignatureGoodsCategoryId) drawn under the Premium nav; premium page labelled Signature if GetPremiumSystem()==Hybrid else VIP.
5. Browse: category click -> GetOfferGroupsForCategory(id, tSortingOptions, nFilterOptions); search (1s debounce) -> GetOfferGroupsForSearchStr; CategoryClicked/StoreSearched/BannerClicked are analytics calls (no message traced).
6. Offer click -> SetupOffer(tOffer, nVariant, nCategoryId) -> GetOfferInfo(offerId, variant) for every variant (quantity dropdown groups variants whose first item id matches) -> preview, prices (tPrices.tPremium / tPrices.tAlternative), validation notices.
7. Currency radio -> OnPurchaseWithCheck computes balance-after and enables Purchase/Gift per the client-side rules (see implementation_notes).
8. Purchase click (OnPurchaseConfirmSignal): if balance < price and currency is premium -> fires ShowNeedsFunds (AddFunds top-up flow); if alternative currency is short the button was already disabled.
9. If not tOfferInfo.bAccountLevelItemsOnly and the account has >1 character -> character picker (PurchaseSelfConfirm); picking another character becomes a gift to that character name.
10. PurchaseForSelf: RequestFullDialogSpinner -> StorefrontLib.PurchaseOffer(nOfferId, monPrice, nCategoryId) -> ClientStorefrontPurchaseCharacter 0x82A (traced; NF also defines ClientStorefrontPurchaseAccount 0x828, not reached by a traced path).
11. Server reply must produce StorePurchaseOfferResult(bSuccess[, eReason]) AND AccountCurrencyChanged -> HideFullDialog -> PurchaseConfirmed screen (cost, remaining GetBalance, claim-detail text by item type).
12. Failure: StorePurchaseOfferResult(false, eReason) -> RequestFullDialogPrompt 'purchase failed' (eReason IneligibleGiftRecipient gets a specific message for gifts).
13. Gift: Gift button -> recipient list (FriendshipLib.GetList entries with bFriend, plus alts if 'show alts') or typed name -> PurchaseAsGift -> StorefrontLib.PurchaseOffer(offerId, monPrice, catId, 1, nFriendId, strGiftToCharacterName) -> same two-event wait.
14. After success, 'Open inventory' -> OpenAccountInventory(); purchased goods are expected to appear as pending account items (AccountPendingItemsUpdate; inferred from claim-detail strings).
15. Entitlement changes (Account/CharacterEntitlementUpdate) while viewing an offer re-run SetupOffer so claim limits refresh.
16. Top-up NCoins (AddFunds 'Funds' dialog): TopupOpen() -> GetVirtualCurrencyPackages() -> PurchaseVirtualCurrencyPackage(nPackageId, nPrice) -> 0x82c (traced, unnamed) -> StorePurchaseVirtualCurrencyPackageResult(bSuccess, eError, bToSExists, bPrivacyPolicyExists, bLegalNoticeExists, bPrivacyRightsExists, bCookiePolicyExists, strDRName, strDRFooter, fSubtotal, fTax, fTotal, strDescription) -> confirm page with tax/total and ToS checkbox.
17. Complete top-up: CompleteOrderVirtualCurrencyPackage() -> Msg_0x825 (traced) -> StoreCompleteOrderVirtualCurrencyPackageResult(bSuccess, eError, ...) -> confirmed page; TopupClosed() on dialog close.
18. Convert to Protobucks (ConvertFunds dialog): GetProtobucksOffers()[1] -> PurchaseOffer(offer.nId, price*amount, StorefrontLib.kProtobucksCategoryId, nAmount) but waits for StorePurchaseVirtualCurrencyPackageResult + AccountCurrencyChanged (NOT StorePurchaseOfferResult).
19. History: ShowDialog('History') -> if dirty, StorefrontLib.RequestHistory() -> 0x82e (traced, unnamed) -> StorePurchaseHistoryReady or StoreRealCurrencyPurchaseHistoryReady -> GetPurchaseHistory() rows (strPurchaseId, strName, bRefunded, strTimestamp, nTimestamp, monPrice or eRealCurrency+nPrice).
20. Loyalty header: RewardTrackLib.GetActiveRewardTrackByType(CodeEnumRewardTrackType.Loyalty) -> progress bar from GetRewardPointsEarned vs last reward nCost; tier paging via GetParent/GetChild; RewardTrackActive/RewardTrackUpdated refresh (see reward_track).
21. Signature page: ShowPremiumPage -> AccountItemLib.GetPremiumTier() > 0 shows 'you are signature'; buy -> StorefrontLib.RedirectToSignatureOffer() (web); PremiumTierChanged refreshes.
22. StoreError(eError) at any time -> blocking prompt with a CodeEnumStoreError string (unknown codes shown as CatalogUnavailable); accept -> OnOpenStore again.

### Implementation notes

- A successful purchase MUST raise both StorePurchaseOfferResult(true) and AccountCurrencyChanged (i.e. an account currency update), or the 'purchase in progress' spinner never clears. This holds even for zero-price or alternative-currency purchases.
- The Protobucks conversion calls PurchaseOffer but listens for StorePurchaseVirtualCurrencyPackageResult. A server that only answers PurchaseOffer with the offer-result path will hang that dialog.
- Catalog must be non-empty: GetCategoryTree() == {} is shown as CatalogUnavailable. Categories need bDisplayable, and the Featured page uses StorefrontLib.GetFeaturedCategoryId().
- Offer info fields the UI reads: nId, strVariantName, tItems[] (eItemType StorefrontLib.CodeEnumStoreItemType GameItem|Subscription, item, monCurrency, entitlement{eScope}, multiRedeem, nCount, nId, nStoreDisplayInfoId, eClaimState, bAlreadyOwnBoundMultiRedeem, bAlreadyOwnPendingMultiRedeem, bAccountUnlockAlreadyOwned), tPrices{tPremium,tAlternative}{monPrice, eCurrencyType, eDiscountType, nDiscountAmount}, nRequiredTier, bCanPurchase, arRequiredEntitlements, bItemsAreGiftable, bAccountLevelItemsOnly. Offer group: nId, nNumVariants, nDisplayInfoOverride.
- Client-side purchase rules: the Purchase button is disabled when every GameItem is unclaimable (eClaimState != CanClaim or owned-multi-redeem flags), unless the offer contains a Subscription item. It is also disabled when !bCanPurchase or the alternative balance is short. A premium-currency shortfall still enables the button and routes to top-up.
- FraudCheck entitlement count > 0 blocks purchase/gift messaging ('unable to claim paid or gift items'). Gifting requires TwoStepVerification entitlement > 0, premium currency (never Omnibits/alternative) and bItemsAreGiftable.
- nRequiredTier > AccountItemLib.GetPremiumTier() hides the currency/summary section and shows a 'Signature exclusive' upsell. The server should still enforce this.
- Gift-to-alt passes nFriendId = 0 and the alt's character name. Gift-to-friend passes the friend's nId and name. The server should answer an ineligible recipient with eReason StorefrontLib.CodeEnumStoreError.IneligibleGiftRecipient.
- Enums used: StorefrontLib.CodeEnumStoreError (CatalogUnavailable, GenericFail, InvalidOffer, InvalidPrice, StoreDisabled, PurchasePending, PurchaseVelocityLimit, IneligibleGiftRecipient, PgWs_*), CodeEnumClaimItemState (CanClaim, CharacterMaxed, AccountMaxed, AccountMaxedWithPending), CodeEnumStoreItemType, CodeEnumEntitlementScope, CodeEnumStoreDisplayInfoDisplayType, CodeEnumStoreDisplayFlag, CodeEnumBannerLocation, BannerPageType, CodeEnumRealCurrency, CodeEnumStoreDiscountType, CodeEnumLegalLink; AccountItemLib.CodeEnumAccountCurrency, CodeEnumEntitlement, CodeEnumPremiumSystem.
- Premium vs alternative currency is decided by AccountItemLib.GetPremiumCurrency() / GetAlternativeCurrency() (NCoins / Omnibits per the currency-name helper). Per NF comments, CurrencyId 1408 is NCCoin and 768 is Omnibits in the purchase message.
- History is fetched lazily. bUpdateHistory starts true and is set again by any StoreCatalogReady, purchase result, currency change or StoreError, so the server will see RequestHistory (0x82e) on the next History open.
- The Loyalty bar requires the active Loyalty reward track to have at least one reward (it indexes the last reward's nCost).

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerPremiumRewards` (0x92C) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerStoreFinalise` (0x987) | [StoreCatalogReady](events/S.md#ev-storecatalogready) (1), [StoreLinksRefresh](events/S.md#ev-storelinksrefresh) (1) |
| `ServerStoreCategories` (0x988) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerStoreOffers` (0x98B) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientFortuneNotifyStorefront` (0x3D3) | `GameLib.OpenFortunes` (2), `Global.OpenFortunes` (2) |
| `ClientPremiumLockboxKeyRequest` (0x79E) | `AccountItemLib.RequestPremiumLockboxKey` (0) |
| `ClientStorefrontPurchaseAccount` (0x828) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientStorefrontPurchaseCharacter` (0x82A) | `StorefrontLib.PurchaseOffer` (1) |
| `ClientStorefrontRequestCatalog` (0x82D) | `StorefrontLib.RequestCatalog` (0) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [CloseStore](events/C.md#ev-closestore) | *(not in the client docs)* | addon (Lua generic event) |  |
| [EscapeKeyPressed_Gacha](events/E.md#ev-escapekeypressed-gacha) |  | client-internal |  |
| [HideGachaUI](events/H.md#ev-hidegachaui) |  | client-internal |  |
| [HidePremiumPage](events/H.md#ev-hidepremiumpage) | *(not in the client docs)* | addon (Lua generic event) |  |
| [OpenStore](events/O.md#ev-openstore) |  | client-internal |  |
| [OpenStoreFromBanner](events/O.md#ev-openstorefrombanner) | *(not in the client docs)* | client-internal |  |
| [OpenStoreLinkCategory](events/O.md#ev-openstorelinkcategory) |  | client-internal |  |
| [OpenStoreLinkSingle](events/O.md#ev-openstorelinksingle) |  | client-internal |  |
| [PremiumSystemUpdate](events/P.md#ev-premiumsystemupdate) | *(not in the client docs)* | unknown |  |
| [PremiumTierChanged](events/P.md#ev-premiumtierchanged) | *(not in the client docs)* | client-internal |  |
| [ShowGachaUI](events/S.md#ev-showgachaui) |  | client-internal |  |
| [ShowPremiumPage](events/S.md#ev-showpremiumpage) | *(not in the client docs)* | addon (Lua generic event) |  |
| [StoreBannersReady](events/S.md#ev-storebannersready) | *(not in the client docs)* | client-internal |  |
| [StoreCatalogReady](events/S.md#ev-storecatalogready) |  | traced (direct) | ServerStoreFinalise |
| [StoreCatalogUpdated](events/S.md#ev-storecatalogupdated) |  | traced (direct) | Msg_0x989 |
| [StoreClosed](events/S.md#ev-storeclosed) |  | traced (indirect) | ServerChangeWorld, ServerForceKick, ServerLogout |
| [StoreCompleteOrderVirtualCurrencyPackageResult](events/S.md#ev-storecompleteordervirtualcurrencypackageresult) | *(not in the client docs)* | traced (direct) | Msg_0x990 |
| [StoreError](events/S.md#ev-storeerror) |  | traced (direct) | Msg_0x98A |
| [StoreLinksRefresh](events/S.md#ev-storelinksrefresh) |  | traced (direct) | ServerStoreFinalise |
| [StorePurchaseHistoryReady](events/S.md#ev-storepurchasehistoryready) |  | traced (direct) | Msg_0x98E |
| [StorePurchaseOfferResult](events/S.md#ev-storepurchaseofferresult) |  | client-internal |  |
| [StorePurchaseVirtualCurrencyPackageResult](events/S.md#ev-storepurchasevirtualcurrencypackageresult) |  | traced (direct) | Msg_0x991 |
| [StoreRealCurrencyPurchaseHistoryReady](events/S.md#ev-storerealcurrencypurchasehistoryready) |  | unknown |  |

### What the UI waits for

- StoreCatalogReady: unblocks the store after RequestCatalog/StoreCatalogUpdated; without it the spinner never clears
- StoreCatalogUpdated: tells the UI the catalog changed; it blocks and re-requests the catalog
- StoreBannersReady: rebuilds Featured (also used by WelcomeWindow StoreContent)
- StorePurchaseOfferResult(bSuccess, eReason): purchase/gift outcome; must be paired with AccountCurrencyChanged on success
- AccountCurrencyChanged: second half of the purchase promise; also refreshes wallet and marks history dirty
- StorePurchaseVirtualCurrencyPackageResult(...): NCoin package quote (tax/legal) and Protobucks conversion result
- StoreCompleteOrderVirtualCurrencyPackageResult(bSuccess, eError, ...): NCoin order completion
- StorePurchaseHistoryReady / StoreRealCurrencyPurchaseHistoryReady: history grid rebuild
- StoreError(eError): generic store failure prompt
- AccountEntitlementUpdate / CharacterEntitlementUpdate: re-evaluate offer eligibility
- PremiumTierChanged: Signature page and premium-only offers
- RewardTrackActive / RewardTrackUpdated: loyalty bar
- StoreLinksRefresh: other addons re-check StorefrontLib.IsLinkValid(CodeEnumStoreLink.*) before showing 'buy more' buttons

### Player actions

- StorefrontLib.RequestCatalog(): ClientStorefrontRequestCatalog (traced)
- StorefrontLib.RequestBanners(): request banner data (message not traced)
- StorefrontLib.PurchaseOffer(nOfferId, monPrice, nCategoryId[, nQuantity, nFriendId, strCharacterName]): buy, gift or convert (traced: ClientStorefrontPurchaseCharacter 0x82A)
- StorefrontLib.PurchaseVirtualCurrencyPackage(nPackageId, nPrice): 0x82c (traced, unnamed)
- StorefrontLib.CompleteOrderVirtualCurrencyPackage(): finalize NCoin order (traced: Msg_0x825)
- StorefrontLib.RequestHistory(): 0x82e (traced, unnamed)
- StorefrontLib.TopupOpen() / TopupClosed(): top-up dialog lifecycle notifications (not traced)
- StorefrontLib.CategoryClicked(id) / StoreSearched(str) / BannerClicked(eLocation, nOrder) / MarkStoreUiUpdateMessageSeen(): analytics/state (not traced)
- StorefrontLib.RedirectToSignatureOffer / RedirectToAccountSettings / RedirectToLegalLink / RedirectToSteamNCoinPurchase / OpenBannerBrowserLink: open external web pages
- Read-only getters: IsStoreReady, IsStoreCatalogDirty, GetCategoryTree, GetOfferGroupsForCategory, GetOfferGroupsForSearchStr, GetOfferGroupInfo, GetOfferInfo, GetStoreDisplayInfo, GetBanners, GetBannerById, GetBalance, GetProtobucksOffers, GetVirtualCurrencyPackages, GetPurchaseHistory, GetRealCurrency, GetIsPTR, IsSteam, GetStoreTutorialOffer
- Global CloseStore() / IsStoreOpen() / OpenAccountInventory(): store window control

<a id="account-items"></a>
## Account items: account inventory, pending claims, gifts, entitlements, CREDD redeem, service tokens, daily login

*API:* [AccountItemLib](libraries/AccountItemLib.md)
*Addons:* [ProtectedAddons/AccountInventory](addons/ProtectedAddons-AccountInventory.md), [AccountInventory](addons/AccountInventory.md), [ServiceTokenConfirmation](addons/ServiceTokenConfirmation.md)

### UI flow

1. Login / store open: client caches account items, pending groups, currencies and entitlements. Traced: ServerAccountItems 0x96D / ServerAccountItemAdd 0x975 -> AccountItemUpdate; ServerPendingAccountItemsAdd 0x979 / Add 0x976 / GroupRemove 0x97E -> AccountPendingItemsUpdate + AccountItemUpdate; ServerAccountEntitlements 0x968 / ServerAccountEntitlement 0x973 -> AccountEntitlementUpdate; ServerAccountCurrencyGrant 0x967 has no event traced. trace: ServerEntitlement 0x918 -> CharacterEntitlementUpdate/AccountEntitlementUpdate; ServerPlayerCreate 0x25e also reaches both entitlement events (d3).
2. Interface menu badge (AccountInventory addon) -> on AccountPendingItemsUpdate / AccountInventoryUpdate / UpdateInventory -> counts pending items (+ boom box items) -> InterfaceMenuList_AlertAddOn.
3. Player opens account inventory (menu or store button) -> GameLib.OpenAccountInventory() / OpenAccountInventory() -> store frame ShowDialog('AccountInventory') -> protected AccountInventory builds the grid from GetAccountItems() and GetPendingAccountItemGroups().
4. Select pending group -> Take/Bind -> AccountItemLib.ClaimPendingItemGroup(index) -> ClientPendingAccountItemClaim (traced; NF field TransactionId wide string) -> server moves the items -> AccountPendingItemsUpdate (+ AccountInventoryUpdate / UpdateInventory / AccountCurrencyChanged as applicable) -> grid refresh.
5. Select account item -> Take/Bind -> AccountItemLib.TakeAccountItem(index) -> ClientAccountItemTake (traced; NF UserInventoryId ulong) -> AccountOperationResults(TakeItem, Ok) -> UI waits for UpdateInventory -> RefreshInventory; AccountInventoryUpdate also refreshes.
6. Failure of any account operation -> AccountOperationResults(eOperation, eResult != Ok) -> system channel message from CREDDExchangeLib.CodeEnumAccountOperationResult (both AccountInventory addons).
7. Gift pending group -> friend picker -> AccountItemLib.GiftPendingItemGroupToCharacter(index, friendId) or GiftPendingItemGroupToAccount(index, accountFriendId) (ClientAccountItemGiftByIdentity 0x3F2 / ClientAccountItemGiftToAccountFriend 0x3F1, traced) -> UI refreshes immediately and expects AccountPendingItemsUpdate.
8. Received gift appears as a pending group with giftReturnTimeRemaining and canReturn (NF has ClientAccountItemGiftReturn 0x7C6; no Lua call to it was found in these addons).
9. CREDD redeem: select CREDD currency row -> Redeem (hidden while AccountItemLib.IsRedeemCREDDInProgress()) -> AccountItemLib.RedeemCREDD() -> ClientCreddRedeem (traced) -> ServerCreddRedeemResult 0x97B fires CREDDRedeemResult (traced); the UI acts on AccountOperationResults(CREDDExchangeLib.CodeEnumAccountOperation.CREDDRedeem, Ok) (ServerAccountOperationResult 0x970, traced) -> window closes so the spell effect is visible; AccountCurrencyChanged updates the count.
10. NPC CREDD exchange: interaction 0x52 CREDDExchange opens ToggleCREDDExchangeWindow (trace); RequestExchangeInfo -> ClientCreddExchangeInfoRequest, CancelOrder -> ClientCreddExchangeOrderCancel, GetCREDDHistory -> ClientCreddHistoryRequest (traced; window addon not in this group).
11. Service tokens: any addon fires GenericEvent_ServiceTokenPrompt(tData) or the client fires SpellCastWithServiceToken(spellId) -> ServiceTokenConfirmation shows cost vs AccountItemLib.GetAccountCurrency(ServiceToken) -> Confirm executes tData.tActionData via the confirm-button action (e.g. CastSpellService, SaveCostumeChanges(..., true), UnlockPath, ChangePath) -> server result -> AccountCurrencyChanged re-evaluates -> close fires tData.strEventName(parent, actionType, bSuccess).
12. Short on service tokens -> Buy button -> StorefrontLib.OpenLink(CodeEnumStoreLink.ServiceTokens) (store link validity from StoreLinksRefresh).
13. Daily login: WelcomeWindow DailyRewards reads GetDailyLoginRewards, GetDailyLoginRewardsAvailable, GetLoginDays, GetPremiumLockboxKeyInfo -> Claim -> AccountItemLib.RequestDailyLoginRewards() -> ClientDailyLoginRewardsRequest (traced) -> DailyLoginUpdate(tLoginUpdate{ePremiumKeyStatus, nRewardsAvailable, nLoginDaysTotal}) (ServerDailyLoginUpdate 0x96E, traced, depth 2) -> UI redraw.
14. Lockbox key only: if no daily rewards are left but ePremiumKeyStatus == Available -> AccountItemLib.RequestPremiumLockboxKey() -> ClientPremiumLockboxKeyRequest (traced) -> DailyLoginUpdate (inferred).
15. Entitlement updates: AccountEntitlementUpdate/CharacterEntitlementUpdate(tEntitlementInfo{nEntitlementId...}) -> AccountInventory re-checks FraudCheck; Costumes re-checks CostumeSlots/AdditionalCostumeUnlocks; Storefront re-validates the offer; ChallengeLog re-checks LoyaltyChallengeBonus.
16. Closing the account inventory -> AccountItemLib.MarkAllInventoryItemsAsSeen() and MarkAllPendingItemsAsSeen() (local state; no message traced).

### Implementation notes

- The account item and pending item records the UI reads: index, item | entitlement{name, count, maxCount, icon, description} | currency, cooldown (0 = claimable now), prereqId, canClaim, multiRedeem, bIsPetUnlock/bIsMountUnlock/bIsDyeUnlock. Group records: index, items[], canClaim, canGift, canReturn, giftReturnTimeRemaining (seconds).
- Take/Bind is enabled client-side only when canClaim (pending), or cooldown == 0 and the prereq is met (unitPlayer:GetPrereqInfo(prereqId).bIsMet). The server must still validate.
- The FraudCheck entitlement (count != 0) shows a validation banner and the tooltip 'unable to claim paid or gift any items'. TwoStepVerification <= 0 blocks gifting (except GameLib.CodeEnumGameMode.China).
- Reply to every take/claim/redeem with AccountOperationResults; eResult uses CREDDExchangeLib.CodeEnumAccountOperationResult (Ok, GenericFail, DBError, InvalidOffer, InvalidPrice, NotEnoughCurrency, NeedTransaction, InvalidAccountItem, InvalidPendingItem, InvalidInventoryItem, NoConnection, NoCharacter, AlreadyClaimed, MaxEntitlementCount, NoRegift, NoGifting, InvalidFriend, InvalidCoupon, CannotReturn, Prereq, CREDDExchangeNotLoaded, NoCREDD, NoMatchingOrder, InvalidCREDDOrder, AlreadyClaimedMultiRedeem). eOperation is compared against CREDDExchangeLib.CodeEnumAccountOperation.CREDDRedeem and AccountItemLib.CodeEnumAccountOperation.TakeItem.
- After a successful TakeItem the UI waits for UpdateInventory (the character bag update) before refreshing. Send the item to the bag as well as removing it from the account list.
- The CREDD Redeem button hides while AccountItemLib.IsRedeemCREDDInProgress(). Clear that state (by sending the redeem result) or the button never comes back.
- Currencies shown in the list: any CodeEnumAccountCurrency with a non-zero balance and bShowInList (CREDD, NameChange, RealmTransfer by default). Gacha names others: Essence, MysticShiny, Omnibits, NCoins, Loyalty, ServiceToken, Protobucks.
- Item id 44359 (the 'boom box') is special-cased for the menu badge and highlight when its account-item cooldown is 0.
- DailyLoginUpdate must carry ePremiumKeyStatus (AccountItemLib.CodeEnumPremiumLockboxKeyStatus Available | OnCooldown ...), nRewardsAvailable and nLoginDaysTotal. A nil table is ignored.
- Service token flows depend on the confirm-button action types in GameLib.CodeEnumConfirmButtonType (CastSpellService, SaveCostumeChanges, UnlockPath, ChangePath, AccountClaimItem...). The actual request is issued natively by the confirm button, so the server sees the system-specific message rather than a generic 'pay tokens' message (inferred).

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerCreddExchangeInfo` (0x26A) | [CREDDExchangeInfoResults](events/C.md#ev-creddexchangeinforesults) (1) |
| `ServerFriendshipAccountUpdate` (0x399) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1) |
| `ServerFriendshipAccountRemovedCharacter` (0x39A) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1) |
| `ServerFriendshipAccountDisplayNameUpdate` (0x39C) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1), [FriendshipAccountPersonalStatusUpdate](events/F.md#ev-friendshipaccountpersonalstatusupdate) (1) |
| `ServerFriendshipAccountInviteList` (0x39F) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerFriendshipAccountInviteRemove` (0x3A0) | [FriendshipAccountInviteRemoved](events/F.md#ev-friendshipaccountinviteremoved) (1) |
| `ServerFriendshipAccountList` (0x3A3) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerFriendshipAccountCharacterZoneChanged` (0x3A4) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (2) |
| `ServerFriendshipAccountPersonalStatus` (0x3A6) | [FriendshipAccountPersonalStatusUpdate](events/F.md#ev-friendshipaccountpersonalstatusupdate) (1) |
| `ServerFriendshipAccountPresenceUpdate` (0x3AA) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1), [FriendshipAccountPersonalStatusUpdate](events/F.md#ev-friendshipaccountpersonalstatusupdate) (1), [FriendshipResult](events/F.md#ev-friendshipresult) (3) |
| `ServerFriendshipAccountPublicNote` (0x3AD) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1), [FriendshipAccountPersonalStatusUpdate](events/F.md#ev-friendshipaccountpersonalstatusupdate) (1) |
| `ServerFriendshipAccountPrivateNote` (0x3AE) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1) |
| `ServerFriendshipAccountRemoved` (0x3B0) | [FriendshipAccountFriendRemoved](events/F.md#ev-friendshipaccountfriendremoved) (1), [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (3) |
| `ServerFriendshipAccountLastOnlineUpdate` (0x3B1) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1) |
| `ServerFriendshipAccountCharacterLevelUpdate` (0x3B2) | [FriendshipAccountCharacterLevelUpdate](events/F.md#ev-friendshipaccountcharacterlevelupdate) (1) |
| `ServerPendingWorldRemovalCancel` (0x688) | [PendingWorldRemovalCancel](events/P.md#ev-pendingworldremovalcancel) (1) |
| `ServerPendingWorldRemoval` (0x689) | [PendingWorldRemovalWarning](events/P.md#ev-pendingworldremovalwarning) (1) |
| `ServerEntitlement` (0x918) | [AccountEntitlementUpdate](events/A.md#ev-accountentitlementupdate) (2), [CharacterEntitlementUpdate](events/C.md#ev-characterentitlementupdate) (2) |
| `ServerAccountCurrencies` (0x966) | *(no `HandleGameMessage` case — handled elsewhere or unused)* |
| `ServerAccountCurrencyGrant` (0x967) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerAccountEntitlements` (0x968) | [AccountEntitlementUpdate](events/A.md#ev-accountentitlementupdate) (1) |
| `ServerAccountItemCooldowns` (0x969) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerAccountItemInProgressUpdate` (0x96A) | [AccountItemUpdate](events/A.md#ev-accountitemupdate) (1) |
| `ServerAccountItemsInProgress` (0x96B) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerAccountItemInProgressRemove` (0x96C) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerAccountItems` (0x96D) | [AccountItemUpdate](events/A.md#ev-accountitemupdate) (1) |
| `ServerAccountOperationResult` (0x970) | [AccountOperationResults](events/A.md#ev-accountoperationresults) (0) |
| `ServerAccountPrivilegeRestrictionUpdate` (0x971) | [AccountPrivilegeRestrictionUpdate](events/A.md#ev-accountprivilegerestrictionupdate) (1) |
| `ServerAccountEntitlement` (0x973) | [AccountEntitlementUpdate](events/A.md#ev-accountentitlementupdate) (1) |
| `ServerAccountItemCooldownSet` (0x974) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerAccountItemAdd` (0x975) | [AccountItemUpdate](events/A.md#ev-accountitemupdate) (1) |
| `ServerPendingAccountItemAdd` (0x976) | [AccountItemUpdate](events/A.md#ev-accountitemupdate) (1), [AccountPendingItemsUpdate](events/A.md#ev-accountpendingitemsupdate) (1) |
| `ServerPendingAccountItemsClear` (0x977) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerCreddOperationHistory` (0x978) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPendingAccountItemsAdd` (0x979) | [AccountItemUpdate](events/A.md#ev-accountitemupdate) (1), [AccountPendingItemsUpdate](events/A.md#ev-accountpendingitemsupdate) (1) |
| `ServerCreddRedeemResult` (0x97B) | [CREDDRedeemResult](events/C.md#ev-creddredeemresult) (1) |
| `ServerAccountItemRemove` (0x97C) | [AccountItemUpdate](events/A.md#ev-accountitemupdate) (1) |
| `ServerPendingAccountItemRemove` (0x97D) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPendingAccountItemGroupRemove` (0x97E) | [AccountItemUpdate](events/A.md#ev-accountitemupdate) (1), [AccountPendingItemsUpdate](events/A.md#ev-accountpendingitemsupdate) (1) |
| `ServerAccountTier` (0x97F) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerGenericUnlockAccountList` (0x981) | *(no `HandleGameMessage` case — handled elsewhere or unused)* |
| `ServerGenericUnlockAccount` (0x982) | *(no `HandleGameMessage` case — handled elsewhere or unused)* |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientPendingAccountItemClaim` (0x233) | `AccountItemLib.ClaimPendingItemGroup` (1) |
| `ClientCreddExchangeBuyOrderSubmit` (0x265) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientCreddExchangeOrderCancel` (0x267) | `CREDDExchangeLib.CancelOrder` (0) |
| `ClientCreddExchangeInfoRequest` (0x269) | `CREDDExchangeLib.RequestExchangeInfo` (0) |
| `ClientCreddExchangeSellOrderSubmit` (0x26B) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientFriendshipAccountAddByEmail` (0x397) | `FriendshipLib.AccountAddByEmail` (1) |
| `ClientFriendshipAccountUpgradeFromFriend` (0x398) | `FriendshipLib.AccountAddByUpgrade` (1) |
| `ClientFriendshipAccountSetPublicDisplayName` (0x39B) | `FriendshipLib.SetPublicDisplayName` (1) |
| `ClientFriendshipAccountSetPrivateData` (0x39D) | `FriendshipLib.SetFriendPrivateData` (1) |
| `ClientFriendshipAccountInviteResponse` (0x3A1) | `FriendshipLib.AccountInviteRespond` (1) |
| `ClientFriendshipAccountInviteMarkSeen` (0x3A2) | `FriendshipLib.AccountInviteMarkSeen` (1) |
| `ClientFriendshipAccountPersonalPresenceChange` (0x3A7) | `FriendshipLib.SetPersonalPresenceState` (2) |
| `ClientFriendshipAccountSetPublicNote` (0x3AC) | `FriendshipLib.SetPublicNote` (1) |
| `ClientFriendshipAccountRemove` (0x3AF) | `FriendshipLib.AccountRemove` (1) |
| `ClientFriendshipAccountAddByIdentity` (0x3B3) | `FriendshipLib.AddByUnit` (1), `FriendshipLib.AddByGroupIndex` (1), `FriendshipLib.AddBySuggested` (1), `FriendshipLib.SetType` (1) |
| `ClientCreddHistoryRequest` (0x3E7) | `CREDDExchangeLib.GetCREDDHistory` (0) |
| `ClientAccountItemGiftToAccountFriend` (0x3F1) | `AccountItemLib.GiftPendingItemGroupToAccount` (1) |
| `ClientAccountItemGiftByIdentity` (0x3F2) | `AccountItemLib.GiftPendingItemGroupToCharacter` (1) |
| `ClientLeavePendingRemovalInstance` (0x57C) | `GameLib.LeavePendingRemovalInstance` (0) |
| `ClientCreddRedeem` (0x770) | `AccountItemLib.RedeemCREDD` (0) |
| `ClientAccountItemGiftReturn` (0x7C6) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientStorefrontPurchaseAccount` (0x828) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientAccountItemTake` (0x839) | `AccountItemLib.TakeAccountItem` (1) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [AccountCREDDRedeemed](events/A.md#ev-accountcreddredeemed) |  | unknown |  |
| [AccountCurrencyChanged](events/A.md#ev-accountcurrencychanged) |  | unknown |  |
| [AccountEntitlementUpdate](events/A.md#ev-accountentitlementupdate) | Fires when a change is made to the current account's entitlements. | traced (direct) | ServerAccountEntitlements, ServerAccountEntitlement, ServerEntitlement … |
| [AccountInventoryUpdate](events/A.md#ev-accountinventoryupdate) | Fires when the Account Inventory for the current account has changed. | unknown |  |
| [AccountInventoryWindowShow](events/A.md#ev-accountinventorywindowshow) |  | client-internal |  |
| [AccountItemUpdate](events/A.md#ev-accountitemupdate) | *(not in the client docs)* | traced (direct) | ServerAccountItemInProgressUpdate, ServerAccountItems, ServerAccountItemAdd … |
| [AccountOperationResults](events/A.md#ev-accountoperationresults) |  | traced (direct) | ServerAccountOperationResult |
| [AccountPendingItemTook](events/A.md#ev-accountpendingitemtook) |  | unknown |  |
| [AccountPendingItemsClaimed](events/A.md#ev-accountpendingitemsclaimed) |  | unknown |  |
| [AccountPendingItemsGifted](events/A.md#ev-accountpendingitemsgifted) |  | unknown |  |
| [AccountPendingItemsReturned](events/A.md#ev-accountpendingitemsreturned) |  | unknown |  |
| [AccountPendingItemsUpdate](events/A.md#ev-accountpendingitemsupdate) | Fires when items are added or removed from the pending list for the player's account inventory. | traced (direct) | ServerPendingAccountItemAdd, ServerPendingAccountItemsAdd, ServerPendingAccountItemGroupRemove |
| [AccountPrivilegeRestrictionUpdate](events/A.md#ev-accountprivilegerestrictionupdate) |  | traced (direct) | ServerAccountPrivilegeRestrictionUpdate |
| [AccountSupportTicketResult](events/A.md#ev-accountsupportticketresult) | Informs the player if the ticket that they submitted successfully made it to the server or not. | traced (direct) | ServerSupportTicketResult |
| [CREDDRedeemResult](events/C.md#ev-creddredeemresult) |  | traced (direct) | ServerCreddRedeemResult |
| [CharacterEntitlementUpdate](events/C.md#ev-characterentitlementupdate) |  | traced (indirect) | ServerEntitlement, ServerPlayerCreate |
| [ChatAccountTellFailed](events/C.md#ev-chataccounttellfailed) | Fires whenever the player tries to send an account whisper to an invalid player. | client-internal |  |
| [CloseAllOpenAccountWindows](events/C.md#ev-closeallopenaccountwindows) | *(not in the client docs)* | addon (Lua generic event) |  |
| [EventGeneric_ConfirmRemoveAccountFriend](events/E.md#ev-eventgeneric-confirmremoveaccountfriend) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Event_EngageAccountWhisper](events/E.md#ev-event-engageaccountwhisper) | *(not in the client docs)* | addon (Lua generic event) |  |
| [FriendshipAccountCharacterLevelUpdate](events/F.md#ev-friendshipaccountcharacterlevelupdate) | Fires whenever an account friend's character gains a level. | traced (direct) | ServerFriendshipAccountCharacterLevelUpdate |
| [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) | Fires whenever an account friend's nickname, presence, public note, or online/offline status changes. | traced (direct) | ServerFriendshipAccountUpdate, ServerFriendshipAccountRemovedCharacter, ServerFriendshipAccountDisplayNameUpdate … |
| [FriendshipAccountFriendRemoved](events/F.md#ev-friendshipaccountfriendremoved) | Fires whenever one person on either side of an account friendship removes the other as an account friend. | traced (direct) | ServerFriendshipAccountRemoved |
| [FriendshipAccountFriendsRecieved](events/F.md#ev-friendshipaccountfriendsrecieved) | Fires whenever a player accepts an account friend invite that was sent to them, when another player accepts an account friend invite that t… | client-internal |  |
| [FriendshipAccountInviteRemoved](events/F.md#ev-friendshipaccountinviteremoved) | Fires whenever the player declines an account friend invite from another player. | traced (direct) | ServerFriendshipAccountInviteRemove |
| [FriendshipAccountInvitesRecieved](events/F.md#ev-friendshipaccountinvitesrecieved) | Fired whenever the player receives an account friend invite from another player or when the player logs in. | client-internal |  |
| [FriendshipAccountPersonalStatusUpdate](events/F.md#ev-friendshipaccountpersonalstatusupdate) | Fires if an account friend logs on or off, updates their presence, or updates their public note. | traced (direct) | ServerFriendshipIgnoreStrangersState, ServerFriendshipAccountDisplayNameUpdate, ServerFriendshipAccountPersonalStatus … |
| [GenericEvent_ServiceTokenPrompt](events/G.md#ev-genericevent-servicetokenprompt) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_ToggleAccountInventory](events/G.md#ev-genericevent-toggleaccountinventory) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ServiceTokenCastResult](events/S.md#ev-servicetokencastresult) |  | unknown |  |
| [ServiceTokenClosed_CharacterCustomization](events/S.md#ev-servicetokenclosed-charactercustomization) | *(not in the client docs)* | unknown |  |
| [ServiceTokenClosed_Community](events/S.md#ev-servicetokenclosed-community) | *(not in the client docs)* | unknown |  |
| [ServiceTokenClosed_Costumes](events/S.md#ev-servicetokenclosed-costumes) | *(not in the client docs)* | unknown |  |
| [ServiceTokenClosed_PlayerPath](events/S.md#ev-servicetokenclosed-playerpath) | *(not in the client docs)* | unknown |  |
| [ServiceTokenClosed_RenameCommunity](events/S.md#ev-servicetokenclosed-renamecommunity) | *(not in the client docs)* | unknown |  |
| [ServiceTokenClosed_RuneCrafting](events/S.md#ev-servicetokenclosed-runecrafting) | *(not in the client docs)* | unknown |  |
| [SpellCastWithServiceToken](events/S.md#ev-spellcastwithservicetoken) |  | traced (indirect) | ServerSpellCastResult |
| [ToggleAccountInventoryWindow](events/T.md#ev-toggleaccountinventorywindow) |  | client-internal |  |
| [WakeHereServiceTokenCompleted](events/W.md#ev-wakehereservicetokencompleted) |  | unknown |  |
| [WalletUpdate](events/W.md#ev-walletupdate) | Fires whenever the wallet tied to a player's account updates. The wallet is used to purchase microtransaction items. | traced (direct) | ServerWalletUpdate |

### What the UI waits for

- AccountPendingItemsUpdate: pending (escrow) list changed; refresh grid and badge
- AccountInventoryUpdate: account-bound items changed
- AccountCurrencyChanged: currency rows, CREDD count, store wallet, service-token prompts
- AccountOperationResults(eOperation, eResult): result of take/claim/gift/redeem; drives system chat and the CREDD close
- UpdateInventory: after a successful TakeItem the protected UI waits for it before refreshing
- AccountEntitlementUpdate / CharacterEntitlementUpdate(tEntitlementInfo): FraudCheck, TwoStepVerification, slot entitlements
- DailyLoginUpdate(tLoginUpdate): reply to the daily reward or lockbox key request
- SpellCastWithServiceToken(spellId): auto-prompt to pay tokens for a spell
- StoreLinksRefresh: enables 'buy tokens / buy more' links
- AccountInventoryWindowShow / ToggleAccountInventoryWindow / GenericEvent_ToggleAccountInventory: open requests

### Player actions

- AccountItemLib.ClaimPendingItemGroup(index): ClientPendingAccountItemClaim (traced)
- AccountItemLib.TakeAccountItem(index): ClientAccountItemTake (traced)
- AccountItemLib.RedeemCREDD(): ClientCreddRedeem (traced)
- AccountItemLib.GiftPendingItemGroupToCharacter(index, friendId) / GiftPendingItemGroupToAccount(index, accountFriendId): gift a pending group (ClientAccountItemGiftByIdentity / ClientAccountItemGiftToAccountFriend, traced)
- AccountItemLib.RequestDailyLoginRewards(): ClientDailyLoginRewardsRequest (traced)
- AccountItemLib.RequestPremiumLockboxKey(): ClientPremiumLockboxKeyRequest (traced)
- AccountItemLib.MarkAllInventoryItemsAsSeen() / MarkAllPendingItemsAsSeen(): local seen flags (not traced)
- GameLib.OpenAccountInventory(): opens the store frame on the account inventory dialog
- StorefrontLib.OpenLink(CodeEnumStoreLink.ServiceTokens) / IsLinkValid(...): store deep links
- Read-only: AccountItemLib.GetAccountItems, GetPendingAccountItemGroups, GetAccountCurrency, GetEntitlementCount, GetMaxEntitlementCount, GetEntitlementInfo, GetAccountEntitlements, GetCharacterEntitlements, GetPremiumTier, GetPremiumSystem, IsRedeemCREDDInProgress, GetDailyLoginRewards, GetDailyLoginRewardsAvailable, GetLoginDays, GetPremiumLockboxKeyInfo, GetStaticRewardPropertyValueForTier, GetPlayerRewardProperty

<a id="costumes"></a>
## Costumes: holo-wardrobe, mannequins, dyes, unlock and forget

*API:* [CostumesLib](libraries/CostumesLib.md), [Costume](libraries/Costume.md)
*Addons:* [Costumes](addons/Costumes.md)

### UI flow

1. Login: server sends the costume list and unlocked costume items (trace: ServerCostumeList 0x0d9, ServerCostume 0x0d8 and ServerCostumeItemList 0x25a have no Lua event traced; the UI pulls them via CostumesLib getters).
2. Player opens the wardrobe (GenericEvent_OpenCostumes, ToggleHoloWardrobeWindow, or the Character window button) -> Costumes:OnInit -> CostumesLib.GetCostumeIndex(), GetCostume(idx), GetUnlockItemCount(), GetUnlockedSlotItems(slot, bShowUnusable).
3. Mannequin: NPC interaction 0x50 HousingMannequin -> client fires HousingMannequinOpen (trace) -> OnMannequinInit -> preview unit = GameLib.GetTargetUnit(), costume = CostumesLib.GetActiveMannequinCostume(); HousingMannequinClose closes it. (Interaction 0x41 Mannequin fires MannequinWindowOpen, which no addon here handles.)
4. Edit: drag/select items -> costume:SetSlotItem(slot, itemId); visibility -> SetSlotVisible; dye channel pick (GameLib.GetKnownDyes, id 0 = remove) -> SetSlotDyes. All local; UpdateCost reads GetCostOfChanges(false) and GetCostOfChanges(true).
5. Save with credits: footer button's confirm action SaveCostumeChanges(costume, false) -> client message (NF ClientCostumeSave 0x255: Index, Type, MannequinDecorId, Items[Item2Id, 3 dye ramp ids], VisibilityMask, UseServiceToken; inferred) -> server CostumeSaveResult.
6. Save with service tokens: OnPurchaseServiceTokens -> GenericEvent_ServiceTokenPrompt with tActionData SaveCostumeChanges(costume, true) -> ServiceTokenConfirmation confirm -> same save message (inferred).
7. Reply: ServerCostumeSaveResult 0x257 -> CostumeSaveResult(eCostumeType, nCostumeIdx, eResult) (traced, d0). Saving is ignored; Saved -> SetCostumeIndex(displayed) and re-fetch GetCostume (or GetActiveMannequinCostume) -> editor reset; errors -> overlay for 2s. ServiceTokenConfirmation also closes on CostumeSaveResult.
8. Equip: Equip button / Character quick-swap -> CostumesLib.SetCostumeIndex(idx) (ClientCostumeSet 0x256, traced) and the addon fires CostumeSet(idx) itself -> if GetCostumeCooldownTimeRemaining() > 0 the button is disabled -> CostumeCooldownComplete re-enables it. Appearance updates arrive as AppearanceChanged (redraw).
9. Unlock item into wardrobe: inventory right-click/context menu -> GenericEvent_CostumeUnlock(item) -> UnlockConfirmation (cost tUnlockInfo.monUnlockCost, checks) -> confirm action UnlockCostumeItem(inventoryId) -> (NF ClientCostumeItemUnlock 0x90F with ItemLocation; inferred) -> ServerCostumeItemUnlock 0x259 -> CostumeUnlockResult(item, eResult) (traced, d2).
10. UnlockSuccess -> item added to tUnlockedItems[slot]; if auto-equip was requested it also calls SetSlotItem; UpdateItemCount. UnlockRequested is an intermediate state that does not reset auto-equip.
11. Forget item: right-click unlocked item -> RemoveItem overlay -> confirm action ForgetCostumeItem(itemId) -> (NF ClientCostumeItemForget 0x38B Item2Id; inferred) -> ServerCostumeItemUnlock 0x259 -> CostumeForgetResult(item, eResult) (traced, d2) -> ForgetItemSuccess rebuilds slot list; ForgetRequested ignored; others show error.
12. Dyes learned elsewhere -> DyeLearned(idDye, arDyeInfo) -> dye list rebuilt. Interaction 0x45 Dye opens ShowDye (CharacterCustomization addon, not in this group).
13. Entitlements: CostumeSlots change -> UpdateCostumeList (number of costume buttons = GetCostumeCount up to GetCostumeMaxCount); AdditionalCostumeUnlocks change -> unlock list rebuilt; 'buy more' via StoreLink CostumeSlots / HoloWardrobeSlots / Dyes.

### Implementation notes

- Client-side unlock checks: item family must be Weapon, Armor or Costume. It blocks if tUnlockInfo.bUnlocked, !bCanUnlock, or GetUnlockItemCount().nCurrent >= nMax. Insufficient credits only shows a warning.
- CostumeSaveResult must be sent for every save. Saving is treated as a progress tick; any non-Saved value is an error using CostumesLib.CostumeSaveResult: Saved, Saving, InvalidCostumeIndex, CostumeIndexNotUnlocked, UnknownMannequinError, ItemNotUnlocked, InvalidItem, UnusableItem, InvalidDye, DyeNotUnlocked, NotEnoughTokens, InsufficientFunds, UnknownError.
- Unlock/forget results use CostumesLib.CostumeUnlockResult: UnlockSuccess, UnlockRequested, ForgetItemSuccess, ForgetRequested, AlreadyKnown, FailedPrerequisites, ForgetItemFailed, InsufficientCredits, InvalidItem, ItemInUse, ItemNotKnown, OutOfSpace, UnknownFailure. Both events originate from ServerCostumeItemUnlock (0x259) per trace.
- After Saved the UI re-fetches the costume object (comment: 'need to get a new instance of the costume every time we save'). The server's updated costume data must be in the client cache by then (send the costume update before or with the result; ordering inferred).
- Equip throttling is client-driven via GetCostumeCooldownTimeRemaining(). The server should provide the cooldown so CostumeCooldownComplete fires (mechanism not traced).
- Mannequin editing depends on the mannequin being the current target (GameLib.GetTargetUnit()). The save message for mannequins carries a decor id per NF (inferred).
- Costume count shown = CostumesLib.GetCostumeCount(), max = GetCostumeMaxCount(). The CostumeSlots entitlement drives unlocked slots, and the Character window also has LevelUpUnlock_Character_CostumeSlot2..6 handlers.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerCostume` (0x0D8) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerCostumeList` (0x0D9) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerCostumeSaveResult` (0x257) | [CostumeSaveResult](events/C.md#ev-costumesaveresult) (0) |
| `ServerCostumeItemUnlockMultiple` (0x258) | [CostumeForgetResult](events/C.md#ev-costumeforgetresult) (1), [CostumeUnlockResult](events/C.md#ev-costumeunlockresult) (1) |
| `ServerCostumeItemUnlock` (0x259) | [CostumeForgetResult](events/C.md#ev-costumeforgetresult) (2), [CostumeUnlockResult](events/C.md#ev-costumeunlockresult) (2) |
| `ServerCostumeItemList` (0x25A) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientCostumeSave` (0x255) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientCostumeSet` (0x256) | `CostumesLib.SetCostumeIndex` (1) |
| `ClientCostumeItemForget` (0x38B) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientCostumeItemUnlock` (0x90F) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [CostumeCooldownComplete](events/C.md#ev-costumecooldowncomplete) |  | unknown |  |
| [CostumeForgetResult](events/C.md#ev-costumeforgetresult) |  | traced (direct) | ServerCostumeItemUnlockMultiple, ServerCostumeItemUnlock |
| [CostumeSaveResult](events/C.md#ev-costumesaveresult) |  | traced (direct) | ServerCostumeSaveResult |
| [CostumeSet](events/C.md#ev-costumeset) | *(not in the client docs)* | addon (Lua generic event) |  |
| [CostumeUnlockResult](events/C.md#ev-costumeunlockresult) |  | traced (direct) | ServerCostumeItemUnlockMultiple, ServerCostumeItemUnlock |
| [DyeLearned](events/D.md#ev-dyelearned) | Fires whenever the player learns a new dye color. | client-internal |  |
| [GenerciEvent_CostumesWindowClosed](events/G.md#ev-genercievent-costumeswindowclosed) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenerciEvent_CostumesWindowOpened](events/G.md#ev-genercievent-costumeswindowopened) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_CostumeUnlock](events/G.md#ev-genericevent-costumeunlock) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_OpenCostumes](events/G.md#ev-genericevent-opencostumes) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_ToggleCostumes](events/G.md#ev-genericevent-togglecostumes) | *(not in the client docs)* | unknown |  |
| [HideDye](events/H.md#ev-hidedye) | Fires whenever the player is interacting with a Stylist NPC and either interacts with another unit or moves too far from the NPC. | client (NPC interaction) | NPC interaction Dye close |
| [HousingMannequinClose](events/H.md#ev-housingmannequinclose) | Fires when the player is interacting with a mannequin and either interacts with another NPC or moves too far away from the mannequin. | client (NPC interaction) | NPC interaction HousingMannequin close |
| [HousingMannequinOpen](events/H.md#ev-housingmannequinopen) | Fires whenever the player interacts with a Mannequin. | client (NPC interaction) | NPC interaction HousingMannequin open |
| [LevelUpUnlock_Character_CostumeSlot2](events/L.md#ev-levelupunlock-character-costumeslot2) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_Character_CostumeSlot3](events/L.md#ev-levelupunlock-character-costumeslot3) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_Character_CostumeSlot4](events/L.md#ev-levelupunlock-character-costumeslot4) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_Character_CostumeSlot5](events/L.md#ev-levelupunlock-character-costumeslot5) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_Character_CostumeSlot6](events/L.md#ev-levelupunlock-character-costumeslot6) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_Character_CostumeSystem](events/L.md#ev-levelupunlock-character-costumesystem) | *(not in the client docs)* | unknown |  |
| [MannequinWindowClose](events/M.md#ev-mannequinwindowclose) |  | client (NPC interaction) | NPC interaction Mannequin close |
| [MannequinWindowOpen](events/M.md#ev-mannequinwindowopen) |  | client (NPC interaction) | NPC interaction Mannequin open |
| [ServiceTokenClosed_Costumes](events/S.md#ev-servicetokenclosed-costumes) | *(not in the client docs)* | unknown |  |
| [ShowDye](events/S.md#ev-showdye) | Fires whenever the player interacts with a stylist NPC. | client (NPC interaction) | NPC interaction Dye open |
| [UnlockCostumeItem](events/U.md#ev-unlockcostumeitem) |  | inferred from naming | (inferred) ServerCostumeItemUnlock |

### What the UI waits for

- CostumeSaveResult(eCostumeType, nCostumeIdx, eResult): save outcome; Saved refreshes the editor (from ServerCostumeSaveResult 0x257, traced)
- CostumeUnlockResult(item, eResult): unlock outcome (ServerCostumeItemUnlock 0x259, traced)
- CostumeForgetResult(item, eResult): forget outcome (ServerCostumeItemUnlock 0x259, traced)
- CostumeCooldownComplete: re-enable Equip after the swap cooldown
- CostumeSet(idx): generic event fired by Costumes/Character themselves after SetCostumeIndex
- AppearanceChanged / PlayerEquippedItemChanged: redraw preview and map equipment
- DyeLearned: refresh dye swatches
- HousingMannequinOpen / HousingMannequinClose: mannequin edit lifecycle
- AccountEntitlementUpdate / CharacterEntitlementUpdate: CostumeSlots, AdditionalCostumeUnlocks
- PlayerCurrencyChanged / AccountCurrencyChanged: recompute affordability
- ChangeWorld / CloseVendorWindow: force close

### Player actions

- CostumesLib.SetCostumeIndex(idx): equip costume (ClientCostumeSet, traced)
- Confirm action GameLib.CodeEnumConfirmButtonType.SaveCostumeChanges(costume, bUseServiceTokens): save edits (NF ClientCostumeSave; inferred)
- Confirm action UnlockCostumeItem(inventoryId): unlock a bag item into the wardrobe (NF ClientCostumeItemUnlock; inferred)
- Confirm action ForgetCostumeItem(itemId): remove an unlocked item (NF ClientCostumeItemForget; inferred)
- Costume:SetSlotItem / SetSlotDyes / SetSlotVisible / DiscardChanges / HasChanges / GetCostOfChanges(bServiceTokens): local edit buffer
- CostumesLib.GetCostume, GetCostumeIndex, GetCostumeCount, GetCostumeMaxCount, GetActiveMannequinCostume, GetUnlockedSlotItems, GetUnlockItemCount, GetCostumeCooldownTimeRemaining; Item:GetCostumeUnlockInfo(); GameLib.GetKnownDyes: read state
- StorefrontLib.OpenLink(CostumeSlots | HoloWardrobeSlots | Dyes): upsell

<a id="achievements"></a>
## Achievements

*API:* [AchievementsLib](libraries/AchievementsLib.md), [Achievement](libraries/Achievement.md)
*Addons:* [Achievements](addons/Achievements.md)

### UI flow

1. Login: ServerAchievementInit 0x0ae -> per trace fires AlertAchievement, TradeskillAchievementComplete, TradeskillAchievementUpdate, AchievementGranted (d1). The client populates AchievementsLib state.
2. Progress: ServerAchievementUpdate 0x0af -> AchievementUpdated(achUpdated) and ProfessionAchievementUpdated (d1); AlertAchievement, TradeskillAchievement*, AchievementGranted (d2) on completion (traced).
3. Player opens Achievements in the Progress Log (PL_ToggleAchievementWindow) -> window loaded into g_wndProgressLog ContentWnd_4 -> GetAchievementCategoryTree(bGuild) + summary (GetRecentCompletedAchievements(10, bGuild)) + points (GetAchievementPoints / GetGuildAchievementPoints).
4. Category click -> AchievementsLib.GetAchievementsForCategory(categoryId, true, bGuild) -> entries built as simple, checklist (GetChecklistItems) or tiered (GetParentTier/GetChildTier chain).
5. AchievementUpdated -> Achievements redraws the summary or that entry and the points header. GuildPerks also listens.
6. AchievementGranted -> FloatTextPanel float text (OnAchievementUpdated) and MatchMaker refresh. The Achievements addon's own OnAchievementGranted is undefined.
7. AlertAchievement -> FloatTextPanel achievement notice.
8. Realm-first: ServerRealmFirstAchievement 0x75f -> RealmFirstAchievementAnnounce (traced).
9. Titles granted by achievements appear via the title flow (PlayerTitleUpdate) in Character (see character_progression).

### Implementation notes

- The UI is entirely data-driven from the client's achievement cache (ServerAchievementInit at login, ServerAchievementUpdate afterwards). There is no request message.
- Per trace, ServerAchievementInit can fire AchievementGranted and AlertAchievement directly (d1). Avoid flagging already-completed achievements as newly granted in the init packet, or players may get completion spam on login (inferred).
- Checklist entries compare bIsComplete per item. Tier chains are traversed with a 99-iteration safety cap. Only title rewards (tRewards.strTitle) are displayed.
- Guild achievements are a separate tree (bShowGuild) with their own points (GetGuildAchievementPoints).

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerAchievementInit` (0x0AE) | [AchievementGranted](events/A.md#ev-achievementgranted) (1), [AlertAchievement](events/A.md#ev-alertachievement) (1), [TradeskillAchievementComplete](events/T.md#ev-tradeskillachievementcomplete) (1), [TradeskillAchievementUpdate](events/T.md#ev-tradeskillachievementupdate) (1) |
| `ServerAchievementUpdate` (0x0AF) | [AchievementUpdated](events/A.md#ev-achievementupdated) (1), [ProfessionAchievementUpdated](events/P.md#ev-professionachievementupdated) (1), [AchievementGranted](events/A.md#ev-achievementgranted) (2), [AlertAchievement](events/A.md#ev-alertachievement) (2), [TradeskillAchievementComplete](events/T.md#ev-tradeskillachievementcomplete) (2), [TradeskillAchievementUpdate](events/T.md#ev-tradeskillachievementupdate) (2) |
| `ServerRealmFirstAchievement` (0x75F) | [RealmFirstAchievementAnnounce](events/R.md#ev-realmfirstachievementannounce) (1) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientSteamAchievements` (0x823) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [AchievementGranted](events/A.md#ev-achievementgranted) | Fires when an achievement is completed. | traced (direct) | ServerAchievementInit, ServerAchievementUpdate |
| [AchievementUpdated](events/A.md#ev-achievementupdated) | Fires when an progress is made towards an achievement's objective. | traced (direct) | ServerAchievementUpdate |
| [AlertAchievement](events/A.md#ev-alertachievement) | *(not in the client docs)* | traced (direct) | ServerAchievementInit, ServerAchievementUpdate |
| [FloatTextPanel_ToggleAchievementWindow](events/F.md#ev-floattextpanel-toggleachievementwindow) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_InitializeAchievementTree](events/G.md#ev-genericevent-initializeachievementtree) | *(not in the client docs)* | addon (Lua generic event) |  |
| [PL_ToggleAchievementWindow](events/P.md#ev-pl-toggleachievementwindow) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ProfessionAchievementUpdated](events/P.md#ev-professionachievementupdated) | Fires whenever the player crafts an item that advances a node in the Tradeskill tech tree. | traced (direct) | ServerAchievementUpdate |
| [RealmFirstAchievementAnnounce](events/R.md#ev-realmfirstachievementannounce) | Fires whenever a player or guild is the first on the realm to earn an achievement. This only applies to select achievements, such as hittin… | traced (direct) | ServerRealmFirstAchievement |
| [ToggleAchievementWindow](events/T.md#ev-toggleachievementwindow) | Fires whenever the player presses the keybinding tied to the achievements window or the Event_ToggleAchievementWindow() function is called… | client-internal |  |
| [TradeskillAchievementComplete](events/T.md#ev-tradeskillachievementcomplete) | Fires whenever the player finishes an entry on a tradeskill's tech tree. | traced (direct) | ServerAchievementInit, ServerAchievementUpdate |
| [TradeskillAchievementUpdate](events/T.md#ev-tradeskillachievementupdate) | Fires whenever progress is made on an entry in the player's tech tree. | traced (direct) | ServerAchievementInit, ServerAchievementUpdate |

### What the UI waits for

- AchievementUpdated(achUpdated): progress changes; redraw entry and points
- AchievementGranted(achComplete): completion (used by FloatText, MatchMaker; Achievements registers but has no handler)
- AlertAchievement: completion notice in FloatTextPanel
- ProfessionAchievementUpdated: tradeskill achievement progress (FloatText, TradeskillTree)

### Player actions

- None that send messages; read-only AchievementsLib.GetAchievementCategoryTree, GetAchievementsForCategory, GetRecentCompletedAchievements, GetAchievementPoints, GetGuildAchievementPoints, GetCategoryParent
- Achievement object reads: GetId, GetName, GetDescription, GetProgressText, GetPoints, IsComplete, GetDateCompleted, GetNumCompleted, GetNumNeeded, IsChecklist, GetChecklistItems, GetParentTier, GetChildTier, GetRewards, IsCurrencyShown, GetCurrencySystem, IsGuildAchievement, GetCategoryId

<a id="challenges"></a>
## Challenges

*API:* [ChallengesLib](libraries/ChallengesLib.md), [Challenges](libraries/Challenges.md)
*Addons:* [Challenges](addons/Challenges.md)

### UI flow

1. Challenges become known/unlocked in a zone -> ChallengeUnlocked(clgUnlocked) -> ChallengeLog adds it to the zone's list; ChallengeTracker shows challenges that are activated, timed, or in the current zone (GetZoneInfo().idZone).
2. Player opens Challenge Log (PL_ToggleChallengesWindow / ToggleChallengesWindow) -> zone list (current zone preselected via GameLib.GetCurrentZoneId / IsZoneInZone) -> ChallengesLib.GetActiveChallengeList() filtered per zone; rtRewardTrack = ChallengesLib.GetRewardTrackByZone(zone).
3. Select a challenge -> controls: Start enabled when not IsActivated(), not IsInCooldown(), IsStartable (GetCompletionCount < GetCompletionTotal or total == -1) and the player is inside GetZoneRestrictionInfo(); a 1s timer re-checks location.
4. Start (Log button, ChallengeDisplay Retry, Tracker right-click Restart) -> ChallengesLib.ShowHintArrow(id) + ChallengesLib.ActivateChallenge(id) -> ClientChallengeChoice (traced; NF fields ChallengeId(14 bits), Choice(5 bits))
5. Server accepts -> ServerChallengeUpdate 0x0c7 -> ChallengeUpdated(id) (traced; ChallengeActivate(clg) inferred) -> Log redraws, Tracker builds item, Display shows the HUD timer bar (GetTimer/GetDuration) and starts its 1s update.
6. Server rejects because the player is outside the start area -> ChallengeAreaRestriction(id, header, desc, fDuration) -> warning text shown for fDuration seconds; on cooldown -> ChallengeCooldownActive(id, header, msg, nDuration) -> tracker redraw.
7. Progress -> ChallengeUpdated(id) -> GetCurrentCount/GetTotalCount, tier thresholds (GetAllTierCounts) update; ChallengeTierAchieved(id, nTier 1=Bronze 2=Silver 3=Gold) -> medal update and sound.
8. Player leaves area -> ChallengeLeftArea(id, header, desc, bShow) -> Display shows out-of-bounds countdown from ChallengesLib.GetTimeRemaining(id, ChallengeTimerFlags_LeftArea).
9. End -> ServerChallengeResult 0x0c6 (no event traced) -> ChallengeCompleted(id, header, desc, nDuration) or ChallengeFailTime / ChallengeFailArea / ChallengeFailGeneric(clg, header, desc, nDuration) (inferred).
10. Completed -> Display success pop-up with tier color and points from ChallengesLib.GetRewardTrackInfo().tFinal (nBronze/nSilver/nGold by GetCurrentTier()); 'open challenges' button -> ToggleChallengesWindow(clg). Pop-up auto-hides 15s after last active challenge.
11. Failed (GetDisplayTier()==0) -> Display fail pop-up with Retry (ShowHintArrow + ActivateChallenge again); Log shows red fail text until re-activated.
12. Rewards: ChallengeRewardListReady(id, nTier) / ChallengeRewardReady -> tracker redraw; reward points accrue to the zone's Challenge reward track -> RewardTrackUpdated -> Log reward tracker redraw; claim -> rt:ClaimRewardPoint(nRewardIdx, nChoiceIdx) -> ClientRewardTrackClaimRewardPoint (traced; see reward_track).
13. Abandon (Log button, Display close X, Tracker restart while active) -> ChallengesLib.AbandonChallenge(id) -> ClientChallengeChoice (traced) -> ChallengeAbandon(id, strDescription) -> tracker/display update.
14. Sharing: another player shares -> ServerChallengeShared 0x0a9 -> ChallengeShared(idChallenge, idSharingPlayer, nTimeToAccept) (traced) -> notice window -> Accept: ChallengesLib.AcceptSharedChallenge(id) / Close: RejectSharedChallenge(id) -> ClientChallengeChoice (traced). Timeout: ServerChallengeShareTimeout 0x0aa -> ChallengeShareTimedOut (traced, d0).
15. 'Always reject shares' checkbox -> fires ChallengeLog_UpdateShareChallengePreference(GameLib.SharedChallengePreference.AutoReject); SetSharedChallengePreference -> ClientOptions (traced). With auto-accept, ChallengeShared does not fire and the challenge just starts (code comment).
16. Signature/loyalty bonus: PremiumTierChanged / entitlement updates -> if premium system Hybrid and (tier > 0 or LoyaltyChallengeBonus entitlement) show bonus icon with GetRewardTrackInfo().tBonuses.fSignature/fLoyalty percentages.

### Implementation notes

- All four choices (activate, abandon, accept share, reject share) go through one message, ClientChallengeChoice (NF: ChallengeId, Choice enum, Unused uint). Dispatch on Choice.
- trace_summary.md shows ServerChallengeUpdate (0x0c7) firing ChallengeUpdated (d1) but no Lua event under ServerChallengeResult (0x0c6). The client probably fires ChallengeActivate/Completed/Fail* from native code (inferred). Without these messages the HUD and log never leave the 'not started' state.
- Only one active challenge per ChallengesLib challenge type is assumed (ChallengeLog keeps one area-restriction timer per ChallengeType_Combat/Ability/General/Item/ChecklistActivate).
- Startable is decided client-side from GetCompletionCount/GetCompletionTotal (-1 = unlimited), IsInCooldown and zone restriction. The server should still validate and reply with an area-restriction or cooldown result.
- A failure where GetDisplayTier() > 0 is treated as a success with a lower medal, so the server's end state should set the achieved tier before signalling the end.
- Tier indices: GetCurrentTier() is 0-based in the HUD (+1 for display); events use 1=Bronze, 2=Silver, 3=Gold. Reward points per medal come from GetRewardTrackInfo().tFinal {nBronze, nSilver, nGold}.
- Challenge timers are displayed from client-side GetTimer()/GetDuration(), updated every 1s. Send accurate remaining time at activation and on ChallengeTimeUpdated.
- Share timeout is server-driven (ServerChallengeShareTimeout -> ChallengeShareTimedOut). ChallengeShared includes nTimeToAccept.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerChallengeShared` (0x0A9) | [ChallengeShared](events/C.md#ev-challengeshared) (1) |
| `ServerChallengeShareTimeout` (0x0AA) | [ChallengeShareTimedOut](events/C.md#ev-challengesharetimedout) (0) |
| `ServerChallengeResult` (0x0C6) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerChallengeUpdate` (0x0C7) | [ChallengeUpdated](events/C.md#ev-challengeupdated) (1), [ZoneCompletionUpdated](events/Z.md#ev-zonecompletionupdated) (2) |
| `ServerDuelChallenge` (0x896) | [DuelStateChanged](events/D.md#ev-duelstatechanged) (2) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientChallengeChoice` (0x0C5) | `ChallengesLib.ActivateChallenge` (0), `ChallengesLib.AbandonChallenge` (0), `ChallengesLib.AcceptSharedChallenge` (0), `ChallengesLib.RejectSharedChallenge` (0) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [ChallengeAbandon](events/C.md#ev-challengeabandon) | Fires whenever the player abandons a challenge, clears their challenge data, or reqests that the challenge is abandoned via the ChallengesL… | client-internal |  |
| [ChallengeAbandonConfirmed](events/C.md#ev-challengeabandonconfirmed) | *(not in the client docs)* | unknown |  |
| [ChallengeActivate](events/C.md#ev-challengeactivate) | Fires whenever a challenge is activated | client-internal |  |
| [ChallengeAreaRestriction](events/C.md#ev-challengearearestriction) | Fires when the player attempts to start/retry a challenge while they are outside of the challenge's starting area. | client-internal |  |
| [ChallengeCompleted](events/C.md#ev-challengecompleted) | Fires whenever the player completes a challenge. | client-internal |  |
| [ChallengeCompletedSound](events/C.md#ev-challengecompletedsound) | Fires whenever we should play the sound for a completed challenge. | client-internal |  |
| [ChallengeCooldownActive](events/C.md#ev-challengecooldownactive) | Fires when the player attempts to start a challenge that is on cooldown. | client-internal |  |
| [ChallengeFailArea](events/C.md#ev-challengefailarea) | Fires when a challenge fails because the player left the area. | client-internal |  |
| [ChallengeFailGeneric](events/C.md#ev-challengefailgeneric) | Fires if a player fails a challenge for reasons other than time or leaving the area. | client-internal |  |
| [ChallengeFailSound](events/C.md#ev-challengefailsound) | Fires when the "Fail" sound should be played for a challenge. | client-internal |  |
| [ChallengeFailTime](events/C.md#ev-challengefailtime) | Fires when the player fails a challenge due to time running out before any tiers were reached. | client-internal |  |
| [ChallengeFlashStartLocation](events/C.md#ev-challengeflashstartlocation) | Fires whenever the player leaves the challenge area and the challenge has a valid start location. It tells the UI that it should attempt to… | client-internal |  |
| [ChallengeLeftArea](events/C.md#ev-challengeleftarea) | Fires whenever the player leaves the challenge area. | client-internal |  |
| [ChallengeLogStartBtn](events/C.md#ev-challengelogstartbtn) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ChallengeLog_UpdateShareChallengePreference](events/C.md#ev-challengelog-updatesharechallengepreference) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ChallengeRewardListReady](events/C.md#ev-challengerewardlistready) | Fires when we have the information we need to populate the challenge's rewards. | unknown |  |
| [ChallengeRewardReady](events/C.md#ev-challengerewardready) | Fires when the challenge's reward has been determined. | unknown |  |
| [ChallengeShareTimedOut](events/C.md#ev-challengesharetimedout) | Fires when the player runs out of time to accept a shared challenge. | traced (direct) | ServerChallengeShareTimeout |
| [ChallengeShared](events/C.md#ev-challengeshared) | Fired when a challenge is shared with the player. | traced (direct) | ServerChallengeShared |
| [ChallengeTierAchieved](events/C.md#ev-challengetierachieved) | Fires whenever the player completes a challenge tier. | client-internal |  |
| [ChallengeTimeUpdated](events/C.md#ev-challengetimeupdated) |  | unknown |  |
| [ChallengeTypeAlreadyActive](events/C.md#ev-challengetypealreadyactive) | Fires whenever the player activates a challenge when they already have an active challenge of the same type. | client-internal |  |
| [ChallengeUnlocked](events/C.md#ev-challengeunlocked) | Fires whenever a new challenge is unlocked. | client-internal |  |
| [ChallengeUpdated](events/C.md#ev-challengeupdated) | Fires whenever progress is made on a challenge, when the player leaves and re-enters a challenge area, and whenever the player selects a ch… | traced (direct) | ServerChallengeUpdate |
| [ChallengesShow_NoHide](events/C.md#ev-challengesshow-nohide) | *(not in the client docs)* | addon (Lua generic event) |  |
| [PL_ToggleChallengesWindow](events/P.md#ev-pl-togglechallengeswindow) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ToggleChallengeOptions](events/T.md#ev-togglechallengeoptions) | *(not in the client docs)* | unknown |  |
| [ToggleChallengesWindow](events/T.md#ev-togglechallengeswindow) |  | client-internal |  |
| [ToggleShowChallenges](events/T.md#ev-toggleshowchallenges) | *(not in the client docs)* | unknown |  |

### What the UI waits for

- ChallengeActivate(clgActivated): challenge started; clears fail text, stops area-restriction timer, starts HUD
- ChallengeUpdated(idChallenge): progress, re-entering area, reward-tier roll bonus selection (data.xml)
- ChallengeCompleted(id, strHeader, strDescription, nDuration): success pop-up
- ChallengeFailTime / ChallengeFailArea / ChallengeFailGeneric(clg, header, desc, nDuration): failure (ignored as failure if a tier was reached)
- ChallengeTierAchieved(id, nTier): medal progress
- ChallengeLeftArea(id, header, desc, bShow): out-of-bounds warning
- ChallengeAreaRestriction(id, header, desc, fDuration): start attempted outside the start area
- ChallengeCooldownActive(id, header, msg, nDuration): start attempted while on cooldown
- ChallengeAbandon(id, strDescription): abandoned
- ChallengeUnlocked(clg): new challenge available
- ChallengeShared(id, idSharingPlayer, nTimeToAccept): share invitation (ServerChallengeShared, traced)
- ChallengeRewardListReady(id, nTier) / ChallengeRewardReady / ChallengeTimeUpdated: tracker redraws
- RewardTrackUpdated / RewardTrackActive: zone challenge reward track
- SoldierHoldoutStatus: ChallengeDisplay hides itself during soldier holdouts

### Player actions

- ChallengesLib.ActivateChallenge(id): ClientChallengeChoice (traced)
- ChallengesLib.AbandonChallenge(id): ClientChallengeChoice (traced)
- ChallengesLib.AcceptSharedChallenge(id) / RejectSharedChallenge(id): ClientChallengeChoice (traced)
- ChallengesLib.ShowHintArrow(id): local hint arrow to the challenge area (no message traced)
- GameLib.SetSharedChallengePreference (via ChallengeLog_UpdateShareChallengePreference): ClientOptions (traced)
- RewardTrack:ClaimRewardPoint(nRewardIdx, nChoiceIdx): ClientRewardTrackClaimRewardPoint (traced)
- Read-only: ChallengesLib.GetActiveChallengeList, GetTimeRemaining, GetRewardTrackInfo, GetRewardTrackByZone, GetRewardTrackPoints; Challenge:GetId/GetType/GetName/GetDescription/IsActivated/IsInCooldown/GetTimer/GetDuration/GetCurrentCount/GetTotalCount/GetCurrentTier/GetDisplayTier/GetAllTierCounts/GetCompletionCount/GetCompletionTotal/GetZoneInfo/GetZoneRestrictionInfo

<a id="contracts"></a>
## Contracts (PvE/PvP contract board)

*API:* [ContractsLib](libraries/ContractsLib.md), [Contract](libraries/Contract.md)
*Addons:* [Contracts](addons/Contracts.md), [ContractTracker](addons/ContractTracker.md)

### UI flow

1. Player interacts with a contract board NPC (interaction type 0x55 ContractBoard) -> ClientEntityInteract -> client fires ContractBoardOpen itself (trace) -> Contracts:OpenContracts builds PvE and PvP sections.
2. The window can also open from the Interface Menu (ToggleContractsWindow / GenericEvent_InterfaceMenu_OpenContracts) or LevelUpUnlock_PvE_Contracts, but Accept and Turn-in are shown only while ContractsLib.IsAtContractBoard().
3. Each section: ContractsLib.GetPeriodicContracts()[type] (available this period), GetActiveContracts()[type] (slots up to GetMaxActiveContracts()), and reward track RewardTrackLib.GetActiveRewardTrackByType(RewardTrackLib.RewardTrackType.Contract_Pve / Contract_Pvp).
4. Select contract -> overview (quest title, quality ContractsLib.ContractQuality, quest subtype, GetRewardTrackValue points, objectives from Quest:GetVisibleObjectiveData, completion rewards).
5. Accept (at board, contract:IsAvailable(), level >= GameLib.GetLevelUpUnlock(GameLib.LevelUpUnlock.Contracts).nLevel) -> contract:Accept() -> ClientQuestAccept (traced) -> ContractStateChanged(contract, Quest.QuestState_Accepted) -> section redraw and accept flash; ContractTracker sets the hint arrow.
6. Progress -> ContractObjectiveUpdated(contract) -> when IsAchieved() a toast shows (3s, 6s when achieved) and the tracker updates.
7. Turn in (at board, IsAchieved()) -> contract:Complete() -> ClientQuestComplete (traced) -> ContractStateChanged(..., QuestState_Completed) -> reward points added to the track -> RewardTrackUpdated(rt) -> progress bar animates; milestone sounds for crossed nCost thresholds.
8. Abandon -> AbandonBtn data is the contract's Quest; if any objective nCompleted > 0 a confirm opens, else immediate -> Quest:Abandon() -> ClientQuestAbandon (traced) -> ContractStateChanged(..., QuestState_Abandoned) -> section redraw.
9. Good-quality contract change -> ServerQuestContractGoodQualityChanged 0x252 -> ContractGoodQualityChanged (traced) -> RedrawAll.
10. Claim milestone: reward point button -> reward list (tRewardChoices with eRewardType RewardTrack.RewardTrackRewardType.Item / AccountItem) -> pick choice -> rt:ClaimRewardPoint(nRewardIdx, nChoiceIdx) -> ClientRewardTrackClaimRewardPoint (traced) -> RewardTrackUpdated.
11. New period/reset -> RewardTrackActive -> RedrawAll (track swap); contract list changes arrive as ContractStateChanged (inferred).
12. Leaving: close button -> window destroyed and Event_CancelContractBoard(); server-side interaction end uses ContractBoardClose (ServerInteractionChange closes the NPC window, per trace).

### Implementation notes

- Contracts are quests underneath (contract:GetQuest()). State changes are reported with Quest.QuestState_* (Accepted, Achieved, Completed, Abandoned) through ContractStateChanged.
- Client-side gates: Accept needs IsAtContractBoard(), IsAvailable() and level >= LevelUpUnlock.Contracts level. Available entries show locked when the active count equals GetMaxActiveContracts(). Turn-in needs IsAtContractBoard() and IsAchieved().
- ContractTracker hides everything below level 50 (hard-coded), regardless of the LevelUpUnlock level the board uses.
- Two separate reward tracks keyed by RewardTrackLib.RewardTrackType.Contract_Pve and Contract_Pvp. The UI expects both to exist; it indexes arRewards[#arRewards].nCost and calls GetAllRewards() on the result without a nil check, so missing or empty tracks raise Lua errors.
- The teaser bar shows earned points plus the sum of GetRewardTrackValue() of active contracts, so each contract needs a reward-track value.
- Messaging states the UI derives (no server strings): 'return for more contracts', 'return completed contracts', 'complete contracts first' (not available/accepted/achieved/completed), 'already done', level requirement.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerQuestContractGoodQualityChanged` (0x252) | [ContractGoodQualityChanged](events/C.md#ev-contractgoodqualitychanged) (1) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [ContractBoardClose](events/C.md#ev-contractboardclose) |  | client (NPC interaction) | NPC interaction ContractBoard close |
| [ContractBoardOpen](events/C.md#ev-contractboardopen) |  | client (NPC interaction) | NPC interaction ContractBoard open |
| [ContractFloater](events/C.md#ev-contractfloater) |  | traced (indirect) | ServerQuestStateChange |
| [ContractGoodQualityChanged](events/C.md#ev-contractgoodqualitychanged) |  | traced (direct) | ServerQuestContractGoodQualityChanged |
| [ContractObjectiveUpdated](events/C.md#ev-contractobjectiveupdated) |  | traced (direct) | ServerQuestSpellShortcut, ServerQuestObjectiveUpdate |
| [ContractStateChanged](events/C.md#ev-contractstatechanged) |  | traced (direct) | ServerQuestSpellShortcut, ServerQuestStateChange |
| [GenericEvent_InterfaceMenu_OpenContracts](events/G.md#ev-genericevent-interfacemenu-opencontracts) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_PvE_Contracts](events/L.md#ev-levelupunlock-pve-contracts) | *(not in the client docs)* | unknown |  |
| [ToggleContractsWindow](events/T.md#ev-togglecontractswindow) |  | client-internal |  |
| [ToggleShowContracts](events/T.md#ev-toggleshowcontracts) | *(not in the client docs)* | unknown |  |

### What the UI waits for

- ContractBoardOpen / ContractBoardClose: board interaction lifecycle
- ContractStateChanged(contract, eState): accept, abandon, complete (Quest.QuestState_*); main redraw trigger
- ContractObjectiveUpdated(contract): progress and 'achieved' toast
- ContractGoodQualityChanged: redraw (traced from ServerQuestContractGoodQualityChanged)
- RewardTrackUpdated(rt): contract reward track progress/claims
- RewardTrackActive: track replaced (RedrawAll)
- QuestInit / PlayerLevelChange / CharacterCreated: ContractTracker setup and level gate

### Player actions

- Contract:Accept(): accept a periodic contract -> ClientQuestAccept (traced)
- Contract:Complete(): turn in an achieved contract -> ClientQuestComplete (traced)
- Quest:Abandon(): abandon an accepted contract -> ClientQuestAbandon (traced)
- RewardTrack:ClaimRewardPoint(nRewardIdx, nChoiceIdx): ClientRewardTrackClaimRewardPoint (traced)
- Event_CancelContractBoard(): end the board interaction when the window closes
- GameLib.SetInteractHintArrowObject(quest): tracker hint arrow on accept
- Read-only: ContractsLib.GetPeriodicContracts, GetActiveContracts, GetMaxActiveContracts, IsAtContractBoard; Contract:GetId/GetType/GetQuality/GetQuest/GetRewardTrackValue/IsAvailable/IsAccepted/IsAchieved/IsCompleted

<a id="reward-track"></a>
## Reward tracks (RewardTrackLib): Loyalty, Challenge, Contract tracks

*API:* [RewardTrackLib](libraries/RewardTrackLib.md), [RewardTrack](libraries/RewardTrack.md)
*Addons:* [WelcomeWindow](addons/WelcomeWindow.md)

### UI flow

1. Server sends reward tracks (trace: ServerRewardTracksReload 0x7d3 -> RewardTracksLoaded (d1); ServerRewardTrackUpdate 0x7d5 -> RewardTrackActive (d1) and RewardTrackUpdated (traced, depth 2); ServerRewardTrackAdd 0x7cd and ServerRewardTrackRemove 0x7d0 have no event traced).
2. UI obtains a track: Loyalty -> RewardTrackLib.GetActiveRewardTrackByType(RewardTrackLib.CodeEnumRewardTrackType.Loyalty); Challenge -> ChallengesLib.GetRewardTrackByZone(zoneId) and RewardTrackLib.GetActiveRewardTracks() filtered by CodeEnumRewardTrackType.Challenge; Contracts -> GetActiveRewardTrackByType(RewardTrackLib.RewardTrackType.Contract_Pve / Contract_Pvp).
3. Render: rt:GetAllRewards() -> milestones placed at tReward.nCost / last reward's nCost along the bar; progress = rt:GetRewardPointsEarned(); final milestone = last entry (index GetNumRewards()-1) styled as the gold/final reward.
4. Tooltips/list: tReward.tRewardChoices[] (Loyalty: accountItemReward.item / .entitlement / .icon; Contracts: eRewardType RewardTrack.RewardTrackRewardType.Item or AccountItem, nChoiceIdx), tReward.monReward, bCanClaim, bIsClaimed; points still needed = nCost - GetRewardPointsEarned().
5. Earning points: completing contracts (GetRewardTrackValue), challenges (tFinal medal points, plus Signature/Loyalty bonus percentages from ChallengesLib.GetRewardTrackInfo().tBonuses), or store purchases for Loyalty (inferred) -> RewardTrackUpdated(rt) -> bar animates (Loyalty uses a 0.05s timer; Contracts and ChallengeLog animate and play milestone sounds).
6. Interface menu alert: ChallengeLog counts rewards with bCanClaim and not bIsClaimed across Challenge-type tracks.
7. Claim: player selects a reward choice (claim button enabled only when bCanClaim and not bIsClaimed) -> rt:ClaimRewardPoint(tReward.nRewardIdx, nChoiceIdx) -> ClientRewardTrackClaimRewardPoint (traced; NF fields RewardTrackRewardsId ushort(14), ChoiceIndex uint) -> server grants and marks claimed -> ServerRewardTrackUpdate -> RewardTrackUpdated (traced, depth 2) -> UI redraws.
8. Track rollover (e.g. new Loyalty tier or contract period) -> RewardTrackActive(eNewType, rtNew, rtOld) -> Loyalty rebuilds when eNewType == Loyalty; Contracts and ChallengeLog redraw.
9. Loyalty tier navigation: rt:GetParent() / rt:GetChild() page through linked tracks (previous/next tier buttons enabled by non-nil), name via GetName(), icon via GetImageAssetPath().
10. Reward rotations (separate system): GetRewardRotations / RequestRewardUpdate -> ClientRewardRotationsRequestUpdate (traced); ServerRewardRotations 0x7ca -> RewardRotationsUpdated (traced); the locked-rotation messages have no event traced. Not used by these addons.

### Implementation notes

- Every consumer assumes at least one reward: Loyalty, Contracts and ChallengeLog compute nRewardMax = arRewards[#arRewards].nCost. An empty reward list raises a Lua error; ChallengeLog only guards against nil.
- tReward fields used: nCost (cumulative points threshold), nRewardIdx (0-based index sent back in the claim), bCanClaim, bIsClaimed, tRewardChoices[] with nChoiceIdx and accountItemReward{item, entitlement, icon} or eRewardType (RewardTrack.RewardTrackRewardType.Item / AccountItem), monReward.
- Rewards sharing the same nCost are grouped into one milestone (Loyalty). The last reward is the 'final' reward, compared via nRewardIdx == GetNumRewards() - 1.
- Enum naming differs by addon: Loyalty and ChallengeLog use RewardTrackLib.CodeEnumRewardTrackType (Loyalty, Challenge); Contracts uses RewardTrackLib.RewardTrackType.Contract_Pve / Contract_Pvp.
- Claim message identifies the reward by RewardTrackRewards id plus choice index (NF). Map the client's nRewardIdx and track to that id server-side (inferred).
- Send a track update after a claim so bIsClaimed flips. Otherwise the claim button stays enabled and the ChallengeLog alert badge keeps counting the reward (inferred).
- Challenge track bonuses: GetRewardTrackInfo().tBonuses.fSignature and fLoyalty are fractions (displayed *100 as percent). The bonus icon shows only under AccountItemLib.CodeEnumPremiumSystem.Hybrid.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerRewardRotationLockedRemove` (0x7C7) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerRewardRotationLockedList` (0x7C8) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerRewardRotationLockedUpdate` (0x7C9) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerRewardRotations` (0x7CA) | [RewardRotationsUpdated](events/R.md#ev-rewardrotationsupdated) (1) |
| `ServerRewardRotationLockedAdd` (0x7CB) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerRewardTrackAdd` (0x7CD) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerRewardTrackRemove` (0x7D0) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerRewardTracksReload` (0x7D3) | [RewardTracksLoaded](events/R.md#ev-rewardtracksloaded) (1) |
| `ServerRewardTrackUpdate` (0x7D5) | [RewardTrackActive](events/R.md#ev-rewardtrackactive) (1), [RewardTrackUpdated](events/R.md#ev-rewardtrackupdated) (2), [ChannelUpdate_Progress](events/C.md#ev-channelupdate-progress) (3) |
| `ServerDailyLoginUpdate` (0x96E) | [DailyLoginUpdate](events/D.md#ev-dailyloginupdate) (2) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientDailyLoginRewardsRequest` (0x78F) | `AccountItemLib.RequestDailyLoginRewards` (1) |
| `ClientRewardRotationsRequestUpdate` (0x7CC) | `GameLib.RequestRewardUpdate` (1), `GameLib.GetRewardRotation` (2), `GameLib.GetRewardRotations` (2) |
| `ClientRewardTrackClaimRewardPoint` (0x7CE) | `RewardTrack:ClaimRewardPoint` (1) |
| `ClientRewardTrackChooseTrack` (0x7CF) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [DailyLoginUpdate](events/D.md#ev-dailyloginupdate) |  | traced (indirect) | ServerDailyLoginUpdate |
| [OpenDailyLogin](events/O.md#ev-opendailylogin) | *(not in the client docs)* | addon (Lua generic event) |  |
| [RewardRotationsUpdated](events/R.md#ev-rewardrotationsupdated) | *(not in the client docs)* | traced (direct) | ServerRewardRotations |
| [RewardTrackActive](events/R.md#ev-rewardtrackactive) |  | traced (direct) | ServerRewardTrackUpdate |
| [RewardTrackUpdated](events/R.md#ev-rewardtrackupdated) |  | traced (indirect) | ServerRewardTrackUpdate |
| [RewardTracksLoaded](events/R.md#ev-rewardtracksloaded) |  | traced (direct) | ServerRewardTracksReload |

### What the UI waits for

- RewardTrackUpdated(rtUpdated): points or claimed state changed; all three consumers filter by rt:GetType()
- RewardTrackActive(eNewType, rtNew, rtOld): active track for a type replaced
- RewardTracksLoaded: full reload (ServerRewardTracksReload, traced); none of these addons register it

### Player actions

- RewardTrack:ClaimRewardPoint(nRewardIdx, nChoiceIdx): ClientRewardTrackClaimRewardPoint (traced)
- RewardTrackLib.GetActiveRewardTrackByType(eType) / GetActiveRewardTracks(): look up tracks
- ChallengesLib.GetRewardTrackByZone(zoneId) / GetRewardTrackInfo(): challenge track and medal/bonus point values
- RewardTrack reads: GetId, GetType, GetName, GetImageAssetPath, GetNumRewards, GetAllRewards, GetRewardPointsEarned, GetParent, GetChild

<a id="public-events"></a>
## Public events: trackers, stats, votes, dungeon medals

*API:* [PublicEvent](libraries/PublicEvent.md), [PublicEventObjective](libraries/PublicEventObjective.md), [PublicEventsLib](libraries/PublicEventsLib.md)
*Addons:* [PublicEventStats](addons/PublicEventStats.md), [PubliceventTracker](addons/PubliceventTracker.md), [PublicEventVote](addons/PublicEventVote.md)

### UI flow

1. Server starts or joins the player to an event (0x112 ServerPublicEventStart; no event traced). The client fires PublicEventStart(peEvent) (inferred mapping). PublicEventTracker draws the event and its Active, non-hidden objectives. PublicEventStats subscribes to live stats if HasLiveStats. DungeonMedals and Warplots check whether the event concerns them.
2. Objective progress: 0x132 ServerPublicEventObjectiveUpdate and 0x134 ServerPublicEventObjectiveStatusUpdate have no traced event. The client fires PublicEventObjectiveUpdate(peo) (inferred), and the tracker redraws or removes the objective by status and visibility.
3. Event-level changes: PublicEventUpdate(peEvent) redraws the event block. Time comes from GetTotalTime/GetElapsedTime (inferred source: 0x136 ServerPublicEventTimeUpdate).
4. Objective start message: traced 0x6f9 ServerPublicEventObjectiveStart -> PublicEventObjectiveStartMessage.
5. Event units: traced 0x8bb ServerPublicEventUnitAdd and 0x8bc ServerPublicEventUnitUpdate -> PublicEventUnitUpdate.
6. Bomb objectives: traced 0x6f5 ServerPublicEventBombDropped -> PublicEventBombDropped, and 0x6f6 ServerPublicEventBombStatus -> PublicEventBombStatus.
7. Stats: PublicEventStatsUpdate(pe) (inferred source: 0x130 ServerPublicEventStatsUpdate / 0x137 ServerPublicEventPersonalStatsUpdate) updates DungeonMedals points through GetStat(PublicEventStatType.MedalPoints) and shows a '+N' floater for dungeons.
8. Live scoreboard: peEvent:RequestScoreboard(true) (traced: ClientPublicEventRequestScoreboard), then PublicEventLiveStatsUpdate about once per second. The player opens the scoreboard from the tracker's stats button (GenericEvent_OpenEventStats).
9. Vote: the server starts a vote (0x6f1 ServerPublicEventVoteInitate / 0x6fe ServerPublicEventDetailedVoteInitiate -> PublicEventInitiateVote, traced). PublicEventVote reads PublicEvent.GetActiveVote() for the title, description, fTimeRemaining and options.
10. Player clicks an option. If PublicEvent.CanVote() is true, PublicEvent.CastVote(nChoice) is sent (traced: ClientPublicEventVote) and the other options are disabled.
11. Tally: traced 0x6ff ServerPublicEventVoteTally -> PublicEventVoteTallied(nChoice). The client adds 1 to that option's count.
12. Vote end: traced 0x6fd ServerPublicEventVoteEnd -> PublicEventVoteEnded(nWinner). The window shows the winner and its vote count, then after 5 seconds re-checks GetActiveVote and closes if nil.
13. Event end: 0x0d6 ServerPublicEventEnd has no traced event. The client fires PublicEventEnd(peEvent, eReason, tStats) (inferred). eReason is PublicEvent.PublicEventParticipantRemoveReason_CompleteSuccess/CompleteFailure/LeftArea/Logout.
14. On end, the tracker keeps a completed entry for CompleteSuccess/CompleteFailure (not SubEvent) and removes it otherwise. PublicEventStats opens the PvP or NonCombat scoreboard with tStats, the adventure/dungeon summary for PvE instanced types (with a medal breakdown for dungeons), or the WorldEvent stats from the completed entry.
15. Leaving the area: 0x113 ServerPublicEventLeave has no traced event. PublicEventLeave(peEvent, eReason) (inferred) removes the event from the tracker and hides the scoreboard winner bar.

### Implementation notes

- Tallies are counted client-side from PublicEventVoteTallied, starting at each option's nTally from GetActiveVote. Send exactly one tally per vote cast, or the counts drift. Send the initial nTally for players who join late.
- The vote window treats GetActiveVote() == nil as the vote being closed. Clear the active vote on the client once it ends.
- The tracker caches windows by event name (peEvent:GetName()), so concurrent events with the same name collide.
- Objective visibility depends on PublicEventObjective.PublicEventStatus_Active and IsHidden(). Objective type and category enums affect rendering: ContestedArea uses GetContestedAreaRatio/OwningTeam, TimedWin turns its timer green, HardMode, and the Optional and Challenge categories show bronze or gold icons in dungeons.
- Timers are derived client-side from GetTotalTime/GetElapsedTime in milliseconds. Send an accurate elapsed time or the countdowns drift. DungeonMedals stays hidden until the elapsed time is above 0.
- DungeonMedals requires ShouldShowMedalsUI() and reward thresholds for PublicEventRewardTier_Bronze/Silver/Gold. Points come from PublicEvent.PublicEventStatType.MedalPoints.
- PublicEventType_LiveEvent is skipped by this tracker (another addon handles it). PublicEventType_SubEvent is used for sub-objectives such as HTL rounds and never gets a completed entry.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerPublicEventEnd` (0x0D6) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventStart` (0x112) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventLeave` (0x113) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventStatsUpdate` (0x130) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventLocationUpdate` (0x131) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventObjectiveUpdate` (0x132) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventObjectiveNotificationMode` (0x133) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventObjectiveStatusUpdate` (0x134) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventTeamMultiplier` (0x135) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventTimeUpdate` (0x136) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventPersonalStatsUpdate` (0x137) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventMapRegionUpdate` (0x138) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventResetObjectiveState` (0x13A) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventPersonalStatUpdate` (0x13B) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventVoteInitate` (0x6F1) | [PublicEventInitiateVote](events/P.md#ev-publiceventinitiatevote) (1) |
| `ServerPublicEventBombDropped` (0x6F5) | [PublicEventBombDropped](events/P.md#ev-publiceventbombdropped) (0) |
| `ServerPublicEventBombStatus` (0x6F6) | [PublicEventBombStatus](events/P.md#ev-publiceventbombstatus) (0) |
| `ServerPublicEventObjectiveStart` (0x6F9) | [PublicEventObjectiveStartMessage](events/P.md#ev-publiceventobjectivestartmessage) (1) |
| `ServerPublicEventVoteEnd` (0x6FD) | [PublicEventVoteEnded](events/P.md#ev-publiceventvoteended) (1) |
| `ServerPublicEventDetailedVoteInitiate` (0x6FE) | [PublicEventInitiateVote](events/P.md#ev-publiceventinitiatevote) (1) |
| `ServerPublicEventVoteTally` (0x6FF) | [PublicEventVoteTallied](events/P.md#ev-publiceventvotetallied) (1) |
| `ServerPublicEventTriggerUiUpdates` (0x700) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPublicEventUnitAdd` (0x8BB) | [PublicEventUnitUpdate](events/P.md#ev-publiceventunitupdate) (1) |
| `ServerPublicEventUnitUpdate` (0x8BC) | [PublicEventUnitUpdate](events/P.md#ev-publiceventunitupdate) (1) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientPublicEventVote` (0x6EE) | `PublicEvent.CastVote` (1) |
| `ClientPublicEventRequestScoreboard` (0x6FA) | `PublicEvent:RequestScoreboard` (0) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [PublicEventBombDropped](events/P.md#ev-publiceventbombdropped) |  | traced (direct) | ServerPublicEventBombDropped |
| [PublicEventBombStatus](events/P.md#ev-publiceventbombstatus) |  | traced (direct) | ServerPublicEventBombStatus |
| [PublicEventCleared](events/P.md#ev-publiceventcleared) | Fires whenever a PublicEvent is removed from the player's list of active events. | client-internal |  |
| [PublicEventEnd](events/P.md#ev-publiceventend) | Fires when a public event ends. | inferred from naming | (inferred) ServerPublicEventEnd |
| [PublicEventInitiateVote](events/P.md#ev-publiceventinitiatevote) | Fires whenever the public event requires the group to vote on a decision before progressing. | traced (direct) | ServerPublicEventVoteInitate, ServerPublicEventDetailedVoteInitiate |
| [PublicEventLeave](events/P.md#ev-publiceventleave) | Fires whenever the player leaves a public event area or zone. | inferred from naming | (inferred) ServerPublicEventLeave |
| [PublicEventLiveStatsUpdate](events/P.md#ev-publiceventlivestatsupdate) | Fires once per second during events with live stats, such as PvP matches. | client-internal |  |
| [PublicEventLocationAdded](events/P.md#ev-publiceventlocationadded) | Fires whenever a new location is added to a public event. | client-internal |  |
| [PublicEventLocationRemoved](events/P.md#ev-publiceventlocationremoved) | Fires whenever a location is removed from the public event. | client-internal |  |
| [PublicEventObjectiveJoinedMessage](events/P.md#ev-publiceventobjectivejoinedmessage) | *(not in the client docs)* | client-internal |  |
| [PublicEventObjectiveLocationAdded](events/P.md#ev-publiceventobjectivelocationadded) | Fires whenever a location is added to a public event objective. | client-internal |  |
| [PublicEventObjectiveLocationRemoved](events/P.md#ev-publiceventobjectivelocationremoved) | Fires whenever a location is removed from an objective. | client-internal |  |
| [PublicEventObjectiveStartMessage](events/P.md#ev-publiceventobjectivestartmessage) | *(not in the client docs)* | traced (direct) | ServerPublicEventObjectiveStart |
| [PublicEventObjectiveUpdate](events/P.md#ev-publiceventobjectiveupdate) | Fires whenever a player progresses a public event objective. | inferred from naming | (inferred) ServerPublicEventObjectiveUpdate |
| [PublicEventStart](events/P.md#ev-publiceventstart) | Fires whenever a public event begins. | inferred from naming | (inferred) ServerPublicEventStart |
| [PublicEventStatsUpdate](events/P.md#ev-publiceventstatsupdate) | Fires whenever players' public event stats update. | inferred from naming | (inferred) ServerPublicEventStatsUpdate |
| [PublicEventUnitUpdate](events/P.md#ev-publiceventunitupdate) |  | traced (direct) | ServerPublicEventUnitAdd, ServerPublicEventUnitUpdate |
| [PublicEventUpdate](events/P.md#ev-publiceventupdate) | Fires whenever a public event updates. | client-internal |  |
| [PublicEventVoteEnded](events/P.md#ev-publiceventvoteended) | Fires when every member of a group has voted when the public event requires it, or when the voting timer runs out. | traced (direct) | ServerPublicEventVoteEnd |
| [PublicEventVoteTallied](events/P.md#ev-publiceventvotetallied) | Fires whenever a group member selections an option during a public event vote. | traced (direct) | ServerPublicEventVoteTally |
| [ToggleShowPublicEvents](events/T.md#ev-toggleshowpublicevents) | *(not in the client docs)* | unknown |  |
| [ZoneMap_OpenMapToPublicEvent](events/Z.md#ev-zonemap-openmaptopublicevent) | *(not in the client docs)* | addon (Lua generic event) |  |

### What the UI waits for

- PublicEventStart(peEvent): every public event UI starts here (tracker, scoreboard subscription, DungeonMedals, Warplots).
- PublicEventUpdate / PublicEventObjectiveUpdate: tracker redraws.
- PublicEventStatsUpdate: dungeon medal points.
- PublicEventLiveStatsUpdate: live scoreboard data. data.xml says it fires about once per second, and only after RequestScoreboard(true).
- PublicEventEnd(peEvent, eReason, tStats): end screens. tStats holds the final stats. Without it the end scoreboard and summary have no data.
- PublicEventLeave(peEvent, eReason): removes the event.
- PublicEventInitiateVote / PublicEventVoteTallied(nChoice) / PublicEventVoteEnded(nWinner): drive the vote window.
- AddSpellShortcut(tSpellData, eReason, nObjectiveId): refreshes an objective's spell button.

### Player actions

- PublicEvent.CastVote(nChoice): traced ClientPublicEventVote.
- PublicEvent:RequestScoreboard(bRegister): live-stats subscription (traced: ClientPublicEventRequestScoreboard).
- PublicEventObjective:ShowHintArrow() / GameLib.SetInteractHintArrowObject(obj): client-only navigation.
- PublicEvent:PrepareInfractionReport(idx): builds a report for a scoreboard participant.

<a id="loot"></a>
## Loot: need-vs-greed rolls, master loot, bind-on-pickup confirm, loot notifications

*Addons:* [NeedVsGreed](addons/NeedVsGreed.md), [MasterLoot](addons/MasterLoot.md), [LootConfirm](addons/LootConfirm.md), [LootNotificationWindow](addons/LootNotificationWindow.md), [RaidFrameMasterLoot](addons/RaidFrameMasterLoot.md)

### UI flow

1. Group loot rules are set by the leader: GroupLib.SetLootRules(eNormalRule, eThresholdRule, eThresholdQuality, eHarvestRule) from RaidFrameMasterLoot or GroupDisplayOptions (traced: ClientGroupLootRulesChange). Traced: 0x42f ServerGroupLootRulesChange -> Group_LootRulesChanged, and GroupDisplay posts the change to chat.
2. Need-before-greed drop: 0x8a2 ServerLootRoll traces only to LootRollSelected / LootRollPassed (depth 2). LootRollUpdate (inferred) starts NeedVsGreed's 1-second poll of GameLib.GetLootRolls(), and the entry with the lowest nTimeLeft is shown.
3. Player clicks Need or Greed, which calls GameLib.RollOnLoot(nLootId, bNeed), or Pass, which calls GameLib.PassOnLoot(nLootId). Both are traced to ClientLootRollAction. The popup closes locally.
4. Other members' choices arrive as LootRollSelected / LootRollPassed (chat lines; traced from 0x8a2 ServerLootRoll, depth 2). After everyone has chosen, LootRoll per roller (with nRoll), then LootRollWon or LootRollAllPassed. Those sources are not traced; presumably 0x8a3 ServerLootWinner and 0x8a6 ServerLootNotification (inferred).
5. Master loot: MasterLootUpdate (source not traced) leads to GameLib.GetMasterLoot(). Entries with bIsMaster go to the assigner window, the rest to the looter window.
6. The master looter selects an item and an in-range looter and clicks Assign, which calls GameLib.AssignMasterLoot(nLootId, unitLooter) (traced: ClientLootAssignMaster). LootAssigned(tLootInfo) posts '<item> assigned to <player>' and a new MasterLootUpdate refreshes the list.
7. Bind-on-pickup in a group: traced 0x11c ServerLootBindOnPickup -> LootBindcheck(tLootDetail). LootConfirm lists the item if GameLib.CanVacuum() is true.
8. Player selects a BoP item and clicks Loot. This is an action-confirm button, GameLib.CodeEnumConfirmButtonType.LootItem with the nLootId (inferred: ClientLootItem).
9. Traced: 0x8a5 ServerLootGrant -> LootTakenBy(tLootDetail) and UnitDestroyed. LootConfirm greys the row with the taker's name, or removes it if the taker is the local player.
10. Item received: traced 0x111 ServerItemAdd -> ChannelUpdate_Loot(GameLib.ChannelUpdateLootType.Item, {itemNew, nCount, unitLooter}). LootStack shows the player's own pickups and LootNotifications shows other looters' pickups (only when unitLooter is set).
11. Currency received: ChannelUpdate_Loot(ChannelUpdateLootType.Currency, {monNew}). Only credits are summed into the LootStack cash floater.

### Implementation notes

- GetLootRolls entries need nLootId, itemDrop, nTimeLeft (ms), and optionally tModData and tSigilData for tooltips. Remove the entry from the client's list after a roll or pass, or NeedVsGreed reopens the popup on the next poll.
- Roll timeouts are not enforced client-side. The popup shows 0:00 and stays open until the entry disappears. The server should auto-pass on expiry, which data.xml describes for LootRollPassed.
- Need eligibility is decided by GameLib.IsNeedRollAllowed. The server must validate need rolls itself.
- Master-loot entries need nLootId, itemDrop, bIsMaster (true only for the master looter's copy), tLooters (units, which must be in range to be selectable) and tLootersOutOfRange (names shown disabled).
- The master-loot UI does not remove an item locally after assignment. The server must send a new master-loot list (MasterLootUpdate) without it.
- LootConfirm keys rows by nLootId. LootTakenBy must carry the same nLootId with unitLooter set. The window only opens while CanVacuum() is true.
- Rule enums: GroupLib.LootRule (Master, RoundRobin, FreeForAll, NeedBeforeGreed), GroupLib.HarvestLootRule (RoundRobin, FirstTagger), and Item.CodeEnumItemQuality for the threshold (the UI offers Average through Artifact).
- ChannelUpdate_Loot item events with nCount 0 are ignored by LootStack, and events without unitLooter are ignored by LootNotifications.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerChannelUpdateLoot` (0x0DD) | [ChannelUpdate_Loot](events/C.md#ev-channelupdate-loot) (2) |
| `ServerLootBindOnPickup` (0x11C) | [LootBindcheck](events/L.md#ev-lootbindcheck) (2) |
| `ServerGroupLootRulesChange` (0x42F) | [Group_LootRulesChanged](events/G.md#ev-group-lootruleschanged) (1) |
| `ServerLootNotify` (0x7F2) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerLootCanLoot` (0x89F) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerLootRemove` (0x8A1) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerLootRoll` (0x8A2) | [LootRollPassed](events/L.md#ev-lootrollpassed) (2), [LootRollSelected](events/L.md#ev-lootrollselected) (2) |
| `ServerLootWinner` (0x8A3) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerLootGrant` (0x8A5) | [UnitDestroyed](events/U.md#ev-unitdestroyed) (1), [LootTakenBy](events/L.md#ev-loottakenby) (2) |
| `ServerLootNotification` (0x8A6) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientLootAssignMaster` (0x0B5) | `GameLib.AssignMasterLoot` (0) |
| `ClientLootItem` (0x14F) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientLootRollAction` (0x15D) | `GameLib.RollOnLoot` (0), `GameLib.PassOnLoot` (0) |
| `ClientItemUseLootBag` (0x15E) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientLootVacuum` (0x1AD) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientGroupLootRulesChange` (0x42E) | `GroupLib.SetLootRules` (0) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [ChannelUpdate_Loot](events/C.md#ev-channelupdate-loot) |  | traced (indirect) | ServerChannelUpdateLoot, ServerItemAdd, ServerItemStackCountUpdate … |
| [CombatLogLoot](events/C.md#ev-combatlogloot) | Fires whenever a player loots money or an item. This will fire for each visible "item" looted in the world and each item distributed to the… | inferred from naming | (inferred) ServerCombatLog |
| [GenericEvent_LootChannelMessage](events/G.md#ev-genericevent-lootchannelmessage) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_Raid_ToggleMasterLoot](events/G.md#ev-genericevent-raid-togglemasterloot) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_Raid_UncheckMasterLoot](events/G.md#ev-genericevent-raid-uncheckmasterloot) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Group_LootRulesChanged](events/G.md#ev-group-lootruleschanged) |  | traced (direct) | ServerGroupLootRulesChange |
| [LootAssigned](events/L.md#ev-lootassigned) | Fires whenever a master looter assigns loot to a party or raid member. This event is seen by everyone in the party or raid. | client-internal |  |
| [LootBindcheck](events/L.md#ev-lootbindcheck) | Fires whenever the player attempts to loot an item that is Bind on Pickup while in a group. | traced (indirect) | ServerLootBindOnPickup |
| [LootItemRequested](events/L.md#ev-lootitemrequested) |  | unknown |  |
| [LootRoll](events/L.md#ev-lootroll) | Fires whenever a playerrolls on an item in the Need vs. Greed looting system. This only fires after every member has selected need, greed,… | inferred from naming | (inferred) ServerLootRoll |
| [LootRollAllPassed](events/L.md#ev-lootrollallpassed) | Fires when everyone in the group passes on an item under the Need vs. Greed system. | inferred from naming | (inferred) ServerLootRoll |
| [LootRollPassed](events/L.md#ev-lootrollpassed) | Fires whenever a player passes on an item or does not select an option within the time limit under the Need vs. Greed system. | traced (indirect) | ServerLootRoll |
| [LootRollSelected](events/L.md#ev-lootrollselected) | Fires whenever a player selects Need or Greed under the Need vs. Greed loot system. | traced (indirect) | ServerLootRoll |
| [LootRollUpdate](events/L.md#ev-lootrollupdate) | Fires whenever a new item is added or removed from the list of items that the player can roll for. | inferred from naming | (inferred) ServerLootRoll |
| [LootRollWon](events/L.md#ev-lootrollwon) | Fires whenever a player wins a piece of loot under the Need vs. Greed system. | inferred from naming | (inferred) ServerLootRoll |
| [LootStackItemSentToTradeskillBag](events/L.md#ev-lootstackitemsenttotradeskillbag) | *(not in the client docs)* | addon (Lua generic event) |  |
| [LootTakenBy](events/L.md#ev-loottakenby) |  | traced (indirect) | ServerLootGrant |
| [LootedItem](events/L.md#ev-looteditem) | This event is fired when the player loots an item that was dropped by an NPC | unknown |  |
| [LootedMoney](events/L.md#ev-lootedmoney) | This event is fired when the player loots currency that was dropped by an NPC | unknown |  |
| [MasterLootUpdate](events/M.md#ev-masterlootupdate) | Fires whenever the items available to be assigned by the master looter change. This is fired for everyone in the party or raid. | unknown |  |
| [PendingLootInteract](events/P.md#ev-pendinglootinteract) |  | client-internal |  |
| [PlayerPath_EpisodeRewardsLootedLog](events/P.md#ev-playerpath-episoderewardslootedlog) | *(not in the client docs)* | addon (Lua generic event) |  |

### What the UI waits for

- LootRollUpdate: starts the poll. Further changes are read from GetLootRolls each second.
- LootRollSelected / LootRollPassed / LootRoll / LootRollWon / LootRollAllPassed: chat feedback. The Lua takes one table argument (itemLoot, strPlayer, bNeed, nRoll). data.xml documents positional parameters instead.
- MasterLootUpdate: the only refresh trigger for both master-loot windows, fired to everyone in the party or raid per data.xml.
- LootAssigned(tLootInfo): assignment chat line.
- LootBindcheck(tLootDetail) / LootTakenBy(tLootDetail): BoP confirm list.
- ChannelUpdate_Loot(eType, tArgs): loot floaters.
- Group_LootRulesChanged: rules display and chat notice.
- Group_Left: closes the master-loot window.

### Player actions

- GameLib.RollOnLoot(nLootId, bNeed): traced ClientLootRollAction.
- GameLib.PassOnLoot(nLootId): traced ClientLootRollAction.
- GameLib.AssignMasterLoot(nLootId, unitLooter): traced ClientLootAssignMaster.
- Action button GameLib.CodeEnumConfirmButtonType.LootItem (nLootId): loot a BoP item (inferred: ClientLootItem).
- GroupLib.SetLootRules(eNormal, eThreshold, eQuality, eHarvest): always sends all four fields (traced: ClientGroupLootRulesChange).
- GameLib.IsNeedRollAllowed(nLootId) / GameLib.CanVacuum(): client-side gates for the Need button and the BoP window.

<a id="friends"></a>
## Friends, Rivals, Ignore, Account Friends and /who

*API:* [FriendshipLib](libraries/FriendshipLib.md)
*Addons:* [FriendsList](addons/FriendsList.md), [SocialPanel](addons/SocialPanel.md)

### UI flow

1. Login -> server sends friend list (ServerFriendshipList), invites and account lists -> client marks FriendshipLib loaded and fires FriendshipLoaded (traced from ServerFriendshipList; only fires on login, not UI reload)
2. Player opens Social panel -> GenericEvent_InitializeFriends -> if FriendshipLib.IsLoaded() is false the list is blocked with tabs disabled until FriendshipLoaded; else LoadAssociations() reads GetList/GetAccountList/GetInviteList/GetAccountInviteList/GetSuggestedList
3. Friends tab shown -> 10 s timer -> FriendshipLib.GetLocations({online ids}) (ClientFriendshipGetLocations, inferred) -> ServerFriendshipLocationUpdate -> FriendshipLocation(arLocationInfo) (inferred) -> rows redrawn
4. Add character friend/rival/ignore: FriendshipLib.AddByName(eType, name, realm, note) -> ClientFriendshipAddByName (traced) -> server sends ServerFriendshipAdd (FriendshipAdd, traced) or a type update -> FriendshipUpdate(nId) (traced for ServerFriendshipLevelUpdate) -> UI moves entry into Friend/Rival/Ignore lists by bFriend/bRival/bIgnore and posts 'added to ...'; errors -> ServerFriendshipResult -> FriendshipResult(strName, eResult) (traced)
5. Target of a friend request receives an invite -> FriendshipInvitesRecieved(arInviteInfo) (inferred from ServerFriendshipInviteList) and/or FriendshipRequest(tRequest) popup -> RespondToInvite(id, FriendshipResponse_Accept | _Mutual | _Decline | _Ignore) -> ClientFriendshipInviteResponse (traced) -> ServerFriendshipInviteRemove -> FriendshipInviteRemoved (traced)
6. Viewing an invite / friend update -> FriendshipLib.InviteMarkSeen(id) (ClientFriendshipInviteMarkSeen, inferred) / AccountInviteMarkSeen(id) -> ClientFriendshipAccountInviteMarkSeen (traced)
7. Remove: FriendshipLib.Remove(nId, eType) -> ClientFriendshipRemoveByIdentity (traced) -> ServerFriendshipRemove -> FriendshipRemove + FriendshipPostRemove (traced)
8. Note: SetNote(nId, text) -> ClientFriendshipSetNoteByIdentity (traced); account friend private note SetFriendPrivateData(nId, text) -> ClientFriendshipAccountSetPrivateData (traced) -> ServerFriendshipAccountPrivateNote -> FriendshipAccountDataUpdate (traced)
9. Account friend by name/email: AddByName(CharacterFriendshipType_Account, name, realm, note) or AccountAddByEmail(email, note) -> ClientFriendshipAccountAddByEmail (traced) -> invitee gets FriendshipAccountInvitesRecieved (inferred from ServerFriendshipAccountInviteList) -> AccountInviteRespond(id, bAccept) (ClientFriendshipAccountInviteResponse, traced) -> ServerFriendshipAccountInviteRemove -> FriendshipAccountInviteRemoved (traced); both sides get FriendshipAccountFriendsRecieved (inferred from ServerFriendshipAccountList)
10. Upgrade character friend to account friend (context menu): AccountAddByUpgrade(nId) -> ClientFriendshipAccountUpgradeFromFriend (traced)
11. Account remove: AccountRemove(nId) (ClientFriendshipAccountRemove, traced) -> ServerFriendshipAccountRemoved -> FriendshipAccountFriendRemoved (traced)
12. Own presence: SetPersonalPresenceState(eState) -> ClientFriendshipSetAutoResponseMessage + ClientFriendshipAccountPersonalPresenceChange (traced) -> friends get ServerFriendshipAccountPresenceUpdate -> FriendshipAccountDataUpdate / FriendshipAccountPersonalStatusUpdate (traced)
13. Own public note / display name: SetPublicNote(text) -> ClientFriendshipAccountSetPublicNote (traced); SetPublicDisplayName(name) -> ClientFriendshipAccountSetPublicDisplayName (traced)
14. Block toggles: SetLock(b) -> ClientFriendshipBlock (traced); SetPersonalIgnoreStrangersState(b) -> ClientFriendshipIgnoreStrangersState (traced) -> ServerFriendshipIgnoreStrangersState -> FriendshipAccountPersonalStatusUpdate (traced)
15. Friend comes online/levels: ServerFriendshipLevelUpdate -> FriendshipUpdate (traced); FriendshipUpdateOnline(nId) toggles online state (source not traced); account friends: ServerFriendshipAccountLastOnlineUpdate / AccountUpdate -> FriendshipAccountDataUpdate, AccountCharacterLevelUpdate -> FriendshipAccountCharacterLevelUpdate (traced)
16. /who: player types /who -> client sends request (ClientWhoRequest, inferred) -> ServerWhoResponse -> WhoResponse(arResponse, eWhoResult, strResponse) (inferred) -> Who window opens with results when eWhoResult is CodeEnumWhoResult.OK or Partial

### Implementation notes

- Result enum is FriendshipLib.FriendshipResult_* (RequestSent, RequestDenied, RequestTimedOut, RequestNotFound, PlayerNotFound, PlayerOffline, PlayerAlreadyFriend/Rival/Ignored/Neighbor, PlayerNotFriend/Rival/Ignored/Neighbor, PlayerOnIgnored, PlayerNotOfThisRealm, PlayerConsideringOtherFriend, MaxFriends, MaxRivals, MaxIgnored, InvalidType, InvalidNote, InvalidPublicNote, InvalidPublicDisplayName, InvalidEmail, InvalidAutoResponse, ContainsProfanity, CannotInviteSelf, FriendsBlocked, BlockedForStrangers, FriendshipNotFound, NameUnavailable, RealmNotFound, MissingEntitlement, PrivilegeRestricted, ThrottledRequest, Busy, UnableToProcess); unknown codes print Friends_UnknownResult
- Relationship types: FriendshipLib.CharacterFriendshipType_Friend, _Rival, _Ignore, _Account; one character entry can be both bFriend and bRival; bIgnore excludes the others in the UI
- Invite responses: FriendshipLib.FriendshipResponse_Accept, _Mutual (accept and add back), _Decline, _Ignore
- Presence states: FriendshipLib.AccountPresenceState_Available, _Away, _Busy, _Invisible; GetPersonalStatus().nPresenceState is read back
- fLastOnline == 0 means online (list colouring, location polling); otherwise it is days as a float rendered by HelperConvertToTime
- The Contacts list is unusable until FriendshipLib reports loaded - the initial friendship list must be sent at login even if empty (inferred)
- FriendshipUpdate is the generic 'entry changed' event: after any add/remove-from-type the server should push an updated entry so GetById reflects new bFriend/bRival/bIgnore flags; the UI also calls InviteMarkSeen for that id
- Location polling: GetLocations is sent ~10 s after the Friends tab opens (one-shot timer started on open) with only online ids; a 120 s repeating timer refreshes last-online text locally
- ContextMenuPlayer and Who rely on client relationship caches (SearchRelationshipStatusByCharacterName, FriendshipUpdate/Remove) - keep friend/neighbor lists pushed and current
- /who result rows need strName, nLevel, eClassId, ePlayerPathType, strZone, strSubZone; eWhoResult is GameLib.CodeEnumWhoResult (only OK/Partial update results); the Who window auto-invokes on each response

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerFriendshipAccountUpdate` (0x399) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1) |
| `ServerFriendshipAccountRemovedCharacter` (0x39A) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1) |
| `ServerFriendshipAccountDisplayNameUpdate` (0x39C) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1), [FriendshipAccountPersonalStatusUpdate](events/F.md#ev-friendshipaccountpersonalstatusupdate) (1) |
| `ServerFriendshipAccountInviteList` (0x39F) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerFriendshipAccountInviteRemove` (0x3A0) | [FriendshipAccountInviteRemoved](events/F.md#ev-friendshipaccountinviteremoved) (1) |
| `ServerFriendshipAccountList` (0x3A3) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerFriendshipAccountCharacterZoneChanged` (0x3A4) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (2) |
| `ServerFriendshipIgnoreStrangersState` (0x3A5) | [FriendshipAccountPersonalStatusUpdate](events/F.md#ev-friendshipaccountpersonalstatusupdate) (0) |
| `ServerFriendshipAccountPersonalStatus` (0x3A6) | [FriendshipAccountPersonalStatusUpdate](events/F.md#ev-friendshipaccountpersonalstatusupdate) (1) |
| `ServerFriendshipAccountPresenceUpdate` (0x3AA) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1), [FriendshipAccountPersonalStatusUpdate](events/F.md#ev-friendshipaccountpersonalstatusupdate) (1), [FriendshipResult](events/F.md#ev-friendshipresult) (3) |
| `ServerFriendshipAccountPublicNote` (0x3AD) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1), [FriendshipAccountPersonalStatusUpdate](events/F.md#ev-friendshipaccountpersonalstatusupdate) (1) |
| `ServerFriendshipAccountPrivateNote` (0x3AE) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1) |
| `ServerFriendshipAccountRemoved` (0x3B0) | [FriendshipAccountFriendRemoved](events/F.md#ev-friendshipaccountfriendremoved) (1), [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (3) |
| `ServerFriendshipAccountLastOnlineUpdate` (0x3B1) | [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) (1) |
| `ServerFriendshipAccountCharacterLevelUpdate` (0x3B2) | [FriendshipAccountCharacterLevelUpdate](events/F.md#ev-friendshipaccountcharacterlevelupdate) (1) |
| `ServerFriendshipAdd` (0x3B5) | [FriendshipAdd](events/F.md#ev-friendshipadd) (1), [FriendshipSuggestedRemove](events/F.md#ev-friendshipsuggestedremove) (2) |
| `ServerFriendshipInviteList` (0x3BA) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerFriendshipInviteRemove` (0x3BB) | [FriendshipInviteRemoved](events/F.md#ev-friendshipinviteremoved) (1) |
| `ServerFriendshipList` (0x3BE) | [FriendshipLoaded](events/F.md#ev-friendshiploaded) (1) |
| `ServerFriendshipLocationUpdate` (0x3C0) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerFriendshipRemove` (0x3C3) | [FriendshipPostRemove](events/F.md#ev-friendshippostremove) (1), [FriendshipRemove](events/F.md#ev-friendshipremove) (1) |
| `ServerFriendshipResult` (0x3C4) | [FriendshipResult](events/F.md#ev-friendshipresult) (0) |
| `ServerFriendshipLevelUpdate` (0x3C6) | [FriendshipUpdate](events/F.md#ev-friendshipupdate) (1) |
| `ServerFriendshipSetNote` (0x3C9) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerFriendshipLastOnlineUpdate` (0x3CA) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerFriendshipTypeUpdate` (0x3CB) | [FriendshipUpdate](events/F.md#ev-friendshipupdate) (1), [FriendshipSuggestedRemove](events/F.md#ev-friendshipsuggestedremove) (2) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientFriendshipBlock` (0x0B8) | `FriendshipLib.SetLock` (0) |
| `ClientFriendshipAccountAddByEmail` (0x397) | `FriendshipLib.AccountAddByEmail` (1) |
| `ClientFriendshipAccountUpgradeFromFriend` (0x398) | `FriendshipLib.AccountAddByUpgrade` (1) |
| `ClientFriendshipAccountSetPublicDisplayName` (0x39B) | `FriendshipLib.SetPublicDisplayName` (1) |
| `ClientFriendshipAccountSetPrivateData` (0x39D) | `FriendshipLib.SetFriendPrivateData` (1) |
| `ClientFriendshipIgnoreStrangersState` (0x39E) | `FriendshipLib.SetPersonalIgnoreStrangersState` (0) |
| `ClientFriendshipAccountInviteResponse` (0x3A1) | `FriendshipLib.AccountInviteRespond` (1) |
| `ClientFriendshipAccountInviteMarkSeen` (0x3A2) | `FriendshipLib.AccountInviteMarkSeen` (1) |
| `ClientFriendshipAccountPersonalPresenceChange` (0x3A7) | `FriendshipLib.SetPersonalPresenceState` (2) |
| `ClientFriendshipAccountSetPublicNote` (0x3AC) | `FriendshipLib.SetPublicNote` (1) |
| `ClientFriendshipAccountRemove` (0x3AF) | `FriendshipLib.AccountRemove` (1) |
| `ClientFriendshipAccountAddByIdentity` (0x3B3) | `FriendshipLib.AddByUnit` (1), `FriendshipLib.AddByGroupIndex` (1), `FriendshipLib.AddBySuggested` (1), `FriendshipLib.SetType` (1) |
| `ClientFriendshipAddByName` (0x3B4) | `FriendshipLib.AddByName` (1) |
| `ClientFriendshipSetAutoResponseMessage` (0x3B7) | `FriendshipLib.SetAutoResponseMessages` (1), `FriendshipLib.SetAwayFromKeyboardMessage` (1), `FriendshipLib.SetDoNotDisturbMessage` (1), `FriendshipLib.SetPersonalPresenceState` (1) |
| `ClientFriendshipInviteResponse` (0x3BC) | `FriendshipLib.RespondToInvite` (1) |
| `ClientFriendshipInviteMarkSeen` (0x3BD) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientFriendshipGetLocations` (0x3BF) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientFriendshipRemoveByIdentity` (0x3C1) | `FriendshipLib.Remove` (0) |
| `ClientFriendshipRemoveByName` (0x3C2) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientFriendshipSetNoteByIdentity` (0x3C7) | `FriendshipLib.SetNote` (1) |
| `ClientFriendshipSetNoteByName` (0x3C8) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [EventGeneric_ConfirmRemoveAccountFriend](events/E.md#ev-eventgeneric-confirmremoveaccountfriend) | *(not in the client docs)* | addon (Lua generic event) |  |
| [EventGeneric_FriendInviteSeen](events/E.md#ev-eventgeneric-friendinviteseen) | *(not in the client docs)* | addon (Lua generic event) |  |
| [FriendshipAccountCharacterLevelUpdate](events/F.md#ev-friendshipaccountcharacterlevelupdate) | Fires whenever an account friend's character gains a level. | traced (direct) | ServerFriendshipAccountCharacterLevelUpdate |
| [FriendshipAccountDataUpdate](events/F.md#ev-friendshipaccountdataupdate) | Fires whenever an account friend's nickname, presence, public note, or online/offline status changes. | traced (direct) | ServerFriendshipAccountUpdate, ServerFriendshipAccountRemovedCharacter, ServerFriendshipAccountDisplayNameUpdate … |
| [FriendshipAccountFriendRemoved](events/F.md#ev-friendshipaccountfriendremoved) | Fires whenever one person on either side of an account friendship removes the other as an account friend. | traced (direct) | ServerFriendshipAccountRemoved |
| [FriendshipAccountFriendsRecieved](events/F.md#ev-friendshipaccountfriendsrecieved) | Fires whenever a player accepts an account friend invite that was sent to them, when another player accepts an account friend invite that t… | client-internal |  |
| [FriendshipAccountInviteRemoved](events/F.md#ev-friendshipaccountinviteremoved) | Fires whenever the player declines an account friend invite from another player. | traced (direct) | ServerFriendshipAccountInviteRemove |
| [FriendshipAccountInvitesRecieved](events/F.md#ev-friendshipaccountinvitesrecieved) | Fired whenever the player receives an account friend invite from another player or when the player logs in. | client-internal |  |
| [FriendshipAccountPersonalStatusUpdate](events/F.md#ev-friendshipaccountpersonalstatusupdate) | Fires if an account friend logs on or off, updates their presence, or updates their public note. | traced (direct) | ServerFriendshipIgnoreStrangersState, ServerFriendshipAccountDisplayNameUpdate, ServerFriendshipAccountPersonalStatus … |
| [FriendshipAdd](events/F.md#ev-friendshipadd) | Fires whenever a new friend is added to the friends list. | traced (direct) | ServerFriendshipAdd |
| [FriendshipInviteRemoved](events/F.md#ev-friendshipinviteremoved) | Fires whenever a player declines a friend invite from another player. | traced (direct) | ServerFriendshipInviteRemove |
| [FriendshipInvitesRecieved](events/F.md#ev-friendshipinvitesrecieved) | Fires whenever the player receives a new friend invite. | client-internal |  |
| [FriendshipLoaded](events/F.md#ev-friendshiploaded) | Fires when the FriendshipLib has loaded. This only occurrs when a character is logged in, not when reloading the UI. | traced (direct) | ServerFriendshipList |
| [FriendshipLocation](events/F.md#ev-friendshiplocation) | Fired in response to FriendshipLib.GetLocations(). Returns all the necessary data to see the name of the zone that the player is in. | inferred from naming | (inferred) ServerFriendshipLocationUpdate |
| [FriendshipPostRemove](events/F.md#ev-friendshippostremove) |  | traced (direct) | ServerFriendshipRemove |
| [FriendshipRemove](events/F.md#ev-friendshipremove) | Fired whenever a friend is removed from the player's friends list. | traced (direct) | ServerFriendshipRemove |
| [FriendshipRequest](events/F.md#ev-friendshiprequest) |  | unknown |  |
| [FriendshipRequestWithdrawn](events/F.md#ev-friendshiprequestwithdrawn) | *(not in the client docs)* | unknown |  |
| [FriendshipResult](events/F.md#ev-friendshipresult) | Fires whenever an error is encountered when working with FriendsLib functionality. | traced (direct) | ServerFriendshipResult, ServerFriendshipAccountPresenceUpdate |
| [FriendshipSuggestedAdd](events/F.md#ev-friendshipsuggestedadd) | Fired whenever a suggested player is added to the friends list. | client-internal |  |
| [FriendshipSuggestedRemove](events/F.md#ev-friendshipsuggestedremove) | Fires whenever a player is removed from the Suggested Friends list. This includes when players on the Suggested list are removed due to goi… | traced (indirect) | ServerP2PTradeResult, ServerFriendshipAdd, ServerFriendshipTypeUpdate … |
| [FriendshipSuggestedUpdate](events/F.md#ev-friendshipsuggestedupdate) | Fires whenever a suggested friend's information updates. This is usually due to level changes. | client-internal |  |
| [FriendshipUpdate](events/F.md#ev-friendshipupdate) | Fired whenever a friend's character gets updated, such as when their level changes. | traced (direct) | ServerFriendshipLevelUpdate, ServerFriendshipTypeUpdate |
| [FriendshipUpdateOnline](events/F.md#ev-friendshipupdateonline) | Fired whenever the player comes online or goes offline. | client-internal |  |
| [GenericEvent_DestroyFriends](events/G.md#ev-genericevent-destroyfriends) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_InitializeFriends](events/G.md#ev-genericevent-initializefriends) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_NewContextMenuFriend](events/G.md#ev-genericevent-newcontextmenufriend) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_OpenFriendsPanel](events/G.md#ev-genericevent-openfriendspanel) | *(not in the client docs)* | unknown |  |
| [GenericEvent_ReportPlayerFriendInvite](events/G.md#ev-genericevent-reportplayerfriendinvite) | *(not in the client docs)* | addon (Lua generic event) |  |
| [InvokeFriendsList](events/I.md#ev-invokefriendslist) |  | client-internal |  |

### What the UI waits for

- FriendshipLoaded: unblocks the Contacts list (login only)
- FriendshipAdd(idFriend) / FriendshipUpdate(idFriend) / FriendshipRemove(idFriend) / FriendshipUpdateOnline(idFriend): character relationship changes; FriendshipUpdate drives list membership
- FriendshipResult(strName, eResult): message for any friendship op (traced)
- FriendshipInvitesRecieved(arInviteInfo) / FriendshipInviteRemoved(idFriend) / FriendshipRequest(tRequest) / FriendshipRequestWithdrawn(tRequest, eResult): character invites
- FriendshipAccountFriendsRecieved / FriendshipAccountFriendRemoved / FriendshipAccountInvitesRecieved / FriendshipAccountInviteRemoved / FriendshipAccountDataUpdate / FriendshipAccountCharacterLevelUpdate / FriendshipAccountPersonalStatusUpdate: account friend state
- FriendshipSuggestedAdd/Update/Remove: suggested players list
- FriendshipLocation(arLocationInfo): reply to GetLocations
- WhoResponse(arResponse, eWhoResult, strResponse): /who results

### Player actions

- FriendshipLib.AddByName(eType, name, realm, note): ClientFriendshipAddByName (traced)
- FriendshipLib.AddByUnit / AddByGroupIndex / AddBySuggested: ClientFriendshipAccountAddByIdentity (traced; not used by these addons)
- FriendshipLib.Remove(nId, eType): ClientFriendshipRemoveByIdentity (traced)
- FriendshipLib.RespondToInvite(id, eResponse): ClientFriendshipInviteResponse (traced)
- FriendshipLib.InviteMarkSeen(id): ClientFriendshipInviteMarkSeen (inferred)
- FriendshipLib.SetNote(nId, text): ClientFriendshipSetNoteByIdentity (traced)
- FriendshipLib.SetLock(b): ClientFriendshipBlock (traced)
- FriendshipLib.SetPersonalPresenceState(e): ClientFriendshipSetAutoResponseMessage + ClientFriendshipAccountPersonalPresenceChange (traced); returns effective state
- FriendshipLib.SetPersonalIgnoreStrangersState(b): ClientFriendshipIgnoreStrangersState (traced); returns effective value
- FriendshipLib.AccountAddByEmail(email, note): ClientFriendshipAccountAddByEmail (traced)
- FriendshipLib.AccountAddByUpgrade(nId): ClientFriendshipAccountUpgradeFromFriend (traced)
- FriendshipLib.AccountInviteMarkSeen(id): ClientFriendshipAccountInviteMarkSeen (traced)
- FriendshipLib.AccountInviteRespond(id, bAccept): ClientFriendshipAccountInviteResponse (traced)
- FriendshipLib.AccountRemove(nId): ClientFriendshipAccountRemove (traced)
- FriendshipLib.SetPublicNote(text): ClientFriendshipAccountSetPublicNote (traced)
- FriendshipLib.SetPublicDisplayName(name): ClientFriendshipAccountSetPublicDisplayName (traced)
- FriendshipLib.SetFriendPrivateData(nId, text): ClientFriendshipAccountSetPrivateData (traced)
- FriendshipLib.GetLocations(arIds): ClientFriendshipGetLocations (inferred)
- GameLib.SearchRelationshipStatusByCharacterName(name): client-cache lookup of tFriend/tAccountFriend/tNeighbor used by ContextMenuPlayer

<a id="groups"></a>
## Groups: invites, join requests, ready check, roles, leadership, loot/instance settings

*API:* [GroupLib](libraries/GroupLib.md)
*Addons:* [GroupFrame](addons/GroupFrame.md), [RaidFrameBase](addons/RaidFrameBase.md), [RaidFrameReady](addons/RaidFrameReady.md), [RaidFrameLeaderOptions](addons/RaidFrameLeaderOptions.md)

### UI flow

1. Invite: the context menu or the arena team UI calls GroupLib.Invite(name[, realm]) (traced: ClientGroupInvite). Traced: 0x41d ServerGroupInviteResult -> Group_Invite_Result(strName, eResult). The inviter sees a GroupLib.Result toast such as Sent, PlayerNotFound, Grouped, Full or Busy.
2. Invitee: traced 0x41f ServerGroupInviteReceived -> Group_Invited(strInviterName). GroupDisplay reads GroupLib.GetInvite() for the roster and shows the dialog with a cosmetic 30-second countdown.
3. Invitee accepts with GroupLib.AcceptInvite() (traced: ClientGroupInviteResponse) or declines with GroupLib.DeclineInvite() (traced: ClientGroupInviteResponse). The dialog closes locally. Group_AcceptInvite / Group_DeclineInvite also close it.
4. Invite expiry: the server sends Group_Invite_Result with GroupLib.Result.ExpiredInvitee to the invitee, which closes the dialog. ExpiredInviter is sent to the inviter.
5. Joining: traced 0x427 ServerGroupJoin -> Group_Join. GroupDisplay reads GetInstanceDifficulty and GetLootRules and starts the 50 ms portrait timer. Other members get traced 0x405 ServerGroupMemberAdd -> Group_Add(strName).
6. Request to join: GroupLib.Join(name) (traced: ClientGroupRequestJoin). The leader gets traced 0x424 ServerGroupRequestJoinResponse -> Group_JoinRequest(strRequester). A referral arrives as traced 0x44f ServerGroupReferral -> Group_Referral(nMemberIdx, strTarget).
7. The leader accepts or denies with GroupLib.AcceptRequest() / DenyRequest() (traced: ClientGroupRequestJoinResponse). The requester gets traced 0x456 ServerGroupRequestJoinResult -> Group_Request_Result(strName, eResult, bIsJoin).
8. Ready check: /readycheck or the raid frame calls GroupLib.ReadyCheck(msg) (traced: ClientGroupSendReadyCheck). Traced: 0x44c ServerGroupSendReadyCheck -> Group_ReadyCheck(nMemberIdx, strMessage). RaidFrameReady shows the popup and results bar, and GroupDisplay posts to chat.
9. Members answer with GroupLib.SetReady(bool) (traced: ClientGroupSetRole, depth 0). Results are polled from GetGroupMember(i).bHasSetReady and .bReady, with a 14-second popup timeout and a 16-second results cap. Group_ReadyCheckCooldownExpired clears the UI.
10. Roles and permissions: GroupLib.SetRoleTank/Healer/DPS, SetMainTank, SetMainAssist, SetRaidAssistant, SetRoleLocked, SetCanMark, SetKickPermission and SetInvitePermission are all traced to ClientGroupSetRole. Changes come back as Group_MemberFlagsChanged(nMemberIdx, bIsFromPromotion, tChangedFlags) (traced from 0x437 ServerGroupMemberFlagsChanged), and GroupDisplay toasts permission and role changes.
11. Leadership: GroupLib.Promote(idx) (traced: ClientGroupPromote) leads to traced 0x447 ServerGroupPromote -> Group_MemberPromoted(strName, bSelf). Kick: GroupLib.Kick(idx) (traced: ClientGroupKick) leads to Group_Remove(strName, eReason) (traced from 0x450 ServerGroupRemove).
12. Leaving: GroupLib.LeaveGroup() or DisbandGroup() (both traced: ClientGroupLeave; disband is leader-only and not allowed in an instance). The leaver gets Group_Left(eReason) (traced from 0x42d ServerGroupLeave).
13. Group settings: ConvertToRaid, SetJoinRequestMethod and SetReferralMethod are traced to ClientGroupFlagsChanged, followed by traced 0x410 ServerGroupFlagsChanged -> Group_FlagsChanged. SetInstanceDifficulty is traced to 0x412.
14. Failures: traced 0x443 ServerGroupActionResult -> Group_Operation_Result(strName, eResult as GroupLib.ActionResult), shown as an error toast.
15. Wrong instance: if GroupLib.CanGotoGroupInstance() is true, a button calls GroupLib.GotoGroupInstance(). Raid lockouts arrive as RaidInfoResponse(arRaidInfo) and are printed to chat.

### Implementation notes

- ClientGroupSetRole is shared by many settings: ready state, combat roles, main tank and assist, raid assistant, role lock, mark permission, and kick and invite permissions. The server must decode which flag changed.
- The invite countdown is display-only (about 30 seconds). Expire the invite server-side and send Group_Invite_Result with ExpiredInvitee to the invitee (and ExpiredInviter to the inviter), or the dialog stays open.
- The ready check finishes early only when every member's bHasSetReady is true. Otherwise the client gives up after 16 seconds. Member flags must be pushed promptly, and members who never answer should stay bHasSetReady false.
- GroupLib.Result codes the UI understands include Sent, NoPermissions, PlayerNotFound, RealmNotFound, Grouped, Pending, ExpiredInviter, ExpiredInvitee, InvitedYou, IsInvited, NoInvitingSelf, Full, RoleFull, Declined, Accepted, NotAcceptingRequests, Busy, PrivilegeRestricted and PvPFlagRestriction.
- GroupLib.ActionResult codes include LeaveFailed, DisbandFailed, KickFailed, PromoteFailed, FlagsFailed, MemberFlagsFailed, NotInGroup, ChangeSettingsFailed, Mentoring*, InvalidGroup, ReadyCheckFailed, MarkingNotPermitted, InvalidMarkIndex, InvalidMarkTarget and AlreadyInGroupInstance.
- GroupLib.RemoveReason values include Kicked, VoteKicked and Left. Group_Left looks up a message table by eReason with no nil check, so send only known reasons.
- Member index 1 is always the local player. GroupDisplay treats nMemberIndex == 1 as self.
- Leader-only settings are disabled client-side for non-leaders and inside instances (GroupLib.InInstance). Disband also requires not being in an instance.
- 'Reset instances' sends the /resetinstances chat command instead of a dedicated message.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerSpellVisualGroupAdd` (0x264) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerGroupMemberAdd` (0x405) | [Group_Add](events/G.md#ev-group-add) (1) |
| `ServerGroupFlagsChanged` (0x410) | [Group_FlagsChanged](events/G.md#ev-group-flagschanged) (1) |
| `ServerGroupInviteResult` (0x41D) | [Group_Invite_Result](events/G.md#ev-group-invite-result) (1) |
| `ServerGroupInviteReceived` (0x41F) | [Group_Invited](events/G.md#ev-group-invited) (1) |
| `ServerGroupRequestJoinResponse` (0x424) | [Group_JoinRequest](events/G.md#ev-group-joinrequest) (0) |
| `ServerGroupJoin` (0x427) | [Group_Join](events/G.md#ev-group-join) (1), [Group_Left](events/G.md#ev-group-left) (2), [Group_SetMark](events/G.md#ev-group-setmark) (2), [FriendshipSuggestedRemove](events/F.md#ev-friendshipsuggestedremove) (3) |
| `ServerGroupLeave` (0x42D) | [Group_Left](events/G.md#ev-group-left) (1), [FriendshipSuggestedRemove](events/F.md#ev-friendshipsuggestedremove) (2) |
| `ServerGroupLootRulesChange` (0x42F) | [Group_LootRulesChanged](events/G.md#ev-group-lootruleschanged) (1) |
| `ServerGroupMemberFlagsChanged` (0x437) | [Group_MemberFlagsChanged](events/G.md#ev-group-memberflagschanged) (1) |
| `ServerGroupActionResult` (0x443) | [Group_Operation_Result](events/G.md#ev-group-operation-result) (1) |
| `ServerGroupPromote` (0x447) | [Group_MemberPromoted](events/G.md#ev-group-memberpromoted) (1) |
| `ServerGroupSendReadyCheck` (0x44C) | [Group_ReadyCheck](events/G.md#ev-group-readycheck) (1) |
| `ServerGroupReferral` (0x44F) | [Group_Referral](events/G.md#ev-group-referral) (1) |
| `ServerGroupRemove` (0x450) | [Group_Remove](events/G.md#ev-group-remove) (1), [FriendshipSuggestedRemove](events/F.md#ev-friendshipsuggestedremove) (2) |
| `ServerGroupRequestJoinResult` (0x456) | [Group_Request_Result](events/G.md#ev-group-request-result) (1) |
| `ServerGroupMarkUnit` (0x45B) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerGroupMaxSizeChange` (0x462) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerGroupMemberStatUpdate` (0x466) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerGroupUpdatePlayerRealm` (0x467) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerGroupPositionUpdate` (0x469) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerMatchingGroupIsQueued` (0x5F2) | [MatchLookingForReplacements](events/M.md#ev-matchlookingforreplacements) (1) |
| `ServerMatchingGroupMemberRoleSelection` (0x600) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerEntityGroupAssociation` (0x936) | [UnitGroupChanged](events/U.md#ev-unitgroupchanged) (0) |
| `ServerMapUpdateHexGroup` (0x965) | [ZoneMapUpdateHexGroup](events/Z.md#ev-zonemapupdatehexgroup) (1) |
| `ServerPendingAccountItemGroupRemove` (0x97E) | [AccountItemUpdate](events/A.md#ev-accountitemupdate) (1), [AccountPendingItemsUpdate](events/A.md#ev-accountpendingitemsupdate) (1) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientGroupFlagsChanged` (0x406) | `GroupLib.ConvertToRaid` (0), `GroupLib.SetJoinRequestMethod` (1), `GroupLib.SetReferralMethod` (1) |
| `ClientGroupSetRole` (0x408) | `GroupLib.SetReady` (0), `GroupLib.SetKickPermission` (1), `GroupLib.SetInvitePermission` (1), `GroupLib.SetRoleDPS` (1), `GroupLib.SetRoleHealer` (1), `GroupLib.SetRoleTank` (1) |
| `ClientGroupInvite` (0x416) | `GroupLib.Invite` (0) |
| `ClientGroupInviteResponse` (0x41A) | `GroupLib.AcceptInvite` (1), `GroupLib.DeclineInvite` (1) |
| `ClientGroupRequestJoin` (0x422) | `GroupLib.Join` (0) |
| `ClientGroupKick` (0x428) | `GroupLib.Kick` (1) |
| `ClientGroupLeave` (0x42B) | `GroupLib.DisbandGroup` (0), `GroupLib.LeaveGroup` (0) |
| `ClientGroupLootRulesChange` (0x42E) | `GroupLib.SetLootRules` (0) |
| `ClientGroupMarkUnit` (0x432) | `Unit:ClearTargetMarker` (0), `GameLib.ClearAllTargetMarkers` (1), `Unit:SetTargetMarker` (1) |
| `ClientGroupPromote` (0x446) | `GroupLib.Promote` (1) |
| `ClientGroupSendReadyCheck` (0x44A) | `GroupLib.ReadyCheck` (1) |
| `ClientGroupRequestJoinResponse` (0x453) | `GroupLib.AcceptRequest` (0), `GroupLib.DenyRequest` (0) |
| `ClientMatchingQueueLeaveAsGroup` (0x5B6) | `MatchingGame.LeaveQueueAsGroup` (1) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [GenericEvent_AttachWindow_GroupDisplayOptions](events/G.md#ev-genericevent-attachwindow-groupdisplayoptions) | *(not in the client docs)* | unknown |  |
| [GenericEvent_InitializeGroupLeaderOptions](events/G.md#ev-genericevent-initializegroupleaderoptions) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_ReportPlayerGroupInvite](events/G.md#ev-genericevent-reportplayergroupinvite) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_ToggleGroupBag](events/G.md#ev-genericevent-togglegroupbag) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_UpdateGroupLeaderOptions](events/G.md#ev-genericevent-updategroupleaderoptions) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GroupBagItemAdded](events/G.md#ev-groupbagitemadded) | *(not in the client docs)* | unknown |  |
| [GroupBag_Changed](events/G.md#ev-groupbag-changed) |  | unknown |  |
| [GroupBag_ItemDistributed](events/G.md#ev-groupbag-itemdistributed) |  | unknown |  |
| [GroupLeaderPhaseChanged](events/G.md#ev-groupleaderphasechanged) | Fires whenever the group leader moves in another phase. | traced (direct) | Msg_0x42A |
| [Group_AcceptInvite](events/G.md#ev-group-acceptinvite) |  | client-internal |  |
| [Group_Add](events/G.md#ev-group-add) | Fires whenever another player is added to a group that the current player is already part of. | traced (direct) | ServerGroupMemberAdd |
| [Group_Changed](events/G.md#ev-group-changed) |  | unknown |  |
| [Group_DeclineInvite](events/G.md#ev-group-declineinvite) |  | client-internal |  |
| [Group_Disbanded](events/G.md#ev-group-disbanded) | Handles the output of a group leave and if the group empties and disbands. | unknown |  |
| [Group_FlagsChanged](events/G.md#ev-group-flagschanged) |  | traced (direct) | ServerGroupFlagsChanged |
| [Group_Invite_Declined](events/G.md#ev-group-invite-declined) | Outputs the refused invitation to a group invite. | unknown |  |
| [Group_Invite_Result](events/G.md#ev-group-invite-result) |  | traced (direct) | ServerGroupInviteResult |
| [Group_Invited](events/G.md#ev-group-invited) |  | traced (direct) | ServerGroupInviteReceived |
| [Group_Join](events/G.md#ev-group-join) | Fires whenever the current player first joins a group. | traced (direct) | ServerGroupJoin |
| [Group_JoinRequest](events/G.md#ev-group-joinrequest) | Fires whenever a player sends a request to join an existing party. | traced (direct) | ServerGroupRequestJoinResponse |
| [Group_Left](events/G.md#ev-group-left) | Fires whenever the player is no longer in the group. This only fires for the current player. | traced (direct) | ServerGroupLeave, ServerGroupJoin |
| [Group_LootRulesChanged](events/G.md#ev-group-lootruleschanged) |  | traced (direct) | ServerGroupLootRulesChange |
| [Group_MemberFlagsChanged](events/G.md#ev-group-memberflagschanged) |  | traced (direct) | ServerGroupMemberFlagsChanged |
| [Group_MemberOrderChanged](events/G.md#ev-group-memberorderchanged) | Fires whenever the group's order has changed. | client-internal |  |
| [Group_MemberPromoted](events/G.md#ev-group-memberpromoted) | Fires whenever a group member is promoted to group leader | traced (direct) | ServerGroupPromote |
| [Group_Mentor](events/G.md#ev-group-mentor) | Fired whenever the player should be given the option to mentor another character and whenever they stop mentoring someone. | client-internal |  |
| [Group_MentorLeftAOI](events/G.md#ev-group-mentorleftaoi) | Fired whenever a pair of players using mentoring get too far apart, when the players move within range again, and when the timer to move wi… | traced (direct) | Msg_0x43A |
| [Group_MentorRelationship](events/G.md#ev-group-mentorrelationship) | Fires whenever a player begins mentoring another player. This event is passed to every member in the group. | client-internal |  |
| [Group_Operation_Result](events/G.md#ev-group-operation-result) | Fires whenever an error occurs when attempting a group related action. | traced (direct) | ServerGroupActionResult |
| [Group_Other_Joined](events/G.md#ev-group-other-joined) |  | unknown |  |
| [Group_Other_Left](events/G.md#ev-group-other-left) |  | unknown |  |
| [Group_Other_Promoted](events/G.md#ev-group-other-promoted) | Outputs the promotion of a group member. | unknown |  |
| [Group_Player_Joined](events/G.md#ev-group-player-joined) |  | unknown |  |
| [Group_Player_Left](events/G.md#ev-group-player-left) |  | unknown |  |
| [Group_Player_Promoted](events/G.md#ev-group-player-promoted) |  | unknown |  |
| [Group_QuestList](events/G.md#ev-group-questlist) |  | unknown |  |
| [Group_ReadyCheck](events/G.md#ev-group-readycheck) | Fires whenever a ready check is started. | traced (direct) | ServerGroupSendReadyCheck |
| [Group_ReadyCheckCooldownExpired](events/G.md#ev-group-readycheckcooldownexpired) |  | unknown |  |
| [Group_Referral](events/G.md#ev-group-referral) | Fires whenever a group member referrs another player for an invitation to the group. | traced (direct) | ServerGroupReferral |
| [Group_Remove](events/G.md#ev-group-remove) | Fired whenever a player is removed from the group | traced (direct) | ServerGroupRemove |
| [Group_Request_Result](events/G.md#ev-group-request-result) | Fires whenever actions related to joining an existing group processed by the server. | traced (direct) | ServerGroupRequestJoinResult |
| [Group_SetMark](events/G.md#ev-group-setmark) | Fires whenever a group member sets a target marker on a unit. | traced (direct) | Msg_0x431, ServerGroupJoin |
| [Group_UpdatePosition](events/G.md#ev-group-updateposition) | Fires at regular, 1 second intervals with updates to the player's positions in the world. | inferred from naming | (inferred) ServerGroupPositionUpdate |
| [Group_Updated](events/G.md#ev-group-updated) | Fires whenever the the number of players in a group change, the instance difficulty is changed, | unknown |  |
| [LevelUpUnlock_GroupFinder_General](events/L.md#ev-levelupunlock-groupfinder-general) | *(not in the client docs)* | unknown |  |
| [ToggleGroupFinder](events/T.md#ev-togglegroupfinder) | Fires whenever the player presses the key bound to the GroupFinder UI. This event is only received by the player who pressed the keybinding. | client-internal |  |
| [ToggleGroupSharedBag](events/T.md#ev-togglegroupsharedbag) |  | unknown |  |
| [ToggleGroupsWindow](events/T.md#ev-togglegroupswindow) |  | unknown |  |
| [UnitGroupChanged](events/U.md#ev-unitgroupchanged) | Fires whenever a player is added or removed from the group. This is sent to every member of the group. | traced (direct) | ServerEntityGroupAssociation |
| [ZoneMapUpdateHexGroup](events/Z.md#ev-zonemapupdatehexgroup) | Fires when a hex group is added or removed from the zone map. | traced (direct) | ServerMapUpdateHexGroup |

### What the UI waits for

- Group_Invited(strInviter): opens the invite dialog. It needs GroupLib.GetInvite() populated.
- Group_Invite_Result(strName, eResult): toasts. ExpiredInvitee is the only thing that auto-closes the invitee's dialog.
- Group_JoinRequest / Group_Referral / Group_Request_Result: join-request dialog and results.
- Group_Join / Group_Add / Group_Remove / Group_Left / Group_Updated: roster changes. Group_Updated covers member count and instance difficulty changes per data.xml.
- Group_MemberFlagsChanged(nMemberIdx, bIsFromPromotion, tChangedFlags): permission, role and disconnect toasts. tChangedFlags marks which of bCanKick, bCanInvite, bDisconnected, bMainTank, bMainAssist and bRaidAssistant changed.
- Group_MemberPromoted(strName, bSelf): leader change.
- Group_ReadyCheck(nMemberIdx, strMessage) and Group_ReadyCheckCooldownExpired: ready check.
- Group_FlagsChanged / Group_LootRulesChanged: settings.
- Group_Operation_Result(strName, eResult): failure feedback.

### Player actions

- GroupLib.Invite(name, realm, msg): traced ClientGroupInvite.
- GroupLib.AcceptInvite() / DeclineInvite(): traced ClientGroupInviteResponse.
- GroupLib.Join(name): traced ClientGroupRequestJoin. GroupLib.AcceptRequest() / DenyRequest(): traced ClientGroupRequestJoinResponse.
- GroupLib.ReadyCheck(msg): traced ClientGroupSendReadyCheck. GroupLib.SetReady(bool): traced ClientGroupSetRole.
- GroupLib.SetRoleTank/Healer/DPS, SetMainTank, SetMainAssist, SetRaidAssistant, SetRoleLocked, SetCanMark, SetKickPermission, SetInvitePermission: traced ClientGroupSetRole.
- GroupLib.Promote(idx): traced ClientGroupPromote. GroupLib.Kick(idx): traced ClientGroupKick.
- GroupLib.LeaveGroup() / DisbandGroup(): traced ClientGroupLeave.
- GroupLib.ConvertToRaid(), SetJoinRequestMethod, SetReferralMethod: traced ClientGroupFlagsChanged. GroupLib.SetInstanceDifficulty: traced 0x412.
- GroupLib.AcceptMentoring / CancelMentoring / CloseMentoringAOIDialog: traced 0x43e / 0x43b / 0x439.
- GroupLib.SetLootRules: traced ClientGroupLootRulesChange. Unit:ClearTargetMarker: traced ClientGroupMarkUnit.

<a id="trading"></a>
## Player-to-player trading

*API:* [P2PTrading](libraries/P2PTrading.md)
*Addons:* [Trading](addons/Trading.md)

### UI flow

1. Initiator drags an item onto a player or uses the trade option -> P2PTradeWithTarget(unit, strType, itemData) -> EconomyParticipation check -> P2PTrading.InitiateTrade(unit) -> ClientP2PTradingInitiateTrade (traced); returns P2PTrading.P2PTradeError_* synchronously; on P2PTradeError_Ok the trade window opens locked and any dragged item is queued.
2. Server forwards invite -> ServerP2PTradeInvite (0x193) -> P2PTradeInvite(unitInviter) (traced) -> target sees the invite dialog.
3. Target accepts -> P2PTrading.AcceptInvite() -> ClientP2PTradingAcceptInvite (traced) -> target window opens; declines -> P2PTrading.DeclineInvite() -> ClientP2PTradingDeclineInvite (traced).
4. Server notifies -> ServerP2PTradeResult (0x196) -> P2PTradeResult(eResult) (traced): PlayerAcceptedInvite unlocks the initiator, who now sends the queued P2PTrading.AddItem calls; PlayerDeclinedInvite shows the decline notice.
5. Add item: drag bag item (must be IsAlwaysTradeable or IsTradeableTo(partner), max 8) -> P2PTrading.AddItem(invLoc) -> ClientP2PTradingAddItem (traced) -> ServerP2PTradeUpdateItem (0x18e) -> P2PTradeChange (traced) -> both windows redraw from GetTradeItems.
6. Remove item: click own slot -> P2PTrading.RemoveItem(nId) -> ClientP2PTradingRemoveItem (traced) -> ServerP2PTradeItemRemoved (0x195) -> P2PTradeChange (traced).
7. Money: edit cash box (clamped to cash / VIP trade limit) -> P2PTrading.SetMoney(n) -> ClientP2PTradingSetMoney (traced) -> ServerP2PTradeUpdateMoney (0x198) -> P2PTradeChange (traced) -> partner cash shown via GetPartnerTradeMoney.
8. Commit: ActionConfirmButton CommitTrade -> P2PTradeCommit event (data.xml) and commit message (NF ClientP2PTradingCommit, inferred for commit; UnCommit -> ClientP2PTradingCommit is traced) -> ServerP2PTradeResult with InitiatorCommitted / TargetCommitted -> CommitIndicator, button text Commit -> Accept.
9. Both committed -> trade executes -> ServerP2PTradeResult (FinishedSuccess, or errors) -> P2PTradeResult and P2PCancelTrade (both traced from 0x196) -> window resets; item moves arrive as normal inventory updates.
10. Cancel: P2PTrading.CancelTrade() -> ClientP2PTradingCancelTrade (traced); if already committed the UI first sends SetMoney(0) and UnCommit -> partner gets P2PCancelTrade.
11. Zone change -> ServerChangeWorld fires P2PCancelTrade (traced); opening crafting UIs cancels and declines trades from the client.

### Implementation notes

- The initiator's window stays locked (ConfirmBlocker, cash box disabled) until P2PTradeResult PlayerAcceptedInvite arrives; without it the initiator can never add items.
- Items dropped before acceptance are only queued client-side and sent as AddItem after acceptance, so the server should accept AddItem only after both parties are in the session.
- Every visual update comes from P2PTradeChange followed by the P2PTrading getters; the client's trade state must be updated by ServerP2PTradeUpdateItem / ServerP2PTradeItemRemoved / ServerP2PTradeUpdateMoney for both sides.
- Result enum: P2PTrading.P2PTradeResultCode_* (PlayerAcceptedInvite, PlayerDeclinedInvite, InitiatorCommitted, TargetCommitted, InitiatorUnCommitted, TargetUnCommitted, FinishedSuccess, PlayerCanceled, ErrorInitiating, TargetNotAllowedToTrade, TargetBusy, NothingToTrade, MissingPlayer, PlayerLogOut, DbFailed, DbFailedToInit, ErrorAddingItem, ErrorRemovingItem); synchronous errors: P2PTrading.P2PTradeError_* (AlreadyTrading, InCombat, Dead, TargetRangeMax, TargetFaction, NotEnoughMoney, ItemLocked, ...).
- ServerP2PTradeResult fires both P2PTradeResult and P2PCancelTrade per trace; the cancel handler resets the window, so terminal results should use this path.
- A partner change (items/money) after commit should un-commit both sides (InitiatorUnCommitted/TargetUnCommitted exist); the stock UI's own uncommit path immediately cancels the trade.
- Client limits: 8 items per side; money up to 2147483648 copper and current cash; VIP premium system caps money at GetMoneyTradeLimit and requires Trading reward property; guests (no EconomyParticipation) cannot initiate.
- Tradeability is pre-checked with item:IsAlwaysTradeable() / IsTradeableTo(partner); the server must still reject soulbound/locked items (P2PTradeError_ItemLocked, BindUnique, etc.).
- Changing world cancels the trade (ServerChangeWorld -> P2PCancelTrade).

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientP2PTradingAcceptInvite` (0x18C) | `P2PTrading.AcceptInvite` (0) |
| `ClientP2PTradingAddItem` (0x18D) | `P2PTrading.AddItem` (1) |
| `ClientP2PTradingCancelTrade` (0x18F) | `P2PTrading.CancelTrade` (0) |
| `ClientP2PTradingCommit` (0x190) | `P2PTrading.UnCommit` (0) |
| `ClientP2PTradingDeclineInvite` (0x191) | `P2PTrading.DeclineInvite` (0) |
| `ClientP2PTradingInitiateTrade` (0x192) | `P2PTrading.InitiateTrade` (1) |
| `ClientP2PTradingRemoveItem` (0x194) | `P2PTrading.RemoveItem` (1) |
| `ClientP2PTradingSetMoney` (0x197) | `P2PTrading.SetMoney` (1) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [AlwaysHideTradeskills](events/A.md#ev-alwayshidetradeskills) | *(not in the client docs)* | addon (Lua generic event) |  |
| [AlwaysShowTradeskills](events/A.md#ev-alwaysshowtradeskills) | *(not in the client docs)* | addon (Lua generic event) |  |
| [CloseTradeskillTrainerWindow](events/C.md#ev-closetradeskilltrainerwindow) | Fired if the player interacts with another unit while interacting with a tradeskill trainer. It's also fired when the Event_CloseTradeskill… | client (NPC interaction) | NPC interaction TradeskillTrainer close |
| [GenericEvent_InitializeTradeskillTalents](events/G.md#ev-genericevent-initializetradeskilltalents) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_ReportPlayerTrade](events/G.md#ev-genericevent-reportplayertrade) | *(not in the client docs)* | addon (Lua generic event) |  |
| [InvokeTradeskillTrainerWindow](events/I.md#ev-invoketradeskilltrainerwindow) | Fires whenever the player interacts with a tradeskill trainer. | client (NPC interaction) | NPC interaction TradeskillTrainer open |
| [LootStackItemSentToTradeskillBag](events/L.md#ev-lootstackitemsenttotradeskillbag) | *(not in the client docs)* | addon (Lua generic event) |  |
| [MoneyTradeLimitChanged](events/M.md#ev-moneytradelimitchanged) | *(not in the client docs)* | unknown |  |
| [P2PCancelTrade](events/P.md#ev-p2pcanceltrade) |  | traced (direct) | ServerChangeWorld, ServerP2PTradeResult |
| [P2PTradeChange](events/P.md#ev-p2ptradechange) |  | traced (direct) | ServerP2PTradeUpdateItem, ServerP2PTradeUpdateMoney, ServerP2PTradeItemRemoved |
| [P2PTradeCommit](events/P.md#ev-p2ptradecommit) | Fired whenever the player commits to a trade using a TradeCommitButton or an ActionConfirmButton whose data is set to GameLib.CodeEnumConfi… | client-internal |  |
| [P2PTradeInvite](events/P.md#ev-p2ptradeinvite) |  | traced (direct) | ServerP2PTradeInvite |
| [P2PTradeResult](events/P.md#ev-p2ptraderesult) | nTradeResult: Integer | traced (direct) | ServerP2PTradeResult |
| [P2PTradeWithTarget](events/P.md#ev-p2ptradewithtarget) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ToggleTradeSkillsInventory](events/T.md#ev-toggletradeskillsinventory) | Fires whenever the ToggleTradeSkillsInventory() function is called from the UI. This is only sent to the player whose UI called the functio… | client-internal |  |
| [ToggleTradeskillInventoryFromBag](events/T.md#ev-toggletradeskillinventoryfrombag) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ToggleTradeskills](events/T.md#ev-toggletradeskills) | Fires whenever the player presses the key bound to Tradeskills. This only fires for the player that pressed the key. | client-internal |  |
| [TradeSkillFloater](events/T.md#ev-tradeskillfloater) | *(not in the client docs)* | client-internal |  |
| [TradeSkillSigilResult](events/T.md#ev-tradeskillsigilresult) | Fires whenever the player attempts to add a rune to a rune slot on a piece of equipment. | traced (direct) | ServerTradeskillSigilResult |
| [TradeSkillsBreakdown_Show](events/T.md#ev-tradeskillsbreakdown-show) |  | unknown |  |
| [TradeSkillsItemBreakdown_BreakCompleted](events/T.md#ev-tradeskillsitembreakdown-breakcompleted) |  | unknown |  |
| [TradeSkills_Crafting](events/T.md#ev-tradeskills-crafting) |  | unknown |  |
| [TradeSkills_Learned](events/T.md#ev-tradeskills-learned) | Fires whenever the player learns a new crafting tradeskill. This does not get fired for learning Runecrafting or harvesting (Mining, Surviv… | client-internal |  |
| [TradeSkills_Show](events/T.md#ev-tradeskills-show) |  | unknown |  |
| [TradeSkills_UpdateQuantities](events/T.md#ev-tradeskills-updatequantities) |  | unknown |  |
| [TradeskillAchievementComplete](events/T.md#ev-tradeskillachievementcomplete) | Fires whenever the player finishes an entry on a tradeskill's tech tree. | traced (direct) | ServerAchievementInit, ServerAchievementUpdate |
| [TradeskillAchievementUpdate](events/T.md#ev-tradeskillachievementupdate) | Fires whenever progress is made on an entry in the player's tech tree. | traced (direct) | ServerAchievementInit, ServerAchievementUpdate |
| [TradeskillEngravingStationClose](events/T.md#ev-tradeskillengravingstationclose) | Fires whenever the player interacts with another NPC or moves away from the Engraving Station while they are interacting with it. | client (NPC interaction) | NPC interaction EngravingStation close |
| [TradeskillEngravingStationOpen](events/T.md#ev-tradeskillengravingstationopen) | Fires whenever the player interacts with an Engraving Station NPC. | client (NPC interaction) | NPC interaction EngravingStation open |
| [TradeskillLearnedFromTHOR](events/T.md#ev-tradeskilllearnedfromthor) | *(not in the client docs)* | addon (Lua generic event) |  |

### What the UI waits for

- P2PTradeInvite(unitInviter): show invite to the target.
- P2PTradeResult(eResult): accepted/declined/commit state changes (P2PTrading.P2PTradeResultCode_*).
- P2PTradeChange: items or money changed on either side; triggers full redraw from P2PTrading getters.
- P2PCancelTrade(eResult): trade ended; ErrorInitiating and TargetNotAllowedToTrade show specific notices.
- P2PTradeCommit: local commit confirmation (focus).
- P2PTradeWithTarget(unit, strType, itemData): client-side request to start a trade.
- MoneyTradeLimitChanged / PremiumTierChanged: VIP money limit and Trading reward property (trade cancelled if it becomes 0).

### Player actions

- P2PTrading.InitiateTrade(unit) -> ClientP2PTradingInitiateTrade (traced); returns P2PTradeError code.
- P2PTrading.AcceptInvite() -> ClientP2PTradingAcceptInvite (traced).
- P2PTrading.DeclineInvite() -> ClientP2PTradingDeclineInvite (traced).
- P2PTrading.AddItem(nInventoryLocation) -> ClientP2PTradingAddItem (traced); returns success.
- P2PTrading.RemoveItem(nId) -> ClientP2PTradingRemoveItem (traced).
- P2PTrading.SetMoney(nCopper) -> ClientP2PTradingSetMoney (traced).
- ActionConfirmButton CommitTrade -> commit (NF ClientP2PTradingCommit, inferred).
- P2PTrading.UnCommit() -> ClientP2PTradingCommit (traced).
- P2PTrading.CancelTrade() -> ClientP2PTradingCancelTrade (traced).
- Read-only: CanInitiateTrade, IsTrading, GetTradeItems, GetMyTradeMoney, GetPartnerTradeMoney, AmICommitted, IsPartnerCommitted, GameLib.GetMoneyTradeLimit.

<a id="vendor"></a>
## NPC Vendor (buy, sell, buyback, repair)

*Addons:* [Vendor](addons/Vendor.md)

### UI flow

1. Player interacts with a vendor NPC (interaction 0x31) -> ClientEntityInteract -> server reply opens the window (trace: 'server reply opens it'; ServerVendorItemsUpdated 0x90b fires InvokeVendorWindow, traced) -> InvokeVendorWindow(unitVendor) -> Vendor window opens and Inventory auto-opens.
2. If the auto-sell-junk option is on -> SellJunkToVendor() -> opcode 0x167 (traced; unnamed in NF).
3. UI reads unitVendor:GetVendorGroups/GetVendorItems/GetBuybackItems/GetRepairableItems and IsRepairVendor(unitVendor); tabs without data are disabled.
4. Buy: select item, set quantity -> BuyItemFromVendor(idUnique, nQuantity) -> ClientVendorPurchase (traced) -> server adds item (ServerItemAdd -> ItemAdded with Item.CodeEnumItemUpdateReason.Vendor, traced) and deducts currency (PlayerCurrencyChanged) -> success banner; on failure GenericError (ServerGenericError 0x106 / ServerItemError 0x56a, traced) with GameLib.CodeEnumGenericError.Vendor_* -> failure banner.
5. Limited stock change -> VendorItemsUpdated (server message presumably ServerVendorItemsUpdated, inferred) -> redraw.
6. Sell: SellItemToVendorById(idItem, nQuantity) -> ClientSellItemToVendor (traced) -> ItemRemoved(reason Vendor) -> 'sold' banner; buyback list grows -> ServerBuybackItems (0x0bc) / ServerBuybackItemUpdated (0x0ba) -> BuybackItemsUpdated (traced).
7. Buyback: BuybackItemFromVendor(idItem) -> ClientBuybackItemFromVendor (traced) -> ItemAdded(reason Buyback) + ServerBuybackItemRemoved (0x0bd) -> BuybackItemsUpdated (traced).
8. Repair: RepairItemVendor(idLocation) / RepairAllItemsVendor() (or Guild:RepairItemVendor / RepairAllItemsVendor for guild funds) -> durability updates (0x1a7 -> ItemDurabilityUpdate, traced; 0x14d -> RepairItemCompleted, traced) -> Vendor_RepairsComplete banner.
9. Close: walking away / interacting elsewhere -> ServerInteractionChange closes -> CloseVendorWindow; closing the window calls Event_CancelVending.

### Implementation notes

- The vendor window is not client-fired: the server must answer the interaction with the vendor inventory message that triggers InvokeVendorWindow (ServerVendorItemsUpdated 0x90b -> InvokeVendorWindow, traced).
- Vendor items are keyed by idUnique; BuyItemFromVendor passes that id plus quantity. nStockCount 0 means unlimited; > 0 caps the spinner; bFutureStock and bMeetsPreq false disable buying.
- Prices come from tPriceInfo (eCurrencyType1/eAltType1/nAmount1, optional second price, itemExchange1 for item costs, eAccountCurrencyType1 for account currency); the UI caps quantity by what the player can afford for both prices.
- There is no dedicated purchase-result event: success is shown only via ItemAdded/ItemRemoved with Item.CodeEnumItemUpdateReason Vendor/Buyback, failure only via GenericError with GameLib.CodeEnumGenericError Vendor_* codes. Send the correct update reason or no confirmation appears.
- Repair-tab entries reuse idLocation as their idUnique (RefreshRepairTab sets tItem.idUnique = tItem.idLocation); RepairItemVendor takes that inventory location.
- Restocking fee items require a second click client-side; the server should still charge per its rules.
- Guild repair checks remaining daily guild repair allowance and guild funds client-side only.
- All money/stock checks are UI-side gating; the server must validate range (Vendor_TooFar), funds, stock, prerequisites and inventory space.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerBuybackItemUpdated` (0x0BA) | [BuybackItemsUpdated](events/B.md#ev-buybackitemsupdated) (1) |
| `ServerBuybackItems` (0x0BC) | [BuybackItemsUpdated](events/B.md#ev-buybackitemsupdated) (1) |
| `ServerBuybackItemRemoved` (0x0BD) | [BuybackItemsUpdated](events/B.md#ev-buybackitemsupdated) (1) |
| `ServerHousingVendorList` (0x508) | [HousingVendorListRecieved](events/H.md#ev-housingvendorlistrecieved) (1) |
| `ServerVendorItemsUpdated` (0x90B) | [InvokeVendorWindow](events/I.md#ev-invokevendorwindow) (1) · closes the current NPC interaction window |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientBuybackItemFromVendor` (0x0BB) | `ZoneMapWindow.BuybackItemFromVendor` (1) |
| `ClientVendorPurchase` (0x0BE) | `ZoneMapWindow.BuyItemFromVendor` (1) |
| `ClientSellItemToVendor` (0x166) | `ZoneMapWindow.SellItemToVendor` (1), `ZoneMapWindow.SellItemToVendorById` (1) |
| `ClientHousingVendorList` (0x525) | `HousingLib.RequestVendorList` (0) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [BuybackItemsUpdated](events/B.md#ev-buybackitemsupdated) | Fires when there is a change in the list of Buyback items at a vendor. | traced (direct) | ServerBuybackItemUpdated, ServerBuybackItems, ServerBuybackItemRemoved |
| [CloseVendorWindow](events/C.md#ev-closevendorwindow) | Fired when the player interacts with another unit while the Vendor UI is up, moves out of range of a vendor while the Vendor UI is open, or… | client (NPC interaction) | NPC interaction Vendor close |
| [HousingButtonVendor](events/H.md#ev-housingbuttonvendor) |  | unknown |  |
| [HousingVendorListRecieved](events/H.md#ev-housingvendorlistrecieved) | *(not in the client docs)* | traced (direct) | ServerHousingVendorList |
| [InvokeVendorWindow](events/I.md#ev-invokevendorwindow) | Fires whenever the player interacts with a vendor NPC. | traced (direct) | ServerVendorItemsUpdated |
| [VendorInvokedWindow](events/V.md#ev-vendorinvokedwindow) | *(not in the client docs)* | addon (Lua generic event) |  |
| [VendorItemsUpdated](events/V.md#ev-vendoritemsupdated) | Fires whenever the player opens the Vendor UI, any player purchases a limited supply item while the player is interacting with the vendor,… | inferred from naming | (inferred) ServerVendorItemsUpdated |

### What the UI waits for

- InvokeVendorWindow(unitVendor): opens the window.
- VendorItemsUpdated: vendor list or limited stock changed.
- BuybackItemsUpdated: buyback list changed.
- ItemAdded / ItemRemoved (eReason Vendor or Buyback): purchase/sale confirmation banners.
- GenericError(eError, strMessage): purchase/sale failures (Vendor_* codes, Item_InventoryFull, Faction_NotEnoughRep, Item_NeedsRepair, ...).
- ItemDurabilityUpdate(item, nOldValue): repair confirmation.
- UpdateInventory / PlayerCurrencyChanged / GuildWarCoinsChanged: redraw and affordability.
- GuildChange / GuildBankWithdraw: guild repair availability.
- CloseVendorWindow: close (also closes BankViewer/RealmBankViewer).

### Player actions

- BuyItemFromVendor(idUnique, nQuantity) -> ClientVendorPurchase (traced).
- SellItemToVendorById(idItem, nQuantity) / SellItemToVendor(nInventoryLocation, nQuantity) -> ClientSellItemToVendor (traced).
- BuybackItemFromVendor(idItem) -> ClientBuybackItemFromVendor (traced).
- SellJunkToVendor() -> 0x167 (traced).
- RepairItemVendor(nInventoryLocation) / RepairAllItemsVendor(): repair with own currency (RepairAllItemsVendor -> opcode 0x14c, traced; RepairItemVendor not traced).
- Guild:RepairItemVendor(idLocation) / Guild:RepairAllItemsVendor(): repair from guild funds (both -> opcode 0x14c, traced).
- Event_CancelVending(): end vendor interaction.
- Read-only: unitVendor:GetVendorItems, GetVendorGroups, GetBuybackItems, GetRepairableItems, IsRepairVendor, GameLib.GetRepairAllCost, item:HasRestockingFee.

<a id="quests-dialog"></a>
## NPC dialog flow and quest accept/complete/share

*API:* [QuestLib](libraries/QuestLib.md), [Quest](libraries/Quest.md), [Episode](libraries/Episode.md), [DialogSys](libraries/DialogSys.md), [DialogResponse](libraries/DialogResponse.md)
*Addons:* [Dialog](addons/Dialog.md), [QuestLog](addons/QuestLog.md), [QuestTracker](addons/QuestTracker.md)

### UI flow

1. Player interacts with an NPC, and the client sends ClientEntityInteract. For quest and talk interaction types (0x0b QuestReward, 0x0c QuestInstant, 0x0d-0x13 QuestNew*, 0x25 TalkTo, 0x33 QuestGiving, 0x3d QuestReceiving, 0x3e/0x3f tradeskill variants), trace_summary says the server reply opens the window and Dialog_Close closes it.
2. Server reply: 0x357 ServerDialogStart (traced to Dialog_Close at depth 2, presumably closing any previous dialog). DialogSys then fires Dialog_ShowState(eState, queCurrent) client-side (mapping inferred; Dialog_ShowState is not traced from a server handler).
3. Dialog reads DialogSys.GetResponses(idQuest). An empty list closes the dialog. Vending, Training, TradeskillTraining, CraftingStation and Inactive states close it so another window can take over.
4. The NPC bubble shows DialogSys.GetNPCText and the rewards of DialogSys.GetViewableQuest(idQuest). The player panel lists responses by DialogResponse.DialogResponseType_* (ViewQuestAccept, QuestAccept, QuestMoreInfo, QuestComplete, ViewVending, Goodbye, and others).
5. Player picks a topic or 'more info'. drResponse:Select() navigates the client-side dialog tree and Dialog_ShowState fires again with the new state (DialogState_TopicChoice, DialogState_QuestAccept, DialogState_QuestComplete, DialogState_QuestIncomplete).
6. Accept quest: a QuestAccept response calls Select(). For a PvP quest a flag warning is confirmed first. The client then sends the accept (traced: ClientQuestAccept, depth 2). Quest state returns through ServerQuestStateChange -> QuestStateChanged (traced, depth 2).
7. Complete quest: with reward choices, the first click on a QuestComplete response marks that GetRewardId() choice and the second click calls Select(). The client sends the completion with the chosen reward (inferred: ClientQuestComplete; trace_summary maps Contract:Complete to ClientQuestComplete, while Select traces only to ClientQuestAccept).
8. Goodbye, Esc or closing the window calls DialogSys.End(). The server ends the dialog with traced 0x358 ServerDialogEnd -> Dialog_Close, which also closes the current NPC interaction window. 0x755 ServerUnitInUse -> Dialog_Close is traced too.
9. Vendor or trainer responses: Select() makes the dialog close through the Vending or Training state, and the vendor or trainer window opens (Vendor 0x31 is opened by the server reply; Trainer 0x2a fires ToggleAbilitiesWindow client-side).
10. Objective progress: ServerQuestObjectiveUpdate leads to QuestObjectiveUpdated (traced, depth 2), and QuestLog redraws if that quest is selected.
11. Share: QuestLog calls quest:Share() (traced: ClientQuestShare). The recipient gets traced 0x363 ServerQuestShared -> Dialog_QuestShare(queToShare, unitSharer), shown with a Quest.kQuestShareAcceptTimeoutMs timer. Accept and Reject call quest:AcceptShare() / RejectShare() (traced: ClientQuestShareResult).
12. Abandon, hide and track from QuestLog: quest:Abandon() (traced: ClientQuestAbandon), quest:ToggleIgnored() (traced: ClientQuestSetIgnore), quest:SetTracked(bool) (traced: ClientQuestSetTracked).

### Implementation notes

- The dialog tree itself (responses, NPC text, quest view) is resolved client-side by DialogSys from game data. The server's role is to start and end the dialog for the interacted unit and to apply quest accept and complete.
- For the quest and talk interaction types the client does not open anything itself. The server must reply (presumably with ServerDialogStart, inferred), or nothing happens after ClientEntityInteract.
- Always end dialogs with ServerDialogEnd when the interaction ends, the NPC becomes invalid or the player walks away. It closes both the dialog and the NPC interaction window. ServerEntityDeathState and ServerInteractionChange also close interaction windows.
- Reward-choice completion needs a two-step click client-side. The completion request should carry the chosen reward ID and the server must validate it against arRewardChoices.
- PvP quests (IsPvPQuest) show a flag warning before accept, and accepting such a quest presumably flags the player. On unflag, ContextMenuPlayer offers QuestLib.AbandonAllPvPQuests.
- QuestLog control buttons depend on Quest.QuestState_*. Accepted, Achieved and Botched show the abandon, share and track controls. Abandoned and Mentioned show Hide. Unknown shows only episode info. CanAbandon and CanShare gate the buttons client-side.
- Quest share acceptance times out client-side after Quest.kQuestShareAcceptTimeoutMs. The server should also expire share offers.
- QuestLib.GetMaxCount() caps the log, and the UI warns within 10 and within 3 of the cap. The server must enforce the cap on accept.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerHideInstanceGameModeDialog` (0x0D3) | [HideInstanceGameModeDialog](events/H.md#ev-hideinstancegamemodedialog) (0) |
| `ServerQuestObjectiveWorldLocation` (0x12C) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerShowInstanceRestrictedDialog` (0x158) | [ShowInstanceRestrictedDialog](events/S.md#ev-showinstancerestricteddialog) (0) |
| `ServerShowInstanceGameModeDialog` (0x164) | [ShowInstanceGameModeDialog](events/S.md#ev-showinstancegamemodedialog) (2) · closes the current NPC interaction window |
| `ServerQuestSpellShortcut` (0x176) | [AddSpellShortcut](events/A.md#ev-addspellshortcut) (1), [ContractObjectiveUpdated](events/C.md#ev-contractobjectiveupdated) (1), [ContractStateChanged](events/C.md#ev-contractstatechanged) (1), [PlayerPathMissionUpdate](events/P.md#ev-playerpathmissionupdate) (1), [RemoveSpellShortcut](events/R.md#ev-removespellshortcut) (1), [QuestObjectiveUpdated](events/Q.md#ev-questobjectiveupdated) (2), [QuestStateChanged](events/Q.md#ev-queststatechanged) (2) |
| `ServerCinematicStoryPanelDialogHide` (0x229) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerQuestContractGoodQualityChanged` (0x252) | [ContractGoodQualityChanged](events/C.md#ev-contractgoodqualitychanged) (1) |
| `ServerDialogStart` (0x357) | [Dialog_Close](events/D.md#ev-dialog-close) (2) · closes the current NPC interaction window |
| `ServerDialogEnd` (0x358) | [Dialog_Close](events/D.md#ev-dialog-close) (1) · closes the current NPC interaction window |
| `ServerQuestLuaEvent` (0x359) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerQuestStateChange` (0x35C) | [ContractStateChanged](events/C.md#ev-contractstatechanged) (1), [Communicator_UpdateCallback](events/C.md#ev-communicator-updatecallback) (2), [ContractFloater](events/C.md#ev-contractfloater) (2), [QuestStateChanged](events/Q.md#ev-queststatechanged) (2), [WorkOrderLocate](events/W.md#ev-workorderlocate) (2), [QuestFloater](events/Q.md#ev-questfloater) (3) |
| `ServerQuestInit` (0x35F) | [QuestInit](events/Q.md#ev-questinit) (1) |
| `ServerQuestObjectiveUpdate` (0x361) | [ContractObjectiveUpdated](events/C.md#ev-contractobjectiveupdated) (1), [QuestObjectiveUpdated](events/Q.md#ev-questobjectiveupdated) (2), [WorkOrderLocate](events/W.md#ev-workorderlocate) (2) |
| `ServerQuestPeriodicReset` (0x362) | [QuestPeriodicReset](events/Q.md#ev-questperiodicreset) (1) |
| `ServerQuestShared` (0x363) | [Dialog_QuestShare](events/D.md#ev-dialog-questshare) (0) |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientDialogOpened` (0x356) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientQuestAbandon` (0x35A) | `Quest:Abandon` (0), `QuestLib.AbandonAllPvPQuests` (1) |
| `ClientQuestAccept` (0x35B) | `Contract:Accept` (0), `DialogResponse:Select` (2) |
| `ClientQuestComplete` (0x35D) | `Contract:Complete` (0) |
| `ClientQuestSetIgnore` (0x35E) | `Quest:ToggleIgnored` (1) |
| `ClientQuestSetTracked` (0x364) | `Quest:SetTracked` (1), `Quest:ToggleTracked` (1) |
| `ClientQuestRetry` (0x365) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientQuestShareResult` (0x45E) | `Quest:AcceptShare` (0), `Quest:RejectShare` (0) |
| `ClientQuestShare` (0x45F) | `Quest:Share` (0) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [CloseDialog](events/C.md#ev-closedialog) | *(not in the client docs)* | addon (Lua generic event) |  |
| [CommDisplayQuestText](events/C.md#ev-commdisplayquesttext) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Communicator_ShowQuestMsg](events/C.md#ev-communicator-showquestmsg) |  | client-internal |  |
| [Datachron_LoadQuestHoldoutContent](events/D.md#ev-datachron-loadquestholdoutcontent) | *(not in the client docs)* | addon (Lua generic event) |  |
| [DialogClosing](events/D.md#ev-dialogclosing) |  | unknown |  |
| [Dialog_Close](events/D.md#ev-dialog-close) | Fires whenever the player picks a dialog option that should close the dialog window. | traced (direct) | ServerDialogEnd, ServerDialogStart, ServerUnitInUse |
| [Dialog_QuestShare](events/D.md#ev-dialog-questshare) | Fires whenever a group member attempts to share a quest that the player does not have yet. | traced (direct) | ServerQuestShared |
| [Dialog_ResponseText](events/D.md#ev-dialog-responsetext) | Fires whenever the player selects an option in the dialog text. | client-internal |  |
| [Dialog_ShowPvpFlagWarningChanged](events/D.md#ev-dialog-showpvpflagwarningchanged) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Dialog_ShowState](events/D.md#ev-dialog-showstate) | Updates and displays the Dialog's contents and responses based on the provided Ids. | client-internal |  |
| [Dialog_ViewIntro](events/D.md#ev-dialog-viewintro) |  | unknown |  |
| [EpisodeStateChanged](events/E.md#ev-episodestatechanged) | Fires whenever the episode becomes active or is completed. | client-internal |  |
| [ErrorDialogSetSelection](events/E.md#ev-errordialogsetselection) |  | unknown |  |
| [GenericEvent_QuestLink](events/G.md#ev-genericevent-questlink) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_QuestLog_TrackBtnClicked](events/G.md#ev-genericevent-questlog-trackbtnclicked) | *(not in the client docs)* | addon (Lua generic event) |  |
| [GenericEvent_QuestTrackerRenumbered](events/G.md#ev-genericevent-questtrackerrenumbered) | *(not in the client docs)* | unknown |  |
| [GenericEvent_ShowQuestLog](events/G.md#ev-genericevent-showquestlog) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Group_QuestList](events/G.md#ev-group-questlist) |  | unknown |  |
| [HideFullDialog](events/H.md#ev-hidefulldialog) | *(not in the client docs)* | addon (Lua generic event) |  |
| [HideInstanceGameModeDialog](events/H.md#ev-hideinstancegamemodedialog) | Fires whenever the the player moves away from an instance portal or teleporter after receiving a ShowInstanceGameModeDialog event. | traced (direct) | ServerHideInstanceGameModeDialog |
| [HideQuestLog](events/H.md#ev-hidequestlog) | Fires in response to the Event_HideQuestLog() function that can be called from Lua. | client-internal |  |
| [InvokeOptionsDialog](events/I.md#ev-invokeoptionsdialog) |  | client-internal |  |
| [OptionsUpdated_QuestTracker](events/O.md#ev-optionsupdated-questtracker) | *(not in the client docs)* | addon (Lua generic event) |  |
| [PlayerPath_EpisodeRewardsLootedLog](events/P.md#ev-playerpath-episoderewardslootedlog) | *(not in the client docs)* | addon (Lua generic event) |  |
| [PopupText_ShowEpisodeAlert](events/P.md#ev-popuptext-showepisodealert) | *(not in the client docs)* | addon (Lua generic event) |  |
| [QuestCalloutToggle](events/Q.md#ev-questcallouttoggle) | Fires in response to the GameLib.ToggleQuestUnitCallouts() function. This event tells the UI that the gear / path interact icons on objects… | client-internal |  |
| [QuestFloater](events/Q.md#ev-questfloater) | Fires whenever the quest is advanced, abandoned, failed, or completed. This event is meant to give the UI the information it needs to show… | traced (indirect) | ServerQuestStateChange |
| [QuestGetCurrentQuestId](events/Q.md#ev-questgetcurrentquestid) |  | unknown |  |
| [QuestHighlightChanged](events/Q.md#ev-questhighlightchanged) | *(not in the client docs)* | client-internal |  |
| [QuestInit](events/Q.md#ev-questinit) | Fires when the quest system is initialized. | traced (direct) | ServerQuestInit |
| [QuestLog_ToggleLongQuestText](events/Q.md#ev-questlog-togglelongquesttext) | *(not in the client docs)* | unknown |  |
| [QuestObjectiveUpdated](events/Q.md#ev-questobjectiveupdated) | Fires whenever the player makes progress on a quest objective. | traced (indirect) | ServerQuestSpellShortcut, ServerQuestObjectiveUpdate |
| [QuestPeriodicReset](events/Q.md#ev-questperiodicreset) |  | traced (direct) | ServerQuestPeriodicReset |
| [QuestShareFloater](events/Q.md#ev-questsharefloater) | *(not in the client docs)* | unknown |  |
| [QuestStateChanged](events/Q.md#ev-queststatechanged) | Fires whenever the quest's state is updated. | traced (indirect) | ServerQuestSpellShortcut, ServerQuestStateChange |
| [QuestTrackedChanged](events/Q.md#ev-questtrackedchanged) | Fires whenever a quest becomes tracked or untracked. | client-internal |  |
| [RefreshOptionsDialog](events/R.md#ev-refreshoptionsdialog) |  | unknown |  |
| [RequestConvertDialog](events/R.md#ev-requestconvertdialog) | *(not in the client docs)* | addon (Lua generic event) |  |
| [RequestFullDialogPrompt](events/R.md#ev-requestfulldialogprompt) | *(not in the client docs)* | addon (Lua generic event) |  |
| [RequestFullDialogSpinner](events/R.md#ev-requestfulldialogspinner) | *(not in the client docs)* | addon (Lua generic event) |  |
| [RequestTopupDialog](events/R.md#ev-requesttopupdialog) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ShowDialog](events/S.md#ev-showdialog) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ShowInstanceGameModeDialog](events/S.md#ev-showinstancegamemodedialog) | Fires whenever a player should be shown the instance difficulty window. This is primarily used when a player attempts to enter an adventure… | traced (indirect) | ServerShowInstanceGameModeDialog |
| [ShowInstanceRestrictedDialog](events/S.md#ev-showinstancerestricteddialog) |  | traced (direct) | ServerShowInstanceRestrictedDialog |
| [ShowInstanceWaitingDialog](events/S.md#ev-showinstancewaitingdialog) |  | unknown |  |
| [ShowQuestLog](events/S.md#ev-showquestlog) | Fires when the UI calls the Event_ShowQuestLoc() function. | client-internal |  |
| [ShowResurrectDialog](events/S.md#ev-showresurrectdialog) | Fires when the player shows up as a ghost after death and when the player's resurrect options update. | traced (indirect) | ServerResurrectionShow |
| [StoryPanelDialog_Hide](events/S.md#ev-storypaneldialog-hide) | Fires whenever the UI is supposed to stop showing the currently displayed Story Panel. This event is fired to individual players. | traced (direct) | ServerStoryPanelHide, ServerCinematicComplete, ServerCinematicCamera |
| [StoryPanelDialog_Show](events/S.md#ev-storypaneldialog-show) | Fires whenever the UI is supposed to show a Story Panel window. | client-internal |  |
| [TicketToBugDialog](events/T.md#ev-tickettobugdialog) | *(not in the client docs)* | addon (Lua generic event) |  |
| [ToggleErrorDialog](events/T.md#ev-toggleerrordialog) | Fires whenever a Lua error occurs. This is only received by the client that the error occurred on. | client-internal |  |
| [ToggleQuestLog](events/T.md#ev-togglequestlog) | Fires whenever the UI calls the Event_ToggleQuestLog() function or the player presses the key bound to the quest log. This is only sent to… | client-internal |  |
| [ToggleQuestOptions](events/T.md#ev-togglequestoptions) | *(not in the client docs)* | unknown |  |
| [ToggleShowQuests](events/T.md#ev-toggleshowquests) | *(not in the client docs)* | unknown |  |
| [UpdateResurrectDialog](events/U.md#ev-updateresurrectdialog) |  | traced (direct) | ServerResurrectionUpdate |
| [ZoneMap_OpenMapToQuest](events/Z.md#ev-zonemap-openmaptoquest) | *(not in the client docs)* | addon (Lua generic event) |  |

### What the UI waits for

- Dialog_ShowState(eState, queCurrent): renders every dialog step. eState is a DialogSys.DialogState_* value.
- Dialog_Close: hides the dialog. Traced from ServerDialogStart, ServerDialogEnd and ServerUnitInUse.
- Dialog_QuestShare(queToShare, unitSharer): shared-quest prompt.
- QuestStateChanged / QuestObjectiveUpdated / QuestTrackedChanged / EpisodeStateChanged: quest log refreshes.
- Group_Join / Group_Left: QuestLog re-checks CanShare.

### Player actions

- DialogResponse:Select(): the only response action. data.xml says it tells the client the player chose this response, and the client builds any server message (traced: ClientQuestAccept, depth 2; ClientQuestComplete inferred).
- DialogSys.End(): cancels the current dialog. The message is not traced.
- Quest:Share(): traced ClientQuestShare. Quest:AcceptShare() / RejectShare(): traced ClientQuestShareResult.
- Quest:ToggleIgnored(): traced ClientQuestSetIgnore.
- Quest:Abandon() / Quest:SetTracked(bool): traced ClientQuestAbandon / ClientQuestSetTracked.
- Quest:Complete() / Contract:Complete(): ClientQuestComplete (the trace attributes it to Contract:Complete). In the retail UI it is used by Contracts; Dialog completion goes through Select (inferred).

<a id="character-progression"></a>
## Character progression: titles, paths, abilities/AMPs, Primal Matrix, level-up unlocks, reputation

*API:* [PlayerPathLib](libraries/PlayerPathLib.md), [CharacterTitle](libraries/CharacterTitle.md), [AbilityBook](libraries/AbilityBook.md)
*Addons:* [PlayerPath](addons/PlayerPath.md), [PathFrame](addons/PathFrame.md), [AbilityAMPs](addons/AbilityAMPs.md), [PrimalMatrix](addons/PrimalMatrix.md), [Character](addons/Character.md)

### UI flow

1. Titles: Character window -> CharacterTitle.GetAvailableTitles() -> select -> if CanUseTitle: CharacterTitle.SetTitle(title) (or SetTitle(nil) to clear) -> ClientTitleSet (traced) -> ServerTitleSet 0x189 -> PlayerTitleChange + UnitTitleChanged (traced) -> names redraw; new titles: ServerTitles 0x18b -> PlayerTitleUpdate (traced) -> title list redraw.
2. Path change: PlayerPath -> OnSelectPath -> if PlayerPathLib.GetPathChangeCooldown() > 0 -> ServiceTokenConfirmation with GetPathChangeCooldownBypassCost(), else plain confirm; confirm action ChangePath(ePath) -> (NF ClientPathChangeRequest 0x6B2, inferred) -> ServerPathChangeResult 0x6b3 -> PathChangeResult(nResult) (traced) -> Ok closes, PathChange_Requested ignored, else error.
3. Path unlock: OnUnlockPath -> ServiceTokenConfirmation with GetPathUnlockCost(), action UnlockPath(ePath) -> (NF ClientPathUnlockRequest 0x6BD, inferred) -> ServerPathUnlockResult 0x6be (no event traced) -> PathUnlockResult refreshes UI.
4. Path state: ServerPathInitialise 0x6bc -> SetPlayerPath, PlayerPathRefresh; ServerPathRefresh 0x6b4 -> PlayerPathRefresh; ServerPathUpdateXP 0x1aa -> UpdatePathXp, PathLevelUp; ServerPathMissionUpdate 0x6bb -> PlayerPathMissionUpdate (all traced).
5. Abilities: Trainer NPC (0x2a) or keybind -> ToggleAbilitiesWindow -> edit slots and tiers (AbilityBook.UpdateSpellTier, cached) -> Save -> ActionSetLib.RequestActionSetChanges(12 ids; [9]=gadget, [10]=path) -> sync result check (InCombat/RestrictedInPVP/other) -> (NF ClientRequestActionSetChanges with Actions, ActionTiers, Amps; inferred) -> AbilityBookChange from ServerAbilityPoints 0x169 / ServerSpellUpdate 0x17b / ServerActionSetClearCache 0x0b2 (traced); invalid -> ActionSetError(eResult).
6. Specs: AbilityBook.NextSpec / PrevSpec -> (ClientSetSpec 0x174, traced) -> ServerSpecChanged 0x175 -> SpecChanged(nSpecIndex, eResult) (traced).
7. AMPs: AbilityAMPs page -> AbilityBook.UpdateEldanAugmentationSpec(id) caches picks -> committed with the action-set save (CommitEldanAugmentationSpec is commented out; inferred) -> ServerAmpList 0x1a3 / ServerAmpPowerUpdate 0x1a1 -> CharacterEldanAugmentationsUpdated (traced).
8. AMP reset: AbilityBook.RespecEldanAugmentations(CodeEnumAMPRespecType.Single|Section, id) (credits check client-side) -> (ClientRespecAmps 0x151, traced) -> ServerAmpRespecResult 0x152 -> CharacterEldanAugmentationsReset (traced).
9. Primal Matrix: allocate nodes locally -> confirm action SavePrimalMatrix(wndMatrix) -> server -> unnamed 0x6df -> PrimalMatrixUpdated + CharacterEldanAugmentationsUpdated (traced) -> matrix Revert() to server state; essence exchange via confirm action ResourceConversion(idConversion, count) -> PlayerCurrencyChanged.
10. Level-up unlocks: PlayerLevelChange / PathLevelUp -> GameLib.GetPendingLevelUpUnlocks() reminders -> click fires the unlock's LevelUpUnlock_* event (e.g. LevelUpUnlock_PvE_Contracts, LevelUpUnlock_AMPPoint, LevelUpUnlock_LASSlotN) and GameLib.MarkLevelUpUnlockViewed(id, true).
11. Reputation: Character -> Reputation tab -> GameLib.GetReputationInfo() / GetReputationLevels() -> ReputationChanged updates bars (ServerReputationUpdate 0x1a5 has no event traced).
12. Zone completion: ZoneCompletion panel pulls GameLib.GetZoneCompletion(zoneId) on map open/zone change; ServerPlayerEnteredWorld fires ZoneCompletionUpdated (traced) but this panel does not listen.

### Implementation notes

- PathChangeResult uses GameLib.CodeEnumGenericError. Send Ok on success; PathChange_Requested is treated as 'still pending' and leaves the overlay up.
- Path change cooldown and bypass/unlock costs come from PlayerPathLib getters. The ServiceTokenConfirmation path relies on the confirm-button action, so the server sees the path request with token payment implied (inferred).
- The action-set save is validated client-side first (CodeEnumLimitedActionSetResult: Ok, InCombat, RestrictedInPVP, ...). Slot layout is 8 LAS slots then index 9 = gadget, index 10 = path ability, padded to 12.
- AMP picks are only cached until the action-set save. Closing the builder without saving discards them (ClearCachedEldanAugmentationSpec).
- Primal Matrix closes on entering combat. The exchange is disabled until the PrimalMatrixPending tutorial is viewed. PrimalMatrixUpdated triggers Revert(), so send the authoritative matrix state after a save.
- Reputation levels come from GameLib.GetReputationLevels() indexed by tFaction.nLevel (nMin/nMax/strName). Factions with bIsLabel are headers only.

### Server → client messages and the Lua events their handlers fire

| Message | Lua events fired by the client handler (depth) |
|---|---|
| `ServerPathMissionAdvanced` (0x0F4) | [PlayerPathMissionAdvanced](events/P.md#ev-playerpathmissionadvanced) (1) |
| `ServerPathExplorerPowerMapStarted` (0x0F5) | [PlayerPathExplorerPowerMapStarted](events/P.md#ev-playerpathexplorerpowermapstarted) (1) |
| `ServerPathExplorerPowerMapEntered` (0x0F6) | [PlayerPathExplorerPowerMapEntered](events/P.md#ev-playerpathexplorerpowermapentered) (1) |
| `ServerPathExplorerPowerMapExited` (0x0F7) | [PlayerPathExplorerPowerMapExited](events/P.md#ev-playerpathexplorerpowermapexited) (1) |
| `ServerPathExplorerPowerMapFailed` (0x0F8) | [PlayerPathExplorerPowerMapFailed](events/P.md#ev-playerpathexplorerpowermapfailed) (1) |
| `ServerPathExplorerPowerMapWaiting` (0x0FA) | [PlayerPathExplorerPowerMapWaiting](events/P.md#ev-playerpathexplorerpowermapwaiting) (1) |
| `ServerAmpRespecResult` (0x152) | [CharacterEldanAugmentationsReset](events/C.md#ev-charactereldanaugmentationsreset) (1) |
| `ServerFlightPathUpdate` (0x188) | [FlightPathUpdate](events/F.md#ev-flightpathupdate) (0) |
| `ServerTitleSet` (0x189) | [PlayerTitleChange](events/P.md#ev-playertitlechange) (1), [UnitTitleChanged](events/U.md#ev-unittitlechanged) (1) |
| `ServerTitleUpdate` (0x18A) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerTitles` (0x18B) | [PlayerTitleUpdate](events/P.md#ev-playertitleupdate) (0) |
| `ServerAmpPowerUpdate` (0x1A1) | [CharacterEldanAugmentationsUpdated](events/C.md#ev-charactereldanaugmentationsupdated) (0) |
| `ServerAmpList` (0x1A3) | [CharacterEldanAugmentationsUpdated](events/C.md#ev-charactereldanaugmentationsupdated) (1) |
| `ServerPathUpdateXP` (0x1AA) | [PathLevelUp](events/P.md#ev-pathlevelup) (1), [UpdatePathXp](events/U.md#ev-updatepathxp) (1) |
| `ServerPathScientistExperimentationInvoke` (0x667) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathScientistScanbotState` (0x669) | [PlayerPathScientistScanBotCooldown](events/P.md#ev-playerpathscientistscanbotcooldown) (1), [PlayerPathScientistScanBotDeployed](events/P.md#ev-playerpathscientistscanbotdeployed) (1), [PlayerPathScientistScanBotDespawned](events/P.md#ev-playerpathscientistscanbotdespawned) (1) |
| `ServerPathSettlerBuildResult` (0x66C) | [SettlerBuildResult](events/S.md#ev-settlerbuildresult) (0) |
| `ServerPathSettlerBuildInvoke` (0x66D) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathSettlerBuildStatusList` (0x66E) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathSettlerHubReward` (0x66F) | [SettlerHubReward](events/S.md#ev-settlerhubreward) (0) |
| `ServerPathSettlerBuildStatus` (0x671) | [SettlerBuildStatusUpdate](events/S.md#ev-settlerbuildstatusupdate) (1) |
| `ServerPathSettlerNotifyUse` (0x672) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathSettlerInfrastructureComplete` (0x673) | [SettlerInfrastructureComplete](events/S.md#ev-settlerinfrastructurecomplete) (0) |
| `ServerPathSettlerInfrastructureUpdated` (0x674) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathSettlerInfrastructureStarted` (0x675) | [SettlerInfrastructureStarted](events/S.md#ev-settlerinfrastructurestarted) (0) |
| `ServerPathSoldierSoldierBuildInvoke` (0x676) | [InvokeSoldierBuild](events/I.md#ev-invokesoldierbuild) (1) |
| `ServerPathSoldierTriggerOrdersTextOnUnit` (0x677) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathSoldierTowerDefenseUnitUpdate` (0x678) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathSoldierHoldOutNextWave` (0x679) | [SoldierHoldoutNextWave](events/S.md#ev-soldierholdoutnextwave) (1), [PlayerPathMissionUpdate](events/P.md#ev-playerpathmissionupdate) (3) |
| `ServerPathSoldierTowerDefenseUnitRemove` (0x67A) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathSoldierHoldoutStatus` (0x67B) | [SoldierHoldoutStatus](events/S.md#ev-soldierholdoutstatus) (1), [PlayerPathMissionUpdate](events/P.md#ev-playerpathmissionupdate) (3) |
| `ServerPathSoldierHoldoutEnd` (0x67C) | [SoldierHoldoutEnd](events/S.md#ev-soldierholdoutend) (1), [PlayerPathMissionUpdate](events/P.md#ev-playerpathmissionupdate) (2) |
| `ServerPathSoliderWhackAMoleBurrows` (0x67E) | [PlayerPathSoldierNewWhackAMoleBurrows](events/P.md#ev-playerpathsoldiernewwhackamoleburrows) (1) |
| `ServerPathSoldierHoldoutDeath` (0x67F) | [SoldierHoldoutDeath](events/S.md#ev-soldierholdoutdeath) (1) |
| `ServerPathSoldierBuildCredits` (0x680) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathSoldierAddTowerDefense` (0x681) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathChangeResult` (0x6B3) | [PathChangeResult](events/P.md#ev-pathchangeresult) (1) |
| `ServerPathRefresh` (0x6B4) | [PlayerPathRefresh](events/P.md#ev-playerpathrefresh) (1) |
| `ServerPathEpisodeProgress` (0x6B5) | [PlayerPathRefresh](events/P.md#ev-playerpathrefresh) (2) |
| `ServerPathExplorerScavengerHuntClueRemoveByClueIdAndUnitId` (0x6B6) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathExplorerScavengerHuntClueRemoveByClueId` (0x6B7) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathExplorerScavengerHuntClueAddWorldLocation` (0x6B8) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathExplorerScavengerHuntClueAddUnitList` (0x6B9) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathMissionActivate` (0x6BA) | [PlayerPathMissionUnlocked](events/P.md#ev-playerpathmissionunlocked) (1), [PlayerPathMissionUnlockedSound](events/P.md#ev-playerpathmissionunlockedsound) (1), [PlayerPathAdd](events/P.md#ev-playerpathadd) (2), [PlayerPathMissionUpdate](events/P.md#ev-playerpathmissionupdate) (2) |
| `ServerPathMissionUpdate` (0x6BB) | [PlayerPathMissionCompleteSound](events/P.md#ev-playerpathmissioncompletesound) (2), [PlayerPathMissionUpdate](events/P.md#ev-playerpathmissionupdate) (2), [PlayerPathRewardAvailable](events/P.md#ev-playerpathrewardavailable) (2) |
| `ServerPathInitialise` (0x6BC) | [SetPlayerPath](events/S.md#ev-setplayerpath) (0), [PlayerPathRefresh](events/P.md#ev-playerpathrefresh) (2) |
| `ServerPathUnlockResult` (0x6BE) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathSetCurrentEpisode` (0x6BF) | [PlayerPathRefresh](events/P.md#ev-playerpathrefresh) (1) |
| `ServerPathScientistAddCreatureInfoToCreature` (0x8B2) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathScientistUnitScanParameters` (0x8B3) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathScientistAddSpecimenSurveyToCreature` (0x8B4) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathScientistAddFieldStudyToCreature` (0x8B5) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathSettlerAddImprovementInfoToUnit` (0x8B6) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |
| `ServerPathSettlerHubUpdate` (0x8B7) | [SettlerHubUpdated](events/S.md#ev-settlerhubupdated) (1) |
| `ServerSetUnitPathType` (0x8B8) | *(none traced — updates client state read by Lua getters, or fires through a virtual call)* |

### Client → server messages and the Lua calls that send them

| Message | Sent by (Lua API, call depth) |
|---|---|
| `ClientCastPathExplorerSearching` (0x099) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientPathScientistDismissScanbot` (0x0F0) | `PlayerPathLib.ScientistToggleScanBot` (1), `PlayerPathLib.PathAction` (1), `PlayerPathLib.PathAction2` (1) |
| `ClientPathExplorerProgressReport` (0x0F3) | `PlayerPathLib.PathAction` (3) |
| `ClientPathExplorerPowerMapProgress` (0x0F9) | `PlayerPathLib.PathAction` (3) |
| `ClientRespecAmps` (0x151) | `AbilityBook.RespecEldanAugmentations` (1) |
| `ClientPathScientistDismissScanbotPathAction` (0x15F) | `PlayerPathLib.PathAction` (3) |
| `ClientPathScientistRequestScanbot` (0x180) | `PlayerPathLib.ScientistToggleScanBot` (1), `PlayerPathLib.PathAction` (1), `PlayerPathLib.PathAction2` (1) |
| `ClientCommitAmpSpec` (0x1A2) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientPathMissionAttemptScientistExperimentation` (0x66A) | `PathMission:AttemptScientistExperimentation` (1) |
| `ClientPathSettlerImprovementBuildTier` (0x670) | `SettlerImprovement:BuildTier` (0) |
| `ClientPathSoldierImprovementBuild` (0x67D) | `SoldierImprovement:Build` (0) |
| `ClientPathScientistSetScannerName` (0x68C) | `PlayerPathLib.SetScannerName` (1) |
| `ClientPathChangeRequest` (0x6B2) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientPathUnlockRequest` (0x6BD) | *(no Lua API path traced — sent by a window control, the interaction dispatcher, or via a virtual call)* |
| `ClientTitleSet` (0x78E) | `CharacterTitle.SetTitle` (0) |

### Events in this feature

| Event | Description | Trigger confidence | Server message / trigger |
|---|---|---|---|
| [AbilityAMPs_ToggleDirtyBit](events/A.md#ev-abilityamps-toggledirtybit) | *(not in the client docs)* | addon (Lua generic event) |  |
| [AbilityBookChange](events/A.md#ev-abilitybookchange) | Fires when a change is made to the Action Set Builder. | traced (direct) | ServerActionSetClearCache, ServerAbilityPoints, ServerSpellUpdate … |
| [AbilitySelected](events/A.md#ev-abilityselected) |  | unknown |  |
| [AbilityWindowHasBeenToggled](events/A.md#ev-abilitywindowhasbeentoggled) | *(not in the client docs)* | addon (Lua generic event) |  |
| [AlertTitle](events/A.md#ev-alerttitle) | *(not in the client docs)* | client-internal |  |
| [DatachronPanel_PlayerPathShow](events/D.md#ev-datachronpanel-playerpathshow) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Datachron_LoadPathExplorerContent](events/D.md#ev-datachron-loadpathexplorercontent) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Datachron_LoadPathScientistContent](events/D.md#ev-datachron-loadpathscientistcontent) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Datachron_LoadPathSettlerContent](events/D.md#ev-datachron-loadpathsettlercontent) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Datachron_LoadPathSoldierContent](events/D.md#ev-datachron-loadpathsoldiercontent) | *(not in the client docs)* | addon (Lua generic event) |  |
| [Datachron_TogglePathContent](events/D.md#ev-datachron-togglepathcontent) | *(not in the client docs)* | addon (Lua generic event) |  |
| [FlightPathUpdate](events/F.md#ev-flightpathupdate) | Fires whenever the player learns a new flight path, a settler builds a flight path improvement, or a settler built flight path expires. | traced (direct) | ServerFlightPathUpdate |
| [LevelUpUnlock_AbilityTier2](events/L.md#ev-levelupunlock-abilitytier2) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_AbilityTier3](events/L.md#ev-levelupunlock-abilitytier3) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_AbilityTier4](events/L.md#ev-levelupunlock-abilitytier4) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_AbilityTier5](events/L.md#ev-levelupunlock-abilitytier5) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_AbilityTier6](events/L.md#ev-levelupunlock-abilitytier6) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_AbilityTier7](events/L.md#ev-levelupunlock-abilitytier7) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_AbilityTier8](events/L.md#ev-levelupunlock-abilitytier8) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_Class_Ability](events/L.md#ev-levelupunlock-class-ability) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_Path_Item](events/L.md#ev-levelupunlock-path-item) | *(not in the client docs)* | unknown |  |
| [LevelUpUnlock_Path_Title](events/L.md#ev-levelupunlock-path-title) | *(not in the client docs)* | unknown |  |
| [PL_TogglePlayerPath](events/P.md#ev-pl-toggleplayerpath) | *(not in the client docs)* | addon (Lua generic event) |  |
| [PathAbilityUpdated](events/P.md#ev-pathabilityupdated) | *(not in the client docs)* | addon (Lua generic event) |  |
| [PathChangeResult](events/P.md#ev-pathchangeresult) | *(not in the client docs)* | traced (direct) | ServerPathChangeResult |
| [PathLevelUp](events/P.md#ev-pathlevelup) | Fires whenever the player gains a path level. | traced (direct) | ServerPathUpdateXP |
| [PathUnlockResult](events/P.md#ev-pathunlockresult) | *(not in the client docs)* | inferred from naming | (inferred) ServerPathUnlockResult |
| [PlayerPathAdd](events/P.md#ev-playerpathadd) |  | traced (indirect) | ServerPathMissionActivate |
| [PlayerPathExplorerPlaceBeacon](events/P.md#ev-playerpathexplorerplacebeacon) |  | unknown |  |
| [PlayerPathExplorerPowerMapEntered](events/P.md#ev-playerpathexplorerpowermapentered) | Fires whenever the player enters an area where a Tracking mission can be started | traced (direct) | ServerPathExplorerPowerMapEntered |
| [PlayerPathExplorerPowerMapExited](events/P.md#ev-playerpathexplorerpowermapexited) | Fires whenever the player leaves a location where a power map mission can be started. | traced (direct) | ServerPathExplorerPowerMapExited |
| [PlayerPathExplorerPowerMapFailed](events/P.md#ev-playerpathexplorerpowermapfailed) | Fires whenever the player fails a Tracking mission. | traced (direct) | ServerPathExplorerPowerMapFailed |
| [PlayerPathExplorerPowerMapStarted](events/P.md#ev-playerpathexplorerpowermapstarted) | Fires whenever the player successfully starts a Tracking mission. | traced (direct) | ServerPathExplorerPowerMapStarted |
| [PlayerPathExplorerPowerMapWaiting](events/P.md#ev-playerpathexplorerpowermapwaiting) | Fires when the unit that is being tracked in a Tracking mission reaches its destination before the player. | traced (direct) | ServerPathExplorerPowerMapWaiting |
| [PlayerPathExplorerScavengerHuntStarted](events/P.md#ev-playerpathexplorerscavengerhuntstarted) | Fires whenever the player interacts with the NPC that starts a Scavenger Hunt mission. | unknown |  |
| [PlayerPathExplorerZoneChange](events/P.md#ev-playerpathexplorerzonechange) |  | unknown |  |
| [PlayerPathMissionActivate](events/P.md#ev-playerpathmissionactivate) |  | inferred from naming | (inferred) ServerPathMissionActivate |
| [PlayerPathMissionAdvanced](events/P.md#ev-playerpathmissionadvanced) | Fires whenever progress is made on a multi-step path mission. | traced (direct) | ServerPathMissionAdvanced |
| [PlayerPathMissionComplete](events/P.md#ev-playerpathmissioncomplete) | Fires whenever the player completes a path mission. | client-internal |  |
| [PlayerPathMissionCompleteSound](events/P.md#ev-playerpathmissioncompletesound) |  | traced (indirect) | ServerPathMissionUpdate |
| [PlayerPathMissionDeactivate](events/P.md#ev-playerpathmissiondeactivate) |  | unknown |  |
| [PlayerPathMissionUnlocked](events/P.md#ev-playerpathmissionunlocked) | Fires whenever the player unlocks a new path mission. If multiple missions are unlocked at once, an event will be fired for each of them. | traced (direct) | ServerPathMissionActivate |
| [PlayerPathMissionUnlockedSound](events/P.md#ev-playerpathmissionunlockedsound) | Fires whenever a path mission is unlocked. | traced (direct) | ServerPathMissionActivate |
| [PlayerPathMissionUpdate](events/P.md#ev-playerpathmissionupdate) | Fires whenever a path mission is unlocked, advanced, completed, or failed. | traced (direct) | ServerQuestSpellShortcut, ServerPathSoldierHoldoutEnd, ServerPathMissionActivate … |
| [PlayerPathRefresh](events/P.md#ev-playerpathrefresh) | Fires whenever the player needs to redraw their path information, such as on reloadui or changing zones. | traced (direct) | ServerPathRefresh, ServerPathSetCurrentEpisode, ServerChangeWorld … |
| [PlayerPathRewardAvailable](events/P.md#ev-playerpathrewardavailable) | Fires whenever the player completes all of the path missions in an episode. | traced (indirect) | ServerPathMissionUpdate |
| [PlayerPathScientistScanBotCooldown](events/P.md#ev-playerpathscientistscanbotcooldown) | Fires when the player's ability to summon their scanbot is on cooldown, such as after the player despawns their scanbot or their scanbot is… | traced (direct) | ServerPathScientistScanbotState |
| [PlayerPathScientistScanBotDeployed](events/P.md#ev-playerpathscientistscanbotdeployed) | Fires whenever the player summons their scanbot. | traced (direct) | ServerPathScientistScanbotState |
| [PlayerPathScientistScanBotDespawned](events/P.md#ev-playerpathscientistscanbotdespawned) | Fires whenever the player manually despawns their scanbot or their scanbot runs out of HP. | traced (direct) | ServerPathScientistScanbotState |
| [PlayerPathScientistScanData](events/P.md#ev-playerpathscientistscandata) |  | client-internal |  |
| [PlayerPathScientistScanEnd](events/P.md#ev-playerpathscientistscanend) |  | unknown |  |
| [PlayerPathScientistScanStart](events/P.md#ev-playerpathscientistscanstart) |  | unknown |  |
| [PlayerPathShow](events/P.md#ev-playerpathshow) |  | client-internal |  |
| [PlayerPathShow_NoHide](events/P.md#ev-playerpathshow-nohide) | *(not in the client docs)* | addon (Lua generic event) |  |
| [PlayerPathSoldierNewWhackAMoleBurrows](events/P.md#ev-playerpathsoldiernewwhackamoleburrows) |  | traced (direct) | ServerPathSoliderWhackAMoleBurrows |
| [PlayerPathUpdate](events/P.md#ev-playerpathupdate) |  | unknown |  |
| [PlayerPath_EpisodeRewardsLootedLog](events/P.md#ev-playerpath-episoderewardslootedlog) | *(not in the client docs)* | addon (Lua generic event) |  |
| [PlayerPath_NotificationSent](events/P.md#ev-playerpath-notificationsent) | *(not in the client docs)* | addon (Lua generic event) |  |
| [PlayerTitleChange](events/P.md#ev-playertitlechange) | Fires whenever the player changes their title. This only fires to the current player. Other players should handle the UnitTitleChange event. | traced (direct) | ServerTitleSet, Msg_0x939 |
| [PlayerTitleUpdate](events/P.md#ev-playertitleupdate) | Fires whenever the player gains a new title. | traced (direct) | ServerTitles |
| [PopupText_ShowPathAlert](events/P.md#ev-popuptext-showpathalert) | *(not in the client docs)* | addon (Lua generic event) |  |
| [PrimalMatrixUpdated](events/P.md#ev-primalmatrixupdated) | *(not in the client docs)* | traced (direct) | Msg_0x6DF |
| [ServiceTokenClosed_PlayerPath](events/S.md#ev-servicetokenclosed-playerpath) | *(not in the client docs)* | unknown |  |
| [SetPlayerPath](events/S.md#ev-setplayerpath) | Fires whenever the player's path changes. This should only be fired when the character is initially created. | traced (direct) | ServerPathInitialise |
| [TogglePrimalMatrix](events/T.md#ev-toggleprimalmatrix) | *(not in the client docs)* | client-internal |  |
| [ToggleShowPathMissions](events/T.md#ev-toggleshowpathmissions) | *(not in the client docs)* | unknown |  |
| [ToggleShowPathOptions](events/T.md#ev-toggleshowpathoptions) | *(not in the client docs)* | unknown |  |
| [UnitTitleChanged](events/U.md#ev-unittitlechanged) | Fires whenever a nearby unit changes their title. | traced (direct) | ServerTitleSet, Msg_0x939 |
| [UpdatePathXp](events/U.md#ev-updatepathxp) | Fires whenever the player gains Path XP. | traced (direct) | ServerPathUpdateXP |

### What the UI waits for

- PlayerTitleChange / PlayerTitleUpdate: active title changed / titles granted
- PathChangeResult(nResult GameLib.CodeEnumGenericError): path switch outcome; PathUnlockResult; SetPlayerPath; PlayerPathRefresh; UpdatePathXp; PathLevelUp; PlayerPathMissionUpdate
- AbilityBookChange, SpecChanged(nSpecIndex, eResult), ActionSetError(eResult): ability builder
- CharacterEldanAugmentationsUpdated, CharacterEldanAugmentationsReset, CharacterUnlockedInlaidEldanAugmentation: AMPs
- PrimalMatrixUpdated: matrix saved / refreshed
- ReputationChanged(strFaction, nReputation, fDelta): reputation bars
- PlayerLevelChange, LevelUpUnlock_*: unlock reminders and gated features

### Player actions

- CharacterTitle.SetTitle(title|nil): ClientTitleSet (traced)
- Confirm action ChangePath(ePath) / UnlockPath(ePath): path switch/unlock (NF ClientPathChangeRequest / ClientPathUnlockRequest, inferred)
- ActionSetLib.RequestActionSetChanges(arSpellIds): save LAS, tiers and cached AMPs (NF ClientRequestActionSetChanges, inferred)
- AbilityBook.UpdateSpellTier(id, tier), UpdateEldanAugmentationSpec(id), ClearCachedLASUpdates(), ClearCachedEldanAugmentationSpec(): local caches
- AbilityBook.RespecEldanAugmentations(eType, id): AMP reset (ClientRespecAmps, traced)
- AbilityBook.NextSpec() / PrevSpec(): spec switch (ClientSetSpec, traced)
- Confirm action SavePrimalMatrix(wndMatrix) / ResourceConversion(idConversion, count): matrix save / essence exchange (messages not traced)
- GameLib.MarkLevelUpUnlockViewed(id, bViewed) / ReplayLevelUp(level): level-up unlock UI state
- GameLib.ShowGuildHolomark(...): ClientGuildHolomarkUpdate (traced)
