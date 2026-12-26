-- What foyer knows of the shells a terminal may run: how to cd one, and how it
-- takes a prompt of many lines. Each is told apart by the program a terminal's
-- command starts with; anything not known here is taken for a POSIX shell, or
-- a program, that takes a paste.
local M = {}

-- The program {cmdline} starts, as a lowercase name without a directory or
-- `.exe`: `powershell` for `C:/Windows/.../PowerShell.exe -NoLogo`. And the
-- rest of the line, its arguments.
function M.program(cmdline)
    local prog, args = cmdline:match('^%s*"([^"]+)"%s*(.*)$')
    if not prog then prog, args = cmdline:match('^%s*(%S+)%s*(.*)$') end
    if not prog then return nil, '' end
    local name = vim.fs.basename((prog:gsub('\\', '/'))):lower():gsub('%.exe$', '')
    return name, args
end

-- The command that takes a shell named {name} to {dir}, quoted for it. cmd's
-- cd needs /d to cross drives, and PowerShell -- Windows PowerShell above all
-- -- reads the square brackets of a path as wildcards even quoted, so a
-- directory named `[Show] ...` is reached only by -LiteralPath; it is also
-- why Windows PowerShell starts elsewhere, falling back, when spawned in
-- one. Anything else is taken for a POSIX shell.
function M.cd_command(name, dir)
    if name == 'powershell' or name == 'pwsh' then
        return ("Set-Location -LiteralPath '%s'"):format((dir:gsub("'", "''")))
    end
    if name == 'cmd' then
        return ('cd /d "%s"'):format(dir)
    end
    return 'cd ' .. vim.fn.shellescape(dir)
end

-- PowerShell's parameters that take a value, by the shortest prefix that
-- names each: the word after one is the value, not a command to run. `ep` is
-- -ExecutionPolicy's alias, as common as the parameter.
local PS_VALUE = { 'ex', 'ep', 'w', 'o', 'if', 'inp', 'v', 'psc', 'conf', 'sett', 'cus' }

-- Whether PowerShell, run with {args}, is the shell itself, left reading what
-- is typed: run with no command, or with one and -NoExit before it. Scanned
-- up to the command, all of the line after which is the command's.
local function powershell_stays(args)
    local noexit = false
    local words = vim.split(vim.trim(args), '%s+')
    local i = 1
    while i <= #words do
        local word = words[i]:lower()
        if word == '' then break end
        -- A switch is -Name, or /Name on Windows; a word with a / further in
        -- is a path, pwsh's script on Linux.
        local switch = word:match('^%-(.+)$')
            or (not word:find('/', 2, true) and word:match('^/(.+)$'))
        if not switch then
            -- A bare word is what to run: -Command's for Windows PowerShell,
            -- -File's for pwsh.
            return noexit
        end
        local takes_value = false
        -- -Name:value carries its value, and the next word is a word of its
        -- own.
        if not switch:find(':', 1, true) then
            for _, p in ipairs(PS_VALUE) do
                if vim.startswith(switch, p) then takes_value = true; break end
            end
        end
        switch = switch:gsub(':.*$', '')
        if vim.startswith('noexit', switch) and #switch >= 3 then
            noexit = true
        elseif takes_value then
            i = i + 1
        elseif switch:match('^c') or switch:match('^f') or switch == 'e' or switch:match('^ec')
            or switch:match('^en') then
            -- -Command, -File, -EncodedCommand: something to run.
            return noexit
        end
        i = i + 1
    end
    return true
end

-- Whether cmd, run with {args}, stays reading what is typed: with /k, or with
-- neither /k nor /c -- or /r, the same -- which run a command and are gone.
-- The first of them ends the switches: what follows is the command's, a /c
-- in it among them.
local function cmd_stays(args)
    for word in args:lower():gmatch('%S+') do
        if word:match('^/k') then return true end
        if word:match('^/c') or word:match('^/r') then return false end
    end
    return true
end

-- How a terminal running {cmdline} is to take a prompt of many lines, when
-- its entry does not say: 'lines', each line typed with an Enter of its own,
-- for cmd and PowerShell left reading what is typed -- neither takes a paste:
-- cmd drops the newlines, joining the lines into one command, and PowerShell
-- reads each as Ctrl+Enter, insert a line above, running them last first.
-- Typed, the shell's own parser says where a command ends, as it would for
-- the user: a quote left open, a here-string, a brace, carry on to the next
-- line. 'paste' for anything else, an agent above all, which is to get its
-- lines as one prompt: cmd or PowerShell starting a program, `powershell -c
-- pi`, is that program's.
function M.multiline(cmdline)
    local name, args = M.program(cmdline or '')
    if name == 'cmd' then return cmd_stays(args) and 'lines' or 'paste' end
    if name == 'powershell' or name == 'pwsh' then
        return powershell_stays(args) and 'lines' or 'paste'
    end
    return 'paste'
end

-- {cmd} as a terminal that takes it as 'lines' is to get it: each line ended
-- with the Enter a shell runs it on, but the last, whose Enter is the send's.
function M.as_lines(cmd)
    return (cmd:gsub('\r?\n', '\r'))
end

return M
