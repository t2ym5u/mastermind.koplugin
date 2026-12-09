-- ---------------------------------------------------------------------------
-- MastermindBoard — game logic for Mastermind
-- ---------------------------------------------------------------------------

local DailySeed = require("daily_seed")

local MastermindBoard = {}
MastermindBoard.__index = MastermindBoard

local DEFAULT_CODE_LEN       = 4
local DEFAULT_NUM_SYMBOLS    = 6
local DEFAULT_MAX_ATTEMPTS   = 10
local DEFAULT_ALLOW_DUPES    = true

local function score(secret, guess, n_pos, n_sym)
    local blacks = 0
    local sec_rem, gue_rem = {}, {}
    for i = 1, n_pos do
        if secret[i] == guess[i] then
            blacks = blacks + 1
        else
            sec_rem[secret[i]] = (sec_rem[secret[i]] or 0) + 1
            gue_rem[guess[i]]   = (gue_rem[guess[i]] or 0) + 1
        end
    end
    local whites = 0
    for c = 1, n_sym do
        whites = whites + math.min(sec_rem[c] or 0, gue_rem[c] or 0)
    end
    return blacks, whites
end

function MastermindBoard:new(opts)
    opts = opts or {}
    local o = setmetatable({}, self)
    o.code_len        = tonumber(opts.code_len)       or DEFAULT_CODE_LEN
    o.num_symbols     = tonumber(opts.num_symbols)    or DEFAULT_NUM_SYMBOLS
    o.max_attempts    = tonumber(opts.max_attempts)   or DEFAULT_MAX_ATTEMPTS
    if opts.allow_duplicates ~= nil then
        o.allow_duplicates = opts.allow_duplicates
    else
        o.allow_duplicates = DEFAULT_ALLOW_DUPES
    end
    o.secret   = nil
    o.guesses  = {}
    o.feedback = {}
    o.current  = {}
    o.solved   = false
    o.failed   = false
    o.daily    = nil   -- DailySeed.today() of a Daily Challenge code
    o.hints_used = 0
    for i = 1, o.code_len do o.current[i] = 0 end
    return o
end

function MastermindBoard:newGame()
    self.guesses  = {}
    self.feedback = {}
    self.solved   = false
    self.failed   = false
    self.daily    = nil
    self.hints_used = 0
    self.current  = {}
    for i = 1, self.code_len do self.current[i] = 0 end

    local secret = {}
    if self.allow_duplicates then
        for i = 1, self.code_len do
            secret[i] = math.random(1, self.num_symbols)
        end
    else
        local pool = {}
        for i = 1, self.num_symbols do pool[i] = i end
        for i = #pool, 2, -1 do
            local j = math.random(i)
            pool[i], pool[j] = pool[j], pool[i]
        end
        for i = 1, self.code_len do
            secret[i] = pool[i]
        end
    end
    self.secret = secret
end

-- The Daily Challenge: the same code for everyone today, always in the
-- classic setting (4 pegs, 6 symbols, repeats allowed, 10 rows), whatever
-- the player's own settings. `day` is DailySeed.today()'s value; the code
-- is drawn from math.random under the day's seed (DailySeed.run).
MastermindBoard.DAILY = { code_len = 4, num_symbols = 6, max_attempts = 10, allow_duplicates = true }

function MastermindBoard:newDailyGame()
    for k, v in pairs(MastermindBoard.DAILY) do self[k] = v end
    DailySeed.run("mastermind", function() self:newGame() end)
    self.daily = DailySeed.today()
end

function MastermindBoard:setSlot(pos, symbol)
    if self:isGameOver() then return false end
    if pos < 1 or pos > self.code_len then return false end
    self.current[pos] = symbol
    return true
end

function MastermindBoard:clearCurrent()
    for i = 1, self.code_len do
        self.current[i] = 0
    end
end

