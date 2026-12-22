Scriptname SNRom_SABio Hidden
{ EVERY SEVERACTIONS BIO BLOCKS CALL THIS MOD MAKES, and nothing else.

  SeverActions' API guide: where SeverActions is not installed, a script that
  names SeverActionsNativeExt2 cannot be used. So the calls live here (and in
  the generated SNRom_SABioLib), and SNRom_Bridge reaches them only by static
  calls - never through a variable, property, parameter or return of this
  script's type - after checking SNRom_Bridge.SeverActionsPresent().

  Keys passed in are LOCAL ("expression.warm-but-not-effusive"); the prefix
  that makes them ours is added here. }

Int Function Version() Global
    { 1 on SeverActions 4.0.1 and later. 0 on an older SeverActions, where the
      call fails, logs one Papyrus error, and returns the default. }
    Return SeverActionsNativeExt2.BioApi_Version()
EndFunction

Int Function LibrarySize() Global
    { How many blocks DefineAll offers (generated with the library). }
    Return SNRom_SABioLib.LibrarySize()
EndFunction

Int Function DefineAll() Global
    { Offers both libraries. Called on every game load: a Define that changes
      nothing writes nothing, and this is how new block text reaches players.
      The titles SeverActions refused are left in SNRom_BioRefused. }
    StorageUtil.StringListClear(None, "SNRom_BioRefused")
    Return SNRom_SABioLib.DefineRelationships() + SNRom_SABioLib.DefineArousal()
EndFunction

Bool Function Apply(Actor akActor, String asLocalKey) Global
    Return SeverActionsNativeExt2.BioApi_Apply(akActor, SNRom_SABioLib.PREFIX() + asLocalKey)
EndFunction

Bool Function Unapply(Actor akActor, String asLocalKey) Global
    Return SeverActionsNativeExt2.BioApi_Unapply(akActor, SNRom_SABioLib.PREFIX() + asLocalKey)
EndFunction

Bool Function IsApplied(Actor akActor, String asLocalKey) Global
    Return SeverActionsNativeExt2.BioApi_IsApplied(akActor, SNRom_SABioLib.PREFIX() + asLocalKey)
EndFunction

String[] Function AssignedTitles(Actor akActor) Global
    { Every block the person's bio shows, the player's own included, as titles.

      FROM API v2 (SeverActions 4.3.0) THE PUBLIC, FROZEN READ, BioApi_ListApplied,
      which is what we asked for (2026-10-05): its titles are field 3 of each
      record. Before that, Native_BioBlock_AssignedTitles - written for
      SeverActions' VR menu, not part of its public API - which every v1
      install still has. Either way an empty answer means "carries nothing". }
    If SeverActionsNativeExt2.BioApi_Version() < 2
        Return SeverActionsNativeExt2.Native_BioBlock_AssignedTitles(akActor)
    EndIf
    String[] recs = SeverActionsNativeExt2.BioApi_ListApplied(akActor)
    Int n = 0
    If recs
        n = recs.Length
    EndIf
    String[] titles = Utility.CreateStringArray(n)
    String ours = SNRom_SABioLib.PREFIX()
    Int i = 0
    While i < n
        String[] f = StringUtil.Split(recs[i], "\t")
        If f.Length >= 3
            titles[i] = f[2]
            ; IN WHATEVER LANGUAGE THE TITLE IS (2.3, WP-L). The DLL knows our
            ; blocks by their English titles (BioLibrary.inl). One of ours is
            ; known by its key, so it goes back as its English title; a block
            ; of the player's in one of our tabs is known by its tab, so it gets
            ; that category's English prefix and counts as the player's answer
            ; there, as an English one of theirs always has.
            If f.Length >= 4 && StringUtil.Find(f[3], ours) == 0
                String english = SNRom_SABioLib.EnglishTitle(StringUtil.Substring(f[3], StringUtil.GetLength(ours)))
                If english != ""
                    titles[i] = english
                EndIf
            Else
                titles[i] = InOurCategory(f[1], f[2])
            EndIf
        EndIf
        i += 1
    EndWhile
    Return titles
EndFunction

String Function InOurCategory(String asTab, String asTitle) Global
    { A title of the player's own in one of our four tabs, with that
      category's English prefix (BioLibrary.inl, kPrefix) if it lacks it;
      any other title as it is. }
    String prefix = ""
    If asTab == "Relationships: Drawn To"
        prefix = "Drawn To:"
    ElseIf asTab == "Relationships: Expression"
        prefix = "Expression:"
    ElseIf asTab == "Relationships: Attachment"
        prefix = "Attachment:"
    ElseIf asTab == "Relationships: Limits"
        prefix = "Limit:"
    EndIf
    If prefix == "" || StringUtil.Find(asTitle, prefix) == 0
        Return asTitle
    EndIf
    Return prefix + " " + asTitle
