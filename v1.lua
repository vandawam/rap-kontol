-- Anime Pixel Legends | Zeroin Team Planner
-- Scoring is a heuristic, not a combat simulation. No purchases or upgrades.
local TeamOptimizer = {}

local function levelMultiplier(level)
    return 1 + 0.08 * (math.max(1, tonumber(level) or 1) - 1)
end

local function effectSummary(char, passive)
    local special = char.special or (char.base and char.base.special) or {}
    local steps = special.steps or {}
    local heal, area = 0, false
    for _, step in ipairs(steps) do
        heal = math.max(heal, tonumber(step.heal) or 0)
        if step.all or step.seq then area = true end
    end
    local description = string.lower(special.desc or "")
    if description:find("every enemy", 1, true) or description:find("whole line", 1, true) then area = true end
    local base = passive and (passive.base or passive) or {}
    local regen = tonumber(base.teamRegen) or 0
    for _, status in ipairs((base.onSp and base.onSp.team) or {}) do
        if status[1] == "regen" then regen = math.max(regen, (tonumber(status[2]) or 0) * (tonumber(status[3]) or 1) / 4) end
    end
    local shield = tonumber(base.start and base.start.teamShield) or 0
    local sustain = heal + regen + shield * 0.35
    local buff = description:find("might", 1, true) and 0.25 or 0
    if description:find("haste", 1, true) then buff = buff + 0.15 end
    if description:find("guard", 1, true) then buff = buff + 0.12 end
    if base.aura and base.aura.atk then buff = buff + base.aura.atk end
    return sustain, buff, area
end

local function profile(id, data, roster, passives, mode, sources)
    local char = roster[id]
    local defs, meta = sources and sources.defs, sources and sources.meta
    local evo = data.evo and data.evo[id] == true or false
    if defs and defs.KitEvo then evo = defs.KitEvo(data, id) end
    local level = mode == "projected" and 60 or
        (defs and defs.LevelOf and defs.LevelOf(data, id) or (data.lv and data.lv[id] or 1))
    local hp, atk
    if defs and defs.Stats then
        hp, atk = defs.Stats(id, level, evo)
    else
        hp, atk = (tonumber(char.hp) or 0) * levelMultiplier(level), (tonumber(char.atk) or 0) * levelMultiplier(level)
    end
    local form = defs and defs.Form and defs.Form(id, evo) or char
    local gear = meta and meta.GearBonus and meta.GearBonus(data, id) or {}
    local passive = passives and passives.For and passives.For(id, evo) or
        (passives and passives.ByKey and passives.ByKey[id]) or {}
    local stats = passive.stats or {}
    hp = (hp + (gear.hpFlat or 0)) * (1 + (gear.hp or 0) + (stats.hp or 0))
    atk = (atk + (gear.atkFlat or 0)) * (1 + (gear.atk or 0) + (stats.atk or 0))
    return {name = form.name or char.name or id, level = level, evo = evo, hp = hp, atk = atk,
        interval = (form.interval or char.interval or 1.5) / (1 + (gear.spd or 0) + (stats.spd or 0)),
        crit = math.clamp((gear.crit or 0) + (stats.crit or 0), 0, 1),
        critDmg = math.max(0, (gear.critDmg or 0) + (stats.critDmg or 0)),
        dr = math.clamp((gear.dr or 0) + (stats.dr or 0), 0, 0.75),
        dodge = math.clamp((gear.dodge or 0) + (stats.dodge or 0), 0, 0.75),
        form = form, passive = passive, gear = gear, stats = stats}
end

local function bossSpecial(form)
    local special = form.special or {}
    local total, count = 0, 0
    for _, step in ipairs(special.steps or {}) do
        if type(step.mult) == "number" then
            total = total + step.mult * (tonumber(step.rep) or 1)
            count = count + 1
        end
    end
    return count > 0 and math.clamp(total / count, 0.5, 4) or 1
end

