local H = dofile('tests/helpers.lua')

-- Set up in each Neovim driving the picker.
local LABELS = [==[
    -- The picker's entries, name -> label, read from its marks; and name ->
    -- the section it is listed in, from the title above it. A name is read
    -- from its highlight, which covers exactly it.
    function _G.labels()
        local ns = vim.api.nvim_get_namespaces()
        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
        local names_at = {}
        for _, h in ipairs(vim.api.nvim_buf_get_extmarks(0, ns.foyer_jump_hl, 0, -1, { details = true })) do
            names_at[h[2] .. ':' .. h[3]] = lines[h[2] + 1]:sub(h[3] + 1, h[4].end_col)
        end
        local out, sections = {}, {}
        for _, m in ipairs(vim.api.nvim_buf_get_extmarks(0, ns.foyer_jump, 0, -1, { details = true })) do
            local label = table.concat(vim.tbl_map(function(c) return c[1] end, m[4].virt_text)):gsub('%s', '')
            -- the name starts after the two-cell label slot and a space
            local name = names_at[m[2] .. ':' .. (m[3] + 3)]
            out[name] = label
            for i = m[2] + 1, 1, -1 do
                local title = lines[i]:match('(%a[%a ]*)|%d+')
                if title then sections[name] = title; break end
            end
        end
        return out, sections
    end
]==]

-- The picker blocks on getcharstr() until it is done, so it is driven in a
-- second Neovim, through a mapping: README.md and LICENSE side by side, a
-- hidden listed buffer, and an old file.
local child = H.child([[
    local foyer = require('foyer')
    _G.fallback_called = false
    foyer.setup({ jump = { fallback = function() _G.fallback_called = true end } })
    vim.cmd('edit lua/foyer/init.lua | edit README.md | vsplit LICENSE')
    vim.v.oldfiles = { vim.fn.getcwd() .. '/doc/foyer.txt' }
    vim.keymap.set('n', '<F12>', foyer.jump)
    function _G.sections() return select(2, _G.labels()) end
    function _G.where()
        return {
            file = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t'),
            win = vim.api.nvim_get_current_win(),
            wins = #vim.api.nvim_tabpage_list_wins(0),
            tabs = #vim.api.nvim_list_tabpages(),
            guicursor = vim.o.guicursor,
        }
    end
]] .. LABELS)
local home = child.lua('return _G.where()')

local function open()
    child.type('<F12>', 300)
    return child.lua('return _G.labels()')
end
local function sections()
    child.type('<F12>', 300)
    local s = child.lua('return _G.sections()')
    child.type('<Esc>')
    return s
end

H.test('lists the other window, the hidden buffer and the old file, each labelled', function()
    local labels = open()
    H.ok(labels['README.md'], 'the other window: ' .. vim.inspect(labels))
    H.ok(labels['init.lua'], 'the hidden buffer: ' .. vim.inspect(labels))
    H.ok(labels['doc/foyer.txt'], 'the old file, with its directory: ' .. vim.inspect(labels))
    H.eq(nil, labels['LICENSE'], 'not the current window: it is where we are')
    child.type('<Esc>')
end)

H.test('<Esc> closes it and puts everything back', function()
    local w = child.lua('return _G.where()')
    H.eq(home.win, w.win, 'back in the window it was opened from')
    H.eq(2, w.wins, 'no window left over')
    H.eq(home.guicursor, w.guicursor, 'the cursor shown again')
end)

H.test('a label goes to the window', function()
    local labels = open()
    child.type(labels['README.md'])
    local w = child.lua('return _G.where()')
    H.eq('README.md', w.file, 'in README.md')
    H.ok(w.win ~= home.win, 'its own window')
    child.lua('vim.api.nvim_set_current_win(...)', home.win)
end)

H.test('a label opens the hidden buffer, and the old file', function()
    child.type(open()['init.lua'])
    H.eq('init.lua', child.lua('return _G.where()').file, 'the buffer')
    child.type(open()['doc/foyer.txt'])
    H.eq('foyer.txt', child.lua('return _G.where()').file, 'the old file')
    child.lua('vim.cmd("buffer LICENSE")')
end)

