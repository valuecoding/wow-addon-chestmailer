local ADDON_NAME = ...

ChestMailerDB = ChestMailerDB or {}

local ChestMailer = CreateFrame("Frame", ADDON_NAME .. "Frame")
_G.ChestMailer = ChestMailer

local DIRECT_ITEM_IDS = {
    [256553] = true, -- Galactic Equipment Chest
    [259996] = true, -- Quel'Thalas Equipment Chest
    [230721] = true, -- Prized Equipment Chest
    [225948] = true, -- Harbinger's Equipment Chest
    [220378] = true, -- Forged Equipment Chest
}

local DEFAULTS = {
    autoMailFill = true,
    autoRefundConfirm = true,
    autoPurchaseConfirm = true,
    shiftBypass = true,
}

local REFUND_POPUP_TEXT_PARTS = {
    "non-refundable",
    "refund",
    "nicht erstatt",
    "rueckerstatt",
}

local PURCHASE_POPUP_TEXT_PARTS = {
    "wish to exchange",
    "following item",
    "exchange conquest",
    "eintauschen",
    "folgenden gegenstand",
    "eroberung",
}

local MAX_ATTACHMENTS = ATTACHMENTS_MAX_SEND or 12
local LOCALE = GetLocale and GetLocale() or "enUS"
local IS_GERMAN = LOCALE:match("^de") ~= nil

local L = IS_GERMAN and {
    subtitle = "Premium QoL f\195\188r Briefkasten und PvP Vendor",
    automation_title = "Automation",
    automation_desc = "Steuert, was ChestMailer im Briefkasten und beim PvP Vendor automatisch \195\188bernimmt.",
    control_title = "Steuerung",
    control_desc = "Shift Bypass, manueller Lauf und schnelle Defaults f\195\188r einen sicheren Workflow.",
    settings_title = "Einstellungen",
    settings_desc = "Feintuning f\195\188r Auto Aktionen",
    auto_mail_fill_label = "Auto Mail Fill",
    auto_mail_fill_desc = "Wenn du eine passende Kiste in die Mail legst, zieht ChestMailer den Rest automatisch nach.",
    auto_refund_label = "Auto Refund Confirm",
    auto_refund_desc = "Best\195\164tigt den non refundable Popup im Briefkasten automatisch.",
    auto_purchase_label = "Auto Purchase Confirm",
    auto_purchase_desc = "Best\195\164tigt den Yes Popup beim PvP Vendor automatisch f\195\188r bekannte Equipment Chests.",
    shift_bypass_label = "Shift blockiert Automation",
    shift_bypass_desc = "Wenn du Shift gedr\195\188ckt h\195\164ltst, werden keine Auto Yes, Auto Okay oder Auto Mail Aktionen ausgef\195\188hrt.",
    button_run = "Mail Lauf starten",
    button_reload = "Settings neu laden",
    button_defaults = "Defaults laden",
    footer = "Tip: /cm startet einen manuellen Mail Lauf. /cm settings \195\182ffnet diese Seite. \194\169 enjoymygripz",
    invalid_command = "Nutze /cm settings f\195\188r die GUI oder /cm run f\195\188r den Mail Lauf.",
    debug_on = "Debug ist jetzt an.",
    debug_off = "Debug ist jetzt aus.",
} or {
    subtitle = "Premium QoL for mailbox and PvP vendor",
    automation_title = "Automation",
    automation_desc = "Controls what ChestMailer handles automatically in your mailbox and at the PvP vendor.",
    control_title = "Control",
    control_desc = "Shift bypass, manual run and quick defaults for a safe workflow.",
    settings_title = "Settings",
    settings_desc = "Fine tuning for auto actions",
    auto_mail_fill_label = "Auto Mail Fill",
    auto_mail_fill_desc = "When you place a matching chest into the mail, ChestMailer fills the rest automatically.",
    auto_refund_label = "Auto Refund Confirm",
    auto_refund_desc = "Confirms the non refundable popup in the mailbox automatically.",
    auto_purchase_label = "Auto Purchase Confirm",
    auto_purchase_desc = "Confirms the Yes popup at the PvP vendor automatically for known equipment chests.",
    shift_bypass_label = "Shift blocks automation",
    shift_bypass_desc = "When you hold Shift, no auto Yes, auto Okay or auto Mail actions are executed.",
    button_run = "Start Mail Run",
    button_reload = "Reload Settings",
    button_defaults = "Load Defaults",
    footer = "Tip: /cm starts a manual mail run. /cm settings opens this page. \194\169 enjoymygripz",
    invalid_command = "Use /cm settings for the GUI or /cm run for the mail run.",
    debug_on = "Debug is now on.",
    debug_off = "Debug is now off.",
}

