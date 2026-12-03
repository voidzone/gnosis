-- local functions
local GetTime = GetTime;
local UnitDamage = UnitDamage;
local UnitName = UnitName;
local UnitClass = UnitClass;
local UnitIsPlayer = UnitIsPlayer;
local pairs = pairs;
local ipairs = ipairs;
local unpack = unpack;
local min = min;
local abs = abs;
local GetSpellInfo = GetSpellInfo or function(spellID)
	if not spellID then
	  return nil;
	end
  
	local spellInfo = C_Spell.GetSpellInfo(spellID);
	if spellInfo then
	  return spellInfo.name, nil, spellInfo.iconID, spellInfo.castTime, spellInfo.minRange, spellInfo.maxRange, spellInfo.spellID, spellInfo.originalIconID;
	end
end

-- secret value helpers (see Gnosis.lua)
local IsSecret = Gnosis.IsSecret;
local IsPresent = Gnosis.IsPresent;

-- IsSpellInRange global was removed from retail, C_Spell version returns true/false/nil
local IsSpellOutOfRange;
if (C_Spell and C_Spell.IsSpellInRange) then
	IsSpellOutOfRange = function(spell, unit)
		return spell ~= nil and C_Spell.IsSpellInRange(spell, unit) == false;
	end
else
	IsSpellOutOfRange = function(spell, unit)
		return IsSpellInRange(spell, unit) == 0;
	end
end

-- local variables
local _;
local rangeCheckTarget, rangeCheckSpell;

-- mainline or classic
-- WoW: Forever (project "camelot") uses the modern API with secret values and no combat log, same code path as retail
local wowforever = (WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT);
local wowmainline = (WOW_PROJECT_ID == WOW_PROJECT_MAINLINE) or wowforever;
local wowclassic = (WOW_PROJECT_ID == WOW_PROJECT_CLASSIC);
local wowbcc = (WOW_PROJECT_ID == WOW_PROJECT_BURNING_CRUSADE_CLASSIC);
local wowwc = (WOW_PROJECT_ID == WOW_PROJECT_WRATH_CLASSIC);
local wowcc = (WOW_PROJECT_ID == WOW_PROJECT_CATACLYSM_CLASSIC);
local wowanyclassic = (wowclassic or wowbcc or wowwc or wowcc);

-- WOW classic support
local UnitCastingInfo = UnitCastingInfo;
local UnitChannelInfo = UnitChannelInfo;
local GetSpecialization = (C_SpecializationInfo and (C_SpecializationInfo.GetSpecialization or C_SpecializationInfo.GetActiveSpecGroup)) or GetSpecialization;

if (wowclassic and Gnosis.libclcno) then
	UnitCastingInfo = function(unit)
		return Gnosis.libclcno:UnitCastingInfo(unit);
	end

	UnitChannelInfo = function(unit)
		return Gnosis.libclcno:UnitChannelInfo(unit);
	end
end

-- init OnUpdate handler, anchoring bars
function Gnosis:OnUpdate()
	-- variables already initialized?
	if (Gnosis.ver ~= nil) then
		-- initial bar anchoring
		Gnosis:AnchorAllBars();

		Gnosis.OnUpdate = Gnosis.Update;
	end
end

-- timer update
function Gnosis:StartTimerUpdate(fCurTime, bForce)
	if((fCurTime - self.lastTimerScan) > self.s.iTimerScanEvery or bForce) then
		self.lastTimerScan = fCurTime;
		self.rangeCheck = true;  --using the timer method for limiting the castbar rangecheck update rate
		
		for key, value in ipairs(self.ti_fl) do
			self:ScanTimerbar(value, fCurTime);
		end
	else
		self.rangeCheck = false;
	end
end

