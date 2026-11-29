local Base64 = require "system.utils.serial.Base64"
local FileIO = require "system.game.FileIO"
local Timer = require "system.utils.Timer"

local Json = require "IpcFramework.json"

--[[
Lets a program outside the game, a client, talk to a mod while the game runs:
the mod opens a named channel with open() for text messages, or rpc() for
calls to named procedures. HostOnly/ipc_client.py is the client's side. Why
this transport: Docs/Adr/0010-mods-talk-to-the-host-through-files-and-the-log.md.

A channel lives in two files in the directory of the mod that opened it, and
in the game's log:

  ipc-<name>-in.txt         the client appends one line per message:
                              <session> msg <text>
                              <session> close
                            text escapes "\" as "\\", newline as "\n" and
                            carriage return as "\r"; close means the client
                            exited cleanly
  ipc-<name>-heartbeat.txt  the client replaces it, by rename, about once a
                            second, with "<session> <count>"
  NecroDancer.log           the mod's messages, printed as
                              [Ipc] <name> <session> <base64 of the text>
                            base64 keeps the game's quoting of logged strings
                            out of the text

A session is one run of a client, named by letters, digits, "-" and "_". It is
live from its first message or heartbeat until its close line, until another
session's heartbeat appears, or until its heartbeat count has not changed for
heartbeat.timeout seconds; onClose(session, reason) then runs once, with
reason "closed" or "lost". Messages from a session that is not live are
dropped.

Only a reinstall empties the in-file: the install deletes it. The bytes
consumed so far are kept in a global variable, which survives reloads, so a
reload neither repeats a message nor loses one, and a line still missing its
newline waits for the next poll. A game that starts with the file already
there keeps what it holds as a backlog, as most of it is from earlier games.
A session whose heartbeat then changes is alive, though, so its lines in the
backlog run when it goes live; a client may thus send before the game opens
the channel. After a game restart, that runs again what a live client sent
the game before it, answered or not.
]]

-- The most of the in-file a poll reads; a file this big is reported once.
local MAX_BYTES = 1048576
-- Seconds between polls of every channel; each poll reads both files.
local POLL_SECONDS = 0.1
-- heartbeat.timeout unless the opener sets it.
local DEFAULT_TIMEOUT_SECONDS = 5
-- An in-file line: its session, kind and text.
local LINE_PATTERN = "^([%w_-]+) (%a+) ?(.*)$"

-- Each channel's state, by in-file path, kept across reloads.
-- luacheck: globals IpcFramework_channels
IpcFramework_channels = {}

-- The open channels, by in-file path; a reload of a mod opens its channels
-- again, which replaces them here.
local opened = {}

-- The directory, as FileIO names it, of the file that called open() or rpc(),
-- from the location prefix of a Lua error. Level 5 is that caller: 1 is the
-- function below, 2 is pcall, 3 is callerDirectory and 4 is open or rpc.
local function callerDirectory()
	local _, message = pcall(function()
		error("x", 5)
	end)
	local directory = message:match("^(.*)/[^/]*:%d+: x$")
	return "mods/" .. assert(directory, "cannot locate the caller: " .. tostring(message))
end

local function readFile(path)
	if not FileIO.exists(path) then
		return nil
	end
	return FileIO.readFileToString(path, MAX_BYTES) or ""
end

-- The length of text up to and including its last newline.
local function completeLength(text)
	return text:match(".*()\n") or 0
end

local function parseBeat(text)
	if text then
		return text:match("^(%S+) (%S+)")
	end
end

local function unescape(text)
	return (text:gsub("\\(.)", { ["\\"] = "\\", n = "\n", r = "\r" }))
end

local function report(channel, what, err)
	print(string.format("[IpcFramework] %s %s: %s", channel.name, what, tostring(err)))
end

local function endSession(channel, reason)
	local state = channel.state
	local session = state.live
	state.live = nil
	state.ended[session] = true
	state.pending = {}
	state.redispatch = false
	if channel.onClose then
		local ok, err = pcall(channel.onClose, session, reason)
		if not ok then
			report(channel, "onClose failed", err)
		end
	end
end

local handleLine

