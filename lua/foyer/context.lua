-- What the user is looking at, and what is sent about it: the launch_info
-- captured for a send, which the `commands` resolver is given, and the
-- selection block an agent reads.
local options = require('foyer.config')
local config = options.options
local session_root = options.session_root
local roundtrip = require('foyer.roundtrip')

local M = {}

local function in_visual()
    local mode = vim.fn.mode()
    return mode == 'v' or mode == 'V' or mode == '\22' -- char, line, block
end

-- {path} stated the way the project talks about it, or nil when it does not sit
-- under {root} -- then no such name exists and only the absolute one is true.
local function relative_to(root, path)
    local prefix = root:gsub('/$', '') .. '/'
    local head = path:sub(1, #prefix)
    -- A Windows path can differ in case without differing: the buffer name and
    -- vim.fs.root() disagree about the drive letter often enough to matter.
    if jit.os == 'Windows' then
        head, prefix = head:lower(), prefix:lower()
    end
    if head ~= prefix then return nil end
    return path:sub(#prefix + 1)
end

-- Whether {name} is a file on disk: something an agent told the path can
-- open and read. A terminal's term:// URI is not, nor a scratch buffer's name,
-- a plugin's foo://, a directory, or a buffer whose file has not been written
-- yet; a help page is.
local function on_disk(name)
    if name == '' then return false end
    local stat = vim.uv.fs_stat(name)
    return stat ~= nil and stat.type == 'file'
end

-- The file {buf} holds, named the way launch_info names it: `current_file`
-- relative to `project_root` -- the directory the session is rooted at, by
-- the markers or else what {mode} chooses, the file's own directory or
-- $HOME -- or absolute when the file does not sit under it. Nil for a buffer
-- that is no file on disk: its name would point an agent at nothing.
local function file_info(buf, mode)
    local name = vim.api.nvim_buf_get_name(buf)
    if not on_disk(name) then return nil end
    -- The buffer name rather than expand('%:p'): that one leaves a symlinked
    -- path unresolved while vim.fs.root() resolves it, so the two would never
    -- match. normalize() then settles the separators, which disagree on
    -- Windows.
    local path = vim.fs.normalize(name)
    local root = session_root(mode, nil, buf)
    root = root and vim.fs.normalize(root)
    local relative = root and relative_to(root, path)
    return {
        -- The pair travels together or not at all: a root the file cannot be
        -- named against is a root nobody can resolve the name with.
        project_root = relative and root or nil,
        current_file = relative or path,
    }
end

-- The lines of the Visual selection, first to last. line('v') is the anchor,
-- which sits below the cursor in a selection dragged upward; a reversed range
-- is no use to whoever reads it.
local function visual_lines()
    local anchor, cursor = vim.fn.line('v'), vim.fn.line('.')
    return math.min(anchor, cursor), math.max(anchor, cursor)
end

-- What the user is looking at, in the conventional launch_info shape.
-- Empty for a buffer that is no file on disk: a terminal, a scratch buffer,
-- one never written. {mode} is the root fallback of the terminal it is for:
-- 'file' or 'home', see session_root() in config.lua.
local function launch_info(mode)
    local info = file_info(0, mode)
    if not info then return {} end
    info.current_line = vim.fn.line('.')
    if in_visual() then
        info.start_line, info.end_line = visual_lines()
    end
    return info
end

-- What {buf} is, said for a label, when it is no file on disk: what the
-- agent reads in place of a path, and the window title in place of a file
-- name.
local function buffer_kind(buf)
    local name = vim.api.nvim_buf_get_name(buf)
    if vim.b[buf].terminal_job_id then
        return { label = 'a terminal', title = '[Terminal]' }
    end
    if name == '' then
        return { label = 'a buffer with no file', title = '[No Name]' }
    end
    local shown = vim.fn.fnamemodify(name, ':~:.')
    return { label = ('the buffer %s, which is no file on disk'):format(shown), title = shown }
end

-- Lines {first}..{last} of {buf}, ready for selection_block(): as the buffer
-- has them now, unsaved edits and all, since that is what the user is pointing
-- at, whatever the disk says. A buffer that is no file on disk -- never
-- written, a terminal, a scratch buffer -- has no path to name, but its lines
-- are all the more worth sending: there is nowhere else to read them.
-- `term` is the terminal the buffer belongs to, if it is one of foyer's or a
-- prompt for one: a selection is no news to that terminal itself.
local function buffer_selection(buf, first, last)
    -- A number to compare with a terminal's, not 0 for the current one.
    if buf == 0 then buf = vim.api.nvim_get_current_buf() end
    local info = file_info(buf) or { kind = buffer_kind(buf) }
    info.start_line, info.end_line = first, last
    return {
        info = info,
        buf = buf,
        -- Whether an agent may change it: not a terminal's output.
        editable = not vim.b[buf].terminal_job_id and vim.bo[buf].modifiable,
        term = vim.b[buf].foyer_terminal and buf or vim.b[buf].foyer_term,
        lines = vim.api.nvim_buf_get_lines(buf, first - 1, last, false),
        -- A buffer loaded without autocommands has no 'filetype' set: ask
        -- what it would be, rather than set it and start its plugins.
        filetype = vim.bo[buf].filetype ~= '' and vim.bo[buf].filetype
            or vim.filetype.match({ buf = buf }) or '',
        modified = vim.bo[buf].modified,
    }
end

-- The selected range in the project's own terms, `src/main.c:30-36`, or
-- `[No Name]:30-36`, `[Terminal]:30-36` for a buffer that is no file: short
-- enough for a window title, which is where the user reads it.
local function selection_ref(info)
    if not info.start_line then return nil end
    local file = info.current_file or (info.kind and info.kind.title) or '[No Name]'
    if info.end_line == info.start_line then
        return ('%s:%d'):format(file, info.start_line)
    end
    return ('%s:%d-%d'):format(file, info.start_line, info.end_line)
end

-- {lines} in a file of their own, for an agent to read: under tempname(), so
-- only this user can read it and Neovim removes it on exit, which is late
-- enough for an agent to come back to it. Named with the extension of
-- {filetype} where that extension says it back, `.txt` otherwise. Nil if it
-- cannot be written.
local function copy_lines(lines, filetype)
    local path = vim.fn.tempname() .. '.' .. roundtrip.extension(filetype)
    local ok, rc = pcall(vim.fn.writefile, lines, path)
    if not ok or rc ~= 0 then return nil end
    return path
end

-- The selection as an agent is to read it: said in words, from a path that
-- resolves wherever the agent was started, with the lines themselves below.
--
-- A bare `path:30` reads as a location -- a compiler error, a grep hit -- and
-- an agent reads a window of lines around one, then has to guess which of them
-- was meant. And the numbers are the buffer's, while the agent reads the file
-- on disk: unsaved edits above the selection point it at other lines
-- altogether. The text settles both. Past `selection_max_lines` it is left
-- out, so a selection the size of a file is not pasted whole; the label alone
-- still says where to look.
--
-- A buffer that is no file on disk has no path to name: the label says what
-- it is instead, so the agent does not go looking for one.
--
-- One an agent cannot edit where it is -- no file on disk, or a file with
-- unsaved changes -- goes with a copy of all of it, which the label names and
-- which the agent is to edit instead: what it writes there comes back into
-- the buffer, see roundtrip.lua. A terminal's output is no such thing; past
-- `selection_max_lines` its lines alone are copied, for the agent to read, a
-- long paste being what some agents' input boxes take worst. Should a copy
-- fail, the lines go inline after all.
local function selection_block(sel)
    local info = sel.info
    local where = info.end_line == info.start_line
        and ('line %d'):format(info.start_line)
        or ('lines %d-%d'):format(info.start_line, info.end_line)
    local copy
    if sel.buf and sel.editable and (not info.current_file or sel.modified)
        and vim.api.nvim_buf_is_valid(sel.buf) then
        copy = roundtrip.copy(sel.buf, sel.filetype)
    end
    -- One line, so history can take it out again, see strip_selections().
    local label
    if info.current_file then
        local file = info.current_file
        if info.project_root then file = vim.fs.joinpath(info.project_root, file) end
        label = ('Selected in my editor: %s, %s'):format(file, where)
        -- Said outright, so an agent that does open the file is not misled by
        -- it, nor edits it under the user's unsaved changes.
        if copy then
            label = label .. (' (unsaved: my buffer as it is now is in %s; edit that copy to change it, '
                .. 'not the file)'):format(copy)
        elseif sel.modified then
            label = label .. ' (unsaved; the file on disk differs)'
        end
    else
        local kind = info.kind and info.kind.label or 'a buffer with no file'
        label = ('Selected in my editor: %s of %s'):format(where, kind)
        if copy then label = label .. (', in %s; edit that copy to change it'):format(copy) end
    end

    local max = config.selection_max_lines or 0
    if max <= 0 or #sel.lines > max then
        if info.current_file or copy then return label end
        copy = copy_lines(sel.lines, sel.filetype)
        if copy then return ('%s, copied whole to %s'):format(label, copy) end
    end
    local text = table.concat(sel.lines, '\n')
    -- A fence longer than any run of backticks in the text, so code that
    -- holds a fence of its own cannot close this one early.
    local fence = '```'
    while text:find(fence, 1, true) do fence = fence .. '`' end
    return ('%s\n%s%s\n%s\n%s'):format(label, fence, sel.filetype or '', text, fence)
end

-- The opts whose selection capture() wrote, rather than the caller: only
-- those may be renamed for the terminal they end up going to.
local captured_selection = setmetatable({}, { __mode = 'k' })

-- {text} with every selection block taken out: the label line, and the fence
-- below it when there is one. For history, which keeps what the user wrote
-- rather than code that will not be true next time. Blank lines a block
-- leaves behind are folded, and the ends trimmed.
local function strip_selections(text)
    local out, fence = {}, nil
    local lines = vim.split(text, '\n', { plain = true })
    local i = 1
    while i <= #lines do
        local line = lines[i]
        if fence then
            if line == fence then fence = nil end
        elseif line:find('^Selected in my editor: ') then
            fence = (lines[i + 1] or ''):match('^(```+)')
            if fence then i = i + 1 end
        elseif not (line == '' and out[#out] == '') then
            table.insert(out, line)
        end
        i = i + 1
    end
    return vim.trim(table.concat(out, '\n'))
end

-- Forget the selection captured into {opts} when it was made in {term_buf}
-- itself, or in a prompt for it: the terminal has those lines already, and
-- sending them back would only echo them.
local function drop_own_selection(opts, term_buf)
    local sel = captured_selection[opts]
    if sel and sel.term == term_buf then
        captured_selection[opts] = nil
        opts.selection = nil
    end
end

-- What a send appends below the prompt: the captured selection with its text,
-- or a `selection` the caller gave, which is theirs and goes as given.
local function selection_appendix(opts)
    local sel = captured_selection[opts]
    if sel then return selection_block(sel) end
    return opts.selection
end

-- Capture what is sent with the prompt: the launch_info a `commands` function
-- is given, when {mode} says how a markerless file is named already, and the
-- Visual selection. A launch_info the caller gave skips it all.
local function capture(opts, mode)
    if opts.launch_info ~= nil then return end
    if mode ~= nil then opts.launch_info = launch_info(mode) end
    if not in_visual() then return end
    -- A ref is only useful on a prompt that is going to open; a send that asked
    -- for no window has nowhere to put it.
    if opts.interactive or opts.command == nil or opts.command == '' then
        if opts.selection == nil then
            -- From the buffer rather than launch_info, which is empty for one
            -- that is no file: that has no path to name, yet its lines are all
            -- the more worth sending.
            local sel = buffer_selection(0, visual_lines())
            opts.selection = selection_ref(sel.info)
            captured_selection[opts] = sel
        end
        -- The window opened next is no place to still be in Visual mode.
        vim.cmd('normal! \27')
    end
end

-- Fill opts.launch_info, when capture() left it for the terminal the key
-- chose, whose root fallback {mode} says how a markerless file is named.
local function capture_launch_info(opts, mode)
    if opts.launch_info == nil then opts.launch_info = launch_info(mode) end
end

M.relative_to = relative_to
M.file_info = file_info
M.launch_info = launch_info
M.capture_launch_info = capture_launch_info
M.strip_selections = strip_selections
M.buffer_selection = buffer_selection
M.selection_block = selection_block
M.selection_appendix = selection_appendix
M.drop_own_selection = drop_own_selection
M.capture = capture

return M
