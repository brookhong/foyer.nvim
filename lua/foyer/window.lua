-- The windows foyer shows its prompts and terminals in: opening one (a float,
-- a split kept per terminal, or the user's own window borrowed), naming it,
-- and putting it away again without leaving anything of foyer's behind.
local M = {}

-- Remove the history filter's highlight from {win_id}, and only that: the
-- window may be the user's own, with matches of its own in it.
local function clear_foyer_matches(win_id)
    win_id = win_id or vim.api.nvim_get_current_win()
    for _, m in ipairs(vim.fn.getmatches(win_id)) do
        if m.group == 'FoyerMatch' then
            vim.fn.matchdelete(m.id, win_id)
        end
    end
end

-- The prompt split above or below terminal window {term_win}, if open.
local function prompt_pane(term_win)
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(vim.api.nvim_win_get_tabpage(term_win))) do
        if vim.w[win].foyer_pane_of == term_win then return win end
    end
end

-- A window in this tab page showing {buf}, if any.
local function shown_here(buf)
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_get_buf(win) == buf then return win end
    end
end

-- Put away a window this plugin opened, then drop {bufnr} if given. A float
-- or a split is the plugin's own and simply closes; a window the plugin only
-- borrowed -- the user's, with a prompt put in it -- is handed back the buffer
-- it was showing, since closing it would take the user's layout with it.
local function dismiss(win_id, bufnr)
    -- A prompt split beside it goes first; one that is itself that split
    -- hands the cursor back to its terminal.
    local pane = vim.api.nvim_win_is_valid(win_id) and prompt_pane(win_id)
    if pane then vim.api.nvim_win_close(pane, true) end
    local term_win = vim.api.nvim_win_is_valid(win_id) and vim.w[win_id].foyer_pane_of or nil
    if vim.api.nvim_win_is_valid(win_id) then
        local back = vim.w[win_id].foyer_return_buf
        if back == nil then
            -- Nothing to hand back. Close it if it is ours to close; a window
            -- of the user's is left alone -- the terminal's mappings outlive
            -- the borrowing, and may be pressed after the user got there some
            -- other way.
            if vim.w[win_id].foyer_own then
                vim.api.nvim_win_close(win_id, true)
            end
        else
            vim.w[win_id].foyer_return_buf = nil
            clear_foyer_matches(win_id)
            if vim.api.nvim_buf_is_valid(back) and back ~= bufnr then
                vim.api.nvim_win_set_buf(win_id, back)
            else
                vim.api.nvim_win_call(win_id, function() vim.cmd('enew') end)
            end
        end
    end
    -- A prompt split beside its terminal is also the one the terminal's <C-o>
    -- goes back to: it stays, for that, with the draft discarded and what it
    -- carried with it, as a send would leave it.
    if term_win and bufnr and vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_win_is_valid(term_win)
        and vim.w[term_win].foyer_prompt == bufnr then
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {})
        vim.b[bufnr].foyer_selection = nil
        vim.b[bufnr].foyer_title = vim.b[bufnr].foyer_bare_title or vim.b[bufnr].foyer_title
        bufnr = nil
    end
    -- Nor while another window of foyer's shows it or goes back to it with
    -- <C-o>: one split off this one, sharing its prompt.
    if bufnr then
        for _, win in ipairs(vim.api.nvim_list_wins()) do
            if win ~= win_id and (vim.w[win].foyer_own or vim.w[win].foyer_return_buf ~= nil)
                and (vim.api.nvim_win_get_buf(win) == bufnr or vim.w[win].foyer_prompt == bufnr) then
                bufnr = nil
                break
            end
        end
    end
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
        -- Wiping a buffer closes the windows showing it, and a window left
        -- showing it here is the user's: give it something else first.
        for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
            vim.api.nvim_win_call(win, function()
                local alt = vim.fn.bufnr('#')
                if alt > 0 and alt ~= bufnr and vim.api.nvim_buf_is_valid(alt) then
                    vim.api.nvim_win_set_buf(win, alt)
                else
                    vim.cmd('enew')
                end
            end)
        end
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end
    if term_win and vim.api.nvim_win_is_valid(term_win) and not vim.api.nvim_win_is_valid(win_id) then
        vim.api.nvim_set_current_win(term_win)
    end
end

