local ChestMailer = CreateFrame("Frame")
ChestMailer:RegisterEvent("ADDON_LOADED")
ChestMailer:RegisterEvent("MAIL_SEND_SUCCESS")
ChestMailer:RegisterEvent("MAIL_SEND_INFO_UPDATE")

-- Konfiguration
local CHEST_ITEMS = {
    [230721] = true, -- Prized Equipment Chest - die einzige korrekte ID
}

-- Globale Variablen
local mailQueue = {}
local isProcessing = false
local currentRecipient = ""
local confirmationPending = false
local isInitialized = false
local lastMailTime = 0 -- Zeitstempel der letzten gesendeten Mail
local mailFrameVisible = false -- Neue Variable zur Verfolgung des Briefkasten-Status
local isRightClickProcessing = false -- Neue Variable, um mehrfache Rechtsklick-Events zu verhindern
local blockNextPopup = false -- Globale Variable für Popup-Blockierung

-- Hilfsfunktionen
local debugEnabled = false -- Debug-Logging standardmäßig deaktiviert

local function Debug(msg)
    if debugEnabled then
        print("|cFFFF6B6B[ChestMailer]|r " .. msg)
    end
end

local function ToggleDebug()
    debugEnabled = not debugEnabled
    print("|cFFFF6B6B[ChestMailer]|r Debug-Logging " .. (debugEnabled and "aktiviert" or "deaktiviert"))
end

local function GetItemIDFromBagSlot(bag, slot)
    local itemLocation = ItemLocation:CreateFromBagAndSlot(bag, slot)
    if itemLocation and itemLocation:IsValid() then
        return C_Item.GetItemID(itemLocation)
    end
    
    -- Fallback zur alten Methode
    local itemInfo = C_Container.GetContainerItemInfo(bag, slot)
    return itemInfo and itemInfo.itemID
end

local function FindChestItems()
    local chests = {}
    for bag = 0, 4 do
        local numSlots = C_Container.GetContainerNumSlots(bag)
        if numSlots and numSlots > 0 then
            for slot = 1, numSlots do
                local itemID = GetItemIDFromBagSlot(bag, slot)
                if itemID then
                    Debug("Debug: Bag " .. bag .. " Slot " .. slot .. " ItemID: " .. itemID)
                    if CHEST_ITEMS[itemID] then
                        local itemInfo = C_Container.GetContainerItemInfo(bag, slot)
                        if itemInfo then
                            table.insert(chests, {
                                bag = bag, 
                                slot = slot, 
                                count = itemInfo.stackCount or 1,
                                itemID = itemID
                            })
                            Debug("Chest gefunden: ItemID " .. itemID .. " in Bag " .. bag .. " Slot " .. slot)
                        end
                    end
                end
            end
        end
    end
    return chests
end

-- Verbesserte CanSendMail-Funktion mit zusätzlichen Checks und weniger Spam
local canSendMailLastResult = false
local canSendMailLastCheck = 0
local canSendMailDebugThrottle = 5 -- Sekunden zwischen Debug-Meldungen

local function CanSendMail()
    -- Grundlegende Prüfung, ob wir überhaupt in der Mail-UI sind
    if not mailFrameVisible then
        return false
    end

    -- Grundlegende Prüfung, ob der Briefkasten geöffnet ist
    if not (MailFrame and MailFrame:IsShown() and SendMailFrame and SendMailFrame:IsShown()) then
        -- Debug-Meldung nur bei Änderung oder nach Throttle-Zeit ausgeben
        local currentTime = GetTime()
        if canSendMailLastResult ~= false and (currentTime - canSendMailLastCheck) > canSendMailDebugThrottle then
            Debug("Briefkasten UI nicht vollständig geöffnet")
            canSendMailLastCheck = currentTime
        end
        canSendMailLastResult = false
        return false
    end
    
    -- Prüfen, ob der Empfänger eingegeben wurde
    local recipient = SendMailNameEditBox:GetText()
    if not recipient or recipient == "" then
        -- Debug-Meldung nur bei Änderung oder nach Throttle-Zeit ausgeben
        local currentTime = GetTime()
        if canSendMailLastResult ~= false and (currentTime - canSendMailLastCheck) > canSendMailDebugThrottle then
            Debug("Kein Empfänger angegeben")
            canSendMailLastCheck = currentTime
        end
        canSendMailLastResult = false
        return false
    end
    
    -- Prüfen, ob wir genug Gold für Porto haben
    if GetSendMailPrice() > GetMoney() then
        local currentTime = GetTime()
        if canSendMailLastResult ~= false and (currentTime - canSendMailLastCheck) > canSendMailDebugThrottle then
            Debug("Nicht genug Gold für Porto")
            canSendMailLastCheck = currentTime
        end
        canSendMailLastResult = false
        return false
    end
    
    -- Prüfen, ob gerade ein Item aufgenommen ist (was Versand blockieren würde)
    if CursorHasItem() then
        local currentTime = GetTime()
        if canSendMailLastResult ~= false and (currentTime - canSendMailLastCheck) > canSendMailDebugThrottle then
            Debug("Item auf Cursor - kann Mail nicht senden")
            canSendMailLastCheck = currentTime
        end
        canSendMailLastResult = false
        return false
    end
    
    -- Alle Checks bestanden
    if canSendMailLastResult ~= true then
        Debug("Mail-System bereit")
    end
    canSendMailLastResult = true
    return true
end