-- OnUpdate handler
function Gnosis:Update()
	local fCurTime = GetTime() * 1000;

	-- update bars
	for key, value in pairs(self.activebars) do
		local conf = value.conf;
		local rem = (not value.bSecret) and (value.endTime - fCurTime);
		if (value.bSecret) then
			-- secret cast, bar fill and time text are driven by the client (Bars.lua)
			self:UpdateSecretCastbar(value, conf, fCurTime);
		elseif (rem >= 0) then
			if (conf.incombatsel == 1 or conf.incombatsel == self.curincombattype or conf.bUnlocked) then
				local val = min(rem/value.duration, 1);
				value.rtext:SetText(self:GenerateTime(value,
					(value.endTime - fCurTime) / 1000,
					(value.dur or value.duration) / 1000,
					value.pushback and (value.pushback / 1000))
				);
				val = (value.channel and (not conf.bChanAsNorm)) and val or (1 - val);
				value.bar:SetValue(val);
				if (conf.orient == 2) then
					if(conf.bInvDir) then
						value.cbs:SetPoint("CENTER", value.bar, "TOP", 0, -val * value.barheight);
					else
						value.cbs:SetPoint("CENTER", value.bar, "BOTTOM", 0, val * value.barheight);
					end
				else
					if (conf.bInvDir) then
						value.cbs:SetPoint("CENTER", value.bar, "RIGHT", -val * value.barwidth, 0);
					else
						value.cbs:SetPoint("CENTER", value.bar, "LEFT", val * value.barwidth, 0);
					end
				end

				if (value.reanchor) then
					self:ReAnchorBar(value);
				end

				-- timer bars use different code to show/hide castbars
				if (value.bBarHidden and not value.tiType) then
					value.bBarHidden = nil;
					value:Show();
				end
			elseif (not value.tiType) then
				value:Hide();
				value.bBarHidden = true;
			end
			
			--range check
			if self.rangeCheck then
				self:playerCastbarRangeCheck(value);
			end
			
		else
			-- cleanup/fade out gcd castbars
			if (conf.bUnlocked or conf.bShowWNC) then
				self:CleanupCastbar(value);
			else
				self:PrepareCastbarForFadeout(value, fCurTime);
			end
		end
	end

	for key, value in pairs(self.fadeoutbars) do
		local val = (value.endTime - fCurTime) / (value.duration);
		if (val >= 0.0) then
			value:SetAlpha(val * value.alpha);
		else
			value:Hide();
			self:CleanupCastbar(value);
		end
	end

	-- clip test
	self:ClipTest(fCurTime);

	-- scan units for whom no events will be generated by client
	if (self.bScan) then
		for key, value in pairs(self.scan) do
			self:ScanUnit(key, value);
		end
	end

	-- timers
	self:StartTimerUpdate(fCurTime);

	-- LibDialog-1.0 bandaid
	if (Gnosis.bDelayedEsc) then
		StaticPopup_EscapePressed();
		Gnosis.bDelayedEsc = nil;
	end

end

function Gnosis:playerCastbarRangeCheck(cb)
	if cb.conf.bRangeCheck and cb.conf.unit == "player" and cb.conf.bartype == "cb" then
		if IsSpellOutOfRange(rangeCheckSpell, rangeCheckTarget) then
			if not cb.outOfRangeColorApplied then
				cb.bar:SetStatusBarColor(unpack(cb.conf.colOutOfRange));
				cb.outOfRangeColorApplied = true;
			end
		else
			if cb.outOfRangeColorApplied then
				self:activeBarColors(cb);
				cb.outOfRangeColorApplied = false;
			end
		end
	end
end

-- events
function Gnosis:UNIT_SPELLCAST_SUCCEEDED(event, unit, _, spellid)
	if (unit == "player" and not IsSecret(spellid)) then
		local spell = GetSpellInfo(spellid);
		local fCurTime = GetTime() * 1000.0;
		self:FindGCDBars(spell, fCurTime, spellid);
		-- update timer bars now (to make gcd bars appear instantly)
		self:StartTimerUpdate(fCurTime, true);

		if (self.iSwing == 2) then
			self.strAutoShot, _, self.iconAutoShot = GetSpellInfo(75);
			self.strShootWand, _, self.iconShootWand = GetSpellInfo(5019);
			if (spell == self.strAutoShot) then
				self:FindSwingTimers("sr", spell, self.iconAutoShot, fCurTime, false);
				self:FindSwingTimers("smr", spell, self.iconAutoShot, fCurTime, false);
			elseif (spell == self.strShootWand) then
				self:FindSwingTimers("sr", spell, self.iconShootWand, fCurTime, false);
				self:FindSwingTimers("smr", spell, self.iconShootWand, fCurTime, false);
			end
		end
	end