-- The frame names what the window is showing: a float wears it on its border,
-- a split in its winbar. A float's title has to be set with its position --
-- nvim_win_get_config() reports no position while there is no title.
local function set_window_title(win_id, title)
    local cfg = vim.api.nvim_win_get_config(win_id)
    if cfg.relative ~= '' then
        cfg.title = ' ' .. title .. ' '
        cfg.title_pos = 'center'
        vim.api.nvim_win_set_config(win_id, cfg)
    else
        -- For the buffer in it, not the window: a borrowed window gets its
        -- own buffer back without the frame of what was shown in it.
        vim.wo[win_id][0].winbar = ' ' .. title .. ' '
    end
end

-- Pick up where the user left off: the end of the last line, with startinsert!
-- supplying the column.
local function insert_at_end(bufnr, win_id)
    vim.api.nvim_win_set_cursor(win_id, { vim.api.nvim_buf_line_count(bufnr), 0 })
    vim.cmd('startinsert!')
end

local active_cmd_wins = {}

-- What kind of window a {type} opens: 'split', 'current', 'pane' or 'float'.
local function window_kind(type)
    if type == 'split' or type == 'current' or type == 'pane' then return type end
    return 'float'
end

-- The prompt {win_id} belongs to: the one shown, or the one its terminal's
-- <C-o> goes back to.
local function window_prompt(win_id)
    local shown = vim.api.nvim_win_get_buf(win_id)
    if vim.b[shown].foyer_prompt then return shown end
    return vim.w[win_id].foyer_prompt
end

-- The terminal {win_id} is for, read from what it shows rather than kept on
-- the window, which a prompt borrowing it -- a global terminal's -- would
-- leave out of date: a prompt's own terminal, or the terminal itself.
local function window_term(win_id)
    local shown = vim.api.nvim_win_get_buf(win_id)
    if vim.b[shown].foyer_prompt then return vim.b[shown].foyer_term end
    if vim.bo[shown].buftype == 'terminal' then return shown end
end

-- Whether {win} is one of foyer's: a split or float it opened, or the user's
-- window it borrowed and owes a buffer back.
local function is_foyer_window(win)
    return vim.w[win].foyer_own == true or vim.w[win].foyer_return_buf ~= nil
end

-- foyer's window for {term}, showing it or a prompt for it, in another tab
-- page -- none if this one has one already. A prompt split beside a terminal
-- is not one: it goes with the terminal's window.
local function window_elsewhere(term)
    local here = vim.api.nvim_get_current_tabpage()
    local found
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        if is_foyer_window(win) and not vim.w[win].foyer_pane_of and window_term(win) == term then
            if vim.api.nvim_win_get_tabpage(win) == here then return nil end
            found = found or win
        end
    end
    return found
end

-- Give up {win}, keeping whatever it shows: the buffer a borrowed window
-- showed goes back in, and one of foyer's closes -- unless it is the last of
-- its tab page, which closing would take along, when it is left empty and
-- the user's.
local function release(win)
    local pane = prompt_pane(win)
    if pane then vim.api.nvim_win_close(pane, true) end
    clear_foyer_matches(win)
    vim.w[win].foyer_prompt = nil
    local back = vim.w[win].foyer_return_buf
    if back ~= nil then
        vim.w[win].foyer_return_buf = nil
        if vim.api.nvim_buf_is_valid(back) then
            vim.api.nvim_win_set_buf(win, back)
        else
            vim.api.nvim_win_call(win, function() vim.cmd('enew') end)
        end
        return
    end
    local others = vim.tbl_filter(function(w)
        return w ~= win and vim.api.nvim_win_get_config(w).relative == ''
    end, vim.api.nvim_tabpage_list_wins(vim.api.nvim_win_get_tabpage(win)))
    if vim.api.nvim_win_get_config(win).relative ~= '' or #others > 0 then
        vim.api.nvim_win_close(win, true)
    else
        vim.w[win].foyer_own = nil
        vim.api.nvim_win_call(win, function() vim.cmd('enew') end)
    end
end

-- Prompts set aside in a window when another terminal took it, by window and
-- then by terminal buffer: the draft in one is the user's, and comes back
-- when its terminal is launched in that window again.
local parked = {}

local function park_prompt(win_id, prompt)
    if not (prompt and vim.api.nvim_buf_is_valid(prompt)) then return end
    local term = vim.b[prompt].foyer_term
    if not term then return end
    parked[win_id] = parked[win_id] or {}
    parked[win_id][term] = prompt
end