-- Verbesserte AutoConfirmPopups-Funktion für zuverlässige Popup-Bestätigung
local function AutoConfirmPopups()
    local popupFound = false
    
    -- Durchsuche alle möglichen PopUps
    for i = 1, 4 do
        local popup = _G["StaticPopup" .. i]
        if popup and popup:IsShown() then
            local popupType = popup.which
            -- Überspringe Popups ohne Typ
            if not popupType then
                -- Nächste Iteration
            else
                -- Überspringe PVP-bezogene Popups
                local isPvpPopup = (popupType == "AREA_SPIRIT_HEAL" or 
                                   popupType == "DEATH" or 
                                   popupType:find("PVP") or 
                                   popupType:find("BATTLEFIELD"))
                
                if not isPvpPopup then
                    -- Hole den Popup-Text
                    local popupText = popup.text and popup.text:GetText() or ""
                    
                    -- Wir bestätigen ALLE Popups, die mit Mail oder Kisten zu tun haben könnten
                    if popupType:find("MAIL") or 
                       popupType:find("DELETE") or 
                       popupType:find("CONFIRM") or 
                       popupType:find("USE") or
                       popupType:find("ITEM") or
                       popupText:find("non%-refundable") or 
                       popupText:find("Prized") or
                       popupText:find("Equipment") or
                       popupText:find("Chest") or
                       blockNextPopup then  -- Wenn wir explizit Popups blockieren
                        
                        Debug("Popup gefunden: " .. popupType .. " - Text: " .. popupText)
                        popupFound = true
                        
                        -- Klicke den ersten (OK/Bestätigen) Button
                        if popup.button1 and popup.button1:IsShown() then
                            Debug("Popup automatisch bestätigt: " .. popupType)
                            popup.button1:Click()
                            
                            -- Kein Timer mehr hier - wir verlassen sofort die Funktion
                            -- nach dem ersten gefundenen Popup
                            return true
                        end
                    end
                end
            end
        end
    end
    
    return popupFound
end

-- Konstante für maximale Anzahl von Items pro Mail
local MAX_ITEMS_PER_MAIL = 7

-- Event-Handler für Mail-Frame
local mailFrameWatcher = CreateFrame("Frame")
mailFrameWatcher:RegisterEvent("MAIL_SHOW")
mailFrameWatcher:RegisterEvent("MAIL_CLOSED")
mailFrameWatcher:RegisterEvent("PLAYER_ENTERING_WORLD")

mailFrameWatcher:SetScript("OnEvent", function(self, event, ...)
    if event == "MAIL_SHOW" then
        mailFrameVisible = true
        Debug("Briefkasten geöffnet - Mail-Status aktiv")
    elseif event == "MAIL_CLOSED" then
        mailFrameVisible = false
        isProcessing = false -- Zurücksetzen bei Schließen
        mailQueue = {} -- Leere die Queue bei Schließen
        Debug("Briefkasten geschlossen - Mail-Status zurückgesetzt")
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Zurücksetzen des Mail-Status beim Zonenwechsel
        mailFrameVisible = false
        isProcessing = false
        mailQueue = {}
        Debug("Zonenübergang - Mail-Status zurückgesetzt")
    end
end)

