--[[
JSON for the RPC layer of ipc.lua; the game has no JSON module. encode(value)
returns compact JSON with sorted object keys; a table whose keys are 1..n is
an array, so an empty table encodes as []. Bytes from 0x80 up pass through
as they are. decode(text) returns the value, or raises an error naming the
offset of the first bad character. JSON null decodes as nil.
]]
local Json = {}

local ESCAPES = {
	['"'] = '\\"',
	["\\"] = "\\\\",
	["\b"] = "\\b",
	["\f"] = "\\f",
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t",
}

local function encodeString(text)
	return '"'
		.. text:gsub('[%c"\\]', function(char)
			return ESCAPES[char] or string.format("\\u%04x", char:byte())
		end)
		.. '"'
end

local function isArray(tbl)
	local count = 0
	for _ in pairs(tbl) do
		count = count + 1
	end
	return count == #tbl
end

local function encode(value, depth)
	assert(depth < 32, "cannot encode a table nested 32 deep")
	local kind = type(value)
	if kind == "nil" then
		return "null"
	elseif kind == "boolean" then
		return tostring(value)
	elseif kind == "number" then
		assert(value == value and value ~= math.huge and value ~= -math.huge, "cannot encode " .. tostring(value))
		return string.format("%.14g", value)
	elseif kind == "string" then
		return encodeString(value)
	end
	assert(kind == "table", "cannot encode a " .. kind)
	local parts = {}
	if isArray(value) then
		for index = 1, #value do
			parts[index] = encode(value[index], depth + 1)
		end
		return "[" .. table.concat(parts, ",") .. "]"
	end
	local keys = {}
	for key in pairs(value) do
		assert(type(key) == "string", "cannot encode a table with a " .. type(key) .. " key")
		keys[#keys + 1] = key
	end
	table.sort(keys)
	for index, key in ipairs(keys) do
		parts[index] = encodeString(key) .. ":" .. encode(value[key], depth + 1)
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

function Json.encode(value)
	return encode(value, 0)
end

-- The UTF-8 bytes of a code point.
local function utf8Char(code)
	if code < 0x80 then
		return string.char(code)
	elseif code < 0x800 then
		return string.char(0xC0 + math.floor(code / 0x40), 0x80 + code % 0x40)
	elseif code < 0x10000 then
		return string.char(0xE0 + math.floor(code / 0x1000), 0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
	end
	return string.char(
		0xF0 + math.floor(code / 0x40000),
		0x80 + math.floor(code / 0x1000) % 0x40,
		0x80 + math.floor(code / 0x40) % 0x40,
		0x80 + code % 0x40
	)
end

local UNESCAPES = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

function Json.decode(text)
	local pos = 1

	local function fail(what)
		error(string.format("bad JSON at offset %d: %s", pos - 1, what), 0)
	end

	local function skip()
		pos = text:find("[^ \t\r\n]", pos) or #text + 1
	end

	local value

	local function decodeString()
		local parts = {}
		pos = pos + 1
		while true do
			local _, to, plain, special = text:find('^([^"\\]*)(["\\]?)', pos)
			if special == "" then
				fail("unterminated string")
			end
			parts[#parts + 1] = plain
			pos = to + 1
			if special == '"' then
				return table.concat(parts)
			end
			local escape = text:sub(pos, pos)
			if escape == "u" then
				local hex = text:match("^%x%x%x%x", pos + 1)
				if not hex then
					fail("bad \\u escape")
				end
				local code = tonumber(hex, 16)
				pos = pos + 5
				local low = code >= 0xD800 and code < 0xDC00 and text:match("^\\u(%x%x%x%x)", pos)
				if low then
					code = 0x10000 + (code - 0xD800) * 0x400 + (tonumber(low, 16) - 0xDC00)
					pos = pos + 6
				end
				parts[#parts + 1] = utf8Char(code)
			elseif UNESCAPES[escape] then
				parts[#parts + 1] = UNESCAPES[escape]
				pos = pos + 1
			else
				fail("bad escape")
			end
		end
	end

	-- Decodes the elements of an array or the members of an object, up to
	-- the closing bracket.
	local function decodeList(close, element)
		pos = pos + 1
		skip()
		if text:sub(pos, pos) == close then
			pos = pos + 1
			return
		end
		while true do
			element()
			skip()
			local char = text:sub(pos, pos)
			pos = pos + 1
			if char == close then
				return
			elseif char ~= "," then
				fail("expected ',' or '" .. close .. "'")
			end
		end
	end

	function value()
		skip()
		local char = text:sub(pos, pos)
		if char == "{" then
			local object = {}
			decodeList("}", function()
				skip()
				if text:sub(pos, pos) ~= '"' then
					fail("expected a key")
				end
				local key = decodeString()
				skip()
				if text:sub(pos, pos) ~= ":" then
					fail("expected ':'")
				end
				pos = pos + 1
				object[key] = value()
			end)
			return object
		elseif char == "[" then
			local array = {}
			decodeList("]", function()
				array[#array + 1] = value()
			end)
			return array
		elseif char == '"' then
			return decodeString()
		end
		for literal, result in pairs({ ["true"] = true, ["false"] = false, null = false }) do
			if text:sub(pos, pos + #literal - 1) == literal then
				pos = pos + #literal
				if literal == "null" then
					return nil
				end
				return result
			end
		end
		local number = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
		if not number or number == "" or number == "-" then
			fail("unexpected character")
		end
		pos = pos + #number
		return tonumber(number) or fail("bad number")
	end

	local result = value()
	skip()
	if pos <= #text then
		fail("trailing characters")
	end
	return result
end

return Json