H.test('an old file whose path :edit would expand still opens', function()
    child.lua([[
        vim.fn.mkdir(vim.fn.stdpath('cache'), 'p')
        -- A space, and a # that :edit would take for the alternate file.
        local path = vim.fn.stdpath('cache') .. '/notes #1.txt'
        vim.fn.writefile({ 'hello' }, path)
        vim.v.oldfiles = { path }
    ]])
    child.type(open()['nvim/notes #1.txt'])
    H.eq('notes #1.txt', child.lua('return _G.where().file'), 'opened')
    H.eq({ 'hello' }, child.lua('return vim.api.nvim_buf_get_lines(0, 0, -1, false)'), 'the file itself')
    child.lua('vim.cmd("buffer LICENSE")')
    child.lua('vim.v.oldfiles = { vim.fn.getcwd() .. "/doc/foyer.txt" }')
end)

H.test('Shift and a window\'s label brings its buffer into this window', function()
    child.type(open()['README.md']:upper())
    local w = child.lua('return _G.where()')
    H.eq(home.win, w.win, 'still in this window')
    H.eq('README.md', w.file, 'showing README.md')
    H.eq(1, w.tabs, 'no new tab')
    H.eq(2, w.wins, 'and the other window still there')
    child.lua('vim.cmd("buffer LICENSE")')
end)

H.test('Shift and a buffer\'s label opens it in a new tab', function()
    child.type(open()['init.lua']:upper())
    local w = child.lua('return _G.where()')
    H.eq(2, w.tabs, 'a new tab')
    H.eq('init.lua', w.file, 'showing init.lua')
    child.lua('vim.cmd("tabclose")')
    child.lua('vim.api.nvim_set_current_win(...)', home.win)
end)

H.test('Shift and an old file\'s label opens it in a new tab', function()
    -- One no test has opened, so it is an old file still and not a buffer.
    child.lua([[
        _G.never_opened = vim.fn.stdpath('cache') .. '/never-opened.txt'
        vim.fn.writefile({ 'old' }, _G.never_opened)
        vim.v.oldfiles = { _G.never_opened }
    ]])
    child.type('<F12>', 300)
    local labels, sections = unpack(child.lua('return { _G.labels() }'))
    H.eq('Old files', sections['nvim/never-opened.txt'], 'an old file: ' .. vim.inspect(sections))
    child.type(labels['nvim/never-opened.txt']:upper())
    local w = child.lua('return _G.where()')
    H.eq(2, w.tabs, 'a new tab')
    H.eq('never-opened.txt', w.file, 'showing it')
    child.lua([[
        vim.cmd('tabclose | bwipeout ' .. vim.fn.fnameescape(_G.never_opened))
        vim.v.oldfiles = { vim.fn.getcwd() .. '/doc/foyer.txt' }
    ]])
    child.lua('vim.api.nvim_set_current_win(...)', home.win)
end)

H.test('an empty window a buffer is brought into is not left behind', function()
    child.lua('vim.cmd("tabnew")')
    local empty = child.lua('return vim.api.nvim_get_current_buf()')
    child.type(open()['README.md']:upper())
    local w = child.lua('return _G.where()')
    H.eq('README.md', w.file, 'brought into the new tab')
    H.eq(false, child.lua('return vim.api.nvim_buf_is_valid(...)', empty), 'the empty buffer wiped')
    child.lua('vim.cmd("tabclose")')
    child.lua('vim.api.nvim_set_current_win(...)', home.win)
end)

H.test('a key that is no label hands over to the fallback', function()
    open()
    child.type('9')
    H.eq(true, child.lua('return _G.fallback_called'), 'fallback called')
    H.eq(2, child.lua('return _G.where()').wins, 'and the picker is gone')
end)

