#!/usr/bin/env python3

# Synopsis:
# Print a copy of main.m with a call before each statement that announces its line,
# and a call after each statement for each variable it may have set.
# Every insertion goes on the line of the code it belongs to, so no line moves,
# and the copy's __LINE__, compile errors and debug lines all match the original.

# Usage:
# trace_lines.py main.m ast.json [lines] > traced.m
# ast.json is clang's syntax tree of main.m, from `-Xclang -ast-dump=json`.
# lines, if given, lists lines separated by commas whose variables are left out,
# because the copy didn't compile with them.
# The calls are declared in program-support/worlds_trace.h, which the copy must import first.

# Example:
# Line 13's `NSInteger x = walk(2);` becomes
# `__worlds_line(__worlds_frame, 13); NSInteger x = walk(2); __worlds_signed(__worlds_frame, 13, "x", x);`

import json
import re
import sys

# Statements that hold other statements, and are announced by the lines inside them.
SILENT_STATEMENTS = {"CompoundStmt", "ObjCAutoreleasePoolStmt", "ObjCAtTryStmt", "ObjCAtSynchronizedStmt", "NullStmt"}
WRAPPERS = {"ImplicitCastExpr", "ParenExpr", "ExprWithCleanups", "OpaqueValueExpr", "ConstantExpr", "CStyleCastExpr"}
QUALIFIERS = re.compile(r"\b(?:const|volatile|__strong|__weak|__unsafe_unretained|__autoreleasing|_Nonnull|_Nullable|"
                        r"_Null_unspecified|__kindof|__block|restrict|__restrict)\b")
SIGNED = {"signed char", "short", "int", "long", "long long", "short int", "long int", "long long int"}
UNSIGNED = {"unsigned char", "unsigned short", "unsigned int", "unsigned long", "unsigned long long", "unsigned"}
FLOATING = {"float", "double", "long double"}
NOT_OBJECTS = {"SEL", "Class", "IMP", "BOOL", "Protocol", "FILE", "void", "char", "signed", "unsigned", "short", "int",
               "long", "float", "double", "_Bool", "bool", "struct", "union", "enum"}
# clang names an array's element type as the student wrote it, so Foundation's names for them are listed too.
ARRAY_SETTERS = {"int": "__worlds_ints", "long": "__worlds_longs", "NSInteger": "__worlds_longs",
                 "double": "__worlds_doubles", "CGFloat": "__worlds_doubles"}


def plain_type(type_):
    text = type_.get("desugaredQualType", type_.get("qualType", ""))
    text = QUALIFIERS.sub("", text)
    text = re.sub(r"<[^<>]*(?:<[^<>]*>[^<>]*)*>", "", text)
    return re.sub(r"\s+", " ", text).strip().replace(" *", "*").replace("*", " *").strip()


# The call that shows a value of this type, and the arguments after its value, or None if it can't be shown.
def setter(type_):
    qual = QUALIFIERS.sub("", type_.get("qualType", "")).strip()
    plain = plain_type(type_)
    if "(" in plain or "^" in plain:
        return None
    if qual == "BOOL":
        return "__worlds_objc_bool", ""
    if plain in ("_Bool", "bool"):
        return "__worlds_bool", ""
    if plain == "char":
        return "__worlds_char", ""
    if plain in SIGNED or plain.startswith("enum "):
        return "__worlds_signed", ""
    if plain in UNSIGNED:
        return "__worlds_unsigned", ""
    if plain == "float":
        return "__worlds_float", ""
    if plain in FLOATING:
        return "__worlds_double", ""
    if plain == "char *":
        return "__worlds_string", ", 0"
    array = re.fullmatch(r"(.+?) ?\[(\d+)\]", plain)
    if array:
        element, count = array.group(1), array.group(2)
        if element == "char":
            return "__worlds_string", ", " + count
        if element in ARRAY_SETTERS:
            return ARRAY_SETTERS[element], ", " + count
        return None
    if plain in ("id", "instancetype"):
        return "__worlds_object", ""
    pointer = re.fullmatch(r"([A-Za-z_]\w*) \*", plain)
    if pointer and pointer.group(1) not in NOT_OBJECTS and not pointer.group(1).startswith("__"):
        return "__worlds_object", ""
    return None