local function EnsureDB()
    for key, value in pairs(DEFAULTS) do
        if ChestMailerDB[key] == nil then
            ChestMailerDB[key] = value
        end
    end
end

local function GetConfig(key)
    EnsureDB()
    return ChestMailerDB[key]
end

local function SetConfig(key, value)
    EnsureDB()
    ChestMailerDB[key] = value and true or false
end

local function Print(message)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99ChestMailer|r " .. message)
end

local function Debug(message)
    if ChestMailerDB.debug then
        Print(message)
    end
end

local function NormalizeText(text)
    if not text or text == "" then
        return ""
    end

    local normalized = strlower(tostring(text))
    normalized = normalized:gsub(string.char(195, 164), "ae")
    normalized = normalized:gsub(string.char(195, 182), "oe")
    normalized = normalized:gsub(string.char(195, 188), "ue")
    normalized = normalized:gsub(string.char(195, 159), "ss")

    return normalized
end

local function IsAutomationSuppressed()
    return GetConfig("shiftBypass") and IsShiftKeyDown()
end

local function GetMaxBagIndex()
    return NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
end

local function GetBagItemID(bagID, slotIndex, itemInfo)
    if itemInfo and itemInfo.itemID then
        return itemInfo.itemID
    end

    local itemLink = (itemInfo and itemInfo.hyperlink) or C_Container.GetContainerItemLink(bagID, slotIndex)
    if not itemLink then
        return nil
    end

    return GetItemInfoInstant(itemLink)
end

local function GetBagItemName(itemID, itemInfo)
    if itemInfo and itemInfo.hyperlink then
        local itemName = GetItemInfo(itemInfo.hyperlink)
        if itemName then
            return itemName
        end
    end

    if itemID then
        local itemName = GetItemInfo(itemID)
        if itemName then
            return itemName
        end
    end

    return nil
end

local function NameMatches(itemName)
    local normalized = NormalizeText(itemName)
    if normalized == "" then
        return false
    end

    if normalized:find("equipment chest", 1, true) then
        return true
    end

    if normalized:find("ausruestung", 1, true) and (normalized:find("truhe", 1, true) or normalized:find("kiste", 1, true)) then
        return true
    end

    return false
end

local function IsTrackedItem(itemID, itemName)
    if itemID and DIRECT_ITEM_IDS[itemID] then
        return true
    end

    return NameMatches(itemName)
end

local function IsTrackedBagItem(bagID, slotIndex, itemInfo)
    if not itemInfo or itemInfo.isLocked then
        return false
    end

    local itemID = GetBagItemID(bagID, slotIndex, itemInfo)
    if itemID and DIRECT_ITEM_IDS[itemID] then
        return true
    end

    local itemName = GetBagItemName(itemID, itemInfo)
    return NameMatches(itemName)
end

local function IsTrackedMailItem(itemLink, itemName)
    local itemID = itemLink and GetItemInfoInstant(itemLink)
    return IsTrackedItem(itemID, itemName)
end

local function IsSendMailVisible()
    return MailFrame and MailFrame:IsShown() and SendMailFrame and SendMailFrame:IsShown()
end

local function IsMerchantVisible()
    return MerchantFrame and MerchantFrame:IsShown()
end

local function IsRelevantPanelVisible()
    return IsSendMailVisible() or IsMerchantVisible()
end

local function GetAttachmentCounts()
    local totalCount = 0
    local trackedCount = 0

    for attachmentIndex = 1, MAX_ATTACHMENTS do
        local itemName = GetSendMailItem(attachmentIndex)
        if itemName then
            totalCount = totalCount + 1

            local itemLink = GetSendMailItemLink and GetSendMailItemLink(attachmentIndex)
            if IsTrackedMailItem(itemLink, itemName) then
                trackedCount = trackedCount + 1
            end
        end
    end

    return totalCount, trackedCount