H.test('a window squeezed flat is left out, its buffer still offered', function()
    H.eq('Windows', sections()['README.md'], 'as a window while it has room')
    -- Full width for LICENSE squeezes README.md's window to a sliver.
    child.lua('require("foyer").toggle_full_size()')
    local squeezed = sections()
    child.lua('require("foyer").toggle_full_size()')
    H.eq('Buffers', squeezed['README.md'], 'as a buffer once squeezed: ' .. vim.inspect(squeezed))
end)

H.test('its label opens it here, not in the sliver', function()
    child.lua('require("foyer").toggle_full_size()')
    local before = child.lua('return _G.where()')
    local labels = open()
    child.type(labels['README.md'], 300)
    local after = child.lua('return _G.where()')
    child.lua('vim.cmd("b#"); require("foyer").toggle_full_size()')
    H.eq(before.win, after.win, 'the window it was picked from')
    H.eq('README.md', after.file, 'showing it')
end)

child.stop()

-- Names, from paths alone: the Windows ones read as Windows paths.
local unique_names = dofile('lua/foyer/jump.lua')._unique_names
local function names(paths, win)
    local items = {}
    for i, p in ipairs(paths) do items[i] = { key = i, path = p, minDepth = 1 } end
    return unique_names(items, win)
end

H.test('copies on two drives are told apart by the drive, the middle elided', function()
    H.eq({ 'C:/…/module/init.lua', 'D:/…/module/init.lua' },
        names({ [[C:\work\project\src\module\init.lua]], [[d:\work\project\src\module\init.lua]] }, true), 'names')
end)

H.test('a short unique name is left whole', function()
    H.eq({ 'a/init.lua', 'b/init.lua', 'main.lua' }, names({ '/x/a/init.lua', '/x/b/init.lua', '/x/main.lua' }), 'names')
end)

H.test('rooted paths keep their root when elided', function()
    H.eq({ '/…/module/init.lua', 'z/…/module/init.lua' },
        names({ '/w/p/s/module/init.lua', '/z/w/p/s/module/init.lua' }), 'names')
end)