EndFunction

String[] Function ListApplied(Actor akActor) Global
    { API v2: the raw records (see the stub). Callers check Version() >= 2. }
    Return SeverActionsNativeExt2.BioApi_ListApplied(akActor)
EndFunction

String[] Function ListBlocks() Global
    { API v4: every keyed block, intimate ones included (the author wants
      Sexual Behavior and Kinks among the choices). Callers check Version() >= 4. }
    Return SeverActionsNativeExt2.BioApi_ListBlocks(True)
EndFunction

Bool Function ApplyKey(Actor akActor, String asFullKey) Global
    { A block by its FULL key - someone else's (SeverActions' own shipped
      blocks), not ours: Apply adds our prefix. }
    Return SeverActionsNativeExt2.BioApi_Apply(akActor, asFullKey)
EndFunction

Bool Function UnapplyKey(Actor akActor, String asFullKey) Global
    Return SeverActionsNativeExt2.BioApi_Unapply(akActor, asFullKey)
EndFunction

Bool Function IsAppliedKey(Actor akActor, String asFullKey) Global
    Return SeverActionsNativeExt2.BioApi_IsApplied(akActor, asFullKey)
EndFunction

Function MarkOneBlockTabs() Global
    { API v3: Drawn To, Expression and Attachment each answer one question, so
      a second block in one only ever contradicts the first (Untroubled beside
      Needs to Be the Only One). Appetite too. NOT Limits: someone holds
      several. Every load; a tab the player set by hand keeps their choice
      (SetTabExclusive then answers False and changes nothing). }
    If SeverActionsNativeExt2.BioApi_Version() < 3
        Return
    EndIf
    SeverActionsNativeExt2.BioApi_SetTabExclusive("Relationships: Drawn To", True)
    SeverActionsNativeExt2.BioApi_SetTabExclusive("Relationships: Expression", True)
    SeverActionsNativeExt2.BioApi_SetTabExclusive("Relationships: Attachment", True)
    SeverActionsNativeExt2.BioApi_SetTabExclusive("Arousal: Appetite", True)
EndFunction

Int Function OutfitEnforcement(Actor akActor, Form akItem) Global
    { Whether SeverActions would take akItem off akActor, and why: 0 not (no
      outfit enforced, or the enforced one lists akItem), 1 a lock, 2 an active
      slot preset. Asked before a marriage ring is put on, since the
      enforcement strips it and trying again only fights it. The caller has
      checked that SeverActions is installed.

      MEASURED, BOTH WAYS (Hroki, 2026-10-18). With the lock off, her preset
      'desert trader light' still came back on its own timer
      ("OutfitAlias OnUpdate reapply slot preset 2 for Hroki"), twice in two
      seconds, and took the ring with it: an active slot preset that is not
      held is enforced whatever the lock says. The lock is the other way:
      enforced only while SeverActions' Outfit Lock setting is on
      (SeverActions_Outfit.OutfitLockEnabled, read by the DLL so our scripts
      never name that script) and the actor has one. }
    If akActor == None || !SeverActionsNativeExt2.Native_Outfit_IsSystemEnabled()
        Return 0
    EndIf
    ; ON SEVERACTIONS' EQUIPMENT BLACKLIST: no outfit, lock or undress takes it
    ; off (its preset apply and lock re-equip both skip a blacklisted piece and
    ; its slot; SeverActions 4.3 and 4.5 alike).
    If akItem != None && SeverActionsNative.Native_Blacklist_IsBlacklisted(akItem)
        Return 0
    EndIf
    If SeverActionsNative.Native_OutfitSlot_IsPresetActive(akActor) && \
       !SeverActionsNativeExt2.Native_OutfitSlot_IsActivePresetHeld(akActor)
        ; The player can add the ring to the preset, as the notice says; then
        ; the preset puts it on itself, and so may we. A slot preset's items
        ; live in its container.
        Int index = SeverActionsNative.Native_OutfitSlot_GetActivePreset(akActor)
        ObjectReference chest = SeverActionsNative.Native_OutfitSlot_GetContainer( \
            SeverActionsNative.Native_OutfitSlot_GetSlot(akActor), index)
        If chest != None && chest.GetItemCount(akItem) > 0
            Return 0
        EndIf
        Return 2
    EndIf
    ; 0 off, 1 on, -1 unread (no such property): the lock alone decides.
    If SNRom_Native.SeverOutfitLockSetting() != 0 && SeverActionsNativeExt.Native_Outfit_IsLockActive(akActor)
        If SeverActionsNative.Native_Outfit_GetLockedItems(akActor).Find(akItem) >= 0
            Return 0
        EndIf
        Return 1
    EndIf
    Return 0
EndFunction