end

function Gnosis:UNIT_SPELLCAST_START(event, unit, _, spellid)
	local cb = self:FindCB(unit);
	if (cb) then
		local fCurTime = GetTime() * 1000.0;
		repeat
			self:SetupCastbar(cb, false, fCurTime);
			cb = self:FindCBNext(unit);
		until cb == nil;
	end

	if (unit == "player" and not IsSecret(spellid)) then
		local spell = GetSpellInfo(spellid);
		local fCurTime = GetTime() * 1000.0;

		--set up variables for the range check
		rangeCheckSpell = spell;

		self:FindGCDBars(spell, fCurTime, spellid);

		if (self.iLastTradeSkillCnt) then
			self.iLastTradeSkillCnt = self.iLastTradeSkillCnt - 1;
			self.bNewTradeSkill = nil;
		end
	end
end

function Gnosis:UNIT_SPELLCAST_CHANNEL_START(event, unit, _, spellid)
	local cb = self:FindCB(unit);
	if (cb) then
		local fCurTime = GetTime() * 1000.0;
		repeat
			self:SetupCastbar(cb, true, fCurTime);
			cb = self:FindCBNext(unit);
		until cb == nil;
	end

	-- clip test
	if (unit == "player") then
		--set up variables for the range check
		rangeCheckSpell = nil;
		if (not IsSecret(spellid)) then
			rangeCheckSpell = GetSpellInfo(spellid);
		end
		
		-- generate new clip test data
		self:SetupChannelData();
	end
end

function Gnosis:UNIT_SPELLCAST_EMPOWER_START(event, unit, _, spellid)
	local cb = self:FindCB(unit);
	if (cb) then
		local fCurTime = GetTime() * 1000.0;
		repeat
			self:SetupCastbar(cb, true, fCurTime);
			cb = self:FindCBNext(unit);
		until cb == nil;
	end

	-- clip test
	if (unit == "player") then
		-- generate new clip test data
		self:SetupChannelData();
	end
end

function Gnosis:UNIT_SPELLCAST_STOP(event, unit, _, spellid)
	local cb = self:FindCB(unit);
	if (cb) then
		local fCurTime = GetTime() * 1000.0;
		repeat
			if (cb.bActive) then
				local conf = cb.conf;
				self:EndSecretCast(cb);
				if ((conf.bUnlocked or conf.bShowWNC) and not (cb.bIsTrade and cb.tscnt > 1)) then
					self:CleanupCastbar(cb);
				elseif (not (cb.bIsTrade and cb.tscnt > 1)) then
					self:PrepareCastbarForFadeout(cb, fCurTime);
					if (conf.bColSuc) then
						cb.cbs:Hide();
						cb.bar:SetStatusBarColor(unpack(conf.colSuccess));
						cb.bar:SetValue(1.0);
					end
				end
			end
			cb = self:FindCBNext(unit);
		until cb == nil;
	end
end

function Gnosis:UNIT_SPELLCAST_CHANNEL_STOP(event, unit, _, spellid)
	local cb = self:FindCB(unit);
	if (cb) then
		local fCurTime = GetTime() * 1000.0;
		repeat
			if (cb.bActive) then
				local conf = cb.conf;
				self:EndSecretCast(cb);
				if (conf.bUnlocked or conf.bShowWNC) then
					self:CleanupCastbar(cb);
				else
					self:PrepareCastbarForFadeout(cb, fCurTime);
				end
			end
			cb = self:FindCBNext(unit);
		until cb == nil;
	end

	-- clip test
	if (unit == "player") then
		-- request unintentional clipping test
		self:RequestClipTest();
	end
end

