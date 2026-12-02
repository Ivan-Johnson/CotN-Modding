--[[
A fake game for test-ipc.py, run under LuaJIT: it loads the real
IpcFramework (ipc.lua and json.lua) beside a small echo mod, and ticks every
10 ms. It stands in for what ipc.lua needs of the game: FileIO, Timer,
Base64, event.tick, and print, which goes to the log in the game's format.
A module's global variables keep their values when it reloads, as in the
game.

  luajit test-ipc-game.lua MODS_SOURCE GAME_MODS LOG CONTROL

MODS_SOURCE is the repo's Mods/, GAME_MODS the game's mods directory, which
holds the bundle DevBundle/EchoMod, and LOG the log to append to. The file
CONTROL/reload makes it reload every module, and CONTROL/quit makes it exit;
each is deleted once seen.
]]
local ffi = require "ffi"

ffi.cdef([[
	struct timespec { long tv_sec; long tv_nsec; };
	int clock_gettime(int clock, struct timespec *spec);
	int poll(void *fds, unsigned long count, int timeout);
]])

local modsSource, gameMods, logPath, control = unpack(arg)

local function now()
	-- LuaLS cannot read the cdef, so it would flag the struct's fields.
	local spec = ffi.new("struct timespec") --[[@as { tv_sec: integer, tv_nsec: integer }]]
	ffi.C.clock_gettime(1, spec)
	return tonumber(spec.tv_sec) + tonumber(spec.tv_nsec) / 1e9
end

local function readAll(path, maxBytes)
	local file = io.open(path, "rb")
	if not file then
		return nil
	end
	local text = file:read(maxBytes or "*a") or ""
	file:close()
	return text
end

local function exists(path)
	local file = io.open(path, "rb")
	if file then
		file:close()
	end
	return file ~= nil
end

local function log(text)
	local file = assert(io.open(logPath, "ab"))
	file:write('[Debug] [info] "', text, '"\n')
	file:close()
end

local BASE64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local function base64(text)
	return (
		(text:gsub(".", function(char)
			local bits = ""
			local byte = char:byte()
			for bit = 8, 1, -1 do
				bits = bits .. (byte % 2 ^ bit - byte % 2 ^ (bit - 1) > 0 and "1" or "0")
			end
			return bits
		end) .. "0000"):gsub("%d%d%d?%d?%d?%d?", function(bits)
			if #bits < 6 then
				return ""
			end
			local index = 0
			for bit = 1, 6 do
				index = index + (bits:sub(bit, bit) == "1" and 2 ^ (6 - bit) or 0)
			end
			return BASE64:sub(index + 1, index + 1)
		end) .. ({ "", "==", "=" })[#text % 3 + 1]
	)
end

-- FileIO names a file in the game's mods directory as "mods/<path>".
local function gamePath(path)
	return gameMods .. "/" .. assert(path:match("^mods/(.*)$"), path)
end

local handlers = {}

local engine = {
	["system.game.FileIO"] = {
		exists = function(path)
			return exists(gamePath(path))
		end,
		readFileToString = function(path, maxBytes)
			return readAll(gamePath(path), maxBytes)
		end,
	},
	["system.utils.Timer"] = { getGlobalTime = now },
	["system.utils.serial.Base64"] = { encode = base64 },
}

-- Each module's own global table, kept across reloads. As in the game, an
-- assignment at load-time to a global the module already has keeps the old
-- value.
local moduleGlobals = {}
local loaded
local loading

local function gameRequire(name)
	if engine[name] then
		return engine[name]
	end
	if loaded[name] == nil then
		local mod, path = name:match("^(%w+)%.(.+)$")
		local source = assert(readAll(modsSource .. "/" .. mod .. "/" .. path:gsub("%.", "/") .. ".lua"), name)
		loaded[name] = loading(name, source, "DevBundle/" .. mod .. "/" .. path:gsub("%.", "/") .. ".lua")
	end
	return loaded[name]
end

function loading(name, source, chunkName)
	local globals = moduleGlobals[name] or {}
	moduleGlobals[name] = globals
	local loadTime = true
	local env = setmetatable({}, {
		__index = function(_, key)
			if globals[key] ~= nil then
				return globals[key]
			end
			return _G[key]
		end,
		__newindex = function(_, key, value)
			if not (loadTime and globals[key] ~= nil) then
				globals[key] = value
			end
		end,
	})
	local chunk = assert(loadstring(source, "@" .. chunkName))
	setfenv(chunk, env)
	local result = chunk()
	loadTime = false
	return result
end

-- The echo mod: an rpc() channel and an open() one, each with a 1 s
-- heartbeat timeout.
local ECHO = [[
local Ipc = require "IpcFramework.ipc"
local Timer = require "system.utils.Timer"
local later = {}
Ipc.rpc({
	name = "echo",
	heartbeat = { timeout = 1 },
	procedures = {
		echo = function(call, params)
			call.reply(params)
		end,
		notify = function(call)
			call.notify("tick", 1)
			call.notify("tick", 2)
			call.reply("done")
		end,
		fail = function()
			error("deliberate")
		end,
		later = function(call, params)
			later[#later + 1] = { call = call, at = Timer.getGlobalTime() + params.seconds }
		end,
	},
	onClose = function(session, reason)
		print("[Echo] echo closed " .. session .. " " .. reason)
	end,
})
local raw
raw = Ipc.open({
	name = "raw",
	heartbeat = { timeout = 1 },
	onMessage = function(session, text)
		raw.send(session, "got " .. text)
	end,
	onClose = function(session, reason)
		print("[Echo] raw closed " .. session .. " " .. reason)
	end,
})
event.tick.add("EchoLater", {}, function()
	for index = #later, 1, -1 do
		if Timer.getGlobalTime() >= later[index].at then
			later[index].call.reply("late")
			table.remove(later, index)
		end
	end
end)
print("[Echo] loaded")
]]

local function loadAll()
	loaded = {}
	loading("EchoMod.EchoMod", ECHO, "DevBundle/EchoMod/EchoMod.lua")
end

_G.require = gameRequire
_G.print = log
_G.event = {
	tick = {
		add = function(name, _, handler)
			handlers[name] = handler
		end,
	},
}

loadAll()
while true do
	if exists(control .. "/quit") then
		os.remove(control .. "/quit")
		break
	end
	if exists(control .. "/reload") then
		os.remove(control .. "/reload")
		loadAll()
	end
	for _, handler in pairs(handlers) do
		handler()
	end
	ffi.C.poll(nil, 0, 10)
end
