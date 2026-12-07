#!/usr/bin/env python3
"""
VERIFICATION-ONLY compiler macro plugin shim.

Purpose
-------
The development machine used to author this project only has the Command Line
Tools (no full Xcode). The CLT toolchain does not ship the SwiftData / Foundation
macro plugins, so `@Model` and `#Predicate` cannot be expanded by `swiftc`.

This script implements the Swift compiler *executable plugin* wire protocol
(length-prefixed JSON on stdin/stdout) and returns **type-check-only** expansions
so that `swiftc -typecheck` can validate the whole app against the real Apple
SDK interfaces.

It is NEVER used by Xcode builds. Xcode uses Apple's real macro plugins.
"""
import json
import re
import struct
import sys

stdin = sys.stdin.buffer
stdout = sys.stdout.buffer


def read_message():
    header = stdin.read(8)
    if len(header) < 8:
        return None
    (length,) = struct.unpack("<Q", header)
    data = b""
    while len(data) < length:
        chunk = stdin.read(length - len(data))
        if not chunk:
            return None
        data += chunk
    return json.loads(data.decode("utf-8"))


def write_message(obj):
    data = json.dumps(obj).encode("utf-8")
    stdout.write(struct.pack("<Q", len(data)))
    stdout.write(data)
    stdout.flush()


def result(source):
    return {"expandMacroResult": {"expandedSource": source, "diagnostics": []}}


CLASS_NAME_RE = re.compile(r"\bclass\s+([A-Za-z_][A-Za-z0-9_]*)")


def model_member(decl_source):
    m = CLASS_NAME_RE.search(decl_source)
    name = m.group(1) if m else "Self"
    return f"""
@ObservationIgnored private var _$backingData: any SwiftData.BackingData<{name}> = {{ fatalError("typecheck shim") }}()
public var persistentBackingData: any SwiftData.BackingData<{name}> {{
    get {{ _$backingData }}
    set {{ _$backingData = newValue }}
}}
public static var schemaMetadata: [SwiftData.Schema.PropertyMetadata] {{ [] }}
public required init(backingData: any SwiftData.BackingData<{name}>) {{ fatalError("typecheck shim") }}
@ObservationIgnored private let _$observationRegistrar = Observation.ObservationRegistrar()
internal nonisolated func access<_M>(keyPath: KeyPath<{name}, _M>) {{ }}
internal nonisolated func withMutation<_M, _MR>(keyPath: KeyPath<{name}, _M>, _ mutation: () throws -> _MR) rethrows -> _MR {{ try mutation() }}
"""


def model_extension(msg):
    ext = (msg.get("extendedTypeSyntax") or {}).get("source", "").strip()
    conformances = (msg.get("conformanceListSyntax") or {}).get("source", "")
    if not ext:
        m = CLASS_NAME_RE.search(msg["declSyntax"]["source"])
        ext = m.group(1) if m else "Self"
    # The compiler sends e.g. "struct Placeholder: Observable, PersistentModel {}"
    if ":" in conformances:
        conformances = conformances.split(":", 1)[1]
    conformances = conformances.split("{", 1)[0]
    out = []
    for raw in conformances.split(","):
        c = raw.strip()
        if not c:
            continue
        if c.endswith("Sendable"):
            out.append(f"extension {ext}: @unchecked Swift.Sendable {{}}")
        else:
            out.append(f"extension {ext}: {c} {{}}")
    return "\n".join(out)


VAR_RE = re.compile(r"\bvar\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*\[\s*([A-Za-z_][A-Za-z0-9_.]*)\s*\]")


def query_expansion(a, role):
    decl = a["declSyntax"]["source"]
    m = VAR_RE.search(decl)
    if not m:
        return ""
    name, elem = m.group(1), m.group(2)
    if role == "accessor":
        return f"get {{ _{name}.wrappedValue }}"
    attr = a["attributeSyntax"]["source"].strip()
    args = ""
    if "(" in attr:
        args = attr[attr.index("(") + 1: attr.rindex(")")]
    return f"@MainActor private var _{name} = Query<{elem}, [{elem}]>({args})"


PRED_GENERIC_RE = re.compile(r"#(Predicate|Expression)\s*<(.+?)>\s*(\{|\()", re.S)


def predicate_expansion(source, kind):
    m = PRED_GENERIC_RE.search(source)
    if not m:
        # Without explicit generic arguments we cannot reproduce types; keep it simple.
        return "{ fatalError(\"typecheck shim: use explicit #Predicate<T> generic arguments\") }()"
    generics = m.group(2).strip()
    body_start = m.end() - 1
    body = source[body_start:].strip()
    if body.startswith("("):
        body = body[1:-1].strip()
    if kind == "Predicate":
        types = [g.strip() for g in split_generics(generics)]
        closure_type = "(" + ", ".join(types) + ") -> Bool"
        ret = f"Foundation.Predicate<{generics}>"
        builder = "{ " + ", ".join("_" for _ in types) + " in Foundation.PredicateExpressions.Value(true) }"
        return f"{{ () -> {ret} in let _: {closure_type} = {body}; return {ret}({builder}) }}()"
    return "{ fatalError(\"typecheck shim\") }()"


def split_generics(s):
    parts, depth, cur = [], 0, ""
    for ch in s:
        if ch in "<([":
            depth += 1
        elif ch in ">)]":
            depth -= 1
        if ch == "," and depth == 0:
            parts.append(cur)
            cur = ""
        else:
            cur += ch
    if cur.strip():
        parts.append(cur)
    return parts


def handle(msg):
    if "getCapability" in msg:
        return {"getCapabilityResult": {"capability": {"protocolVersion": 7}}}
    if "expandAttachedMacro" in msg:
        a = msg["expandAttachedMacro"]
        type_name = a["macro"]["typeName"]
        role = a["macroRole"]
        if type_name == "PersistentModelMacro":
            if role == "member":
                return result(model_member(a["declSyntax"]["source"]))
            if role == "extension":
                return result(model_extension(a))
            return result("")
        if type_name == "QueryMacro":
            return result(query_expansion(a, role))
        # Attribute / Relationship / Transient peer macros: no-op for typechecking.
        return result("")
    if "expandFreestandingMacro" in msg:
        f = msg["expandFreestandingMacro"]
        type_name = f["macro"]["typeName"]
        src = f["syntax"]["source"]
        if type_name == "PredicateMacro":
            return result(predicate_expansion(src, "Predicate"))
        return result("{ fatalError(\"typecheck shim\") }()")
    if "loadPluginLibrary" in msg:
        return {"loadPluginLibraryResult": {"loaded": False, "diagnostics": []}}
    return result("")


def main():
    while True:
        msg = read_message()
        if msg is None:
            break
        try:
            write_message(handle(msg))
        except Exception as exc:  # pragma: no cover
            sys.stderr.write(f"macro_shim error: {exc}\n")
            write_message(result(""))


if __name__ == "__main__":
    main()