function Gnosis:UNIT_SPELLCAST_EMPOWER_STOP(event, unit, _, spellid)
	local cb = self:FindCB(unit);
	if (cb) then
		local fCurTime = GetTime() * 1000.0;
		repeat
			if (cb.bActive) then
				local conf = cb.conf;
				self:EndSecretCast(cb);
				if (conf.bUnlocked or conf.bShowWNC) then
					self:CleanupCastbar(cb);
				else
					self:PrepareCastbarForFadeout(cb, fCurTime);
				end
			end
			cb = self:FindCBNext(unit);
		until cb == nil;
	end

	-- clip test
	if (unit == "player") then
		-- request unintentional clipping test
		self:RequestClipTest();
	end
end

function Gnosis:UNIT_SPELLCAST_CHANNEL_UPDATE(event, unit)
	local cb = self:FindCB(unit);
	if (cb) then
		repeat
			if (cb.bSecret) then
				self:RefreshSecretCastbar(cb);
			elseif (cb.bActive) then
				local spell, _, _, startTime, endTime = UnitChannelInfo(unit);
				if (IsPresent(spell) and not IsSecret(endTime)) then
					self:UpdateCastbar(cb, startTime, endTime, spell);
				end
			end
			cb = self:FindCBNext(unit);
		until cb == nil;
	end

	-- clip test
	if (unit == "player") then
		-- update clipping test
		self:UpdateClipTest();
	end
end

function Gnosis:UNIT_SPELLCAST_EMPOWER_UPDATE(event, unit)
	local cb = self:FindCB(unit);
	if (cb) then
		repeat
			if (cb.bSecret) then
				self:RefreshSecretCastbar(cb);
			elseif (cb.bActive) then
				local spell, _, _, startTime, endTime = UnitChannelInfo(unit);
				if (IsPresent(spell) and not IsSecret(endTime)) then
					self:UpdateCastbar(cb, startTime, endTime, spell);
				end
			end
			cb = self:FindCBNext(unit);
		until cb == nil;
	end

	-- clip test
	if (unit == "player") then
		-- update clipping test
		self:UpdateClipTest();
	end
end

function Gnosis:UNIT_SPELLCAST_DELAYED(event, unit)
	local cb = self:FindCB(unit);
	if (cb) then
		repeat
			if (cb.bSecret) then
				self:RefreshSecretCastbar(cb);
			elseif (cb.bActive) then
				local spell, _, _, startTime, endTime = UnitCastingInfo(unit);
				if (IsPresent(spell) and not IsSecret(endTime)) then
					self:UpdateCastbar(cb, startTime, endTime, spell);
				end
			end
			cb = self:FindCBNext(unit);
		until cb == nil;
	end
end

function Gnosis:UNIT_SPELLCAST_INTERRUPTIBLE(event, unit)
	local cb = self:FindCB(unit);
	if (cb) then
		repeat
			if (cb.bActive) then
				cb.notInterruptible = false;
				self:activeBarColors(cb);
			end
			cb = self:FindCBNext(unit);
		until cb == nil;
	end
end

function Gnosis:UNIT_SPELLCAST_NOT_INTERRUPTIBLE(event, unit)
	local cb = self:FindCB(unit);
	if (cb) then
		repeat
			if (cb.bActive) then
				cb.notInterruptible = true;
				self:activeBarColors(cb);
			end
			cb = self:FindCBNext(unit);
		until cb == nil;
	end
end

-- is the event (castGUID, spell name, castBarID) related to the cast shown by the castbar?
-- uses the original comparison if possible, castBarID (never secret) if values are secret
local function IsSameCast(cbValue, eventValue, cbCastBarID, eventCastBarID)
	if (not (IsSecret(cbValue) or IsSecret(eventValue))) then
		return cbValue == eventValue;
	elseif (cbCastBarID ~= nil and eventCastBarID ~= nil) then
		return cbCastBarID == eventCastBarID;
	end

	-- no way to tell, events are already filtered by unit
	return true;
end