function MastermindBoard:submitGuess()
    if self:isGameOver() then
        return false, "game over"
    end
    for i = 1, self.code_len do
        if (self.current[i] or 0) == 0 then
            return false, "incomplete"
        end
    end

    local guess = {}
    for i = 1, self.code_len do guess[i] = self.current[i] end

    local blacks, whites = score(self.secret, guess, self.code_len, self.num_symbols)
    local result = { blacks = blacks, whites = whites }

    self.guesses[#self.guesses + 1]  = guess
    self.feedback[#self.feedback + 1] = result

    if blacks == self.code_len then
        self.solved = true
    elseif #self.guesses >= self.max_attempts then
        self.failed = true
    end

    self:clearCurrent()
    return true, result
end

-- ---------------------------------------------------------------------------
-- Hint: the codes that still fit every guess and its feedback
-- ---------------------------------------------------------------------------

-- Calls visit(code) for every code (repeats allowed or not, as the game is
-- set) that would have given exactly the feedback received for every guess
-- so far; stops early when visit returns true. Depth-first over positions,
-- pruned on each guess's black and total (black + white) counts, so a
-- couple of guesses cut the 8^5 worst case down to a few hundred leaves.
function MastermindBoard:forEachConsistent(visit)
    local n, k = self.code_len, self.num_symbols
    local guesses, feedback = self.guesses, self.feedback
    local G = #guesses
    -- Per guess: blacks so far, colour overlap so far, and how many of each
    -- symbol the guess holds / the partial code has used against it.
    local blacks, overlap, gcount, used = {}, {}, {}, {}
    for g = 1, G do
        blacks[g], overlap[g], used[g] = 0, 0, {}
        local cnt = {}
        for i = 1, n do
            local s = guesses[g][i]
            cnt[s] = (cnt[s] or 0) + 1
        end
        gcount[g] = cnt
    end
    local code, taken = {}, {}
    local stop = false
    local function place(pos)
        if pos > n then
            local copy = {}
            for i = 1, n do copy[i] = code[i] end
            if visit(copy) then stop = true end
            return
        end
        local left = n - pos   -- positions still free after this one
        for s = 1, k do
            if self.allow_duplicates or not taken[s] then
                local ok = true
                for g = 1, G do
                    local b = blacks[g] + (guesses[g][pos] == s and 1 or 0)
                    local u = used[g][s] or 0
                    local o = overlap[g] + ((u < (gcount[g][s] or 0)) and 1 or 0)
                    local fb = feedback[g]
                    local total = fb.blacks + fb.whites
                    if b > fb.blacks or b + left < fb.blacks
                            or o > total or o + left < total then
                        ok = false
                        break
                    end
                end
                if ok then
                    code[pos] = s
                    taken[s] = true
                    local saved_b, saved_o = {}, {}
                    for g = 1, G do
                        saved_b[g], saved_o[g] = blacks[g], overlap[g]
                        if guesses[g][pos] == s then blacks[g] = blacks[g] + 1 end
                        local u = used[g][s] or 0
                        if u < (gcount[g][s] or 0) then overlap[g] = overlap[g] + 1 end
                        used[g][s] = u + 1
                    end
                    place(pos + 1)
                    for g = 1, G do
                        blacks[g], overlap[g] = saved_b[g], saved_o[g]
                        used[g][s] = used[g][s] - 1
                    end
                    taken[s] = nil
                    if stop then return end
                end
            end
        end
    end
    place(1)
end

-- What the Hint button suggests: { code = {...}, count = n } where `code`
-- fits every feedback received so far and `count` is how many codes still
-- do (the secret among them, so never 0 while the game goes on). Before
-- the first guess every code fits: the suggestion is then the classic
-- opening (two symbols, half and half; all different without repeats),
-- with count = nil. Nil once the game is over.
function MastermindBoard:findHint()
    if self:isGameOver() or not self.secret then return nil end
    local n = self.code_len
    if #self.guesses == 0 then
        local code = {}
        for i = 1, n do
            if self.allow_duplicates then
                code[i] = (i <= math.ceil(n / 2)) and 1 or 2
            else
                code[i] = i
            end
        end
        return { code = code }
    end
    local list = {}
    self:forEachConsistent(function(code) list[#list + 1] = code end)
    if #list == 0 then return nil end
    -- Any of them is a sound next guess; a random one, so asking twice can
    -- show another way to go.
    return { code = list[math.random(#list)], count = #list }
end

-- Puts the hint's code in the row being typed (not submitted) and counts
-- the hint. Returns the hint, or nil.
function MastermindBoard:applyHint()
    local hint = self:findHint()
    if not hint then return nil end
    for i = 1, self.code_len do self.current[i] = hint.code[i] end
    self.hints_used = (self.hints_used or 0) + 1
    return hint
end

function MastermindBoard:getHintsUsed()
    return self.hints_used or 0
end

function MastermindBoard:isGameOver()
    return self.solved or self.failed
end

function MastermindBoard:getAttempts()
    return #self.guesses
end

function MastermindBoard:serialize()
    local guesses_copy = {}
    for i, g in ipairs(self.guesses) do
        guesses_copy[i] = {}
        for j, v in ipairs(g) do guesses_copy[i][j] = v end
    end
    local feedback_copy = {}
    for i, f in ipairs(self.feedback) do
        feedback_copy[i] = { blacks = f.blacks, whites = f.whites }
    end
    local secret_copy = nil
    if self.secret then
        secret_copy = {}
        for i, v in ipairs(self.secret) do secret_copy[i] = v end
    end
    local current_copy = {}
    for i, v in ipairs(self.current) do current_copy[i] = v end
    return {
        code_len         = self.code_len,
        num_symbols      = self.num_symbols,
        max_attempts     = self.max_attempts,
        allow_duplicates = self.allow_duplicates,
        secret           = secret_copy,
        guesses          = guesses_copy,
        feedback         = feedback_copy,
        current          = current_copy,
        solved           = self.solved,
        failed           = self.failed,
        daily            = self.daily,
        hints_used       = self.hints_used,
    }
end

function MastermindBoard:load(data)
    if type(data) ~= "table" or not data.secret then
        self:newGame()
        return false
    end
    self.code_len         = tonumber(data.code_len)       or self.code_len
    self.num_symbols      = tonumber(data.num_symbols)    or self.num_symbols
    self.max_attempts     = tonumber(data.max_attempts)   or self.max_attempts
    self.allow_duplicates = (data.allow_duplicates ~= nil) and data.allow_duplicates or self.allow_duplicates
    self.secret   = data.secret
    self.guesses  = data.guesses  or {}
    self.feedback = data.feedback or {}
    self.solved   = data.solved   or false
    self.failed   = data.failed   or false
    self.current  = data.current  or {}
    self.daily    = tonumber(data.daily)
    self.hints_used = tonumber(data.hints_used) or 0
    for i = 1, self.code_len do
        if not self.current[i] then self.current[i] = 0 end
    end
    return true
end

return MastermindBoard
