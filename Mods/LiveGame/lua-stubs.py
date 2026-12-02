"""Writes lua-language-server `---@meta` stubs for the game's Lua modules.

usage: python3 lua-stubs.py MODULE_APIS_JSON DOCS_MODULES_DIR OUT_DIR

MODULE_APIS_JSON is the game data's `module-apis.json`, which describes each
module's exports. DOCS_MODULES_DIR is the raw official docs' `modules/`
directory, whose pages list each enumeration's entries as the running game
has them: the scrape misses some entries, such as `ExtraMode.Type.NO_BEAT`,
and every entry added at run time, such as each `GameSession.Mode`.

Each module `a.b.C` becomes `OUT_DIR/a/b/C.lua`, declaring a class `a.b.C`
with one field per export, so the `lua-check` check (`lua-check.bash`) flags
a field no module exports. Each nested table and enumeration becomes a class
of its own, so a misspelled `Damage.Flag.NOPE` is flagged too.

Only the shapes are known: every function takes any arguments and returns
`any`, and an export of unknown shape is `any`. A function stub without
`---@return any` would infer `nil`.
"""

import json
import os
import re
import sys

IDENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
LUA_KEYWORDS = set(
    "and break do else elseif end false for function goto if in local nil"
    " not or repeat return then true until while".split()
)

# The classes `system.utils.Enum`'s constructors return, as its docs list
# them; each enumeration's class extends one.
ENUM_BASES = """---@meta

---@class Enumeration
---@field extend fun(key: string, value: integer?): integer
---@field data table
---@field names table
---@field keyList string[]
---@field valueList integer[]
---@field indices table
---@field builtInMin integer
---@field builtInMax integer
---@field prettyNames table

---@class EnumerationBitmask: Enumeration
---@field mask fun(v1: integer, v2: integer, ...: integer): integer
---@field unmask fun(v1: integer, v2: integer): integer
---@field check fun(v1: integer, v2: integer): boolean
---@field checkAll fun(v1: integer, v2: integer): boolean
---@field inspect fun(v: integer): string
"""

# Enum.<constructor> -> (base class, the type of its entries). An immutable
# enumeration is a plain table, so its entries are `any`. The scrape names
# the constructor `enum.<constructor>`, or `?.<constructor>` when it could not
# resolve the module's name for `Enum`.
ENUMS = {
    "sequence": ("Enumeration", "integer"),
    "positiveSequence": ("Enumeration", "integer"),
    "negativeSequence": ("Enumeration", "integer"),
    "protocol": ("Enumeration", "integer"),
    "string": ("Enumeration", "string"),
    "bitmask": ("EnumerationBitmask", "integer"),
    "immutable": (None, "any"),
}

# A row of a docs page's enumeration table: `<Alias>.<Enum>.<strong>KEY`.
DOCS_ENTRY = re.compile(r"<code class='nowrap'>\w+\.(\w+)\.<strong>(\w+)</strong></code>")

FUNCTION_TYPE = "fun(...): ..."


def is_ident(name):
    return IDENT.match(name) is not None and name not in LUA_KEYWORDS


def field_name(name):
    if is_ident(name):
        return name
    return "[" + json.dumps(name) + "]"


def literal_type(value):
    if isinstance(value, bool):
        return "boolean"
    if isinstance(value, int):
        return "integer"
    if isinstance(value, float):
        return "number"
    if isinstance(value, str):
        return "string"
    return "any"


def params(signature):
    """The parameter list of a signature such as `f(a, b, ...)`."""
    match = re.search(r"\((.*)\)", signature or "")
    if match is None:
        return "..."
    out = []
    for param in match.group(1).split(","):
        param = param.strip()
        if param == "":
            continue
        if not is_ident(param):
            out.append("...")
            break
        out.append(param)
    return ", ".join(out)


def enum_constructor(export):
    """The `ENUMS` key of an export made by an `Enum` constructor, or None."""
    if export.get("kind") != "call":
        return None
    prefix, _, constructor = str(export.get("call")).rpartition(".")
    if prefix not in ("enum", "?") or constructor not in ENUMS:
        return None
    args = export.get("args") or []
    if not args or not isinstance(args[0], dict) or args[0].get("kind") != "table":
        return None
    return constructor


class Module:
    def __init__(self, name, docs_enums):
        self.name = name
        # Enumeration name -> the entries the docs list for it.
        self.docs_enums = docs_enums
        self.lines = []

    def add_class(self, name, base, fields):
        """Declares class `name` with the given field types, among the lines
        `render` appends to the module's stub, and returns `name`."""
        header = "---@class " + name
        if base is not None:
            header += ": " + base
        self.lines += ["", header]
        for field, field_type in sorted(fields.items()):
            self.lines.append("---@field " + field_name(field) + " " + field_type)
        return name

    def type_of(self, export, class_name, docs_entries=()):
        """The type of an export, declaring a class for each table in it."""
        if not isinstance(export, dict):
            return literal_type(export)
        kind = export.get("kind")
        if kind == "function":
            return FUNCTION_TYPE
        if kind in ("string", "number", "boolean"):
            return literal_type(export.get("value"))
        if kind == "table":
            members = export.get("members") or {}
            # An empty table is a registry that fills at run time.
            if not members:
                return "table"
            fields = {}
            for member, value in members.items():
                fields[member] = self.type_of(value, class_name + "." + member)
            return self.add_class(class_name, None, fields)
        constructor = enum_constructor(export)
        if constructor is not None:
            base, entry_type = ENUMS[constructor]
            entries = set(export["args"][0].get("members") or {}) | set(docs_entries)
            # Nothing says which entries this one gains at run time.
            if not entries:
                return base or "table"
            return self.add_class(class_name, base, dict.fromkeys(entries, entry_type))
        return "any"

    def render(self, exports):
        functions = []
        header = ["---@class " + self.name]
        for name, export in sorted(exports.items()):
            is_function = isinstance(export, dict) and export.get("kind") == "function"
            if is_function and is_ident(name):
                functions += [
                    "",
                    "---@return any ...",
                    "function M." + name + "(" + params(export.get("signature")) + ") end",
                ]
                continue
            docs_entries = self.docs_enums.get(name, ())
            export_type = self.type_of(export, self.name + "." + name, docs_entries)
            header.append("---@field " + field_name(name) + " " + export_type)
        body = ["---@meta", ""] + header + ["local M = {}"] + functions + ["", "return M"]
        return "\n".join(body + self.lines) + "\n"


def read_docs_enums(docs_dir, module):
    """Enumeration name -> entries, from the module's docs page, if any."""
    path = os.path.join(docs_dir, module, "index.html")
    entries = {}
    if not os.path.exists(path):
        return entries
    with open(path) as f:
        for enum, entry in DOCS_ENTRY.findall(f.read()):
            entries.setdefault(enum, []).append(entry)
    return entries


def main():
    apis_path, docs_dir, out_dir = sys.argv[1:]
    with open(apis_path) as f:
        apis = json.load(f)
    for name, api in sorted(apis.items()):
        module = Module(name, read_docs_enums(docs_dir, name))
        path = os.path.join(out_dir, *name.split(".")) + ".lua"
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(module.render(api["exports"]))
    with open(os.path.join(out_dir, "Enumeration.lua"), "w") as f:
        f.write(ENUM_BASES)


main()