function Gnosis:UNIT_SPELLCAST_INTERRUPTED(event, unit, lineid, spellid, interruptedBy, castBarID)
	local spell = spellid;
	if (not IsSecret(spellid)) then
		spell = GetSpellInfo(spellid);
	end
	local cb = self:FindCB(unit);
	if (cb) then
		local fCurTime = GetTime() * 1000.0;
		repeat
			-- cb.castname == spell : bandaid for classes that can cast spells while running
			-- the wow api sends interrupt events for previously casted spells...
			if (cb.bActive and IsSameCast(cb.castname, spell, cb.castBarID, castBarID)) then
				local conf = cb.conf;
				self:EndSecretCast(cb);
				cb.bar:SetValue(cb.channel and 0 or 1.0);
				if (cb.channel) then
					cb.bar:SetStatusBarColor(unpack(conf.colInterrupted));
				end

				if (cb.bIsTrade) then
					-- tradeskill interrupted
					cb.bIsTrade = nil;
				end

				if (conf.bUnlocked or conf.bShowWNC) then
					self:CleanupCastbar(cb);
				else
					self:PrepareCastbarForFadeout(cb, fCurTime);
					cb.cbs:Hide();
					if (not cb.channel) then
						cb.bar:SetStatusBarColor(unpack(conf.colInterrupted));
					end

					cb.bar:SetValue(cb.channel and 0 or 1.0);
				end
			end
			cb = self:FindCBNext(unit);
		until cb == nil;
	end
end

function Gnosis:UNIT_SPELLCAST_FAILED(event, unit, lineid, spellid, castBarID)
	local cb = self:FindCB(unit);
	if (cb) then
		local fCurTime = GetTime() * 1000.0;
		repeat
			if (cb.bActive) then
				local conf = cb.conf;
				if (IsPresent(cb.id) and IsSameCast(cb.id, lineid, cb.castBarID, castBarID)) then
					self:EndSecretCast(cb);
					cb.bar:SetValue(cb.channel and 0 or 1.0);
					if (cb.channel) then
						cb.bar:SetStatusBarColor(unpack(conf.colFailed));
					end

					if (conf.bUnlocked or conf.bShowWNC) then
						self:CleanupCastbar(cb);
					else
						self:PrepareCastbarForFadeout(cb, fCurTime);
						cb.cbs:Hide();
						if (not cb.channel) then
							cb.bar:SetStatusBarColor(unpack(conf.colFailed));
						end
						cb.bar:SetValue(cb.channel and 0 or 1.0);
					end
				end
			end
			cb = self:FindCBNext(unit);
		until cb == nil;
	end
end

Gnosis.UNIT_SPELLCAST_FAILED_QUIET = Gnosis.UNIT_SPELLCAST_FAILED;

function Gnosis:PLAYER_REGEN_DISABLED()
	self.curincombattype = 2;	-- in combat "flag"
end

function Gnosis:PLAYER_REGEN_ENABLED()
	self.curincombattype = 3;	-- out of combat "flag"
end