local function makeLive(channel, session, now)
	local state = channel.state
	if state.live then
		endSession(channel, "lost")
	end
	state.live = session
	state.beatAt = state.beatAt or now
	-- The session's lines that the in-file held when the game started.
	local backlog = state.backlog or 0
	if backlog > 0 then
		local text = (readFile(channel.inPath) or ""):sub(1, backlog)
		for line in text:gmatch("([^\n]*)\n") do
			if line:match(LINE_PATTERN) == session then
				handleLine(channel, line, now)
			end
		end
	end
end

function handleLine(channel, line, now)
	local state = channel.state
	local session, kind, text = line:match(LINE_PATTERN)
	if not session then
		report(channel, "malformed line", line)
		return
	end
	if state.ended[session] then
		return
	end
	if kind == "close" then
		if state.live == session then
			endSession(channel, "closed")
		else
			state.ended[session] = true
		end
		return
	end
	if kind ~= "msg" then
		report(channel, "malformed line", line)
		return
	end
	if state.live ~= session then
		if session ~= state.beatSession then
			report(channel, "dropped a message of a session with no heartbeat", session)
			return
		end
		makeLive(channel, session, now)
		-- Its backlog may have closed it.
		if state.live ~= session then
			return
		end
	end
	local ok, err = pcall(channel.onMessage, session, unescape(text))
	if not ok then
		report(channel, "onMessage failed", err)
	end
end

local function poll(channel, now)
	local state = channel.state
	if state.redispatch then
		state.redispatch = false
		channel.redispatch()
	end
	-- The in-file first, then the heartbeat: a client writes its heartbeat
	-- before its first message, so a message read here has a heartbeat.
	local text = readFile(channel.inPath)
	if not text or #text < state.offset or (state.head and text:sub(1, #state.head) ~= state.head) then
		-- A reinstall deleted the file, so what it holds now is all new.
		state.offset = 0
		state.head = nil
		state.backlog = 0
	end
	text = text or ""
	if #text >= MAX_BYTES and not channel.toldTooBig then
		channel.toldTooBig = true
		report(channel, "in-file too big", "reinstall the mod to empty it")
	end
	local session, beat = parseBeat(readFile(channel.beatPath))
	if session and (session ~= state.beatSession or beat ~= state.beat) then
		state.beatSession = session
		state.beat = beat
		state.beatAt = now
	end
	local length = completeLength(text)
	if length > state.offset then
		local chunk = text:sub(state.offset + 1, length)
		state.head = state.head or text:match("^[^\n]*\n")
		state.offset = length
		for line in chunk:gmatch("([^\n]*)\n") do
			handleLine(channel, line, now)
		end
	end
	if state.live and (state.beatSession ~= state.live or now - state.beatAt > channel.timeout) then
		endSession(channel, "lost")
	end
	if
		not state.live
		and state.beatAt
		and not state.ended[state.beatSession]
		and now - state.beatAt <= channel.timeout
	then
		makeLive(channel, state.beatSession, now)
	end
end

-- A channel's state as a game that has just started finds it: what the in-file
-- holds already is a backlog, and an unchanged heartbeat is no sign of life.
local function newState(inPath, beatPath)
	local text = readFile(inPath) or ""
	local session, beat = parseBeat(readFile(beatPath))
	local length = completeLength(text)
	return {
		offset = length,
		-- The backlog's length; makeLive runs a session's lines in it.
		backlog = length,
		head = text:match("^[^\n]*\n"),
		beatSession = session,
		beat = beat,
		beatAt = nil,
		live = nil,
		ended = {},
		-- The RPC layer's calls still to reply to, by call id.
		pending = {},
		redispatch = false,
	}
end

-- Opens the channel in `directory`; returns it, and whether it was open
-- before, which means its opener has reloaded.
local function openChannel(directory, options)
	local name = options.name
	assert(type(name) == "string" and name:match("^[%w-]+$"), "a channel name takes letters, digits and '-'")
	local inPath = directory .. "/ipc-" .. name .. "-in.txt"
	local beatPath = directory .. "/ipc-" .. name .. "-heartbeat.txt"
	local reopened = IpcFramework_channels[inPath] ~= nil
	local state = IpcFramework_channels[inPath] or newState(inPath, beatPath)
	IpcFramework_channels[inPath] = state
	local channel = {
		name = name,
		inPath = inPath,
		beatPath = beatPath,
		state = state,
		timeout = options.heartbeat and options.heartbeat.timeout or DEFAULT_TIMEOUT_SECONDS,
		onMessage = assert(options.onMessage, "a channel needs onMessage"),
		onClose = options.onClose,
	}
	function channel.send(session, text)
		print(string.format("[Ipc] %s %s %s", name, session, Base64.encode(text)))
	end
	opened[inPath] = channel
	print(string.format("[IpcFramework] %s open %s", name, inPath))
	return channel, reopened