class Rewriter:
    def __init__(self, source, ast, file, skipped_lines):
        self.source = source
        self.file = file
        self.skipped_lines = skipped_lines
        self.inserts = []
        self.line_starts = [0] + [i + 1 for i, c in enumerate(source) if c == 10]
        self.annotate(ast)
        self.ast = ast

    # clang writes a location's file only when it differs from the location written before it,
    # so each location is given its file in the order clang wrote them.
    def annotate(self, root):
        current = None
        stack = [root]
        while stack:
            node = stack.pop()
            if isinstance(node, dict):
                if "offset" in node:
                    current = node.get("file", current)
                    node["_file"] = current
                children = [value for key, value in node.items() if key != "includedFrom"]
            elif isinstance(node, list):
                children = node
            else:
                continue
            stack.extend(reversed(children))

    def insert(self, offset, code):
        # Insertions at the same place keep the order they were made in.
        self.inserts.append((offset, len(self.inserts), code))

    def output(self):
        out = bytearray()
        last = 0
        for offset, _, code in sorted(self.inserts):
            out += self.source[last:offset]
            out += code.encode()
            last = offset
        out += self.source[last:]
        return out.decode()

    def line(self, offset):
        low, high = 0, len(self.line_starts) - 1
        while low < high:
            middle = (low + high + 1) // 2
            if self.line_starts[middle] <= offset:
                low = middle
            else:
                high = middle - 1
        return low + 1

    def in_file(self, loc):
        return loc is not None and loc.get("_file") == self.file

    # Where a location is in main.m. A token from a macro's own text has the place where the macro was used.
    # A macro argument has its own place, because the student wrote it there.
    def resolve(self, loc):
        if not loc:
            return None
        if "spellingLoc" in loc:
            spelling, expansion = loc["spellingLoc"], loc["expansionLoc"]
            if expansion.get("isMacroArgExpansion") and self.in_file(spelling):
                return spelling, False
            return (expansion, True) if self.in_file(expansion) else None
        return (loc, False) if self.in_file(loc) else None

    def begin(self, node):
        resolved = self.resolve(node.get("range", {}).get("begin"))
        return resolved[0]["offset"] if resolved else None

    def end(self, node):
        resolved = self.resolve(node.get("range", {}).get("end"))
        if not resolved:
            return None
        loc, in_macro = resolved
        if in_macro:
            return self.macro_end(loc["offset"])
        return loc["offset"] + loc.get("tokLen", 0)

    # The end of a macro's use, such as `move()` or `STEPS`.
    def macro_end(self, offset):
        source = self.source
        position = offset
        while position < len(source) and (chr(source[position]).isalnum() or source[position] == ord("_")):
            position += 1
        after_name = position
        while position < len(source) and source[position] in b" \t\r\n":
            position += 1
        if position >= len(source) or source[position] != ord("("):
            return after_name
        depth = 0
        quote = None
        while position < len(source):
            c = chr(source[position])
            if quote:
                if c == "\\":
                    position += 1
                elif c == quote:
                    quote = None
            elif c in "\"'":
                quote = c
            elif c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
                if depth == 0:
                    return position + 1
            position += 1
        return after_name

    # Whether a node comes from inside a macro's own text, where nothing can be inserted.
    def from_macro(self, node):
        begin = node.get("range", {}).get("begin", {})
        return "spellingLoc" in begin and not begin["expansionLoc"].get("isMacroArgExpansion")

    # The place just after a statement's semicolon.
    def statement_end(self, node):
        end = self.end(node)
        if end is None:
            return None
        position = end
        while position < len(self.source) and self.source[position] in b" \t\r\n":
            position += 1
        if position < len(self.source) and self.source[position] == ord(";"):
            return position + 1
        return end

    def text(self, node):
        begin, end = self.begin(node), self.end(node)
        if begin is None or end is None or self.from_macro(node):
            return None
        return self.source[begin:end].decode()

    def rewrite(self):
        for node in self.ast.get("inner", []):
            if self.in_file((self.resolve(node.get("loc")) or [None])[0]):
                self.declaration(node)
        return self.output()

    def declaration(self, node):
        kind = node.get("kind")
        if kind in ("FunctionDecl", "ObjCMethodDecl"):
            body = next((c for c in node.get("inner", []) if c.get("kind") == "CompoundStmt"), None)
            if body is not None and not node.get("isImplicit"):
                self.function(node, body)
        elif kind in ("ObjCImplementationDecl", "ObjCCategoryImplDecl", "LinkageSpecDecl"):
            for child in node.get("inner", []):
                self.declaration(child)
        else:
            self.expression(node)

    # Each call of a function, method or block has its own frame.
    # The parameters are reported on the line where the function starts.
    def function(self, node, body):
        start = self.begin(node)
        open_brace = self.begin(body)
        if start is None or open_brace is None or self.from_macro(body):
            return
        n = self.line(start)
        parameters = [c for c in node.get("inner", []) if c.get("kind") == "ParmVarDecl" and c.get("name")]
        sets = "".join(" %s;" % call for call in self.set_calls(n, [(p["name"], p["name"], p["type"]) for p in parameters]))
        self.insert(open_brace + 1, " const int __worlds_frame = __worlds_enter();" + sets)
        self.block(body)

    def block(self, node):
        for child in node.get("inner", []):
            self.statement(child, True)

    # Finds the blocks written inside an expression, and traces their bodies.
    def expression(self, node):
        if not isinstance(node, dict):
            return
        kind = node.get("kind")
        if kind == "BlockDecl":
            body = next((c for c in node.get("inner", []) if c.get("kind") == "CompoundStmt"), None)
            if body is not None:
                self.function(node, body)
            return
        if kind == "PseudoObjectExpr":
            self.expression((node.get("inner") or [None])[0])
            return
        for child in node.get("inner", []):
            self.expression(child)

    def statement(self, node, braced):
        if not isinstance(node, dict) or not node:
            return
        kind = node.get("kind")
        inner = node.get("inner", [])
        if kind == "CompoundStmt":
            self.block(node)
            return
        if kind in ("ObjCAutoreleasePoolStmt", "ObjCAtSynchronizedStmt", "ObjCAtFinallyStmt"):
            for child in inner:
                if child.get("kind") == "CompoundStmt":
                    self.block(child)
                else:
                    self.expression(child)
            return
        if kind == "ObjCAtTryStmt":
            for child in inner:
                self.statement(child, True)
            return
        if kind == "ObjCAtCatchStmt":
            self.catch(node)
            return
        if kind in ("LabelStmt", "CaseStmt", "DefaultStmt"):
            # The call goes after the label, so a jump to the label announces the line.
            if inner:
                self.statement(inner[-1], braced)
            return
        if kind == "NullStmt":
            return
        begin = self.begin(node)
        if begin is None:
            return
        if kind == "DeclStmt" and not any(c.get("kind") == "VarDecl" for c in inner):
            return

        n = self.line(begin)
        before = "__worlds_line(__worlds_frame, %d); " % n
        after = ""
        opaque = self.from_macro(node)

        if kind == "DeclStmt":
            after = self.set_statements(n, self.declaration_targets(node))
            for child in inner:
                self.expression(child)
        elif kind in ("IfStmt", "WhileStmt", "DoStmt", "ForStmt", "SwitchStmt", "ObjCForCollectionStmt") and not opaque:
            before = self.compound(node, kind, n, before)
        elif kind in ("ReturnStmt", "BreakStmt", "ContinueStmt", "GotoStmt", "ObjCAtThrowStmt"):
            for child in inner:
                self.expression(child)
        else:
            if not opaque:
                after = self.set_statements(n, self.targets(node))
                self.expression(node)

        end = self.statement_end(node)
        if end is None:
            return
        if not braced:
            before, after = "{ " + before, after + " }"
        if before:
            self.insert(begin, before)
        if kind in ("IfStmt", "WhileStmt", "DoStmt", "ForStmt", "SwitchStmt", "ObjCForCollectionStmt") and not opaque:
            self.compound_bodies(node, kind, n)
        if after:
            self.insert(end, after)

    def catch(self, node):
        inner = node.get("inner", [])
        body = next((c for c in inner if c.get("kind") == "CompoundStmt"), None)
        begin = self.begin(node)
        if body is None or begin is None:
            return
        n = self.line(begin)
        parameter = next((c for c in inner if c.get("kind") == "VarDecl" and c.get("name")), None)
        code = " __worlds_line(__worlds_frame, %d);" % n
        if parameter is not None:
            code += self.set_statements(n, [(parameter["name"], parameter["name"], parameter["type"])])
        self.insert(self.begin(body) + 1, code)
        self.block(body)

    # Sets up the conditions of an if or a loop, and returns the call that goes before the statement.
    def compound(self, node, kind, n, before):
        inner = node.get("inner", [])
        if kind == "IfStmt":
            condition = self.if_condition(node)
            self.wrap_condition(condition, n, False)
        elif kind == "WhileStmt":
            # The condition announces the line each time it is checked.
            self.wrap_condition(inner[-2] if len(inner) >= 2 else None, n, True)
            return ""
        elif kind == "DoStmt":
            condition = inner[-1] if inner else None
            if condition:
                start = self.begin(condition)
                self.wrap_condition(condition, self.line(start) if start is not None else n, True)
        elif kind == "SwitchStmt":
            self.wrap_condition(inner[-2] if len(inner) >= 2 else None, n, False)
        elif kind == "ForStmt":
            self.for_parts(node, n)
        elif kind == "ObjCForCollectionStmt":
            self.expression(inner[1] if len(inner) > 1 else None)
        return before

    def if_condition(self, node):
        inner = node.get("inner", [])
        # An if with a declared variable in its condition has the declaration first.
        if node.get("hasVar") or node.get("hasInit"):
            return None
        return inner[0] if inner else None

    def compound_bodies(self, node, kind, n):
        inner = node.get("inner", [])
        if kind == "IfStmt":
            if node.get("hasVar") or node.get("hasInit"):
                return
            if len(inner) > 1:
                self.statement(inner[1], False)
            if node.get("hasElse") and len(inner) > 2:
                self.statement(inner[2], False)
        elif kind in ("WhileStmt", "ForStmt", "SwitchStmt"):
            body = inner[-1] if inner else None
            if kind == "SwitchStmt" and body and body.get("kind") == "CompoundStmt":
                self.block(body)
            else:
                self.statement(body, False)
        elif kind == "DoStmt":
            self.statement(inner[0] if inner else None, False)
        elif kind == "ObjCForCollectionStmt":
            self.collection_body(node, n)

    # Each time round, the loop announces its line and the value it took from the collection.
    def collection_body(self, node, n):
        inner = node.get("inner", [])
        if len(inner) < 3:
            return
        element, body = inner[0], inner[-1]
        if element.get("kind") == "DeclStmt":
            names = [(c["name"], c["name"], c["type"]) for c in element.get("inner", []) if c.get("kind") == "VarDecl"]
        else:
            names = self.targets_of_assigned(element)
        code = "__worlds_line(__worlds_frame, %d);%s " % (n, self.set_statements(n, names))
        if body.get("kind") == "CompoundStmt":
            start = self.begin(body)
            if start is not None:
                self.insert(start + 1, " " + code)
            self.block(body)
        else:
            start, end = self.begin(body), self.statement_end(body)
            if start is None or end is None:
                return
            self.insert(start, "{ " + code)
            self.statement(body, True)
            self.insert(end, " }")

    # Puts calls inside a condition, which runs each time an if, while or do checks it.
    def wrap_condition(self, condition, n, announce, extra=()):
        if not condition:
            return
        self.expression(condition)
        names = list(extra) + self.targets(condition)
        if not announce and not names:
            return
        start, end = self.begin(condition), self.end(condition)
        if start is None or end is None:
            return
        self.insert(start, "__extension__ ({ %sint __worlds_condition = !!(" % (
            "__worlds_line(__worlds_frame, %d); " % n if announce else ""))
        self.insert(end, ");%s __worlds_condition; })" % self.set_statements(n, names))

    def for_parts(self, node, n):
        init, _, condition, update, body = (node.get("inner", []) + [{}] * 5)[:5]
        init_names = []
        if init and init.get("kind") == "DeclStmt":
            init_names = self.declaration_targets(init)
            self.expression(init)
        elif init:
            init_names = self.targets(init)
            self.expression(init)
        if condition:
            # The variables the loop starts with are reported the first time it checks its condition.
            self.wrap_condition(condition, n, False, init_names)
        # The for's line is announced again each time the loop goes round, before its last part runs.
        if update:
            start, end = self.begin(update), self.end(update)
            if start is not None and end is not None:
                self.expression(update)
                self.insert(start, "__worlds_line(__worlds_frame, %d), (" % n)
                self.insert(end, ")" + "".join(", " + call for call in self.set_calls(n, self.targets(update))))
        elif body:
            start = self.begin(body)
            if start is not None:
                position = start - 1
                while position > 0 and self.source[position] in b" \t\r\n":
                    position -= 1
                if self.source[position] == ord(")"):
                    self.insert(position, "__worlds_line(__worlds_frame, %d)" % n)

    def declaration_targets(self, declaration):
        names = []
        for child in declaration.get("inner", []):
            if child.get("kind") != "VarDecl" or child.get("storageClass") in ("static", "extern"):
                continue
            initialiser = [c for c in child.get("inner", []) if isinstance(c, dict) and c.get("kind")]
            if not child.get("init") and not initialiser:
                continue
            for c in initialiser:
                names += self.targets(c)
            names.append((child["name"], child["name"], child["type"]))
        return self.unique(names)

    def targets_of_assigned(self, node):
        node = self.strip(node)
        kind = node.get("kind")
        if kind == "DeclRefExpr":
            decl = node.get("referencedDecl", {})
            if decl.get("kind") in ("VarDecl", "ParmVarDecl") and decl.get("name"):
                return [(decl["name"], decl["name"], decl.get("type") or node["type"])]
        if kind == "ObjCIvarRefExpr":
            decl = node.get("decl", {})
            name = decl.get("name")
            text = self.text(node)
            if name and text and re.fullmatch(r"[A-Za-z_]\w*", text):
                return [(name, name, node["type"])]
            return []
        if kind == "ObjCPropertyRefExpr":
            return []
        if kind in ("ArraySubscriptExpr", "MemberExpr", "ObjCSubscriptRefExpr"):
            base = node.get("inner", [{}])[0]
            if kind == "MemberExpr" and node.get("isArrow"):
                return []
            return self.targets_of_assigned(base)
        return []

    # The property a statement assigns, such as `self.moves`, named as the student wrote it.
    def property_target(self, node, type_):
        text = self.text(node)
        if text and re.fullmatch(r"[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)+", text):
            return [(text, text, type_)]
        return []

    def strip(self, node):
        while isinstance(node, dict) and node.get("kind") in WRAPPERS and node.get("inner"):
            node = node["inner"][0]
        return node if isinstance(node, dict) else {}

    # The variables an expression may set: those it assigns or increments, those it passes by address,
    # and the objects it sends messages to or passes on, whose contents a call may change.
    def targets(self, node):
        names = []

        def assigned(target, type_=None):
            target = self.strip(target)
            if target.get("kind") == "ObjCPropertyRefExpr":
                names.extend(self.property_target(target, type_ or {}))
            else:
                names.extend(self.targets_of_assigned(target))

        def walk(e):
            if not isinstance(e, dict):
                return
            kind = e.get("kind")
            if kind in ("BlockExpr", "StmtExpr", "BlockDecl"):
                return
            inner = e.get("inner", [])
            if kind == "PseudoObjectExpr":
                walk(inner[0] if inner else None)
                return
            if kind in ("BinaryOperator", "CompoundAssignOperator") and e.get("opcode", "").endswith("=") \
                    and e.get("opcode") not in ("==", "!=", "<=", ">="):
                assigned(inner[0], e.get("type"))
            elif kind == "UnaryOperator" and e.get("opcode") in ("++", "--"):
                assigned(inner[0], e.get("type"))
            elif kind == "UnaryOperator" and e.get("opcode") == "&":
                names.extend(self.targets_of_assigned(inner[0]))
            elif kind in ("CallExpr", "ObjCMessageExpr"):
                # A call's first child is the function. A message's children are its receiver, if it has one, and its arguments.
                for argument in inner[1:] if kind == "CallExpr" else inner:
                    argument = self.strip(argument)
                    if argument.get("kind") == "DeclRefExpr":
                        for name in self.targets_of_assigned(argument):
                            if setter(name[2]) and setter(name[2])[0] == "__worlds_object":
                                names.append(name)
            for child in inner:
                walk(child)

        walk(node)
        return self.unique(names)

    def unique(self, names):
        result = []
        seen = set()
        for name, value, type_ in names:
            if name in ("self", "_cmd") or name in seen:
                continue
            seen.add(name)
            result.append((name, value, type_))
        return result

    def set_calls(self, n, names):
        if n in self.skipped_lines:
            return []
        calls = []
        for name, value, type_ in names:
            found = setter(type_)
            if found:
                function, extra = found
                calls.append('%s(__worlds_frame, %d, "%s", %s%s)' % (function, n, name, value, extra))
        return calls

    def set_statements(self, n, names):
        return "".join(" %s;" % call for call in self.set_calls(n, names))


def main():
    with open(sys.argv[1], "rb") as file:
        source = file.read()
    with open(sys.argv[2]) as file:
        ast = json.load(file)
    skipped = {int(n) for n in sys.argv[3].split(",") if n} if len(sys.argv) > 3 else set()
    sys.stdout.write(Rewriter(source, ast, sys.argv[1], skipped).rewrite())


if __name__ == "__main__":
    main()