H.test('the middle stays when eliding it would make two names the same', function()
    -- Both elide to D:/…/m/init.lua, so neither is.
    local n = names({ 'C:/a/q/x/m/init.lua', 'D:/a/q/x/m/init.lua', 'C:/b/q/x/m/init.lua', 'D:/b/q/x/m/init.lua' }, true)
    H.eq(4, #vim.tbl_keys(vim.iter(n):fold({}, function(acc, v) acc[v] = true; return acc end)), 'all different: ' .. vim.inspect(n))
    for _, v in ipairs(n) do H.ok(v:find('init.lua$'), 'ends in the file name: ' .. v) end
end)

-- The layout, with twin trees -- like copies on C: and D: -- open in several
-- tabs, and a narrow screen: nothing may wrap.
local dir = vim.fn.stdpath('cache') .. '/twins'
for _, top in ipairs({ 'C', 'D' }) do
    vim.fn.mkdir(dir .. '/' .. top .. '/work/project/src/module', 'p')
    for _, f in ipairs({ 'init.lua', 'config.lua' }) do
        vim.fn.writefile({ top .. ' ' .. f }, ('%s/%s/work/project/src/module/%s'):format(dir, top, f))
    end
end
local long = dir .. '/' .. string.rep('long', 20) .. '.txt'
vim.fn.writefile({ 'long' }, long)

local twins = H.child(([[
    vim.o.columns, vim.o.lines = 60, 30
    local foyer = require('foyer')
    local m = '%s/%%s/work/project/src/module/%%s'
    vim.cmd.edit(m:format('C', 'init.lua')); vim.cmd.vsplit(m:format('D', 'init.lua'))
    vim.cmd.tabedit(m:format('C', 'config.lua')); vim.cmd.vsplit(m:format('D', 'config.lua'))
    vim.cmd.tabedit('README.md')
    vim.cmd.badd('%s')
    vim.keymap.set('n', '<F12>', foyer.jump)
]]):format(dir, long) .. LABELS)

local function picker()
    twins.type('<F12>', 400)
    return twins.lua([[
        local width = vim.api.nvim_win_get_width(0)
        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
        local too_wide = vim.tbl_filter(function(l) return vim.fn.strdisplaywidth(l) > width end, lines)
        return { width = width, lines = lines, too_wide = too_wide }
    ]])
end

H.test('tabs too wide for one row carry on below a line of ─, nothing wraps', function()
    local p = picker()
    H.ok(p.width <= 58, 'inside the border: ' .. p.width)
    H.eq({}, p.too_wide, 'no line wider than the picker')
    local bands = vim.tbl_filter(function(l) return l ~= '' and l:gsub('─', '') == '' end, p.lines)
    H.ok(#bands >= 1, 'tabs in bands: ' .. vim.inspect(p.lines))
    local text = table.concat(p.lines, '\n')
    H.ok(text:find('D/…/module/config.lua', 1, true) and text:find('C/…/module/config.lua', 1, true), 'names elided: ' .. text)
    H.ok(text:find('…', 1, true) and text:find('longlong', 1, true), 'the long buffer cut to fit')
    twins.type('<Esc>')
end)

H.test('and every label still goes to its own window', function()
    twins.type('<F12>', 400)
    local labels = twins.lua('return _G.labels()')
    twins.type(labels['D/…/module/config.lua'])
    H.eq('D config.lua', twins.lua('return vim.api.nvim_get_current_line()'), 'in D/…/config.lua')
end)

H.test('with ambiwidth=double, where │ and ─ take two cells, nothing wraps either', function()
    twins.lua('vim.o.ambiwidth = "double"')
    local p = picker()
    twins.type('<Esc>')
    twins.lua('vim.o.ambiwidth = "single"')
    H.eq({}, p.too_wide, 'no line wider than the picker')
end)

twins.stop()

-- Little to list makes a narrow picker: its frame must still be read whole.
local small = H.child([[
    vim.o.columns, vim.o.lines = 100, 30
    vim.cmd('edit LICENSE | vsplit README.md')
    vim.keymap.set('n', '<F12>', require('foyer').jump)
]])

H.test('<BS> starts the label over, even with one entry to pick', function()
    small.type('<F12>', 400)
    small.type('<BS>')
    H.eq(true, small.lua('return vim.bo.filetype == "foyerjump"'), 'still in the picker')
    small.type('<Esc>')
    H.eq('README.md', small.lua('return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t")'), 'and <Esc> leaves us where we were')
end)

H.test('a picker with little in it is still wide enough for its footer', function()
    small.type('<F12>', 400)
    local drawn = small.lua([[
        local win = vim.api.nvim_get_current_win()
        local pos = vim.api.nvim_win_get_position(win)
        local h, w = vim.api.nvim_win_get_height(win), vim.api.nvim_win_get_width(win)
        vim.cmd('redraw')
        local row = {}
        -- The bottom border is the row below the last one; it starts a cell
        -- to the left of the window, at its corner.
        for c = pos[2], pos[2] + w + 1 do row[#row + 1] = vim.fn.screenstring(pos[1] + h + 2, c) end
        return table.concat(row)
    ]])
    small.type('<Esc>')
    H.ok(drawn:find('label: go · Shift: here / new tab · <Esc>', 1, true), 'footer whole: ' .. drawn)
end)

small.stop()

-- A terminal foyer started, and one opened by hand, both hidden behind a file.
local terms = H.child([[
    local foyer = require('foyer')
    foyer.setup({ commands = { o = { 'sh', '-c "echo started-by-foyer; cat"' } } })
    foyer.is_idle = function() return true end
    vim.cmd('edit LICENSE')
    foyer.prompt({ key = 'o', command = ':', auto_start = true })
    vim.cmd('terminal sh -c "echo opened-by-hand; cat"')
    vim.cmd('stopinsert | edit README.md | edit LICENSE')
    vim.keymap.set('n', '<F12>', foyer.jump)
]] .. LABELS)

H.test('foyer\'s own terminals are left out of the buffers; one opened by hand is not', function()
    vim.wait(500)
    terms.type('<F12>', 400)
    local labels = terms.lua('return _G.labels()')
    terms.type('<Esc>')
    local names = vim.tbl_keys(labels)
    local function listed(text)
        return vim.iter(names):any(function(n) return n:find(text, 1, true) ~= nil end)
    end
    H.ok(labels['README.md'], 'the file is there: ' .. vim.inspect(names))
    H.ok(listed('opened-by-hand'), 'the hand-opened terminal is there: ' .. vim.inspect(names))
    H.ok(not listed('started-by-foyer'), 'foyer\'s is not: ' .. vim.inspect(names))
end)

H.test('a terminal of foyer\'s shown in a window has a colour of its own', function()
    terms.lua([[
        for _, b in ipairs(vim.api.nvim_list_bufs()) do
            if vim.b[b].foyer_terminal then vim.cmd('vsplit | buffer ' .. b) end
        end
        vim.cmd('wincmd p')
    ]])
    terms.type('<F12>', 400)
    -- Each name's highlight group, by the name it covers.
    local groups = terms.lua([[
        local ns = vim.api.nvim_get_namespaces().foyer_jump_hl
        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
        local out = {}
        for _, h in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })) do
            local text = lines[h[2] + 1]:sub(h[3] + 1, h[4].end_col)
            if text:find('by%-') then out[text:match('by%-%a+')] = h[4].hl_group end
        end
        return out
    ]])
    terms.type('<Esc>')
    H.eq('FoyerJumpTerminal', groups['by-foyer'], 'foyer\'s, under Windows: ' .. vim.inspect(groups))
    H.eq('FoyerJumpName', groups['by-hand'], 'one opened by hand, among the buffers: ' .. vim.inspect(groups))
end)