end

--[[
Opens a channel of text messages for the calling mod. options:
  name (string)                  - letters, digits and "-"
  heartbeat ({timeout = 5}?)     - seconds without a heartbeat that end a session
  onMessage(session, text)       - runs on the tick that reads a message
  onClose(session, reason)?      - runs once when a live session ends
Returns the channel; channel.send(session, text) sends text to the client.
]]
local function open(options)
	return (openChannel(callerDirectory(), options))
end

--[[
Opens a channel of calls to procedures for the calling mod. Each message is
JSON: the client sends {"call": <id>, "proc": <name>, "params": <value>}, and
the mod answers with {"call": <id>, "result": <value>} or {"call": <id>,
"error": <message>}, and, before either, any number of {"call": <id>,
"event": <name>, "data": <value>} notifications. options are open()'s, with
procedures in place of onMessage:
  procedures ({[name] = function(call, params)}) - runs on the tick that reads
    the call; params is {} when the client sent none. The call stays open
    after it returns, until call.reply(result) or call.fail(message); an
    error raised by the procedure fails the call. call.notify(event, data)
    sends a notification. A call made after its session ended does nothing.
A call still open when the opener reloads runs again in the reloaded mod,
on its first poll, after a "restart" notification, since the reload ended
the work the call had started.
]]
local function rpc(options)
	local procedures = assert(options.procedures, "rpc needs procedures")
	local channel

	local function sendJson(session, message)
		channel.send(session, Json.encode(message))
	end

	local function dispatch(session, id, request)
		-- Marks this run of the call, so a run that a reload ended cannot
		-- answer for the run after it.
		local token = {}
		request.token = token
		local call = { session = session, id = id }
		local function isOpen()
			local pending = channel.state.pending[id]
			return channel.state.live == session and pending ~= nil and pending.token == token
		end
		function call.notify(event, data)
			if isOpen() then
				sendJson(session, { call = id, event = event, data = data })
			end
		end
		function call.reply(result)
			if isOpen() then
				channel.state.pending[id] = nil
				sendJson(session, { call = id, result = result })
			end
		end
		function call.fail(message)
			if isOpen() then
				channel.state.pending[id] = nil
				sendJson(session, { call = id, error = tostring(message) })
			end
		end
		local procedure = procedures[request.proc]
		if not procedure then
			call.fail("unknown procedure " .. tostring(request.proc))
			return
		end
		local ok, err = pcall(procedure, call, request.params or {})
		if not ok then
			call.fail(err)
		end
	end

	local reopened
	channel, reopened = openChannel(callerDirectory(), {
		name = options.name,
		heartbeat = options.heartbeat,
		onClose = options.onClose,
		onMessage = function(session, text)
			local ok, request = pcall(Json.decode, text)
			if not ok or type(request) ~= "table" or type(request.call) ~= "number" then
				sendJson(session, { error = "bad request: " .. tostring(ok and text or request) })
				return
			end
			local entry = { proc = request.proc, params = request.params }
			channel.state.pending[request.call] = entry
			dispatch(session, request.call, entry)
		end,
	})

	function channel.redispatch()
		local state = channel.state
		local ids = {}
		for id in pairs(state.pending) do
			ids[#ids + 1] = id
		end
		table.sort(ids)
		for _, id in ipairs(ids) do
			local request = state.pending[id]
			if request and state.live then
				sendJson(state.live, { call = id, event = "restart" })
				dispatch(state.live, id, request)
			end
		end
	end
	-- At load-time a procedure could not start anything, so the calls run
	-- again from the first poll.
	if reopened and channel.state.live and next(channel.state.pending) then
		channel.state.redispatch = true
	end
	return channel
end

local nextPoll = 0
event.tick.add("IpcFrameworkPoll", { order = "invokeLater" }, function()
	local now = Timer.getGlobalTime()
	if now < nextPoll then
		return
	end
	nextPoll = now + POLL_SECONDS
	for _, channel in pairs(opened) do
		local ok, err = pcall(poll, channel, now)
		if not ok then
			report(channel, "poll failed", err)
		end
	end
end)

return {
	open = open,
	rpc = rpc,
}