local function evaluate(team, roster, passives, data, mode, profiles, objective)
    local units = {}
    local levels = {}
    local damage, endurance, sustain, buff, area = 0, 0, 0, 0, 0
    local frontHp, backHp = 0, 0
    local healerCount = 0
    local ids = {}
    for i, id in ipairs(team) do
        local char = roster[id]
        local unit = profiles[id]
        local level, hp, atk = unit.level, unit.hp, unit.atk
        levels[id] = level
        local care, boost, aoe = effectSummary(unit.form, unit.passive)
        local interval = math.max(0.5, unit.interval)
        damage = damage + atk / interval * (aoe and 1.35 or 1)
        endurance = endurance + hp
        sustain = sustain + care
        buff = buff + boost
        if aoe then area = area + 1 end
        if char.class == "healer" then healerCount = healerCount + 1 end
        if i <= 2 then
            frontHp = frontHp + hp * ((char.class == "tank") and 1.27 or 1)
            if char.class == "support" or char.class == "healer" then frontHp = frontHp - hp * 0.45 end
        else
            backHp = backHp + hp
        end
        ids[id] = true
        units[id] = {name = unit.name, level = level, hp = hp, atk = atk, heal = care}
    end
    -- Team-up buffs apply to participating heroes, not as a flat score token.
    local teamUps = {}
    for _, combo in ipairs((passives and passives.TeamUps) or {}) do
        local active = true
        for _, id in ipairs(combo.keys or {}) do if not ids[id] then active = false; break end end
        if active then
            local evolved = false
            for _, id in ipairs(combo.keys or {}) do
                if profiles[id] and profiles[id].evo then evolved = true end
            end
            teamUps[#teamUps + 1] = {def = combo, stats = (evolved and combo.evo) or combo.base or combo,
                name = combo.name or combo.id or "Team-up"}
        end
    end
    local applied = {}
    local teamAura = {}
    for _, combo in ipairs(teamUps) do
        for stat, value in pairs(combo.stats.aura or {}) do
            teamAura[stat] = (teamAura[stat] or 0) + value
        end
        local pair = combo.stats.pair or {}
        local rank = (pair.atk or 0) * 1000
        for _, value in pairs(pair) do rank = rank + value end
        for _, id in ipairs(combo.def.keys or {}) do
            if not applied[id] or rank > applied[id].rank then applied[id] = {rank = rank, pair = pair} end
        end
    end
    local synergy = 0
    local boostedDamage, boostedFront, boostedBack = 0, 0, 0
    local priority = {}
    local fw = objective == "bossRush" and 0.2 or (objective == "raid" and 0.17 or 0.14)
    local bw = objective == "bossRush" and 0.07 or (objective == "raid" and 0.06 or 0.025)
    for i, id in ipairs(team) do
        local char = roster[id]
        local unit = units[id]
        local pair = applied[id] and applied[id].pair or {}
        local atkBoost = 1 + (teamAura.atk or 0) + (pair.atk or 0)
        local hpBoost = 1 + (teamAura.hp or 0) + (pair.hp or 0)
        local speedBoost = 1 + (teamAura.spd or 0) + (pair.spd or 0)
        local _, _, aoe = effectSummary(profiles[id].form, profiles[id].passive)
        local critChance = math.clamp(profiles[id].crit + (teamAura.crit or 0) + (pair.crit or 0), 0, 1)
        local critMultiplier = 1.5 + profiles[id].critDmg + (teamAura.critDmg or 0) + (pair.critDmg or 0)
        local targetFactor = objective == "story" and (aoe and 1.35 or 1)
            or bossSpecial(profiles[id].form)
        boostedDamage = boostedDamage + unit.atk * atkBoost / math.max(0.5, profiles[id].interval / speedBoost)
            * targetFactor * (1 + critChance * (critMultiplier - 1))
        local dr = math.clamp(profiles[id].dr + (teamAura.dr or 0) + (pair.dr or 0), 0, 0.75)
        local dodge = math.clamp(profiles[id].dodge + (teamAura.dodge or 0) + (pair.dodge or 0), 0, 0.75)
        local hp = unit.hp * hpBoost / math.max(0.15, (1 - dr) * (1 - dodge))
        local front = hp * (char.class == "tank" and 1.27 or ((char.class == "support" or char.class == "healer") and 0.55 or 1))
        priority[id] = {gain = fw * front - bw * hp, front = front, back = hp}
        -- Effects without direct ATK/HP/speed mapping remain heuristic.
        synergy = synergy + ((pair.dr or 0) * hp * 0.1) + ((pair.sp or 0) * unit.atk * 0.15)
            + ((pair.crit or 0) * unit.atk * 0.1)
    end
    table.sort(team, function(a,b)
        if priority[a].gain == priority[b].gain then return a < b end
        return priority[a].gain > priority[b].gain
    end)
    for i,id in ipairs(team) do
        if i <= 2 then boostedFront = boostedFront + priority[id].front else boostedBack = boostedBack + priority[id].back end
    end
    damage, frontHp, backHp = boostedDamage, boostedFront, boostedBack
    -- Boss modes value focused damage; raids need nuke survival, Rush needs endurance across bosses.
    local score
    if objective == "raid" then
        score = damage * (1 + math.min(buff, 0.65)) * 1.25 + frontHp * 0.17
            + backHp * 0.06 + sustain * endurance * 0.19 + synergy
    elseif objective == "bossRush" then
        score = damage * (1 + math.min(buff, 0.65)) * 1.12 + frontHp * 0.2
            + backHp * 0.07 + sustain * endurance * 0.28 + synergy
    else
        score = damage * (1 + math.min(buff, 0.65)) + frontHp * 0.14
            + backHp * 0.025 + sustain * endurance * 0.17
            + area * 35 + synergy - math.max(0, healerCount - 1) * 55
    end
    local activeNames = {}
    for _, combo in ipairs(teamUps) do activeNames[#activeNames + 1] = combo.name end
    return {team = team, score = score, mode = mode, objective = objective, levels = levels, units = units,
        teamUps = activeNames,
        metrics = {damage = damage, frontHp = frontHp, sustain = sustain, synergy = synergy}}
end

function TeamOptimizer.rank(data, roster, passives, mode, sources, objective)
    assert(mode == "actual" or mode == "projected", "mode must be actual or projected")
    objective = objective or "story"
    assert(objective == "story" or objective == "raid" or objective == "bossRush", "invalid objective")
    assert(type(data) == "table" and type(data.owned) == "table", "player data unavailable")
    local candidates, profiles = {}, {}
    for id in pairs(data.owned) do
        local char = roster[id]
        if char then
            local unit = profile(id, data, roster, passives, mode, sources)
            profiles[id] = unit
            local care, boost, area = effectSummary(unit.form, unit.passive)
            local focus = objective == "story" and (area and 1.35 or 1) or bossSpecial(unit.form)
            local rough = unit.atk / math.max(0.5, unit.interval) * focus
                + unit.hp * 0.12 + care * 700 + boost * 250
            if char.class == "tank" then rough = rough + unit.hp * 0.08 end
            candidates[#candidates + 1] = {id = id, rough = rough}
        end
    end
    table.sort(candidates, function(a, b) return a.rough > b.rough end)
    -- Include top fighters plus utility specialists; cap enumeration to stay responsive.
    local shortlist, seen = {}, {}
    local function add(id)
        if id and not seen[id] then seen[id] = true; shortlist[#shortlist + 1] = id end
    end
    for i = 1, math.min(#candidates, 10) do add(candidates[i].id) end
    for _, class in ipairs({"tank", "healer", "support"}) do
        local n = 0
        for _, item in ipairs(candidates) do
            if roster[item.id].class == class and n < 3 then add(item.id); n = n + 1 end
        end
    end
    for _, id in ipairs(data.team or {}) do add(id) end
    for _, combo in ipairs((passives and passives.TeamUps) or {}) do
        local possible = true
        for _, id in ipairs(combo.keys or {}) do if data.owned[id] == nil or roster[id] == nil then possible = false; break end end
        if possible then
            for _, id in ipairs(combo.keys or {}) do add(id) end
        end
    end
    if #shortlist < 4 then error("At least four owned heroes required") end
    local best
    local function consider(a, b, c, d)
        local four = {a, b, c, d}
        local r = evaluate(four, roster, passives, data, mode, profiles, objective)
        if not best or r.score > best.score then best = r end
    end
    for i = 1, #shortlist - 3 do
        for j = i + 1, #shortlist - 2 do
            for k = j + 1, #shortlist - 1 do
                for l = k + 1, #shortlist do
                    consider(shortlist[i], shortlist[j], shortlist[k], shortlist[l])
                end
            end
        end
    end
    return best
end

-- Override pemeriksaan animasi di klien saja; tidak mengubah gamepass atau data server.
local originalAutoSkip = setmetatable({}, {__mode = "k"})
function TeamOptimizer.setSkipSummon(ui, enabled)
    assert(type(ui) == "table" and type(ui.AutoSkipOn) == "function", "UI summon belum siap")
    assert(type(enabled) == "boolean", "Status skip harus boolean")
    if enabled then
        if not originalAutoSkip[ui] then originalAutoSkip[ui] = ui.AutoSkipOn end
        ui.AutoSkipOn = function() return true end
    elseif originalAutoSkip[ui] then
        ui.AutoSkipOn = originalAutoSkip[ui]
        originalAutoSkip[ui] = nil
    end
    return true
end

-- UI BOOTSTRAP
if game.PlaceId ~= 127888232241302 then
    warn("Team Planner: hanya untuk Anime Pixel Legends")
    return
end
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Defs = require(ReplicatedStorage.Shared.Defs)
local Passives = require(ReplicatedStorage.Shared.Passives)
local Meta = require(ReplicatedStorage.Shared.Meta)
local UI = require(ReplicatedStorage.Client.UI)
local Net = require(ReplicatedStorage.Shared.Net)
local okLibrary, Zeroin = pcall(function()
    return loadstring(game:HttpGet("https://raw.githubusercontent.com/iSylvesterr/library/refs/heads/main/ZeroLib.lua"))()
end)
if not okLibrary then warn("Team Planner: Zeroin gagal dimuat: " .. tostring(Zeroin)); return end
local Window = Zeroin:Window({Title = "Anime Pixel Team", Color = Color3.fromRGB(0, 205, 122), Version = "1.0"})
local Tab = Window:AddTab({Name = "Team Planner", Icon = "swords"})
local Section = Tab:AddSection("Story / Infinite / Raids / Boss Rush")
Section:AddParagraph({Title = "Metode", Content = "Story fokus wave/AoE; Raids fokus damage boss dan tahan nuke; Boss Rush fokus boss beruntun dan sustain. Skor heuristik, bukan simulasi combat. Analisis tidak mengubah tim.", Icon = "info"})
local objective = "story"
Section:AddDropdown({Title = "Mode pertarungan", Options = {"Story / Infinite", "Raids", "Boss Rush"}, Default = "Story / Infinite", Callback = function(value)
    objective = value == "Raids" and "raid" or (value == "Boss Rush" and "bossRush" or "story")
end})
local mode = "actual"
Section:AddDropdown({Title = "Perhitungan level", Options = {"Level sekarang", "Abaikan level (proyeksi Lv.60)"}, Default = "Level sekarang", Callback = function(value)
    mode = value == "Level sekarang" and "actual" or "projected"
end})
local preview = Section:AddParagraph({Title = "Rekomendasi", Content = "Tekan Analisis untuk membaca hero yang dimiliki. Skor tetap heuristik, bukan lineup sempurna.", Icon = "chart-no-axes-column-increasing"})
local selected = nil
local function notify(title, text)
    Zeroin:MakeNotify({Title = title, Description = text, Content = text, Delay = 5})
end
local function analyze()
    local data = UI.Data()
    assert(type(data) == "table" and type(data.owned) == "table", "Data hero belum tersedia")
    local result = TeamOptimizer.rank(data, Defs.Chars, Passives, mode, {defs = Defs, meta = Meta}, objective)
    local lines = {}
    for i, id in ipairs(result.team) do
        local pos = ({"Depan kiri", "Depan kanan", "Belakang kiri", "Belakang kanan"})[i]
        lines[#lines + 1] = pos .. ": " .. result.units[id].name .. " (Lv." .. tostring(data.lv[id] or 1) .. ")"
    end
    preview:SetContent(table.concat(lines, "\n") .. "\nSkor heuristik: " .. string.format("%.1f", result.score)
        .. " | Mode: " .. (mode == "actual" and "level sekarang" or "proyeksi Lv.60")
        .. " | Tujuan: " .. ({story = "Story / Infinite", raid = "Raids", bossRush = "Boss Rush"})[objective]
        .. "\nTeam-up aktif: " .. (#result.teamUps > 0 and table.concat(result.teamUps, ", ") or "Tidak ada")
        .. "\nProyeksi tidak menaikkan level hero. Equip bisa mereset wave.")
    selected = result
end
Section:AddButton({Title = "Analisis tim terbaik", Callback = function()
    local ok, err = pcall(analyze)
    if not ok then selected = nil; notify("Analisis gagal", tostring(err)) end
end})
Section:AddButton({Title = "Equip rekomendasi", Callback = function()
    if not selected or selected.mode ~= mode or selected.objective ~= objective then
        notify("Analisis dulu", "Jalankan analisis untuk tujuan dan mode level yang dipilih.")
        return
    end
    local ok, err = pcall(function()
        local data = UI.Data()
        assert(type(data) == "table" and data.teamSlot, "Data tim tidak tersedia")
        for _, id in ipairs(selected.team) do assert(data.owned[id] ~= nil, "Hero tidak dimiliki: " .. id) end
        local team = table.clone(selected.team)
        local unchanged = #team == #(data.team or {})
        for i, id in ipairs(team) do if (data.team or {})[i] ~= id then unchanged = false end end
        if unchanged then notify("Tim sudah aktif", "Tidak ada perubahan."); return end
        Net.Event("SetTeam"):FireServer(team)
        -- Refresh via server response/UI.Data, never claim success from a sent event alone.
        task.delay(2, function()
            local latest = UI.Data()
            local match = latest and #(latest.team or {}) == #team
            for i, id in ipairs(team) do if not latest or (latest.team or {})[i] ~= id then match = false end end
            if match then notify("Tim terpasang", "Slot aktif " .. tostring(latest.teamSlot) .. " cocok dengan rekomendasi.")
            else notify("Belum terverifikasi", "Periksa menu Team; server mungkin menolak perubahan.") end
        end)
    end)
    if not ok then notify("Equip gagal", tostring(err)) end
end})

local SummonTab = Window:AddTab({Name = "Summon", Icon = "repeat-2"})
local SummonSection = SummonTab:AddSection("Animasi summon")
SummonSection:AddParagraph({
    Title = "Skip lokal (gratis)",
    Content = "Melewati animasi summon di klien tanpa gamepass. Cutscene Mythic tetap tampil. Tidak membeli atau melakukan summon; pengaturan server tidak berubah.",
    Icon = "info"
})
local skipToggle
local resettingSkip = false
local initializingSkip = true
skipToggle = SummonSection:AddToggle({
    Title = "Skip animasi summon",
    Content = "ON melewati animasi biasa; OFF mengembalikan perilaku game.",
    Default = false,
    Callback = function(enabled)
        if initializingSkip then return end
        if Window:IsDestroyed() then
            TeamOptimizer.setSkipSummon(UI, false)
            return
        end
        if resettingSkip then return end
        local ok, result = pcall(TeamOptimizer.setSkipSummon, UI, enabled)
        if not ok or not result then
            resettingSkip = true
            if skipToggle then skipToggle:Set(false) end
            resettingSkip = false
            notify("Skip gagal", tostring(result))
            return
        end
        notify("Skip summon lokal", enabled and "Aktif. Cutscene Mythic tetap tampil." or "Nonaktif.")
    end
})
if skipToggle then skipToggle:Set(false, true) end
initializingSkip = false
Window:AddConfigTab()
return TeamOptimizer