terms.stop()

-- One file, hidden, and the picker opened from a terminal of foyer's: the file
-- is the only buffer left to list, and not the one in front.
local lone = H.child([[
    local foyer = require('foyer')
    foyer.setup({ commands = { o = { 'sh', '-c "cat"' } } })
    foyer.is_idle = function() return true end
    vim.cmd('edit LICENSE')
    foyer.prompt({ key = 'o', command = ':', auto_start = true })
    vim.cmd('stopinsert')
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.b[b].foyer_terminal then vim.api.nvim_set_current_buf(b) end
    end
    vim.keymap.set('n', '<F12>', foyer.jump)
]] .. LABELS)

H.test('the one file left, hidden behind a terminal of foyer\'s, is still listed', function()
    vim.wait(500)
    H.eq(true, lone.lua('return vim.b.foyer_terminal == true'), 'opened from the terminal')
    lone.type('<F12>', 400)
    local labels = lone.lua('return _G.labels()')
    lone.type('<Esc>')
    H.ok(labels['LICENSE'], 'LICENSE: ' .. vim.inspect(labels))
end)

lone.stop()

-- From foyer's own windows: the agent's split and a prompt beside its
-- terminal hold no file, so a label sends one elsewhere.
local agent = H.child(([[
    local foyer = require('foyer')
    foyer.setup({ commands = { q = { %q, %q } } })
    foyer.is_idle = function() return true end
    vim.cmd('edit LICENSE | badd README.md')
    _G.code = vim.api.nvim_get_current_win()
    vim.keymap.set('n', '<F12>', foyer.jump)
    function _G.where()
        local buf = vim.api.nvim_get_current_buf()
        return { win = vim.api.nvim_get_current_win(), tabs = #vim.api.nvim_list_tabpages(),
            file = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ':t'), errmsg = vim.v.errmsg,
            foyers = vim.b[buf].foyer_prompt == true or vim.b[buf].foyer_terminal == true }
    end
]]):format(H.quiet[1], H.quiet[2]) .. LABELS)
vim.wait(300)

-- Pick README.md's label from where the child is.
local function pick_readme()
    agent.lua('vim.v.errmsg = ""')
    agent.type('<F12>', 300)
    local labels = agent.lua('return _G.labels()')
    agent.type(labels['README.md'] or '<Esc>', 300)
    return agent.lua('return _G.where()')
end