String Function ActivePresetName(Actor akActor) Global
    { The name of akActor's active slot preset, for the player; "" if none. }
    Int index = SeverActionsNative.Native_OutfitSlot_GetActivePreset(akActor)
    If index < 0
        Return ""
    EndIf
    Return SeverActionsNative.Native_OutfitSlot_GetPresetName(akActor, index)
EndFunction

Int Function ReplaceInOutfits(Actor akActor, Form akOld, Form akNew) Global
    { THE WEDDING RING TAKES THE ENGAGEMENT RING'S PLACE IN EVERY OUTFIT SHE
      HAS (seen in play, wpm68). Olfina's 'Wedding' slot preset, saved while
      she wore her engagement ring, kept a copy in its chest; re-applied, it
      grants a copy of anything the wearer does not hold, so the ring removed
      at the wedding came straight back and took the wedding ring's place.
      So akOld becomes akNew in akActor's lock, in each named preset, and in
      each slot preset's chest; holding akNew, the wearer's own is equipped
      and no copy is granted. How many outfits changed. The caller has
      checked that SeverActions is installed. }
    If akActor == None || akOld == None || akNew == None
        Return 0
    EndIf
    Int changed = 0
    Form[] locked = SeverActionsNative.Native_Outfit_GetLockedItems(akActor)
    If locked.Length > 0 && locked.Find(akOld) >= 0
        SeverActionsNative.Native_Outfit_BeginLock(akActor)
        AddReplaced(akActor, locked, akOld, akNew, False)
        SeverActionsNative.Native_Outfit_CommitLock(akActor)
        changed += 1
    EndIf
    Int presets = SeverActionsNative.Native_Outfit_GetPresetCount(akActor)
    Int p = 0
    While p < presets
        String name = SeverActionsNative.Native_Outfit_GetPresetNameAt(akActor, p)
        Form[] items = SeverActionsNative.Native_Outfit_GetPresetItems(akActor, name)
        If items.Length > 0 && items.Find(akOld) >= 0
            SeverActionsNative.Native_Outfit_BeginPreset(akActor, name)
            AddReplaced(akActor, items, akOld, akNew, True)
            SeverActionsNative.Native_Outfit_CommitPreset(akActor)
            changed += 1
        EndIf
        p += 1
    EndWhile
    Int slot = SeverActionsNative.Native_OutfitSlot_GetSlot(akActor)
    Int s = 0
    While slot >= 0 && s < 8
        ObjectReference chest = SeverActionsNative.Native_OutfitSlot_GetContainer(slot, s)
        If chest != None && chest.GetItemCount(akOld) > 0
            chest.RemoveItem(akOld, chest.GetItemCount(akOld), True)
            If chest.GetItemCount(akNew) == 0
                chest.AddItem(akNew, 1, True)
            EndIf
            changed += 1
        EndIf
        s += 1
    EndWhile
    Return changed
EndFunction

Function AddReplaced(Actor akActor, Form[] akItems, Form akOld, Form akNew, Bool abPreset) Global
    { Stages akItems again, akOld as akNew, once (ReplaceInOutfits). }
    Bool added = False
    Int i = 0
    While i < akItems.Length
        Form item = akItems[i]
        If item == akOld || item == akNew
            item = akNew
            If added
                item = None
            EndIf
            added = True
        EndIf
        If item != None && abPreset
            SeverActionsNative.Native_Outfit_AddPresetItem(akActor, item)
        ElseIf item != None
            SeverActionsNative.Native_Outfit_AddLockedItem(akActor, item)
        EndIf
        i += 1
    EndWhile
EndFunction

Bool Function OnBlacklist(Form akItem) Global
    { akItem is on SeverActions' equipment blacklist, itself or by its plugin. }
    Return akItem != None && SeverActionsNative.Native_Blacklist_IsBlacklisted(akItem)
EndFunction

Function AddToBlacklist(Form akItem) Global
    { Puts akItem on SeverActions' equipment blacklist, which every outfit,
      lock and undress leaves on. The player's own SeverActions setting, kept
      in this save: asked first (SNRom_Bridge.KeepRingsOnThroughOutfits). }
    If akItem != None && !SeverActionsNative.Native_Blacklist_IsBlacklisted(akItem)
        SeverActionsNative.Native_Blacklist_AddItem(akItem)
    EndIf
EndFunction

Int Function FollowerFrameworkMode() Global
    { WHO LEADS FOLLOWERS, as SeverActions is set (2.7; the author,
      2026-12-20): 0 SeverActions leads them ("SeverActions" in its settings),
      1 Tracking, where it registers every teammate but leaves leading to
      another framework such as NFF. SeverActions itself switches to Tracking
      once when it first sees NFF, and the player can switch back; the row is
      read live, as SeverActions reads it. An older SeverActions without the
      Settings Authority answers 0, its own default. }
    Return SeverActionsNativeExt2.Settings_GetInt("frameworkMode")
EndFunction
