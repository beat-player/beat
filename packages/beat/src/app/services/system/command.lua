-- Commands for the shell. beat has no console on Windows, so one would be opened there for the shell that `os.execute`
-- starts, for as long as the command takes: this starts it without.
local command = {}

---@type (fun(text: string): number?)?
local hidden

---@return fun(text: string): number?
local function forWindows()
	local ffi = require("ffi")
	ffi.cdef([[
		typedef struct {
			uint32_t cb; void *reserved, *desktop, *title;
			uint32_t x, y, width, height, columns, rows, fill, flags;
			uint16_t show, reservedSize; void *reserved2, *input, *output, *error;
		} beat_command_startup;
		typedef struct { void *process, *thread; uint32_t processId, threadId; } beat_command_process;
		int beat_command_CreateProcessW(const wchar_t *application, wchar_t *line, void *processSecurity, void *threadSecurity, int inherits, uint32_t flags, void *environment, const wchar_t *directory, beat_command_startup *startup, beat_command_process *process)
			__asm__("CreateProcessW");
		uint32_t beat_command_WaitForSingleObject(void *handle, uint32_t milliseconds) __asm__("WaitForSingleObject");
		int beat_command_GetExitCodeProcess(void *process, uint32_t *code) __asm__("GetExitCodeProcess");
		int beat_command_CloseHandle(void *handle) __asm__("CloseHandle");
		int beat_command_MultiByteToWideChar(unsigned int page, uint32_t flags, const char *text, int length, wchar_t *wide, int room) __asm__("MultiByteToWideChar");
	]])
	local kernel32 = ffi.load("kernel32")
	local UTF8, NO_WINDOW, FOREVER = 65001, 0x08000000, 0xFFFFFFFF
	return function(text)
		-- What is between the outer quotes is taken as it is.
		local line = 'cmd.exe /d /s /c "' .. text .. '"'
		local length = kernel32.beat_command_MultiByteToWideChar(UTF8, 0, line, -1, nil, 0)
		if length <= 0 then return nil end
		local wide = ffi.new("wchar_t[?]", length)
		kernel32.beat_command_MultiByteToWideChar(UTF8, 0, line, -1, wide, length)
		local startup, process, code = ffi.new("beat_command_startup"), ffi.new("beat_command_process"), ffi.new("uint32_t[1]")
		startup.cb = ffi.sizeof(startup)
		if kernel32.beat_command_CreateProcessW(nil, wide, nil, nil, 0, NO_WINDOW, nil, nil, startup, process) == 0 then return nil end
		kernel32.beat_command_WaitForSingleObject(process.process, FOREVER)
		kernel32.beat_command_GetExitCodeProcess(process.process, code)
		kernel32.beat_command_CloseHandle(process.thread)
		kernel32.beat_command_CloseHandle(process.process)
		return tonumber(code[0])
	end
end

--- Runs one and waits for it.
---@param text string
---@return number? code # Nothing where it couldn't be started
function command.run(text)
	if jit.os ~= "Windows" then
		local code = os.execute(text) --[[@as unknown]]
		return code == true and 0 or tonumber(code)
	end
	hidden = hidden or forWindows()
	return hidden(text)
end

return command