function Gnosis:COMBAT_LOG_EVENT_UNFILTERED()
	-- not certain about the values/order returned by CombatLogGetCurrentEventInfo()
	-- seems ok from initial (very short) testing
	local ts, event, _, sguid, _, _, _, dguid, dname, _, _,
		sid, spellname, _, dmg, oh, absorbed, bcritheal,
		bmultiheal, _, bcrit, _, _, _, bmulti = CombatLogGetCurrentEventInfo();

	if (sguid == self.guid) then	-- player
		local fCurTime = GetTime() * 1000;

		local heal_done = (event == "SPELL_HEAL" or event == "SPELL_PERIODIC_HEAL");
		local dmg_done = (event == "SPELL_DAMAGE" or event == "SPELL_PERIODIC_DAMAGE");
		local dmg_missed = (event == "SPELL_MISSED" or event == "SPELL_PERIODIC_MISSED");

		if (dmg_done or heal_done or dmg_missed) then
			-- ticks from channeled spell?
			local cc, nc = self.curchannel, self.nextchannel;
			local selcc = (cc and cc.spell == spellname) and cc or ((nc and nc.spell == spellname) and nc or nil);
			local selccnext = (cc and cc.spell == spellname) and false or ((nc and nc.spell == spellname) and true or false);

			if (selcc) then
				-- tick
				local dmgdone = (dmg_done or heal_done) and dmg or 0;
				selcc.type = heal_done;
				selcc.dmg = selcc.dmg + dmgdone;
				selcc.eh = selcc.eh + (heal_done and (dmg - oh) or 0);
				selcc.oh = selcc.oh + (heal_done and oh or 0);

				local isNormalTick = true;
				if ((heal_done and bmultiheal) or ((not heal_done) and (bmulti or event == "SPELL_DAMAGE"))) then
					-- multistrike
					selcc.mastery = selcc.mastery + 1;
					isNormalTick = false;
					if(selcc.bticksound) then
						self:PlaySounds();
					end
				else
					-- non multistrike tick
					selcc.ticks = selcc.ticks + 1;

					if(selcc.bticksound) then
						self:PlaySounds();
					end
				end

				selcc.lastticktime = fCurTime;
				selcc.hits = (bcrit or (event == "SPELL_MISSED" or event == "SPELL_PERIODIC_MISSED")) and selcc.hits or (selcc.hits + 1);
				selcc.crits = (bcrit and (event == "SPELL_DAMAGE" or event == "SPELL_PERIODIC_DAMAGE")) and (selcc.crits + 1) or selcc.crits;
				selcc.crits = (bcritheal and event == "SPELL_HEAL") and (selcc.crits + 1) or selcc.crits;

				-- cliptest enable and non aoe spell?
				if (isNormalTick and selcc.bcliptest and not selcc.baeo) then
					if ((not selccnext and (cc and nc)) or selcc.ticks >= selcc.maxticks) then
						-- max ticks or last tick for current channel
						-- check channeled spell out at once
						selcc.freqtest = fCurTime + 250;
						selcc.fforcedtest = fCurTime + 250;
					end
				end
			end
		elseif (self.bSwingBar and self.iSwing == 1) then
			if (event == "SPELL_EXTRA_ATTACKS") then
				self.iExtraSwings = dmg;	-- amount of extra swings, cannot use arg12 with cataclysm
				self.bNextSwingNotExtra = true;
			elseif (event == "SWING_DAMAGE" or event == "SWING_MISSED") then
				if (self.iExtraSwings > 0 and not self.bNextSwingNotExtra) then
					self.iExtraSwings = self.iExtraSwings - 1;
				else
					self.bNextSwingNotExtra = false;
					self.strAutoAttack, _, self.iconAutoAttack = GetSpellInfo(6603);
					self:FindSwingTimers("sm", self.strAutoAttack, self.iconAutoAttack, fCurTime, true);
					self:FindSwingTimers("smr", self.strAutoAttack, self.iconAutoAttack, fCurTime, true);
				end
			end
		end

		if (self.ti_icd[spellname] and event ~= "SPELL_CAST_FAILED") then
			--print("player", spellname, self.ti_icd[spellname].duration, event);

			if (self.ti_icd_active[spellname] == nil or not self.ti_icd[spellname].norefresh) then
				self.ti_icd_active[spellname] = fCurTime + self.ti_icd[spellname].duration;
			end
		end
	elseif (dguid == self.guid) then	-- player is target
		if (event == "SWING_MISSED" and sid == "PARRY") then
			local fCurTime = GetTime() * 1000;
			-- parry haste
			Gnosis:FindSwingTimersParry("sm", fCurTime);
			Gnosis:FindSwingTimersParry("smr", fCurTime);
		end

		if (self.ti_icd[spellname] and event ~= "SPELL_CAST_FAILED") then
			--print("is target", spellname, self.ti_icd[spellname].duration, event);

			if (self.ti_icd_active[spellname] == nil or not self.ti_icd[spellname].norefresh) then
				self.ti_icd_active[spellname] = GetTime() * 1000 + self.ti_icd[spellname].duration;
			end
		end
	end
end