end

local function GetNextAttachmentSlot()
    for attachmentIndex = 1, MAX_ATTACHMENTS do
        local itemName = GetSendMailItem(attachmentIndex)
        if not itemName then
            return attachmentIndex
        end
    end

    return nil
end

local function FindNextTrackedBagItem()
    for bagID = 0, GetMaxBagIndex() do
        local slotCount = C_Container.GetContainerNumSlots(bagID)
        for slotIndex = 1, slotCount do
            local itemInfo = C_Container.GetContainerItemInfo(bagID, slotIndex)
            if IsTrackedBagItem(bagID, slotIndex, itemInfo) then
                return bagID, slotIndex
            end
        end
    end

    return nil
end

local function AttachBagItem(bagID, slotIndex, attachmentIndex)
    ClearCursor()
    C_Container.PickupContainerItem(bagID, slotIndex)
    ClickSendMailItemButton(attachmentIndex)
    ClearCursor()
end

local function GetPopupText(popup)
    if popup.text and popup.text.GetText then
        return popup.text:GetText()
    end

    if popup.Text and popup.Text.GetText then
        return popup.Text:GetText()
    end

    return ""
end

local function CollectFrameTexts(frame, out)
    if not frame then
        return
    end

    local regions = { frame:GetRegions() }
    for _, region in ipairs(regions) do
        if region and region.GetObjectType and region:GetObjectType() == "FontString" then
            local text = region:GetText()
            if text and text ~= "" then
                out[#out + 1] = text
            end
        end
    end
end

function ChestMailer:GetConfig(key)
    return GetConfig(key)
end

function ChestMailer:SetConfig(key, value)
    SetConfig(key, value)
    self:RefreshOptionsPanel()
end

function ChestMailer:ResetConfig()
    for key, value in pairs(DEFAULTS) do
        ChestMailerDB[key] = value
    end

    self:RefreshOptionsPanel()
end

function ChestMailer:PopupHasTrackedItem(popup)
    local texts = {}

    local function AddText(value)
        if type(value) == "string" and value ~= "" then
            texts[#texts + 1] = value
        end
    end

    AddText(GetPopupText(popup))
    AddText(popup.which)

    if type(popup.data) == "string" then
        AddText(popup.data)
    elseif type(popup.data) == "table" then
        for _, value in pairs(popup.data) do
            if type(value) == "string" then
                AddText(value)
            end
        end
    end

    if type(popup.data2) == "string" then
        AddText(popup.data2)
    elseif type(popup.data2) == "table" then
        for _, value in pairs(popup.data2) do
            if type(value) == "string" then
                AddText(value)
            end
        end
    end

    CollectFrameTexts(popup, texts)
    CollectFrameTexts(popup.itemFrame, texts)

    for _, text in ipairs(texts) do
        local itemID = GetItemInfoInstant(text)
        if IsTrackedItem(itemID, text) then
            return true
        end

        local itemName = GetItemInfo(text)
        if IsTrackedItem(itemID, itemName) then
            return true
        end
    end

    return false
end

function ChestMailer:IsRefundPopup(popup)
    if not popup or not popup:IsShown() then
        return false
    end

    local whichText = NormalizeText(popup.which or "")
    if whichText:find("unrefund", 1, true) or whichText:find("refund", 1, true) then
        return true
    end

    local popupText = NormalizeText(GetPopupText(popup))
    for _, part in ipairs(REFUND_POPUP_TEXT_PARTS) do
        if popupText:find(part, 1, true) then
            return true
        end
    end

    return false
end

function ChestMailer:IsPurchasePopup(popup)
    if not popup or not popup:IsShown() or not IsMerchantVisible() then
        return false
    end

    local whichText = NormalizeText(popup.which or "")
    if whichText:find("purchase", 1, true) and self:PopupHasTrackedItem(popup) then
        return true
    end

    local popupText = NormalizeText(GetPopupText(popup))
    local matched = false

    for _, part in ipairs(PURCHASE_POPUP_TEXT_PARTS) do
        if popupText:find(part, 1, true) then
            matched = true
            break
        end
    end

    if not matched then
        return false
    end

    return self:PopupHasTrackedItem(popup)
end

function ChestMailer:FindAutoPopup()
    for popupIndex = 1, 4 do
        local popup = _G["StaticPopup" .. popupIndex]
        if popup and self:IsRefundPopup(popup) then
            return popup, "refund"
        end

        if popup and self:IsPurchasePopup(popup) then
            return popup, "purchase"
        end
    end

    return nil, nil
end

function ChestMailer:ForceEndRefund(popup)
    if not C_Item or type(C_Item.EndRefund) ~= "function" then
        return false
    end

    local candidates = {}

    if type(popup.data) == "number" then
        candidates[#candidates + 1] = popup.data
    end

    if type(popup.data2) == "number" then
        candidates[#candidates + 1] = popup.data2
    end

    candidates[#candidates + 1] = 1
    candidates[#candidates + 1] = 0

    for _, value in ipairs(candidates) do
        pcall(C_Item.EndRefund, value)
        if not popup:IsShown() then
            return true
        end
    end

    pcall(C_Item.EndRefund)
    return not popup:IsShown()
end

function ChestMailer:TryAcceptPopup()
    local popup, popupType = self:FindAutoPopup()
    if not popup or IsAutomationSuppressed() then
        return false
    end

    if popupType == "refund" and not GetConfig("autoRefundConfirm") then
        return false
    end

    if popupType == "purchase" and not GetConfig("autoPurchaseConfirm") then
        return false
    end

    if popupType == "refund" and IsSendMailVisible() then
        self.sessionActive = true
        self.waitingForAttachment = false
    end

    Debug("bestaetige Popup automatisch: " .. tostring(popup.which) .. " (" .. tostring(popupType) .. ")")

    if type(StaticPopup_OnClick) == "function" then
        pcall(StaticPopup_OnClick, popup, 1)
        if not popup:IsShown() then
            return true
        end
    end

    local dialogInfo = popup.which and StaticPopupDialogs and StaticPopupDialogs[popup.which]
    if dialogInfo and type(dialogInfo.OnAccept) == "function" then
        pcall(dialogInfo.OnAccept, popup, popup.data, popup.data2)
        if type(StaticPopup_Hide) == "function" and popup.which then
            pcall(StaticPopup_Hide, popup.which, popup.data)
        end
        if not popup:IsShown() then
            return true
        end
    end

    if popupType == "refund" then
        self:ForceEndRefund(popup)
        if not popup:IsShown() then
            return true
        end
    end

    local button = popup.button1 or _G[popup:GetName() .. "Button1"]
    if button and button:IsEnabled() then
        pcall(function()
            button:Click()
        end)
    end

    return true
end

function ChestMailer:ResetState()
    self.sessionActive = false
    self.manualFillSession = false
    self.waitingForAttachment = false
    self.workQueued = false
    self.resumeAfterCombat = false
    self.lastTotalAttachments = 0
    self.lastTrackedAttachments = 0
end

function ChestMailer:StartSession(isManual)
    self.sessionActive = true
    self.manualFillSession = isManual and true or false
    self:QueueWork(0.02)
end

function ChestMailer:StopSession()
    self.sessionActive = false
    self.manualFillSession = false
    self.waitingForAttachment = false
end

function ChestMailer:QueueWork(delaySeconds)
    if self.workQueued then
        return
    end

    self.workQueued = true

    C_Timer.After(delaySeconds or 0.05, function()
        self.workQueued = false
        self:Process()
    end)
end

function ChestMailer:Process()
    if not IsRelevantPanelVisible() then
        self:ResetState()
        return
    end

    if InCombatLockdown() then
        self.resumeAfterCombat = true
        return
    end

    if self:TryAcceptPopup() then
        self:QueueWork(0.05)
        return
    end

    if not IsSendMailVisible() or not self.sessionActive or IsAutomationSuppressed() then
        return
    end

    if not self.manualFillSession and not GetConfig("autoMailFill") then
        return
    end

    if self.waitingForAttachment then
        self:QueueWork(0.05)
        return
    end

    local attachmentIndex = GetNextAttachmentSlot()
    if not attachmentIndex then
        Debug("keine freien Mail-Slots mehr")
        self:StopSession()
        return
    end

    local bagID, slotIndex = FindNextTrackedBagItem()
    if not bagID then
        Debug("keine weiteren Truhen gefunden")
        self:StopSession()
        return
    end

    self.waitingForAttachment = true
    Debug("haenge weitere Truhe in Mail-Slot " .. attachmentIndex)
    AttachBagItem(bagID, slotIndex, attachmentIndex)

    C_Timer.After(0.10, function()
        self.waitingForAttachment = false
        self:QueueWork(0.05)
    end)
end

function ChestMailer:RefreshOptionsPanel()
    if not self.optionsPanel or not self.optionsPanel.checkboxes then
        return
    end

    for key, checkbox in pairs(self.optionsPanel.checkboxes) do
        checkbox:SetChecked(GetConfig(key))
    end
end

function ChestMailer:OpenSettings()
    if not self.settingsCategory or not self.optionsPanel then
        return
    end

    if Settings and Settings.OpenToCategory and self.settingsCategory.GetID then
        Settings.OpenToCategory(self.settingsCategory:GetID())
    elseif InterfaceOptionsFrame_OpenToCategory then
        InterfaceOptionsFrame_OpenToCategory(self.optionsPanel)
        InterfaceOptionsFrame_OpenToCategory(self.optionsPanel)
    end
end

function ChestMailer:CreateOptionsPanel()
    if self.optionsPanel then
        return
    end

    local preferredContentWidth = 650
    local minContentWidth = 560
    local panelPadding = 16
    local headerHeight = 104
    local cardGap = 14
    local contentWidth = preferredContentWidth
    local topCardWidth = math.floor((contentWidth - cardGap) / 2)
    local topCardHeight = 86
    local optionsCardHeight = 286
    local buttonRowWidth = contentWidth
    local rowWidth = contentWidth - 32

    local panel = CreateFrame("Frame")
    panel.name = "ChestMailer"
    panel.checkboxes = {}

    local function ApplyBackdrop(frame, bgR, bgG, bgB, bgA, edgeR, edgeG, edgeB, edgeA)
        frame:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Buttons\\WHITE8X8",
            tile = true,
            tileSize = 8,
            edgeSize = 1,
            insets = { left = 1, right = 1, top = 1, bottom = 1 },
        })
        frame:SetBackdropColor(bgR, bgG, bgB, bgA)
        frame:SetBackdropBorderColor(edgeR, edgeG, edgeB, edgeA)
    end

    local header = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    header:SetPoint("TOPLEFT", 16, -16)
    header:SetSize(contentWidth, headerHeight)
    ApplyBackdrop(header, 0.04, 0.05, 0.08, 0.92, 0.85, 0.67, 0.22, 0.95)

    local headerAccent = header:CreateTexture(nil, "ARTWORK")
    headerAccent:SetColorTexture(0.85, 0.67, 0.22, 1)
    headerAccent:SetPoint("TOPLEFT", 0, 0)
    headerAccent:SetPoint("TOPRIGHT", 0, 0)
    headerAccent:SetHeight(3)

    local title = header:CreateFontString(nil, "ARTWORK", "GameFontNormalHuge")
    title:SetPoint("TOPLEFT", 18, -16)
    title:SetText("ChestMailer")
    title:SetTextColor(1, 0.84, 0.25)

    local subTitle = header:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    subTitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    subTitle:SetWidth(470)
    subTitle:SetJustifyH("LEFT")
    subTitle:SetText(L.subtitle)
    subTitle:SetTextColor(0.92, 0.92, 0.92)

    local badge = CreateFrame("Frame", nil, header, "BackdropTemplate")
    badge:SetPoint("TOPRIGHT", -18, -16)
    badge:SetSize(160, 28)
    ApplyBackdrop(badge, 0.11, 0.07, 0.02, 0.95, 0.85, 0.67, 0.22, 0.9)

    local badgeText = badge:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    badgeText:SetPoint("CENTER", 0, 0)
    badgeText:SetText("\194\169 enjoymygripz")
    badgeText:SetTextColor(1, 0.84, 0.25)

    local slashHint = header:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    slashHint:SetPoint("BOTTOMLEFT", 18, 14)
    slashHint:SetText("Slash: /cm settings")
    slashHint:SetTextColor(0.7, 0.78, 0.9)

    local function CreateCard(width, height, anchorPoint, relativeFrame, offsetX, offsetY, titleText, bodyText)
        local card = CreateFrame("Frame", nil, panel, "BackdropTemplate")
        card:SetPoint(anchorPoint, relativeFrame, anchorPoint, offsetX, offsetY)
        card:SetSize(width, height)
        ApplyBackdrop(card, 0.06, 0.07, 0.10, 0.94, 0.22, 0.25, 0.32, 0.95)

        local accent = card:CreateTexture(nil, "ARTWORK")
        accent:SetColorTexture(0.85, 0.67, 0.22, 1)
        accent:SetPoint("TOPLEFT", 0, 0)
        accent:SetWidth(4)
        accent:SetPoint("BOTTOMLEFT", 0, 0)

        local cardTitle = card:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
        cardTitle:SetPoint("TOPLEFT", 18, -14)
        cardTitle:SetText(titleText)
        cardTitle:SetTextColor(1, 0.82, 0.18)

        local cardBody = card:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        cardBody:SetPoint("TOPLEFT", cardTitle, "BOTTOMLEFT", 0, -8)
        cardBody:SetWidth(width - 36)
        cardBody:SetJustifyH("LEFT")
        cardBody:SetJustifyV("TOP")
        cardBody:SetText(bodyText)
        cardBody:SetTextColor(0.78, 0.82, 0.90)

        return card, cardBody
    end

    local leftCard = CreateCard(
        topCardWidth,
        topCardHeight,
        "TOPLEFT",
        header,
        0,
        -118,
        L.automation_title,
        L.automation_desc
    )

    local rightCard = CreateCard(
        topCardWidth,
        topCardHeight,
        "TOPLEFT",
        leftCard,
        topCardWidth + cardGap,
        0,
        L.control_title,
        L.control_desc
    )

    local optionsCard = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    optionsCard:SetPoint("TOPLEFT", leftCard, "BOTTOMLEFT", 0, -18)
    optionsCard:SetSize(contentWidth, optionsCardHeight)
    ApplyBackdrop(optionsCard, 0.035, 0.04, 0.06, 0.96, 0.18, 0.20, 0.26, 0.95)

    local optionsTitle = optionsCard:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    optionsTitle:SetPoint("TOPLEFT", 18, -14)
    optionsTitle:SetText(L.settings_title)
    optionsTitle:SetTextColor(0.95, 0.95, 0.95)

    local optionsSub = optionsCard:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    optionsSub:SetPoint("TOPLEFT", optionsTitle, "BOTTOMLEFT", 0, -4)
    optionsSub:SetText(L.settings_desc)
    optionsSub:SetTextColor(0.70, 0.78, 0.90)

    panel.optionRows = {}

    local function CreateCheckboxRow(key, labelText, description, yOffset)
        local row = CreateFrame("Frame", nil, optionsCard, "BackdropTemplate")
        row:SetPoint("TOPLEFT", 16, yOffset)
        row:SetSize(rowWidth, 48)
        ApplyBackdrop(row, 0.08, 0.09, 0.13, 0.95, 0.16, 0.18, 0.24, 0.95)

        local checkbox = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
        checkbox:SetPoint("LEFT", 10, 0)
        checkbox:SetScript("OnClick", function(buttonSelf)
            SetConfig(key, buttonSelf:GetChecked())
        end)

        local label = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        label:SetPoint("TOPLEFT", checkbox, "TOPRIGHT", 8, -2)
        label:SetText(labelText)
        label:SetTextColor(0.95, 0.95, 0.95)

        local desc = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        desc:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -4)
        desc:SetWidth(rowWidth - 88)
        desc:SetJustifyH("LEFT")
        desc:SetText(description)
        desc:SetTextColor(0.68, 0.74, 0.84)

        panel.checkboxes[key] = checkbox
        row.desc = desc
        panel.optionRows[#panel.optionRows + 1] = row

        return row
    end

    CreateCheckboxRow(
        "autoMailFill",
        L.auto_mail_fill_label,
        L.auto_mail_fill_desc,
        -44
    )

    CreateCheckboxRow(
        "autoRefundConfirm",
        L.auto_refund_label,
        L.auto_refund_desc,
        -98
    )

    CreateCheckboxRow(
        "autoPurchaseConfirm",
        L.auto_purchase_label,
        L.auto_purchase_desc,
        -152
    )

    CreateCheckboxRow(
        "shiftBypass",
        L.shift_bypass_label,
        L.shift_bypass_desc,
        -206
    )

    local buttonRow = CreateFrame("Frame", nil, panel)
    buttonRow:SetPoint("TOPLEFT", optionsCard, "BOTTOMLEFT", 0, -18)
    buttonRow:SetSize(buttonRowWidth, 32)

    local function StyleActionButton(button, text)
        button:SetSize(178, 28)
        button:SetText(text)
        local font = button:GetFontString()
        if font then
            font:SetFontObject("GameFontNormal")
        end
    end

    local runButton = CreateFrame("Button", nil, buttonRow, "UIPanelButtonTemplate")
    runButton:SetPoint("LEFT", 0, 0)
    StyleActionButton(runButton, L.button_run)
    runButton:SetScript("OnClick", function()
        ChestMailer:StartSession(true)
    end)

    local settingsButton = CreateFrame("Button", nil, buttonRow, "UIPanelButtonTemplate")
    settingsButton:SetPoint("LEFT", runButton, "RIGHT", 12, 0)
    StyleActionButton(settingsButton, L.button_reload)
    settingsButton:SetScript("OnClick", function()
        ChestMailer:RefreshOptionsPanel()
    end)

    local resetButton = CreateFrame("Button", nil, buttonRow, "UIPanelButtonTemplate")
    resetButton:SetPoint("LEFT", settingsButton, "RIGHT", 12, 0)
    StyleActionButton(resetButton, L.button_defaults)
    resetButton:SetScript("OnClick", function()
        ChestMailer:ResetConfig()
    end)

    local footer = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    footer:SetPoint("TOPLEFT", buttonRow, "BOTTOMLEFT", 0, -12)
    footer:SetWidth(contentWidth)
    footer:SetJustifyH("LEFT")
    footer:SetText(L.footer)
    footer:SetTextColor(0.66, 0.72, 0.82)

    local function ApplyLayout()
        local availableWidth = panel:GetWidth()
        if not availableWidth or availableWidth <= 0 then
            availableWidth = preferredContentWidth + (panelPadding * 2)
        end

        contentWidth = math.max(minContentWidth, math.min(preferredContentWidth, math.floor(availableWidth - (panelPadding * 2))))
        topCardWidth = math.floor((contentWidth - cardGap) / 2)
        rowWidth = contentWidth - 32
        buttonRowWidth = contentWidth

        header:SetWidth(contentWidth)
        subTitle:SetWidth(math.max(260, contentWidth - 220))

        leftCard:SetWidth(topCardWidth)
        rightCard:ClearAllPoints()
        rightCard:SetPoint("TOPLEFT", leftCard, "TOPRIGHT", cardGap, 0)
        rightCard:SetWidth(topCardWidth)

        optionsCard:SetWidth(contentWidth)

        for _, row in ipairs(panel.optionRows) do
            row:SetWidth(rowWidth)
            if row.desc then
                row.desc:SetWidth(rowWidth - 88)
            end
        end

        buttonRow:SetWidth(buttonRowWidth)

        local buttonGap = 12
        local buttonWidth = math.floor((buttonRowWidth - (buttonGap * 2)) / 3)
        runButton:SetWidth(buttonWidth)
        settingsButton:ClearAllPoints()
        settingsButton:SetPoint("LEFT", runButton, "RIGHT", buttonGap, 0)
        settingsButton:SetWidth(buttonWidth)
        resetButton:ClearAllPoints()
        resetButton:SetPoint("LEFT", settingsButton, "RIGHT", buttonGap, 0)
        resetButton:SetWidth(buttonWidth)

        footer:SetWidth(contentWidth)
    end

    panel:SetScript("OnShow", function()
        ApplyLayout()
        ChestMailer:RefreshOptionsPanel()
    end)

    panel:SetScript("OnSizeChanged", function()
        ApplyLayout()
    end)

    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
        self.settingsCategory = Settings.RegisterCanvasLayoutCategory(panel, panel.name, panel.name)
        Settings.RegisterAddOnCategory(self.settingsCategory)
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
        self.settingsCategory = panel
    end

    self.optionsPanel = panel
    self.optionsPanel.ApplyLayout = ApplyLayout
    ApplyLayout()
    self:RefreshOptionsPanel()
end

local function HandleSlashCommand(message)
    local command = strtrim(strlower(message or ""))

    if command == "debug" then
        ChestMailerDB.debug = not ChestMailerDB.debug
        Print(ChestMailerDB.debug and L.debug_on or L.debug_off)
        return
    end

    if command == "settings" or command == "config" or command == "options" then
        ChestMailer:OpenSettings()
        return
    end

    if command == "run" or command == "start" or command == "mail" then
        ChestMailer:StartSession(true)
        return
    end

    if command ~= "" then
        Print(L.invalid_command)
        return
    end

    ChestMailer:OpenSettings()
end

local function OnStaticPopupShow()
    if not IsRelevantPanelVisible() then
        return
    end

    local _, popupType = ChestMailer:FindAutoPopup()
    if popupType == "refund" and IsSendMailVisible() then
        ChestMailer.sessionActive = true
        ChestMailer.waitingForAttachment = false
    end

    ChestMailer:QueueWork(0.02)
end

function ChestMailer:OnEvent(eventName)
    if eventName == "PLAYER_LOGIN" then
        EnsureDB()

        SLASH_CHESTMAILER1 = "/cm"
        SLASH_CHESTMAILER2 = "/chestmailer"
        SlashCmdList.CHESTMAILER = HandleSlashCommand

        self:ResetState()
        self:CreateOptionsPanel()
        hooksecurefunc("StaticPopup_Show", OnStaticPopupShow)
        return
    end

    if eventName == "MAIL_SHOW" or eventName == "MERCHANT_SHOW" then
        self.waitingForAttachment = false
        return
    end

    if eventName == "MAIL_CLOSED" or eventName == "MAIL_SEND_SUCCESS" or eventName == "MAIL_FAILED" or eventName == "MERCHANT_CLOSED" then
        self:ResetState()
        return
    end

    if eventName == "PLAYER_REGEN_ENABLED" then
        if self.resumeAfterCombat and IsRelevantPanelVisible() then
            self.resumeAfterCombat = false
            self:QueueWork(0.05)
        end
        return
    end

    if eventName ~= "MAIL_SEND_INFO_UPDATE" or not IsSendMailVisible() then
        return
    end

    local totalCount, trackedCount = GetAttachmentCounts()
    local totalChanged = totalCount ~= self.lastTotalAttachments
    local trackedChanged = trackedCount ~= self.lastTrackedAttachments

    self.lastTotalAttachments = totalCount
    self.lastTrackedAttachments = trackedCount

    if GetConfig("autoMailFill") and trackedCount > 0 and (trackedChanged or totalChanged) then
        self.sessionActive = true
        self.manualFillSession = false
    end

    if self.sessionActive or totalChanged or trackedChanged then
        self:QueueWork(0.05)
    end
end

ChestMailer:SetScript("OnEvent", function(_, eventName, ...)
    ChestMailer:OnEvent(eventName, ...)
end)

ChestMailer:RegisterEvent("PLAYER_LOGIN")
ChestMailer:RegisterEvent("PLAYER_REGEN_ENABLED")
ChestMailer:RegisterEvent("MAIL_SHOW")
ChestMailer:RegisterEvent("MAIL_CLOSED")
ChestMailer:RegisterEvent("MAIL_SEND_INFO_UPDATE")
ChestMailer:RegisterEvent("MAIL_SEND_SUCCESS")
ChestMailer:RegisterEvent("MAIL_FAILED")
ChestMailer:RegisterEvent("MERCHANT_SHOW")
ChestMailer:RegisterEvent("MERCHANT_CLOSED")