-- The prompt parked in {win_id} for {term}, taken out of the parking: only
-- one still there and shown nowhere else.
local function unpark_prompt(win_id, term)
    local prompt = parked[win_id] and parked[win_id][term]
    if not prompt then return nil end
    parked[win_id][term] = nil
    if vim.api.nvim_buf_is_valid(prompt) and #vim.fn.win_findbuf(prompt) == 0 then
        return prompt
    end
end

-- Take the prompts parked in {win} out of it, for another window to adopt.
local function take_parked(win)
    local carried = parked[win]
    parked[win] = nil
    return carried
end

-- Park {carried} in {win}, but for a terminal with a prompt parked there
-- already: that one stays, and the one carried in is wiped, unless shown.
local function adopt_parked(win, carried)
    for term, prompt in pairs(carried or {}) do
        parked[win] = parked[win] or {}
        if parked[win][term] == nil then
            parked[win][term] = prompt
        elseif vim.api.nvim_buf_is_valid(prompt) and #vim.fn.win_findbuf(prompt) == 0 then
            vim.api.nvim_buf_delete(prompt, { force = true })
        end
    end
end

-- The window has gone, and with it the place its parked prompts come back to.
-- They are kept, for left_behind() to find.
local function drop_parked(win_id)
    parked[win_id] = nil
end

-- A prompt for {term} nothing leads back to any more: its window closed, by
-- the user or with the windows around it, and no window shows it, parks it or
-- goes back to it with <C-o>. The one with a draft in it, the newest first; the
-- others for {term} are wiped, so they do not pile up. Nil if there is none.
local function left_behind(term)
    if not term then return nil end
    local held = {}
    for _, by_term in pairs(parked) do
        for _, prompt in pairs(by_term) do held[prompt] = true end
    end
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        local prompt = vim.w[win].foyer_prompt
        if prompt then held[prompt] = true end
    end
    local found = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) and vim.b[buf].foyer_prompt and vim.b[buf].foyer_term == term
            and not held[buf] and #vim.fn.win_findbuf(buf) == 0 then
            table.insert(found, buf)
        end
    end
    local function draft(buf)
        return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n'):find('%S') ~= nil
    end
    table.sort(found, function(a, b)
        if draft(a) ~= draft(b) then return draft(a) end
        return a > b
    end)
    for i = 2, #found do vim.api.nvim_buf_delete(found[i], { force = true }) end
    return found[1]
end

-- A scratch buffer that inherits the source buffer's indent settings, so text
-- edited here keeps the shape it had over there.
local function new_cmd_buf()
    local src = vim.api.nvim_get_current_buf()
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.bo[bufnr].modifiable = true
    vim.b[bufnr].foyer_prompt = true
    for _, opt in ipairs({ 'expandtab', 'tabstop', 'shiftwidth', 'softtabstop' }) do
        vim.bo[bufnr][opt] = vim.bo[src][opt]
    end
    return bufnr
end