function Gnosis:UNIT_SPELLCAST_SENT(event, unit, target)
	if (wowmainline) then
		if (issecretvalue(unit) or issecretvalue(target)) then
			return
		end
	end
	-- latency estimation
	self.strLastTarget = (target and target ~= "") and target or nil;
	self.lag = select(4, GetNetStats());
	
	if (unit == "player") then
		--set up variables for the range check
		if target then
			local success, result = pcall(function()
				if target == UnitName("player") then
					rangeCheckTarget = "player"
				elseif target == UnitName("target") then
					rangeCheckTarget = "target"
				elseif target == UnitName("focus") then
					rangeCheckTarget = "focus"
				elseif target == UnitName("mouseover") then
					rangeCheckTarget = "mouseover"
				else
					rangeCheckTarget = nil
				end
			end)
			if not success then
				rangeCheckTarget = nil
			end
		else
			rangeCheckTarget = nil
		end
	end
	
	-- grab unit class of target if possible
	if (self.strLastTarget) then
		local _, class = UnitClass(target);
		local guid = nil;

		if (class) then
			self.strLastTargetClass = class;
		else
			-- try to get class from target and mouseover
			local unit_
			if (wowmainline) then
				unit_ = (not issecretvalue(UnitName("target")) and UnitName("target") == target) and "target" or
					((not issecretvalue(UnitName("mouseover")) and UnitName("mouseover") == target) and "mouseover" or nil);
			else
				unit_ = (UnitName("target") == target) and "target" or
					((UnitName("mouseover") == target) and "mouseover" or nil);
			end

			if (unit_ and UnitIsPlayer(unit_)) then
				_, self.strLastTargetClass = UnitClass(unit_);
			else
				self.strLastTargetClass = nil;
			end
		end
	else
		self.strLastTargetClass = nil;
	end
end

function Gnosis:MIRROR_TIMER_START(event, timer, curval, maxval, scale, paused, label)
	local cb = self:FindCB("mirror");
	if (cb) then
		local fCurTime = GetTime() * 1000;
		repeat
			self:SetupMirrorbar(cb, label, scale < 0 and true or false, curval / (abs(scale)) , maxval / (abs(scale)), fCurTime, timer);
			cb = self:FindCBNext("mirror");
		until cb == nil;
	end
end

function Gnosis:MIRROR_TIMER_STOP(event, timer)
	local cb = self:FindCB("mirror");
	local numMirrorTimerTypes = MIRRORTIMER_NUMTIMERS or 3;
	if (cb) then
		local fCurTime = GetTime() * 1000;
		repeat
			local bDoCleanup = true;
			local conf = cb.conf;
			if (cb.castname == timer) then
				for i = 1, numMirrorTimerTypes do
					local timer, init, maxval, scale, paused, label = GetMirrorTimerInfo(i);
					if (timer and timer ~= cb.castname and init ~= 0 and maxval ~= 0) then
						local curval = GetMirrorTimerProgress(timer);

						if (self:SetupMirrorbar(cb, label, scale < 0 and true or false, curval / (abs(scale)) , maxval / (abs(scale)), fCurTime, timer)) then
							bDoCleanup = false;
							break;
						end
					end
				end

				if (bDoCleanup and cb.bActive) then
					if (conf.bUnlocked or conf.bShowWNC) then
						self:CleanupCastbar(cb);
					else
						self:PrepareCastbarForFadeout(cb, fCurTime);
					end
				end
			end
			cb = self:FindCBNext("mirror");
		until cb == nil;
	end
end

function Gnosis:PLAYER_UNGHOST()
	self:MIRROR_TIMER_STOP();
end

function Gnosis:PLAYER_ALIVE()
	self:MIRROR_TIMER_STOP();
end

function Gnosis:PLAYER_ENTERING_WORLD()
	-- create spellcasting events for focus/target when entering world
	if (IsPresent(UnitCastingInfo("focus"))) then
		Gnosis:UNIT_SPELLCAST_START("UNIT_SPELLCAST_START", "focus");
	elseif (IsPresent(UnitChannelInfo("focus"))) then
		Gnosis:UNIT_SPELLCAST_CHANNEL_START("UNIT_SPELLCAST_CHANNEL_START", "focus");
	else
		Gnosis:UNIT_SPELLCAST_CHANNEL_STOP("UNIT_SPELLCAST_CHANNEL_STOP", "focus");
	end

	if (IsPresent(UnitCastingInfo("target"))) then
		Gnosis:UNIT_SPELLCAST_START("UNIT_SPELLCAST_START", "target");
	elseif (IsPresent(UnitChannelInfo("target"))) then
		Gnosis:UNIT_SPELLCAST_CHANNEL_START("UNIT_SPELLCAST_CHANNEL_START", "target");
	else
		Gnosis:UNIT_SPELLCAST_CHANNEL_STOP("UNIT_SPELLCAST_CHANNEL_STOP", "target");
	end
