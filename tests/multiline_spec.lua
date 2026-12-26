local H = dofile('tests/helpers.lua')
local shell = require('foyer.shell')

-- How a prompt of many lines goes: in one paste, for an agent to take as one
-- prompt, or a line at a time, for cmd and PowerShell, which take no paste.

H.test('cmd and PowerShell reading what is typed take many lines a line at a time', function()
    for _, cmdline in ipairs({
        'cmd',
        'cmd /q /k prompt $G',
        'C:\\Windows\\System32\\cmd.exe',
        'CMD.EXE /k',
        'powershell',
        'powershell -NoProfile -NoLogo',
        'PowerShell.exe -nop',
        -- A setup command, then the shell itself: -NoExit before -Command.
        'powershell -noe -c "&{Import-Module """C:/Program Files/x.dll"""; Enter-VsDevShell abc}"',
        'pwsh -NoExit -Command "Set-Location D:/"',
        -- Parameters whose value is no command to run.
        'pwsh -ExecutionPolicy Bypass -NoLogo',
        'powershell -ep Bypass',
        'pwsh -ep Bypass -NoLogo',
        'powershell -ConfigurationName x',
        'powershell -WindowStyle Hidden -NoProfile',
        -- A value carried with a colon: the next word is a switch of its own.
        'pwsh -ExecutionPolicy:Bypass -NoExit -c "Set-Location D:/"',
        '"C:/Program Files/PowerShell/7/pwsh.exe" -NoLogo',
        -- cmd's command starts after /k: a /c in it is the command's.
        'cmd /k echo /c',
    }) do
        H.eq('lines', shell.multiline(cmdline), cmdline)
    end
end)

H.test('anything else takes a paste: an agent above all, a shell started to run one too', function()
    for _, cmdline in ipairs({
        'zsh', 'bash --norc', 'sh -c "cat >/dev/null"', 'gdb', 'pi -c', 'opencode -c --agent general',
        'claude', 'kiro-cli chat -r',
        -- cmd and PowerShell running a program: the program's.
        'cmd /c claude',
        'cmd /q /C pi',
        -- /r is /c by another name.
        'cmd /r claude',
        'powershell -c pi',
        'powershell -Command "pi -c"',
        'powershell -File agent.ps1',
        'pwsh -f agent.ps1',
        'powershell -EncodedCommand cABpAA==',
        'pwsh -ExecutionPolicy Bypass -c pi',
        'powershell pi',
        'pwsh agent.ps1',
        -- A path is no switch, though it starts with a /.
        'pwsh /home/me/agent.ps1',
        'pwsh -ExecutionPolicy:Bypass -c pi',
        -- -NoExit after -Command is part of the command.
        'powershell -c pi -NoExit',
    }) do
        H.eq('paste', shell.multiline(cmdline), cmdline)
    end
end)

H.test('typed a line at a time, each line ends with the Enter that runs it', function()
    H.eq('echo "yes"\recho "no"', shell.as_lines('echo "yes"\necho "no"'), 'two commands')
    H.eq('echo "yes or\rno"', shell.as_lines('echo "yes or\nno"'), 'one, a quote carried over')
    H.eq('a\rb', shell.as_lines('a\r\nb'), 'CRLF as one Enter')
    H.eq('one line', shell.as_lines('one line'), 'a single line as it is')
end)

local notes = {}
local notify = vim.notify
vim.notify = function(msg) table.insert(notes, msg) end
local term = H.quiet
local foyer = H.foyer({ commands = {
    l = vim.tbl_extend('force', term, { multiline = 'lines' }),
    p = vim.tbl_extend('force', term, { multiline = 'paste' }),
    q = term,
    b = vim.tbl_extend('force', term, { multiline = 'typed' }),
} })
vim.notify = notify
foyer.is_idle = function() return true end

vim.cmd('edit README.md')
local file = vim.api.nvim_get_current_buf()

local function send(key, lines)
    H.reset(file)
    H.press(function() foyer.prompt({ key = key }) end)
    H.send(lines)
    return H.last_text()
end

H.test('multiline = lines: two commands go as two lines, each with its Enter', function()
    H.eq('echo "yes"\recho "no"\r', send('l', { 'echo "yes"', 'echo "no"' }), 'sent')
end)

H.test('multiline = lines: one command with a quote over two lines goes as typed', function()
    H.eq('echo "yes or\rno"\r', send('l', { 'echo "yes or', 'no"' }), 'sent')
end)

H.test('multiline = lines: one line goes as ever', function()
    H.eq('echo hello\r', send('l', 'echo hello'), 'sent')
end)

H.test('multiline = paste, or unset for a program that is no cmd or PowerShell, sends one paste', function()
    H.eq('\27[200~first\nsecond\27[201~\r', send('p', { 'first', 'second' }), 'paste, as set')
    H.eq('\27[200~first\nsecond\27[201~\r', send('q', { 'first', 'second' }), 'paste, unset')
end)

H.test('a multiline that is neither is said so, and left to the program', function()
    H.ok(vim.iter(notes):any(function(n) return n:find("commands.b.multiline must be 'paste' or 'lines'", 1, true) end),
        'warned: ' .. vim.inspect(notes))
    H.eq('\27[200~first\nsecond\27[201~\r', send('b', { 'first', 'second' }), 'paste, as for sh')
end)

H.finish()
