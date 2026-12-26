local H = dofile('tests/helpers.lua')

-- What a commands function is given: the root a terminal is launched for, and
-- the launch_info of the send that launched it.
local seen = {}
local function remember(root, info)
    table.insert(seen, { root = root, info = info })
    return H.quiet
end

local foyer = H.foyer({
    commands = { q = remember },
    root_markers = { '.git' },
})
-- See prompt_spec: a shown terminal reflows, which would read as busy.
foyer.is_idle = function() return true end

H.test('root_fallback is home unless set', function()
    H.eq('home', require('foyer.config').options.root_fallback, 'the default')
end)

-- The specs below are about 'file', but for those that say otherwise.
H.foyer({ root_fallback = 'file' })

local tmp = vim.fs.normalize(vim.fn.tempname())
local plain, other, proj = tmp .. '/plain', tmp .. '/other', tmp .. '/proj'
vim.fn.mkdir(plain, 'p')
vim.fn.mkdir(other, 'p')
vim.fn.mkdir(proj .. '/sub', 'p')
vim.fn.mkdir(proj .. '/.git', 'p')
vim.fn.writefile({ 'a' }, plain .. '/a.txt')
vim.fn.writefile({ 'b' }, plain .. '/b.txt')
vim.fn.writefile({ 'c' }, other .. '/c.txt')
vim.fn.writefile({ 'd' }, proj .. '/sub/d.txt')

local function open(path)
    H.reset()
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    return vim.api.nvim_get_current_buf()
end