H.test('from the agent\'s prompt, a buffer opens in the window you came from', function()
    agent.lua('require("foyer").prompt({ key = "q" }); vim.cmd("stopinsert")')
    vim.wait(300)
    H.eq(true, agent.lua('return _G.where()').foyers, 'in the prompt')
    local w = pick_readme()
    H.eq(agent.lua('return _G.code'), w.win, 'the code window')
    H.eq('README.md', w.file, 'showing it')
    agent.lua('vim.cmd("b LICENSE")')
end)

H.test('from a prompt split beside the terminal, too, and with no error', function()
    -- The agent's split, showing its terminal: <C-o> from its prompt.
    agent.lua([[
        vim.api.nvim_set_current_win(_G.code)
        require('foyer').prompt({ key = 'q' })
        vim.cmd('stopinsert')
    ]])
    vim.wait(300)
    agent.type('<C-o>', 300)
    agent.type('O', 300)
    -- Something in it, so <Esc> out of Insert mode leaves it open.
    agent.type('a draft<Esc>', 200)
    local pane = agent.lua('return vim.api.nvim_get_current_win()')
    H.eq(true, agent.lua('return vim.w.foyer_pane_of ~= nil'), 'in the split')
    local w = pick_readme()
    H.eq('', w.errmsg, 'no E1513')
    H.eq('README.md', w.file, 'showing it')
    H.eq(false, w.foyers, 'in an ordinary window')
    H.ok(w.win ~= pane, 'not the split')
    H.eq(true, agent.lua('return vim.api.nvim_win_is_valid(...)', pane), 'which stays')
    agent.lua('vim.cmd("b LICENSE")')
end)

H.test('with no ordinary window in the tab page, a new tab', function()
    agent.lua([[
        vim.cmd('stopinsert | tabnew')
        require('foyer').prompt({ key = 'q', show = true })
        vim.cmd('stopinsert')
    ]])
    vim.wait(300)
    local tabs = agent.lua('return #vim.api.nvim_list_tabpages()')
    local w = pick_readme()
    H.eq(tabs + 1, w.tabs, 'one more tab page')
    H.eq('README.md', w.file, 'showing it')
end)

agent.stop()