-- {on_ready} is called with reused = true when the window already held a
-- prompt, so a caller can re-point that draft at what this send
-- carries instead of silently handing back the state of the send before it.
--
-- {opts.term} is the terminal the window is for. A window of foyer's showing
-- it, or its prompt, in another tab page -- and none in this one -- is moved
-- here: given up there, and its prompt, draft and all, shown here, with the
-- prompts parked in it, so that one terminal is not foyer's in two tab
-- pages, each window's keys taking the other for its own. A split or a float
-- of foyer's already open in this tab page is reused rather than stacked:
-- for the same terminal, a prompt in it is handed back as it is; for another
-- one, the old prompt is parked, draft and all, and the window given to the
-- new terminal's own prompt -- the one parked there for it before, or a
-- fresh one.
-- {opts.float} overrides the config a float is opened with.
--
-- {type} 'pane' splits the current window -- a terminal -- for its prompt,
-- on {opts.side}, 'above' or 'below' it: {opts.prompt}, draft and all, if it
-- is that terminal's and shown nowhere, else a fresh one. Never reused, nor
-- moved between tab pages.
local function create_window(type, title, on_ready, opts)
    opts = opts or {}
    local term = opts.term
    local kind = window_kind(type)
    if kind == 'pane' then
        local term_win = vim.api.nvim_get_current_win()
        local draft = opts.prompt
        if not (draft and vim.api.nvim_buf_is_valid(draft) and vim.b[draft].foyer_term == term
            and #vim.fn.win_findbuf(draft) == 0) then
            draft = nil
        end
        draft = draft or left_behind(term)
        local bufnr = draft or new_cmd_buf()
        -- As small as its text, and the winbar; it grows as the text does,
        -- up to half of what the two windows share, see fit() below.
        local total = vim.api.nvim_win_get_height(term_win)
        local ok, win_id = pcall(vim.api.nvim_open_win, bufnr, true, {
            split = opts.side == 'below' and 'below' or 'above', win = term_win, height = 2,
        })
        if not ok then
            if not draft then vim.api.nvim_buf_delete(bufnr, { force = true }) end
            vim.notify('foyer.nvim: no room for a prompt beside the terminal', vim.log.levels.WARN)
            return
        end
        vim.w[win_id].foyer_own = true
        vim.w[win_id].foyer_pane_of = term_win
        -- Only the prompt is ever shown in it.
        vim.wo[win_id].winfixbuf = true
        -- The terminal's prompt now, for its <C-o> and its close keys.
        vim.w[term_win].foyer_prompt = bufnr
        set_window_title(win_id, title)
        vim.wo[win_id][0].relativenumber = true
        vim.wo[win_id][0].cursorline = true
        -- Tall enough for the text as it wraps, and the winbar, never
        -- shrinking while open: a terminal resized redraws, and a window
        -- going back and forth as text is deleted and retyped would have it
        -- redraw for nothing. Past half of the two, the prompt scrolls.
        local cap = math.max(2, math.floor(total / 2))
        local function fit()
            if not vim.api.nvim_win_is_valid(win_id) then return end
            local rows = vim.api.nvim_win_text_height(win_id, {}).all
            local want = math.min(rows + 1, cap)
            if want > vim.api.nvim_win_get_height(win_id) then
                vim.api.nvim_win_set_height(win_id, want)
            end
        end
        fit()
        -- It lives only while its terminal is shown beside it. Checked once
        -- the change is done: no window may close while one is closing.
        local group = vim.api.nvim_create_augroup('foyer_pane_' .. win_id, { clear = true })
        local function check()
            if not vim.api.nvim_win_is_valid(win_id) then
                return pcall(vim.api.nvim_del_augroup_by_id, group)
            end
            local paired = vim.b[vim.api.nvim_win_get_buf(win_id)].foyer_prompt
            if paired and vim.api.nvim_win_is_valid(term_win) and vim.api.nvim_win_get_buf(term_win) == term then
                return
            end
            pcall(vim.api.nvim_del_augroup_by_id, group)
            -- Forced to show a file (:edit!), or the last window left: no
            -- longer a split beside anything, but an ordinary window.
            if not paired or not pcall(vim.api.nvim_win_close, win_id, true) then
                vim.wo[win_id].winfixbuf = false
                vim.w[win_id].foyer_pane_of = nil
                if not paired then vim.w[win_id].foyer_own = nil end
            end
        end
        vim.api.nvim_create_autocmd({ 'WinClosed', 'BufWinEnter' }, {
            group = group,
            callback = function() vim.schedule(check) end,
        })
        vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
            group = group, buffer = bufnr,
            callback = function()
                if vim.api.nvim_get_current_win() == win_id then fit() end
            end,
        })
        if on_ready then on_ready(bufnr, win_id, draft ~= nil) end
        return
    end
    local tracked = term ~= nil and kind ~= 'current'
    local reuse = tracked and active_cmd_wins[kind] or nil
    if reuse and not vim.api.nvim_win_is_valid(reuse) then reuse = nil end
    -- Only in this tab page: one elsewhere is left where it is.
    if reuse and vim.api.nvim_win_get_tabpage(reuse) ~= vim.api.nvim_get_current_tabpage() then
        reuse = nil
    end
    -- The prompt of the terminal's window in another tab page, brought here.
    local moved, carried
    local existing = term and window_elsewhere(term)
    if existing then
        moved = window_prompt(existing)
        -- Before it closes, which would wipe them.
        carried = take_parked(existing)
        release(existing)
        if not (moved and vim.api.nvim_buf_is_valid(moved) and vim.b[moved].foyer_term == term
            and #vim.fn.win_findbuf(moved) == 0) then
            moved = nil
        end
    end
    -- Still foyer's only while it shows a prompt or a terminal of ours. A
    -- file the user opened in it, or kept it for with :only, makes it theirs:
    -- treating that file as the prompt would hang a prompt's mappings on it.
    if reuse then
        local shown = vim.api.nvim_win_get_buf(reuse)
        if not (vim.b[shown].foyer_prompt or vim.bo[shown].buftype == 'terminal') then
            active_cmd_wins[kind] = nil
            reuse = nil
        end
    end

    local same = reuse and window_term(reuse) == term

    -- The prompt to hand back as it is, draft and all, if there is one.
    local back
    if same then
        local shown = vim.api.nvim_win_get_buf(reuse)
        if vim.bo[shown].buftype ~= 'terminal' then
            back = shown
        else
            -- The terminal, left by a send or looked at with <C-o>: its
            -- prompt is behind it, empty after a send, a draft before one.
            local prompt = vim.w[reuse].foyer_prompt
            if prompt and vim.api.nvim_buf_is_valid(prompt) and vim.b[prompt].foyer_term == term then
                -- Open already in a window here -- a split beside the
                -- terminal: that is where it is, draft and all.
                local open = shown_here(prompt)
                if open then
                    vim.api.nvim_set_current_win(open)
                    if on_ready then on_ready(prompt, open, true) end
                    return
                end
                if #vim.fn.win_findbuf(prompt) == 0 then back = prompt end
            end
        end
    elseif reuse then
        -- Another terminal's window: park its prompt, and bring back this
        -- terminal's, if one was parked here.
        park_prompt(reuse, window_prompt(reuse))
        -- A global terminal's prompt borrowed this window from under the
        -- prompt it showed, and saved that to hand back. The window is ours,
        -- and nothing in it is the user's to hand back: park that one too.
        local saved = vim.w[reuse].foyer_return_buf
        if saved and vim.w[reuse].foyer_own then
            vim.w[reuse].foyer_return_buf = nil
            if vim.api.nvim_buf_is_valid(saved) and vim.b[saved].foyer_prompt then
                park_prompt(reuse, saved)
            end
        end
        -- One parked here for this terminal gives way to the one moved in,
        -- the one in use.
        local parked_here = unpark_prompt(reuse, term)
        if moved and parked_here then vim.api.nvim_buf_delete(parked_here, { force = true }) end
        back = moved or parked_here
    end

    if back then
        adopt_parked(reuse, carried)
        vim.api.nvim_set_current_win(reuse)
        if vim.api.nvim_win_get_buf(reuse) ~= back then
            vim.api.nvim_win_set_buf(reuse, back)
        end
        vim.w[reuse].foyer_prompt = nil
        if on_ready then on_ready(back, reuse, true) end
        return
    end

    moved = moved or left_behind(term)
    local bufnr = moved or new_cmd_buf()
    local win_id

    if reuse then
        -- A terminal left in this window by the last send, or another
        -- terminal's prompt or terminal: put a fresh prompt in front of it.
        win_id = reuse
        vim.api.nvim_set_current_win(win_id)
        vim.api.nvim_win_set_buf(win_id, bufnr)
        -- The old prompt is parked or gone; <C-o> here is the new one's.
        vim.w[win_id].foyer_prompt = nil
    elseif type == "split" then
        win_id = vim.api.nvim_open_win(bufnr, true, {
            split = 'right',
        })
    elseif type == "current" then
        -- Borrow the window in front of the user. What it showed is what it
        -- goes back to -- unless that is a prompt or a terminal of ours, left
        -- there by the last send, when the buffer from before that still is.
        win_id = vim.api.nvim_get_current_win()
        local shown = vim.api.nvim_win_get_buf(win_id)
        local ours = vim.b[shown].foyer_prompt or vim.bo[shown].buftype == 'terminal'
        if not ours or vim.w[win_id].foyer_return_buf == nil then
            vim.w[win_id].foyer_return_buf = shown
        end
        vim.api.nvim_win_set_buf(win_id, bufnr)
    else
        local width = vim.o.columns - 32
        local col = math.floor((vim.o.columns - width) / 2)
        local row = 1

        local float = vim.tbl_deep_extend('force', {
            relative = 'editor',
            width = width,
            height = 10,
            col = col,
            row = row,
            border = 'rounded',
            footer = { { " Press <Ctrl-c> or <Esc> to close this window ", "FloatFooter" } },
            footer_pos = "right",
        }, opts.float or {})

        win_id = vim.api.nvim_open_win(bufnr, true, float)
    end

    -- Ours to close, unless it was borrowed: dismiss() closes only these.
    if type ~= "current" and not reuse then vim.w[win_id].foyer_own = true end
    set_window_title(win_id, title)
    vim.wo[win_id][0].relativenumber = true
    vim.wo[win_id][0].cursorline = true

    adopt_parked(win_id, carried)
    if on_ready then
        on_ready(bufnr, win_id, moved ~= nil)
    end

    -- Only a split and a float for a terminal are tracked: they are the ones
    -- that get reused. edit_selection()'s float is for no terminal, and left
    -- alone.
    if not reuse and tracked then
        active_cmd_wins[kind] = win_id
        vim.api.nvim_create_autocmd('WinClosed', {
            pattern = tostring(win_id),
            once = true,
            -- Only while it is still tracked: one the user took over has
            -- been replaced, and closing it must not forget its successor.
            callback = function()
                if active_cmd_wins[kind] == win_id then active_cmd_wins[kind] = nil end
                -- Not while the window is being closed: wiping a buffer it
                -- still shows would try to close it again.
                vim.schedule(function() drop_parked(win_id) end)
            end,
        })
    end
end

-- The kind of window -- 'split' or 'float' -- {win_id} is, if it is the one
-- foyer keeps of that kind, in which a terminal launched is handed the window.
local function tracked_kind(win_id)
    for kind, win in pairs(active_cmd_wins) do
        if win == win_id then return kind end
    end
end

-- A tab page left with nothing of the user's in it -- only foyer's prompts and
-- terminals, once the window they were opened beside has closed -- is put
-- away with them. Not the last tab page: that would end the session. A
-- window of the user's showing a terminal of foyer's is theirs, and so is
-- one a prompt only borrowed, and one of foyer's they have put a file in.
local function tidy(tab)
    if not vim.api.nvim_tabpage_is_valid(tab) or #vim.api.nvim_list_tabpages() < 2 then return end
    local ours, floats = {}, {}
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        local shown = vim.api.nvim_win_get_buf(win)
        local own = vim.w[win].foyer_own == true
            and (vim.b[shown].foyer_prompt == true or vim.b[shown].foyer_terminal == true)
        if vim.api.nvim_win_get_config(win).relative ~= '' then
            table.insert(floats, win)
        elseif own then
            table.insert(ours, win)
        else
            return
        end
    end
    if #ours == 0 then return end
    -- Floats first: a tab page cannot be left with floats alone.
    for _, win in ipairs(floats) do pcall(vim.api.nvim_win_close, win, true) end
    for _, win in ipairs(ours) do pcall(vim.api.nvim_win_close, win, true) end
end

vim.api.nvim_create_autocmd('WinClosed', {
    group = vim.api.nvim_create_augroup('foyer_tidy', { clear = true }),
    callback = function(ev)
        local win = tonumber(ev.match)
        if not (win and vim.api.nvim_win_is_valid(win)) then return end
        local tab = vim.api.nvim_win_get_tabpage(win)
        -- Once it has gone: no window may close while one is closing.
        vim.schedule(function() tidy(tab) end)
    end,
})

-- A window split off one of foyer's -- :split, :vsplit, CTRL-W s -- shows the
-- same prompt or terminal, but a split copies no window variables: without
-- them, its keys would be Vim's, <CR> no close and <C-o> no way back to the
-- prompt. It is foyer's too: closed by its keys, going back to the same
-- prompt. Not the one foyer keeps and reuses, which stays the original.
-- Checked once the split is done, when what it shows is settled.
vim.api.nvim_create_autocmd('WinNew', {
    group = vim.api.nvim_create_augroup('foyer_split_off', { clear = true }),
    callback = function()
        local new = vim.api.nvim_get_current_win()
        local from = vim.fn.win_getid(vim.fn.winnr('#'))
        vim.schedule(function()
            if not (vim.api.nvim_win_is_valid(new) and from ~= 0 and vim.api.nvim_win_is_valid(from)) then return end
            if vim.w[new].foyer_own or not is_foyer_window(from) then return end
            if vim.api.nvim_win_get_config(new).relative ~= '' then return end
            local buf = vim.api.nvim_win_get_buf(new)
            if buf ~= vim.api.nvim_win_get_buf(from) then return end
            if not (vim.b[buf].foyer_prompt or vim.b[buf].foyer_terminal) then return end
            vim.w[new].foyer_own = true
            vim.w[new].foyer_prompt = vim.w[from].foyer_prompt
        end)
    end,
})

M.tracked_kind = tracked_kind
M.prompt_pane = prompt_pane
M.shown_here = shown_here
M.is_foyer_window = is_foyer_window
M.clear_foyer_matches = clear_foyer_matches
M.dismiss = dismiss
M.set_window_title = set_window_title
M.insert_at_end = insert_at_end
M.create_window = create_window

return M