-- Funktion zum Starten des Mail-Prozesses - verbesserte Version
local function StartMailProcess(forceStart)
    -- Debug-Information mit Details
    Debug("StartMailProcess aufgerufen - Force: " .. tostring(forceStart or false))
    
    -- Alle Popups sofort bestätigen
    AutoConfirmPopups()
    
    -- Prüfe ob der Briefkasten offen ist
    if not CanSendMail() then
        if mailFrameVisible then
            Debug("Briefkasten ist zwar offen, aber noch nicht bereit - warte kurz")
            C_Timer.After(0.2, function() 
                StartMailProcess(forceStart) 
            end)
            return false
        else
            Debug("Öffne zuerst einen Briefkasten!")
            return false
        end
    end
    
    -- Prüfe ob ein Empfänger eingetragen ist
    local recipient = SendMailNameEditBox:GetText()
    if not recipient or recipient == "" then
        Debug("Bitte Empfänger eingeben!")
        return false
    end
    
    -- Suche nach Kisten im Inventar
    local allChests = FindChestItems()
    if #allChests == 0 then
        Debug("Keine Prized Equipment Chests gefunden!")
        return false
    end
    
    Debug(string.format("Gefunden: %d Kisten zum Einfügen", #allChests))
    
    -- Verarbeitung nur starten wenn nicht bereits aktiv oder explizit angefordert
    if isProcessing and not forceStart then
        Debug("Versand läuft bereits - überspringe StartMailProcess")
        return false
    end
    
    -- Setze isProcessing, damit andere Funktionen nicht gleichzeitig starten
    isProcessing = true
    
    -- Mail-UI zurücksetzen - Leere alle Slots
    for i = 1, ATTACHMENTS_MAX_SEND do
        if GetSendMailItem(i) then
            ClickSendMailItemButton(i)
            if CursorHasItem() then
                ClearCursor()
            end
        end
    end
    
    -- Warte kurz, bis die UI bereit ist - Optimiert mit kürzerer Verzögerung
    C_Timer.After(0.05, function()
        -- Alle Popups erneut bestätigen
        AutoConfirmPopups()
        
        -- Aktualisiere die Liste der Kisten für den Fall, dass sich etwas geändert hat
        local chests = FindChestItems()
        if #chests == 0 then
            Debug("Keine Kisten mehr gefunden!")
            isProcessing = false
            return
        end
        
        -- Setze die Queue und starte den Prozess
        currentRecipient = recipient
        mailQueue = chests
        confirmationPending = false
        
        Debug(string.format("Starte das Einfügen von %d Kisten zu Mail an %s", #mailQueue, recipient))
        
        -- Direkte synchrone Verarbeitung für maximale Geschwindigkeit
        local insertedCount = 0
        
        -- Einfügen aller Kisten in einem Rutsch
        for i = 1, math.min(MAX_ITEMS_PER_MAIL, #mailQueue) do
            local chest = mailQueue[i]
            if chest then
                -- Prüfe, ob es wirklich eine Kiste ist
                local itemID = GetItemIDFromBagSlot(chest.bag, chest.slot)
                if itemID and CHEST_ITEMS[itemID] then
                    -- Item aufnehmen und in Mail einfügen
                    C_Container.PickupContainerItem(chest.bag, chest.slot)
                    if CursorHasItem() then
                        ClickSendMailItemButton(i)
                        insertedCount = insertedCount + 1
                    end
                end
            end
        end
        
        Debug("BATCH EINGEFÜGT: " .. insertedCount .. " Kisten wurden in die Mail eingefügt!")
        
        -- Mail-Betreff setzen, falls noch nicht gesetzt
        if not SendMailSubjectEditBox:GetText() or SendMailSubjectEditBox:GetText() == "" then
            SendMailSubjectEditBox:SetText("Prized Equipment Chests")
        end
        
        -- Status zurücksetzen
        isProcessing = false
    end)
    
    return true
end

-- VERBESSERTE Funktion zum schnellen Einfügen aller Kisten in einem Rutsch
local function ProcessMailGroup()
    -- Prüfe ob gerade ein Versand läuft
    if isProcessing then
        Debug("Mail-Prozess bereits aktiv - warte auf Abschluss")
        return
    end
    
    -- Erweiterte Prüfung ob der Briefkasten geöffnet ist
    if not CanSendMail() then
        if mailFrameVisible then
            Debug("FEHLER: Briefkasten UI nicht bereit! Warte kurz...")
            C_Timer.After(0.2, ProcessMailGroup)
            return
        else
            Debug("FEHLER: Kein Briefkasten geöffnet!")
            mailQueue = {}
            isProcessing = false
            return
        end
    end
    
    -- Prüfe ob die Queue leer ist
    if #mailQueue == 0 then
        Debug("Keine Kisten gefunden - nichts zum Einfügen")
        isProcessing = false
        return
    end
    
    isProcessing = true
    Debug("MAIL-PROZESS GESTARTET - " .. #mailQueue .. " Kisten werden verarbeitet")
    
    -- Mail-Fenster leeren für einen sauberen Start
    for k = 1, ATTACHMENTS_MAX_SEND do
        if GetSendMailItem(k) then
            ClickSendMailItemButton(k)
            if CursorHasItem() then
                ClearCursor()
            end
        end
    end
    
    -- Bestätige alle Popups
    AutoConfirmPopups()
    
    -- Kurze Verzögerung, dann Kisten einfügen
    C_Timer.After(0.1, function()
        Debug(string.format("Füge bis zu %d Kisten in die Mail ein", math.min(MAX_ITEMS_PER_MAIL, #mailQueue)))
        
        -- NEUE FUNKTION: Synchrones Einfügen aller Kisten auf einmal
        local function InsertAllChestsAtOnce()
            -- Bestätige alle Popups
            AutoConfirmPopups()
            
            -- Zähle erfolgreich eingefügte Items
            local insertedCount = 0
            
            -- Einfügen aller Kisten in einem Rutsch
            for i = 1, math.min(MAX_ITEMS_PER_MAIL, #mailQueue) do
                local chest = mailQueue[i]
                if chest then
                    -- Prüfe, ob es wirklich eine Kiste ist
                    local itemID = GetItemIDFromBagSlot(chest.bag, chest.slot)
                    if itemID and CHEST_ITEMS[itemID] then
                        -- Item aufnehmen und in Mail einfügen
                        C_Container.PickupContainerItem(chest.bag, chest.slot)
                        if CursorHasItem() then
                            ClickSendMailItemButton(i)
                            insertedCount = insertedCount + 1
                        end
                    end
                end
            end
            
            Debug("BATCH EINGEFÜGT: " .. insertedCount .. " Kisten wurden in die Mail eingefügt!")
            
            -- Kurze Verzögerung, dann Mail-Betreff setzen und Status zurücksetzen
            C_Timer.After(0.1, function()
                -- Bestätige alle Popups ein letztes Mal
                AutoConfirmPopups()
                
                -- Mail-Betreff setzen, falls noch nicht gesetzt
                if not SendMailSubjectEditBox:GetText() or SendMailSubjectEditBox:GetText() == "" then
                    SendMailSubjectEditBox:SetText("Prized Equipment Chests")
                end
                
                Debug("Alle Kisten wurden in die Mail eingefügt! VERSAND BEREIT!")
                isProcessing = false
            end)
        end
        
        -- OPTIMIERTE SEQUENTIELLE METHODE mit deutlich kürzeren Verzögerungen
        local function InsertChestsSequentially(index)
            -- Bestätige alle Popups
            AutoConfirmPopups()
            
            -- Prüfe, ob wir fertig sind
            if index > MAX_ITEMS_PER_MAIL or index > #mailQueue then
                -- Prozess abschließen
                C_Timer.After(0.05, function()
                    Debug("Alle Kisten wurden in die Mail eingefügt! VERSAND BEREIT!")
                    isProcessing = false
                    
                    -- Mail-Betreff setzen, falls noch nicht gesetzt
                    if not SendMailSubjectEditBox:GetText() or SendMailSubjectEditBox:GetText() == "" then
                        SendMailSubjectEditBox:SetText("Prized Equipment Chests")
                    end
                end)
                return
            end
            
            -- Nimm die nächste Kiste
            local chest = mailQueue[index]
            if not chest then
                -- Keine weitere Kiste verfügbar
                InsertChestsSequentially(index + 1)
                return
            end
            
            -- Prüfe, ob es wirklich eine Kiste ist
            local itemID = GetItemIDFromBagSlot(chest.bag, chest.slot)
            if not itemID or not CHEST_ITEMS[itemID] then
                -- Kein gültiges Item, weiter zum nächsten
                InsertChestsSequentially(index + 1)
                return
            end
            
            -- Debug: Zeige an, welche Kiste jetzt eingefügt wird
            Debug("FÜGE EIN: Kiste #" .. index .. " aus Bag " .. chest.bag .. " Slot " .. chest.slot)
            
            -- Item aufnehmen und in Mail einfügen
            C_Container.PickupContainerItem(chest.bag, chest.slot)
            
            -- Kurz warten und dann in Slot einfügen - DEUTLICH KÜRZERE VERZÖGERUNG
            C_Timer.After(0.02, function()
                -- Nochmal Popups bestätigen
                AutoConfirmPopups()
                
                if CursorHasItem() then
                    -- In den entsprechenden Slot einfügen
                    ClickSendMailItemButton(index)
                    
                    -- Kurz warten und mit nächstem Item fortfahren - DEUTLICH KÜRZERE VERZÖGERUNG
                    C_Timer.After(0.02, function()
                        AutoConfirmPopups()
                        InsertChestsSequentially(index + 1)
                    end)
                else
                    -- Item konnte nicht aufgenommen werden, mit nächstem fortfahren
                    Debug("FEHLER: Konnte Item nicht aufnehmen! Weiter mit nächstem...")
                    InsertChestsSequentially(index + 1)
                end
            end)
        end
        
        -- Verwende die neue synchrone Methode für maximale Geschwindigkeit
        InsertAllChestsAtOnce()
        
        -- Verwende die alte sequentielle Methode als Fallback
        -- InsertChestsSequentially(1)
    end)
end

-- Original-Funktion bleibt als Fallback für alte Funktionalität
local function ProcessMailQueue()
    -- Zur neuen Methode wechseln
    Debug("ProcessMailQueue aufgerufen - verwende neue Batch-Versendung")
    ProcessMailGroup()
end

-- Event Handler
ChestMailer:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        local addonName = ...
        if addonName == "ChestMailer" then
            Debug("Addon geladen! /cm help für Hilfe")
            -- Reduzierte Anzahl von Initialisierungsversuchen
            C_Timer.After(0.5, function()
                HookItemButtons()
            end)
            C_Timer.After(1.5, function()
                HookItemButtons()
                isInitialized = true
                Debug("Item-Hooks aktiviert! Rechtsklick auf Chest zum Einfügen.")
            end)
        end
    elseif event == "MAIL_SEND_SUCCESS" then
        lastMailTime = GetTime()
        isProcessing = false
        confirmationPending = false
        Debug("Mail erfolgreich versendet!")
        
        -- Zurücksetzen von Statusvariablen
        mailQueue = {}
    elseif event == "MAIL_SEND_INFO_UPDATE" then
        -- Dieses Event wird ausgelöst, wenn sich der Status der Mail-UI ändert
        -- (z.B. wenn Items hinzugefügt oder entfernt werden)
        
        -- Wir können dieses Event nutzen, um sofort auf UI-Änderungen zu reagieren
        -- statt Timer zu verwenden
        
        if isProcessing and mailFrameVisible then
            -- Bestätige alle Popups sofort
            AutoConfirmPopups()
            
            -- Prüfe, ob wir mit dem Einfügen fertig sind
            local allAttached = true
            for i = 1, math.min(MAX_ITEMS_PER_MAIL, #mailQueue) do
                if not GetSendMailItem(i) then
                    allAttached = false
                    break
                end
            end
            
            -- Wenn alle Items eingefügt sind, setzen wir den Status zurück
            if allAttached then
                Debug("EVENT: Alle Items wurden eingefügt!")
                
                -- Mail-Betreff setzen, falls noch nicht gesetzt
                if not SendMailSubjectEditBox:GetText() or SendMailSubjectEditBox:GetText() == "" then
                    SendMailSubjectEditBox:SetText("Prized Equipment Chests")
                end
                
                -- Status zurücksetzen
                isProcessing = false
            end
        end
    end
end)

-- Verbesserte Item Button Hooks - fügt alle Kisten auf einmal ein
function HookItemButtons()
    Debug("HOOKING: Rechtsklick-Handler werden eingerichtet...")
    
    -- Gemeinsame Funktion für das Einfügen aller Kisten
    local function InsertAllChests()
        -- Verhindern mehrfacher Ausführungen
        if isRightClickProcessing then
            Debug("SCHUTZ: Rechtsklick wird bereits verarbeitet!")
            return false
        end
        
        isRightClickProcessing = true
        Debug("RECHTSKLICK ERKANNT! Füge alle Kisten in die Mail ein...")
        
        -- Prüfe ob der Briefkasten offen ist
        if not mailFrameVisible then
            Debug("FEHLER: Briefkasten ist nicht geöffnet!")
            isRightClickProcessing = false
            return false
        end
        
        -- Prüfe ob ein Empfänger eingetragen ist
        local recipient = SendMailNameEditBox:GetText()
        if not recipient or recipient == "" then
            Debug("FEHLER: Kein Empfänger eingetragen - gib erst einen Empfänger ein!")
            isRightClickProcessing = false
            return false
        end
        
        -- Alle Kisten finden
        local allChests = FindChestItems()
        if #allChests == 0 then
            Debug("FEHLER: Keine Kisten gefunden - nichts zum Einfügen")
            isRightClickProcessing = false
            return false
        end
        
        Debug("ERFOLG: " .. #allChests .. " Kisten zum Einfügen gefunden!")
        
        -- Setze die Queue mit allen gefundenen Kisten
        mailQueue = allChests
        currentRecipient = recipient
        
        -- Starte den Einfügeprozess mit der optimierten Methode
        -- Mail-Fenster leeren für einen sauberen Start
        for k = 1, ATTACHMENTS_MAX_SEND do
            if GetSendMailItem(k) then
                ClickSendMailItemButton(k)
                if CursorHasItem() then
                    ClearCursor()
                end
            end
        end
        
        -- Bestätige alle Popups
        AutoConfirmPopups()
        
        -- Kurze Verzögerung für UI-Update
        C_Timer.After(0.05, function()
            -- Direkte synchrone Verarbeitung für maximale Geschwindigkeit
            local insertedCount = 0
            
            -- Einfügen aller Kisten in einem Rutsch
            for i = 1, math.min(MAX_ITEMS_PER_MAIL, #mailQueue) do
                local chest = mailQueue[i]
                if chest then
                    -- Prüfe, ob es wirklich eine Kiste ist
                    local itemID = GetItemIDFromBagSlot(chest.bag, chest.slot)
                    if itemID and CHEST_ITEMS[itemID] then
                        -- Item aufnehmen und in Mail einfügen
                        C_Container.PickupContainerItem(chest.bag, chest.slot)
                        if CursorHasItem() then
                            ClickSendMailItemButton(i)
                            insertedCount = insertedCount + 1
                        end
                    end
                end
            end
            
            Debug("BATCH EINGEFÜGT: " .. insertedCount .. " Kisten wurden in die Mail eingefügt!")
            
            -- Mail-Betreff setzen, falls noch nicht gesetzt
            if not SendMailSubjectEditBox:GetText() or SendMailSubjectEditBox:GetText() == "" then
                SendMailSubjectEditBox:SetText("Prized Equipment Chests")
            end
            
            -- Nach einer kurzen Verzögerung zurücksetzen
            C_Timer.After(0.1, function()
                isRightClickProcessing = false
                isProcessing = false
            end)
        end)
        
        return true
    end
    
    -- NEUE METHODE: Hook für alle Bag-Slot-Buttons
    local function HookBagSlotButton(button)
        if button and not button.ChestMailerHooked then
            button:HookScript("OnClick", function(self, mouseButton)
                if mouseButton == "RightButton" then
                    Debug("RECHTSKLICK auf Bag-Slot erkannt - Prüfe auf Kiste...")
                    blockNextPopup = true
                    
                    -- Versuche Item ID zu bekommen
                    local bag, slot
                    if self.GetBagID and self.GetID then
                        bag = self:GetBagID() or 0
                        slot = self:GetID() or 0
                    else
                        -- Fallback für andere Button-Typen
                        if ContainerFrame1 and ContainerFrame1:IsVisible() then
                            for b = 0, 4 do
                                for s = 1, C_Container.GetContainerNumSlots(b) or 0 do
                                    local itemID = GetItemIDFromBagSlot(b, s)
                                    if itemID and CHEST_ITEMS[itemID] then
                                        bag = b
                                        slot = s
                                        break
                                    end
                                end
                                if bag then break end
                            end
                        end
                    end
                    
                    local itemID
                    if bag and slot then
                        itemID = GetItemIDFromBagSlot(bag, slot)
                    end
                    
                    -- Wenn wir eine Kiste erkennen oder generell Kisten im Inventar haben
                    if (itemID and CHEST_ITEMS[itemID]) or #FindChestItems() > 0 then
                        Debug("KISTE ERKANNT! Verarbeite alle Kisten mit AUTO-VERSAND...")
                        
                        -- Verzögerung erhöht für bessere Zuverlässigkeit
                        C_Timer.After(0.2, function()
                            InsertAllChests()
                            blockNextPopup = false
                        end)
                        
                        return true
                    else
                        blockNextPopup = false
                    end
                end
            end)
            button.ChestMailerHooked = true
            Debug("HOOK GESETZT für Button: " .. (button:GetName() or "Unbenannt"))
        end
    end
    
    -- Hook alle möglichen Container-Frames (sowohl alt als auch neu)
    
    -- 1. Alte UI Container-Frames
    for i = 1, NUM_CONTAINER_FRAMES or 13 do
        local container = _G["ContainerFrame" .. i]
        if container then
            for j = 1, MAX_CONTAINER_ITEMS or 36 do
                local button = _G["ContainerFrame" .. i .. "Item" .. j]
                if button then
                    HookBagSlotButton(button)
                end
            end
        end
    end
    
    -- 2. Neue UI: Combined Bags
    if ContainerFrameCombinedBags then
        Debug("NEUE UI erkannt: Combined Bags werden gehooked...")
        for i = 1, 200 do  -- Großzügige Anzahl für alle möglichen Slots
            local button = _G["ContainerFrameCombinedBagsItem" .. i]
            if button then
                HookBagSlotButton(button)
            end
        end
    end
    
    -- 3. Neue UI: Einzelne Bags
    for bagID = 0, 4 do
        local bagName = C_Container.GetBagName and C_Container.GetBagName(bagID) or ("Bag" .. bagID)
        Debug("Versuche Bag zu hooken: " .. bagName)
        
        -- Retail WoW 10.x+ Style
        if ContainerFrameItemButton_OnModifiedClick then
            hooksecurefunc("ContainerFrameItemButton_OnModifiedClick", function(self, button)
                if button == "RightButton" and mailFrameVisible then
                    local itemID = GetItemIDFromBagSlot(self:GetBagID() or 0, self:GetID() or 0)
                    if itemID and CHEST_ITEMS[itemID] then
                        Debug("KISTE PER HOOK ERKANNT! Starte Einfügen...")
                        InsertAllChests()
                        return true
                    end
                end
            end)
            Debug("ContainerFrameItemButton_OnModifiedClick erfolgreich gehooked!")
        end
    end
    
    -- 4. Direkte Hook-Methode für moderne UIs
    if C_Container and C_Container.GetContainerItemID then
        Debug("DIREKTE HOOK-METHODE für moderne UIs aktiviert")
        
        -- Funktion zum Erkennen von Rechtsklicks auf Kisten
        local function IsChestRightClick(self, button)
            if button == "RightButton" and mailFrameVisible then
                local bag, slot
                
                -- Versuche verschiedene Methoden, um bag/slot zu bekommen
                if self.GetBagID and self.GetID then
                    bag = self:GetBagID()
                    slot = self:GetID()
                elseif self.bagID and self.slotID then
                    bag = self.bagID
                    slot = self.slotID
                elseif self.bag and self.slot then
                    bag = self.bag
                    slot = self.slot
                end
                
                if bag and slot then
                    local itemID = GetItemIDFromBagSlot(bag, slot)
                    Debug("Rechtsklick auf Bag " .. bag .. " Slot " .. slot .. " ItemID: " .. (itemID or "nil"))
                    
                    if itemID and CHEST_ITEMS[itemID] then
                        Debug("KISTE PER DIREKTEM HOOK ERKANNT! Starte Einfügen...")
                        C_Timer.After(0.1, InsertAllChests)
                        return true
                    end
                else
                    -- Wenn wir keine spezifische Kiste identifizieren können, 
                    -- aber Kisten im Inventar haben, trotzdem einfügen
                    local chests = FindChestItems()
                    if #chests > 0 and mailFrameVisible then
                        Debug("Rechtsklick mit Kisten im Inventar - Starte Einfügen...")
                        C_Timer.After(0.1, InsertAllChests)
                        return true
                    end
                end
            end
            return false
        end
        
        -- Hook für ContainerFrameItemButton_OnClick
        if ContainerFrameItemButton_OnClick then
            hooksecurefunc("ContainerFrameItemButton_OnClick", function(self, button)
                IsChestRightClick(self, button)
            end)
            Debug("ContainerFrameItemButton_OnClick erfolgreich gehooked!")
        end
        
        -- Hook für HandleModifiedItemClick
        if HandleModifiedItemClick then
            hooksecurefunc("HandleModifiedItemClick", function(itemLink, itemLocation)
                if not mailFrameVisible then return end
                
                -- Versuche die ItemID aus dem Link zu extrahieren
                local itemID = itemLink and tonumber(itemLink:match("item:(%d+)"))
                if itemID and CHEST_ITEMS[itemID] then
                    Debug("KISTE AUS ITEM-LINK ERKANNT! Starte Einfügen...")
                    C_Timer.After(0.1, InsertAllChests)
                end
            end)
            Debug("HandleModifiedItemClick erfolgreich gehooked!")
        end
    end
    
    Debug("ALLE HOOKS GESETZT! Rechtsklick auf eine Kiste fügt ALLE Kisten in die Mail ein!")
end

-- Verbesserte StaticPopup_Show Hook
local originalStaticPopupShow = StaticPopup_Show
StaticPopup_Show = function(which, ...)
    Debug("StaticPopup_Show aufgerufen: " .. (which or "nil") .. " - blockNextPopup: " .. tostring(blockNextPopup))
    
    -- Wenn wir gerade ein Popup blockieren wollen
    if blockNextPopup then
        Debug("Popup blockiert: " .. (which or "nil"))
        return nil -- Popup wird nicht gezeigt
    end
    
    -- Spezifische Popup-Typen für Chest-Items blockieren
    if which and (which:find("USE_ITEM_CONFIRM") or which:find("CONFIRM_LOOT_ROLL")) then
        -- Prüfen ob es sich um unsere Chests handelt
        local chests = FindChestItems()
        for _, chest in chests do
            local itemInfo = C_Container.GetContainerItemInfo(chest.bag, chest.slot)
            if itemInfo and itemInfo.itemID and CHEST_ITEMS[itemInfo.itemID] then
                Debug("Chest-Popup automatisch blockiert - starte Mail-Prozess...")
                StartMailProcess()
                return nil -- Popup wird nicht gezeigt
            end
        end
    end
    
    -- Für alle anderen Popups: normal anzeigen
    return originalStaticPopupShow(which, ...)
end

-- Alternative: Direkter Hook auf UseContainerItem
local originalUseContainerItem = UseContainerItem
UseContainerItem = function(bagID, slot, ...)
    local itemID = GetItemIDFromBagSlot(bagID, slot)
    
    if itemID and CHEST_ITEMS[itemID] then
        Debug("UseContainerItem für Chest abgefangen - starte Mail-Prozess statt Item zu benutzen")
        StartMailProcess()
        return -- Item wird nicht benutzt
    end
    
    -- Für alle anderen Items: normal verwenden
    return originalUseContainerItem(bagID, slot, ...)
end

-- Frame für automatische Popup-Behandlung
local popupHandler = CreateFrame("Frame")
popupHandler:RegisterEvent("ADDON_LOADED")

-- Timer für Popup-Überwachung
local popupCheckTimer = nil

-- Variable für Popup-Überwachungs-Debounce
local lastPopupCheck = 0
local popupCheckInterval = 0.5 -- Nur alle 0.5 Sekunden überprüfen

local function CheckAndHandlePopups()
    for i = 1, 4 do
        local popup = _G["StaticPopup" .. i]
        if popup and popup:IsShown() then
            local popupType = popup.which
            
            -- Prüfen ob Popup existiert
            if not popupType then
                Debug("Popup ohne Typ gefunden - ignoriere")
                return false
            end
            
            -- Hole den Text des Popups
            local popupText = popup.text and popup.text:GetText() or ""
            
            Debug("Popup erkannt: " .. popupType .. " - Text: " .. popupText)
            
            -- IMMER Popups bestätigen, die den Mail-Prozess blockieren könnten
            if popupType:find("MAIL") or 
               popupType:find("CONFIRM") or 
               popupType:find("USE_ITEM") or
               popupText:find("non%-refundable") or
               popupText:find("Prized Equipment") or
               popupText:find("[Ee]quipment [Cc]hest") or  -- Auch varianten abdecken
               popupText:find("[Pp]rized") then
                
                Debug("Mail-relevantes Popup gefunden - verarbeite...")
                
                -- Bei allen Mail-bezogenen Popups OK klicken
                if popup.button1 and popup.button1:IsEnabled() then
                    Debug("Bestätige Mail-Popup: " .. popupType)
                    popup.button1:Click()
                    
                    -- Kurze Verzögerung und prüfen, ob Mail-Prozess läuft
                    C_Timer.After(0.1, function()
                        if isProcessing then
                            Debug("Mail-Prozess läuft bereits")
                        else
                            Debug("Starte/Fortsetze Mail-Prozess nach Popup")
                            -- Versuche Mail-Prozess fortzusetzen
                            ProcessMailGroup()
                        end
                    end)
                    
                    return true
                end
            end
        end
    end
    return false
end

-- Event Handler für Popup-Überwachung mit optimierten Timern und reduzierter Häufigkeit
popupHandler:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        local addonName = ...
        if addonName == "ChestMailer" then
            -- Starte Popup-Überwachung mit vernünftigem Intervall
            if popupCheckTimer then
                popupCheckTimer:Cancel()
            end
            
            -- Langsamere Überprüfung, um Spam zu reduzieren
            popupCheckTimer = C_Timer.NewTicker(0.2, function()
                -- Nur prüfen, wenn Briefkasten offen ist oder ein Mail-Prozess läuft
                if mailFrameVisible or isProcessing then
                    CheckAndHandlePopups()
                end
            end)
            
            Debug("Verbesserte Popup-Überwachung gestartet - nur aktiv bei geöffnetem Briefkasten")
        end
    end
end)

-- Event für Bag Updates und späte Hooks
local hookFrame = CreateFrame("Frame")
hookFrame:RegisterEvent("BAG_UPDATE_DELAYED")
hookFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
hookFrame:RegisterEvent("ADDON_LOADED")

hookFrame:SetScript("OnEvent", function(self, event, ...)
    if event == "BAG_UPDATE_DELAYED" or event == "PLAYER_ENTERING_WORLD" then
        C_Timer.After(0.5, HookItemButtons)
    end
end)

-- Slash Commands
SLASH_CHESTMAILER1 = "/chestmailer"
SLASH_CHESTMAILER2 = "/cm"
SlashCmdList["CHESTMAILER"] = function(msg)
    local cmd = string.lower(msg or "")
    
    if cmd == "help" or cmd == "" then
        print("|cFFFF6B6B=== ChestMailer Hilfe ===|r")
        print("|cFFFFFF00Verwendung:|r")
        print("1. Öffne einen Briefkasten")
        print("2. Gib den Empfänger ein")
        print("3. Rechtsklick auf eine Prized Equipment Chest")
        print("4. Alle Kisten werden automatisch in den Brief eingefügt")
        print("5. Klicke selbst auf 'Senden', wenn du fertig bist")
        print("|cFFFFFF00Neu: Stapelverarbeitung!|r")
        print("Es werden automatisch bis zu 7 Kisten pro Mail eingefügt")
        print("|cFFFFFF00Befehle:|r")
        print("/cm help - Zeigt diese Hilfe")
        print("/cm count - Zählt Kisten im Inventar")
        print("/cm send - Startet Einfügen (ohne Klick)")
        print("/cm hook - Versucht Item-Hooks erneut zu setzen")
        print("/cm debug - Zeigt alle Items in Bags")
        print("/cm quiet - Schaltet Debug-Meldungen ein/aus")
        print("/cms - Direktes Einfügen (Kurzbefehl)")
    elseif cmd == "count" then
        local chests = FindChestItems()
        Debug(string.format("Gefunden: %d Prized Equipment Chests", #chests))
        for i, chest in ipairs(chests) do
            Debug(string.format("Chest %d: ItemID %d in Bag %d Slot %d", i, chest.itemID, chest.bag, chest.slot))
        end
    elseif cmd == "send" then
        StartMailProcess(true)
    elseif cmd == "hook" then
        HookItemButtons()
        Debug("Item-Hooks wurden erneut gesetzt")
    elseif cmd == "debug" then
        Debug("=== Debug: Alle Items in Bags ===")
        for bag = 0, 4 do
            local numSlots = C_Container.GetContainerNumSlots(bag)
            if numSlots and numSlots > 0 then
                Debug("Bag " .. bag .. " hat " .. numSlots .. " Slots")
                for slot = 1, numSlots do
                    local itemID = GetItemIDFromBagSlot(bag, slot)
                    if itemID then
                        local itemName = C_Item.GetItemNameByID(itemID)
                        Debug("  Slot " .. slot .. ": ItemID " .. itemID .. " (" .. (itemName or "Unknown") .. ")")
                    end
                end
            end
        end
    elseif cmd == "quiet" or cmd == "toggle" then
        ToggleDebug()
    else
        Debug("Unbekannter Befehl. Verwende /cm help")
    end
end

-- Zusätzlicher Slash-Befehl für schnelles Einfügen aller Kisten
SLASH_CHESTMAILER3 = "/cms"
SlashCmdList["CHESTMAILER3"] = function(msg)
    Debug("Füge alle Kisten in die Mail ein...")
    
    -- Prüfe ob der Briefkasten offen ist
    if not mailFrameVisible then
        Debug("Briefkasten ist nicht geöffnet!")
        return
    end
    
    -- Prüfe ob ein Empfänger eingetragen ist
    local recipient = SendMailNameEditBox:GetText()
    if not recipient or recipient == "" then
        Debug("Kein Empfänger eingetragen - gib erst einen Empfänger ein!")
        return
    end
    
    -- Finde alle Kisten
    local allChests = FindChestItems()
    if #allChests == 0 then
        Debug("Keine Kisten gefunden!")
        return
    end
    
    -- Mail-Fenster leeren für einen sauberen Start
    for k = 1, ATTACHMENTS_MAX_SEND do
        if GetSendMailItem(k) then
            ClickSendMailItemButton(k)
            if CursorHasItem() then
                ClearCursor()
            end
        end
    end
    
    -- Bestätige alle Popups
    AutoConfirmPopups()
    
    -- Kurze Verzögerung für UI-Update
    C_Timer.After(0.05, function()
        -- Setze die Queue mit allen gefundenen Kisten
        mailQueue = allChests
        currentRecipient = recipient
        isProcessing = true
        
        -- Direkte synchrone Verarbeitung für maximale Geschwindigkeit
        local insertedCount = 0
        
        -- Einfügen aller Kisten in einem Rutsch
        for i = 1, math.min(MAX_ITEMS_PER_MAIL, #mailQueue) do
            local chest = mailQueue[i]
            if chest then
                -- Prüfe, ob es wirklich eine Kiste ist
                local itemID = GetItemIDFromBagSlot(chest.bag, chest.slot)
                if itemID and CHEST_ITEMS[itemID] then
                    -- Item aufnehmen und in Mail einfügen
                    C_Container.PickupContainerItem(chest.bag, chest.slot)
                    if CursorHasItem() then
                        ClickSendMailItemButton(i)
                        insertedCount = insertedCount + 1
                    end
                end
            end
        end
        
        Debug("BATCH EINGEFÜGT: " .. insertedCount .. " Kisten wurden in die Mail eingefügt!")
        
        -- Mail-Betreff setzen, falls noch nicht gesetzt
        if not SendMailSubjectEditBox:GetText() or SendMailSubjectEditBox:GetText() == "" then
            SendMailSubjectEditBox:SetText("Prized Equipment Chests")
        end
        
        -- Status zurücksetzen
        isProcessing = false
    end)
end

-- Debug-Befehl für erweiterte Debug-Informationen
SLASH_CHESTMAILER4 = "/cmf"
SlashCmdList["CHESTMAILER4"] = function(msg)
    Debug("=== Forcierter Mail-Versand ===")
    -- Alle Popups automatisch bestätigen
    for i = 1, 4 do
        local popup = _G["StaticPopup" .. i]
        if popup and popup:IsShown() then
            local popupType = popup.which
            Debug("Popup gefunden und bestätigt: " .. (popupType or "unbekannt"))
            if popup.button1 and popup.button1:IsEnabled() then
                popup.button1:Click()
            end
        end
    end
    -- Versuch starten mit Force-Parameter
    C_Timer.After(0.5, function()
        StartMailProcess(true)
    end)
end

-- Timer für regelmäßige Hook-Überprüfung (wichtig, falls UI neu geladen wird)
C_Timer.NewTicker(10, function()
    if mailFrameVisible and not isProcessing then
        Debug("PERIODISCHER HOOK-CHECK: Stelle sicher, dass alle Hooks aktiv sind")
        HookItemButtons()
    end
end)

-- Zusätzlicher Hook für ContainerFrameUtil_ProcessItemButton falls vorhanden (neuere WoW-Versionen)
if ContainerFrameUtil_ProcessItemButton then
    hooksecurefunc("ContainerFrameUtil_ProcessItemButton", function(itemButton)
        if itemButton and not itemButton.ChestMailerHooked then
            itemButton:HookScript("OnClick", function(self, mouseButton)
                if mouseButton == "RightButton" and mailFrameVisible then
                    local bag = self:GetParent():GetID()
                    local slot = self:GetID()
                    local itemID = GetItemIDFromBagSlot(bag, slot)
                    
                    if itemID and CHEST_ITEMS[itemID] then
                        Debug("KISTE DURCH UTIL-HOOK ERKANNT: Bag " .. bag .. " Slot " .. slot)
                        InsertAllChests()
                        return true
                    end
                end
            end)
            itemButton.ChestMailerHooked = true
            Debug("ProcessItemButton-Hook gesetzt für: " .. (itemButton:GetName() or "Unbenannt"))
        end
    end)
    Debug("ContainerFrameUtil_ProcessItemButton erfolgreich gehooked!")
end