-- More buffers than there are keys, in two windows, with old files besides.
local many = H.child([[
    local foyer = require('foyer')
    foyer.setup({})
    vim.cmd('edit README.md | vsplit LICENSE')
    for i = 1, 25 do vim.cmd(('badd /tmp/foyer-many-%02d.txt'):format(i)) end
    vim.v.oldfiles = { vim.fn.getcwd() .. '/doc/foyer.txt' }
    vim.keymap.set('n', '<F12>', foyer.jump)
    function _G.titles()
        local out = {}
        for _, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
            local t = l:match('(%a[%a ]*|[%d/]+)')
            if t then out[#out + 1] = t end
        end
        return out
    end
]] .. LABELS)

local function picked()
    many.type('<F12>', 400)
    local labels = many.lua('return _G.labels()')
    local titles = many.lua('return _G.titles()')
    many.type('<Esc>')
    return labels, titles
end

H.test('more buffers than keys: as many entries as keys, each label one key', function()
    local labels, titles = picked()
    H.eq(15, vim.tbl_count(labels), 'one entry per key: ' .. vim.inspect(labels))
    for name, label in pairs(labels) do
        H.eq(1, #label, name .. '\'s label')
    end
    H.ok(labels['README.md'], 'the other window first: ' .. vim.inspect(labels))
    H.eq({ 'Windows|1', 'Buffers|14/25' }, titles, 'out of how many, and no room for old files')
end)

H.test('max_entries labels more, at the cost of two-key labels', function()
    many.lua([[require('foyer').setup({ jump = { max_entries = 20 } })]])
    local labels, titles = picked()
    many.lua([[require('foyer.config').options.jump.max_entries = nil]])
    H.eq(20, vim.tbl_count(labels), 'twenty: ' .. vim.inspect(labels))
    H.ok(vim.iter(vim.tbl_values(labels)):any(function(l) return #l == 2 end), 'some of two keys')
    H.eq({ 'Windows|1', 'Buffers|19/25' }, titles, 'titles')
end)

H.test('without Telescope, the fallback offers the buffers left out too', function()
    many.lua([[
        _G.offered = nil
        vim.ui.select = function(items) _G.offered = items end
    ]])
    many.type('<F12>', 400)
    many.type('j', 300)
    local offered = many.lua('return _G.offered') or {}
    local function has(tail)
        return vim.iter(offered):any(function(f) return vim.endswith(f, tail) end)
    end
    H.eq(28, #offered, 'every buffer, then the old file: ' .. vim.inspect(offered))
    for i = 1, 25 do
        H.ok(has(('foyer-many-%02d.txt'):format(i)), ('buffer %02d offered'):format(i))
    end
    H.ok(has('/doc/foyer.txt'), 'the old file offered')
    H.ok(vim.endswith(offered[#offered], '/doc/foyer.txt'), 'after the buffers')
end)

many.stop()
-- pick_window(): this tab page's windows only, the one picked handed back.
local picker = H.child([[
    local foyer = require('foyer')
    foyer.setup({})
    vim.cmd('edit README.md | vsplit LICENSE | vsplit')
    vim.cmd('tabnew lua/foyer/init.lua')
    vim.cmd('tabprevious')
    vim.keymap.set('n', '<F12>', function() _G.picked = foyer.pick_window() or false end)
]] .. LABELS)
vim.wait(300)

-- Open the picker, read its labels and sections, and type {key}.
local function pick(key)
    picker.lua('_G.picked = nil; _G.before = vim.api.nvim_get_current_win()')
    picker.type('<F12>', 300)
    local both = picker.lua('return { _G.labels() }')
    local labels, sections = both[1], both[2]
    picker.type(key and key(labels) or '<Esc>', 300)
    return labels, sections, picker.lua('return _G.picked'), picker.lua('return vim.api.nvim_get_current_win() == _G.before')
end

H.test('pick_window() lists this tab page\'s windows, nothing else', function()
    local labels, sections = pick()
    local names = vim.tbl_keys(labels)
    table.sort(names)
    H.eq({ 'LICENSE', 'README.md' }, names, 'the two others here: ' .. vim.inspect(labels))
    for _, sec in pairs(sections) do H.eq('Windows', sec, 'windows only') end
end)

H.test('the window picked is handed back, and not gone to', function()
    local _, _, picked, stayed = pick(function(l) return l['README.md'] end)
    H.ok(type(picked) == 'number', 'a window: ' .. tostring(picked))
    H.eq('README.md', picker.lua('return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(...)), ":t")', picked),
        'README.md\'s')
    H.eq(true, stayed, 'still where it was opened from')
end)

H.test('<Esc>, or a key that is no label, hands back nothing', function()
    local _, _, picked = pick()
    H.eq(false, picked, '<Esc>')
    _, _, picked = pick(function() return 'j' end)
    H.eq(false, picked, 'no label, and no fallback either')
end)

H.test('pair_window() pairs with the window picked from the real picker', function()
    picker.lua('_G.from = vim.api.nvim_get_current_win()')
    picker.lua('vim.keymap.set("n", "<F11>", require("foyer").pair_window)')
    picker.type('<F11>', 300)
    local labels = picker.lua('return _G.labels()')
    picker.type(labels['README.md'], 300)
    local pair = picker.lua('return vim.t.foyer_pair')
    H.eq(picker.lua('return _G.from'), pair and pair[1], 'this window')
    H.eq('README.md', pair and picker.lua([[return vim.fn.fnamemodify(
        vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(...)), ':t')]], pair[2]), 'with README.md\'s')
end)

H.test('with no other window in the tab page, nothing, and no picker', function()
    picker.lua('vim.cmd("tabnext")')
    picker.type('<F12>', 300)
    H.eq(false, picker.lua('return _G.picked'), 'nothing')
    H.eq('', picker.lua('return vim.bo.filetype == "foyerjump" and "picker" or ""'), 'no picker left open')
end)

picker.stop()
H.finish()