end

function Gnosis:PLAYER_FOCUS_CHANGED()
	-- create spellcasting events for focus unit when changing focus target
	if (IsPresent(UnitCastingInfo("focus"))) then
		Gnosis:UNIT_SPELLCAST_START("UNIT_SPELLCAST_START", "focus");
	elseif (IsPresent(UnitChannelInfo("focus"))) then
		Gnosis:UNIT_SPELLCAST_CHANNEL_START("UNIT_SPELLCAST_CHANNEL_START", "focus");
	else
		Gnosis:UNIT_SPELLCAST_CHANNEL_STOP("UNIT_SPELLCAST_CHANNEL_STOP", "focus");
	end
end

function Gnosis:PLAYER_TARGET_CHANGED()
	-- create spellcasting events for target unit when changing target
	if (IsPresent(UnitCastingInfo("target"))) then
		Gnosis:UNIT_SPELLCAST_START("UNIT_SPELLCAST_START", "target");
	elseif (IsPresent(UnitChannelInfo("target"))) then
		Gnosis:UNIT_SPELLCAST_CHANNEL_START("UNIT_SPELLCAST_CHANNEL_START", "target");
	else
		Gnosis:UNIT_SPELLCAST_CHANNEL_STOP("UNIT_SPELLCAST_CHANNEL_STOP", "target");
	end
end

-- swing timer events
function Gnosis:PLAYER_ENTER_COMBAT(event)
	local _, _, offlowDmg, offhiDmg = UnitDamage("player");

	-- dual wielding? if yes don't show timer
	if (wowmainline) then
		if (offlowDmg and not (issecretvalue(offlowDmg) or issecretvalue(offhiDmg)) and not self.bIsDruid and abs(offhiDmg-offlowDmg) > 0.1) then
			self.bSwingBar = false;
			return;
		else
			self.iSwing = 1;
		end
	else
		if (offlowDmg and not self.bIsDruid and abs(offhiDmg-offlowDmg) > 0.1) then
			self.bSwingBar = false;
			return;
		else
			self.iSwing = 1;
		end
	end

	for key, value in pairs(self.castbars) do
		local conf = Gnosis.s.cbconf[key];
		if (conf.bEn and (conf.unit == "sm" or conf.unit == "smr")) then
			self.bSwingBar = true;
			self.iExtraSwings = 0;
			self.bNextSwingNotExtra = false;
			return;
		end
	end
end

function Gnosis:PLAYER_LEAVE_COMBAT(event)
	if (self.iSwing == 1) then
		self.iSwing = 0;
		self.bSwingBar = false;
	end
end

function Gnosis:START_AUTOREPEAT_SPELL(event)
	self.iSwing = 2;

	for key, value in pairs(self.castbars) do
		local conf = Gnosis.s.cbconf[key];
		if (conf.bEn and (conf.unit == "sr" or conf.unit == "smr")) then
			self.bSwingBar = true;
			return;
		end
	end
end

function Gnosis:STOP_AUTOREPEAT_SPELL(event)
	if (self.iSwing == 2) then
		self.iSwing = 0;
		self.bSwingBar = false;
	end
end

function Gnosis:DISPLAY_SIZE_CHANGED()
end

function Gnosis:PLAYER_TALENT_UPDATE()
	self.iCurSpec = self:SafeGetSpecialization();

	for key, value in pairs(self.castbars) do
		local conf = Gnosis.s.cbconf[key];
		if (conf.bEn) then
			self:SetBarParams(value.name)
		end
	end

	self:CreateCBTables();
end

function Gnosis:SafeGetSpecialization()
	-- always return 1 for classic
	if (wowanyclassic or not GetSpecialization) then
		return 1;
	end

	-- get current specialization
	local currentspec = GetSpecialization();

	-- set to 1 in case GetSpecialization() returns nil or 5
	-- GetSpecialization() returns 5 for newly created players since 9.0.1
	if (not currentspec or currentspec > 4) then
		return 1;
	else
		return currentspec;
	end
end
