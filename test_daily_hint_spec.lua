-- Daily Challenge and Hint (audit 2026-12-08, ideas 2 and 3).
--   * the daily code depends on the day only (DailySeed), in the classic
--     setting whatever the player's own;
--   * today's challenge already played is resumed, not dealt again;
--   * a daily code cracked is reported as that day's Daily Challenge;
--   * the hint is a code that fits every feedback so far, put in the row
--     being typed but not submitted, and makes the game assisted.
-- The real screen.lua runs on top of permissive stubs for KOReader's UI.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

local Stub
Stub = setmetatable({}, {
    __index = function() return Stub end,
    __call = function(_, a, b)
        local o = (a ~= Stub and type(a) == "table" and a) or (type(b) == "table" and b) or nil
        if o and getmetatable(o) == nil then return setmetatable(o, { __index = Stub }) end
        return o or Stub
    end,
    __add = function() return 0 end, __sub = function() return 0 end,
    __mul = function() return 0 end, __div = function() return 0 end,
    __idiv = function() return 0 end, __unm = function() return 0 end,
    __lt = function() return false end, __le = function() return true end,
    __concat = function() return "" end, __len = function() return 0 end,
})

local saved = {}
local stats_rows = {}

local function setup_env()
    saved.path = package.path
    saved.loaded = {}
    for k, v in pairs(package.loaded) do saved.loaded[k] = v end
    saved.preload = {}
    for k, v in pairs(package.preload) do saved.preload[k] = v end
    package.path = DIR .. "?.lua;" .. DIR .. "common/?.lua;" .. package.path
    for _i, m in ipairs({ "daily_seed", "puzzle_stats" }) do package.loaded[m] = nil end
    local i18n = setmetatable({ lang = function() return "en" end, extend = function() end },
        { __call = function(_, s) return s end })
    package.preload["i18n"] = function() return i18n end
    package.preload["ffi/util"] = function()
        return { template = function(s, ...)
            local args = { ... }
            return (tostring(s):gsub("%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
        end }
    end
    package.preload["screen_base"] = function()
        local methods = {}
        local src = assert(io.open(DIR .. "common/screen_base.lua")):read("a")
        for m in src:gmatch("function ScreenBase:([%w_]+)") do methods[m] = true end
        local SB = {}
        SB.extend = function(self, o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end
        return setmetatable(SB, { __index = function(_, k) if methods[k] then return Stub end end })
    end
    package.loaded["stats_exporter"] = {
        get = function(_, id) return stats_rows[id] end,
        record = function(_, id, data)
            local row = stats_rows[id] or {}
            for k, v in pairs(data) do row[k] = v end
            stats_rows[id] = row
        end,
    }
    local searchers = package.searchers or package.loaders
    saved.searcher = function(name)
        if name:match("^ui/") or name:match("^ffi/") or name == "device" or name == "datastorage"
                or name == "luasettings" or name == "games_menu" or name == "settings_dialog" then
            return function() return Stub end, name
        end
        return nil
    end
    table.insert(searchers, 2, saved.searcher)
end

local function teardown_env()
    local searchers = package.searchers or package.loaders
    for i = #searchers, 1, -1 do
        if searchers[i] == saved.searcher then table.remove(searchers, i) end
    end
    for k in pairs(package.loaded) do package.loaded[k] = saved.loaded[k] end
    for k, v in pairs(saved.loaded) do package.loaded[k] = v end
    for k in pairs(package.preload) do package.preload[k] = saved.preload[k] end
    package.path = saved.path
end

local function newPlugin(store)
    store = store or {}
    local PluginBase = require("plugin_base")
    local p = setmetatable({ name = "mastermind" }, { __index = PluginBase })
    p.settings = {
        readSetting = function(_, k) return store[k] end,
        saveSetting = function(_, k, v) store[k] = v end,
        delSetting  = function(_, k) store[k] = nil end,
        flush = function() end,
    }
    p.settings_file = "/tmp/mastermind_daily_spec.lua"
    -- PluginBase sits on stubbed KOReader classes: name the id outright.
    p.getPluginId = function() return "mastermind" end
    return p, store
end

local function newScreen(plugin)
    local Screen = dofile(DIR .. "screen.lua")
    local s = setmetatable({ plugin = plugin }, { __index = Screen })
    s.buildLayout = function() end
    s.board_widget = Stub
    s:init()
    return s
end

-- The day DailySeed reports, for the next draws.
local function setDay(day)
    require("daily_seed").today = function() return day end
end

local function code(b) return table.concat(b.secret, "") end

-- Scores like the board does (blacks, then colours in common).
local function score(secret, guess)
    local b, sr, gr = 0, {}, {}
    for i = 1, #secret do
        if secret[i] == guess[i] then b = b + 1
        else
            sr[secret[i]] = (sr[secret[i]] or 0) + 1
            gr[guess[i]] = (gr[guess[i]] or 0) + 1
        end
    end
    local w = 0
    for s, n in pairs(sr) do w = w + math.min(n, gr[s] or 0) end
    return b, w
end

local function fitsAll(b, c)
    for g, guess in ipairs(b.guesses) do
        local bl, wh = score(c, guess)
        if bl ~= b.feedback[g].blacks or wh ~= b.feedback[g].whites then return false end
    end
    return true
end

-- Every code of the board's setting, by brute force.
local function bruteCount(b)
    local n, k, count = b.code_len, b.num_symbols, 0
    local c = {}
    local function rec(pos)
        if pos > n then
            if not b.allow_duplicates then
                local seen = {}
                for i = 1, n do if seen[c[i]] then return end seen[c[i]] = true end
            end
            if fitsAll(b, c) then count = count + 1 end
            return
        end
        for s = 1, k do c[pos] = s; rec(pos + 1) end
    end
    rec(1)
    return count
end

local function guess(b, list)
    for i, v in ipairs(list) do b.current[i] = v end
    return b:submitGuess()
end

describe("Mastermind Daily Challenge", function()
    local Board
    setup(function()
        setup_env()
        Board = dofile(DIR .. "board.lua")
    end)
    teardown(teardown_env)

    it("deals the same code all day, another one the next day", function()
        setDay(2026343)
        local a, b = Board:new(), Board:new{ code_len = 5, num_symbols = 8, allow_duplicates = false }
        a:newDailyGame()
        math.randomseed(99)  -- whatever math.random did before does not matter
        b:newDailyGame()
        assert.are.equal(code(a), code(b))
        assert.are.equal(2026343, a.daily)
        local codes = { [code(a)] = true }
        local n = 1
        for day = 2026344, 2026350 do
            setDay(day)
            local c = Board:new()
            c:newDailyGame()
            if not codes[code(c)] then n = n + 1 end
            codes[code(c)] = true
        end
        assert.is_true(n >= 7, "a week of daily codes should hardly repeat")
    end)

    it("is always the classic setting", function()
        setDay(2026343)
        local b = Board:new{ code_len = 3, num_symbols = 4, max_attempts = 8, allow_duplicates = false }
        b:newDailyGame()
        assert.are.equal(4, b.code_len)
        assert.are.equal(6, b.num_symbols)
        assert.are.equal(10, b.max_attempts)
        assert.is_true(b.allow_duplicates)
        assert.are.equal(4, #b.secret)
    end)

    it("a regular new game is no Daily Challenge", function()
        setDay(2026343)
        local b = Board:new()
        b:newDailyGame()
        b:newGame()
        assert.is_nil(b.daily)
        local c = Board:new()
        c:load(b:serialize())
        assert.is_nil(c.daily)
    end)

    it("today's challenge resumes where it was after another game", function()
        setDay(2026343)
        local s = newScreen((newPlugin()))
        s:onDailyGame()
        local secret = code(s.board)
        guess(s.board, { 1, 2, 3, 4 })
        s:_save()
        s:onNewGame()
        assert.is_nil(s.board.daily)
        s:onDailyGame()
        assert.are.equal(secret, code(s.board))
        assert.are.equal(1, #s.board.guesses)
        -- the next day: a new challenge
        setDay(2026344)
        s:onDailyGame()
        assert.are.equal(0, #s.board.guesses)
        assert.are.equal(2026344, s.board.daily)
    end)

    it("a daily code cracked is that day's Daily Challenge for the Dashboard", function()
        setDay(2026343)
        local PuzzleStats = require("puzzle_stats")
        local s = newScreen((newPlugin()))
        s:onDailyGame()
        assert.is_nil(s:solveRecord())
        PuzzleStats.observe(s)  -- first look: not solved yet
        guess(s.board, s.board.secret)
        local rec = s:solveRecord()
        assert.are.equal(PuzzleStats.dayOfSeed(2026343), rec.daily)
        assert.is_false(rec.assisted)
        stats_rows = {}
        PuzzleStats.observe(s)
        assert.are.equal(PuzzleStats.dayOfSeed(2026343), stats_rows.mastermind.daily_day)
        assert.are.equal(1, stats_rows._daily_challenge.streak)
    end)

    it("a regular game cracked is no Daily Challenge", function()
        local s = newScreen((newPlugin()))
        s:onNewGame()
        guess(s.board, s.board.secret)
        assert.is_false(s:solveRecord().daily)
    end)
end)

describe("Mastermind hint", function()
    local Board
    setup(function()
        setup_env()
        Board = dofile(DIR .. "board.lua")
    end)
    teardown(teardown_env)

    it("suggests a code that fits every feedback, counted right", function()
        for _i, cfg in ipairs({ { 4, 6, true }, { 4, 6, false }, { 3, 5, true }, { 5, 8, false } }) do
            for seed = 1, 6 do
                math.randomseed(seed)
                local b = Board:new{ code_len = cfg[1], num_symbols = cfg[2], allow_duplicates = cfg[3], max_attempts = 12 }
                b:newGame()
                for _g = 1, 3 do
                    local h = b:findHint()
                    local before = #b.guesses
                    if before > 0 then
                        assert.is_true(fitsAll(b, h.code))
                        assert.are.equal(bruteCount(b), h.count)
                    end
                    -- play it, as a player following the hints would
                    local ok = guess(b, h.code)
                    assert.is_true(ok)
                    if b:isGameOver() then break end
                end
            end
        end
    end)

    it("the secret always fits; one code left is named as the only one", function()
        local b = Board:new()
        b.secret = { 3, 1, 4, 1 }
        guess(b, { 1, 1, 2, 2 })
        guess(b, { 3, 3, 4, 4 })
        guess(b, { 3, 1, 4, 5 })
        local found = false
        b:forEachConsistent(function(c)
            if table.concat(c) == "3141" then found = true end
        end)
        assert.is_true(found)
        local h = b:findHint()
        assert.are.equal(bruteCount(b), h.count)
    end)

    it("fills the row being typed but does not submit it", function()
        math.randomseed(7)
        local b = Board:new()
        b:newGame()
        guess(b, { 1, 1, 2, 2 })
        if b:isGameOver() then return end
        local h = b:applyHint()
        assert.are.equal(1, #b.guesses)
        assert.are.same(h.code, b.current)
        assert.are.equal(1, b:getHintsUsed())
        local c = Board:new()
        c:load(b:serialize())
        assert.are.equal(1, c:getHintsUsed())
    end)

    it("opens with two symbols before any feedback", function()
        local b = Board:new()
        b:newGame()
        local h = b:findHint()
        assert.is_nil(h.count)
        assert.are.same({ 1, 1, 2, 2 }, h.code)
    end)

    it("makes the code cracked an assisted one", function()
        local s = newScreen((newPlugin()))
        local marked = false
        s.markAssisted = function() marked = true end
        s:onNewGame()
        s:onHint()
        assert.is_true(marked)
        guess(s.board, s.board.secret)
        assert.is_true(s:solveRecord().assisted)
    end)

    it("stays fast on the largest setting (5 pegs, 8 symbols)", function()
        math.randomseed(3)
        local b = Board:new{ code_len = 5, num_symbols = 8 }
        b:newGame()
        guess(b, { 1, 2, 3, 4, 5 })
        local t = os.clock()
        if not b:isGameOver() then b:findHint() end
        -- about 10 ms under LuaJIT on a Mac (x25 on a Kobo): a generous bound
        assert.is_true(os.clock() - t < 2)
    end)
end)