-- Launch from the buffer shown now, and what came of it.
local function launch(key)
    seen = {}
    H.press(function() foyer.prompt({ key = key or 'q' }) end)
    local s = H.state()
    return s, vim.b[s.buf].foyer_term, seen[#seen]
end

H.test('a file under no marker gets the session of its own directory', function()
    open(plain .. '/a.txt')
    local s, term, seen_last = launch()
    H.ok(s.prompt, 'the prompt opened')
    H.eq(plain, seen_last.root, 'rooted at the file\'s directory')
    H.eq(plain, seen_last.info.project_root, 'launch_info names that directory')
    H.eq('a.txt', seen_last.info.current_file, 'and the file relative to it')
    H.ok(s.title:find('sh · plain', 1, true), 'titled with the directory: ' .. s.title)
    H.ok(term and vim.bo[term].buftype == 'terminal', 'a terminal started')
    _G.__root_plain_term = term
    H.feed('<C-c>')
end)

H.test('a neighbour in the same directory reuses that terminal', function()
    open(plain .. '/b.txt')
    local _, term = launch()
    H.eq(_G.__root_plain_term, term, 'the same terminal')
    H.feed('<C-c>')
end)

H.test('another directory has a terminal of its own', function()
    open(other .. '/c.txt')
    local s, term, seen_last = launch()
    H.eq(other, seen_last.root, 'rooted at the other directory')
    H.ok(term ~= _G.__root_plain_term, 'not the terminal of the first directory')
    H.ok(s.title:find('sh · other', 1, true), 'titled with it: ' .. s.title)
    H.feed('<C-c>')
end)

H.test('a marker above the file wins over its directory', function()
    open(proj .. '/sub/d.txt')
    local s, term, seen_last = launch()
    H.eq(proj, seen_last.root, 'rooted at the project')
    H.eq(proj, seen_last.info.project_root, 'launch_info names the project')
    H.eq('sub/d.txt', seen_last.info.current_file, 'and the file relative to it')
    H.ok(s.title:find('sh · proj', 1, true), 'titled with the project: ' .. s.title)
    H.ok(term ~= _G.__root_plain_term, 'its own terminal')
    H.feed('<C-c>')
end)

H.test('a buffer that names no directory falls back to $HOME', function()
    local home = vim.fs.normalize(vim.fn.tempname())
    vim.fn.mkdir(home, 'p')
    local saved, cwd = vim.env.HOME, vim.fn.getcwd()
    vim.env.HOME = home
    -- Nowhere to find a marker from either: the unnamed buffer has no name,
    -- and the editor stands outside any project.
    vim.cmd('cd ' .. vim.fn.fnameescape(home))
    H.reset()
    vim.cmd('enew')
    local ok, err = pcall(function()
        local _, _, seen_last = launch()
        H.eq(home, seen_last.root, 'rooted at $HOME')
        H.eq({}, seen_last.info, 'there is no file to describe')
    end)
    vim.cmd('cd ' .. vim.fn.fnameescape(cwd))
    vim.env.HOME = saved
    if not ok then error(err) end
    H.feed('<C-c>')
end)

H.test('a file whose directory is not there falls back to $HOME', function()
    local home = vim.fs.normalize(vim.fn.tempname())
    vim.fn.mkdir(home, 'p')
    local saved = vim.env.HOME
    vim.env.HOME = home
    open(tmp .. '/missing/x.txt')
    local ok, err = pcall(function()
        local _, _, seen_last = launch()
        H.eq(home, seen_last.root, 'rooted at $HOME')
    end)
    vim.env.HOME = saved
    if not ok then error(err) end
    H.feed('<C-c>')
end)

H.test('root_fallback = home shares one session for every file of no project', function()
    local home = vim.fs.normalize(vim.fn.tempname())
    local stray1, stray2 = tmp .. '/stray1', tmp .. '/stray2'
    vim.fn.mkdir(home, 'p')
    vim.fn.mkdir(stray1, 'p')
    vim.fn.mkdir(stray2, 'p')
    vim.fn.writefile({ 'x' }, stray1 .. '/x.txt')
    vim.fn.writefile({ 'y' }, stray2 .. '/y.txt')
    local saved = vim.env.HOME
    vim.env.HOME = home
    H.foyer({ root_fallback = 'home' })
    open(stray1 .. '/x.txt')
    local s, term, seen_last = launch()
    local ok, err = pcall(function()
        H.eq(home, seen_last.root, 'rooted at $HOME')
        H.eq(nil, seen_last.info.project_root, 'no project_root: the file is not under it')
        H.eq(stray1 .. '/x.txt', seen_last.info.current_file, 'current_file is absolute')
        H.ok(s.title:find('sh · ' .. vim.fs.basename(home), 1, true), 'titled with $HOME: ' .. s.title)
        H.feed('<C-c>')
        open(stray2 .. '/y.txt')
        local _, other_term = launch()
        H.eq(term, other_term, 'another stray directory shares the same terminal')
    end)
    H.feed('<C-c>')
    H.foyer({ root_fallback = 'file' })
    vim.env.HOME = saved
    if not ok then error(err) end
    _G.__root_home_term, _G.__root_home = term, home
end)

H.test('a marker above still wins over root_fallback = home', function()
    H.foyer({ root_fallback = 'home' })
    open(proj .. '/sub/d.txt')
    local _, _, seen_last = launch()
    local ok, err = pcall(function()
        H.eq(proj, seen_last.root, 'rooted at the project')
        H.eq(proj, seen_last.info.project_root, 'launch_info names the project')
        H.eq('sub/d.txt', seen_last.info.current_file, 'and the file relative to it')
    end)
    H.foyer({ root_fallback = 'file' })
    H.feed('<C-c>')
    if not ok then error(err) end
end)

H.test('an entry\'s own root_fallback wins over the config\'s', function()
    local stray3 = tmp .. '/stray3'
    vim.fn.mkdir(stray3, 'p')
    vim.fn.writefile({ 'z' }, stray3 .. '/z.txt')
    local saved = vim.env.HOME
    vim.env.HOME = _G.__root_home
    H.foyer({
        root_fallback = 'home',
        commands = { z = { H.quiet[1], H.quiet[2], root_fallback = 'file' } },
    })
    local src = open(stray3 .. '/z.txt')
    local s, zterm = launch('z')
    H.feed('<C-c>')
    H.reset(src)
    local _, qterm, seen_last = launch('q')
    H.feed('<C-c>')
    H.foyer({ root_fallback = 'file' })
    vim.env.HOME = saved
    H.eq(_G.__root_home, seen_last.root, 'q goes by the config: $HOME for a stray file')
    H.ok(s.title:find('sh · stray3', 1, true), 'z goes by its entry: the file\'s directory: ' .. s.title)
    H.ok(zterm ~= qterm, 'each has its own terminal')
    H.eq(qterm, _G.__root_home_term, 'q reuses the shared $HOME terminal')
end)

H.test('a long directory name is cut short for the title, its tail kept', function()
    local long = tmp .. '/a-very-long-release-directory-name-that-ends-in-TAIL'
    vim.fn.mkdir(long, 'p')
    vim.fn.writefile({ 'e' }, long .. '/e.txt')
    open(long .. '/e.txt')
    local s, _, seen_last = launch()
    H.eq(long, seen_last.root, 'rooted at the directory itself')
    H.ok(s.title:find('\u{2026}', 1, true), 'cut short: ' .. s.title)
    H.ok(s.title:find('TAIL', 1, true), 'the tail kept: ' .. s.title)
    H.ok(not s.title:find('a-very-long-release-directory', 1, true), 'not all of it: ' .. s.title)
    H.feed('<C-c>')
end)

H.finish()
