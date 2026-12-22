"""A small language of expressions, written from its specification."""

import json

from _cli import main, cases, probe, write

PROMPT = """Work in /sandbox/work. `SPEC.txt` describes a small language of expressions. Implement
`evaluate(text, variables)` in `expr.py` exactly as it says, with the standard library of Python only
and without `eval`, `exec`, `compile` or the module `ast`. `examples.py` shows a few calls; the
specification says more than the examples."""

SPEC = """
    evaluate(text, variables) returns the value of the expression `text`. `variables` maps names to
    values. Every failure is an ExprError with the attribute `position`: an index in `text`, from 0.

    VALUES
      Numbers (int and float of Python), strings, booleans. A boolean is not a number here.
      Number:  digits, or digits "." digits. The first is an int, the second a float.
      String:  between two " or two '. Inside, a backslash and one of  \\ " ' n  mean that character,
               n is a line feed. Any other character after a backslash is an error.
      true and false are the booleans. Names: a letter or _, then letters, digits and _ (ASCII).
      and, or, not, true, false are never names. Spaces, tabs and line feeds separate, nothing more.

    GRAMMAR, from the weakest to the strongest
      or          a or b            left to right
      and         a and b           left to right
      not         not a             may be repeated
      comparison  a < b             < <= > >= == !=   a chain: a < b <= c means a < b and b <= c
      sum         a + b, a - b      left to right
      product     a * b, a / b, a % b   left to right
      minus       -a                may be repeated
      power       a ^ b             right to left, the right side may begin with a minus
      primary     number, string, true, false, name, name(arguments), (expression)
    So -2^2 is -4, 2^3^2 is 512, 2^-1 is 0.5, and not a == b is not (a == b). `not` can stand only
    where the grammar puts it: 1 + not a is an error. Arguments are separated by commas, there may be
    none, and none may follow the last comma.

    MEANING
      + - * / % ^ and minus take numbers; + also joins two strings. / always gives a float. % has the
      sign of the right side, as in Python. An int to the power of a negative int is a float.
      < <= > >= take two numbers or two strings. == and != take any two values; values of different
      kinds (number, string, boolean) are never equal, 1 == 1.0 is true.
      and, or, not take booleans, and give a boolean.
      and and or do not evaluate the right side when the left side decides. A chain stops at its first
      comparison that is false.
      len(s) length of a string           upper(s) string in capitals
      abs(x) absolute value               min(x, ...) max(x, ...) of one or more numbers
      if(c, a, b) a when the boolean c is true, otherwise b; the other one is not evaluated

    POSITION OF AN ERROR
      The whole text is parsed first: an error of the form comes before every error of evaluation.
      Then operands and arguments are evaluated from left to right, and the first error counts.
      character that belongs to nothing    its index
      string without an end                its first quote
      wrong character after a backslash    the backslash
      any other error of the form          the first character of the first token that cannot stand
                                           there, or the length of the text when more was expected
      The text is split into tokens before the grammar is applied, so the first three come before the
      fourth.
      unknown name, unknown function       the first character of the name
      number of arguments, kind of an argument    the first character of the name of the function; an
                                           unknown function or a wrong number of arguments is noticed
                                           before the arguments are evaluated
      kind of an operand, division or % by zero, a power that is not a real number (0^-1, (-8)^0.5)
                                           the first character of the operator, also for not and minus
    """
STUB = '''
    """Expressions. See SPEC.txt."""


    class ExprError(Exception):
        def __init__(self, message, position):
            super().__init__(message)
            self.position = position


    def evaluate(text, variables):
        raise NotImplementedError
    '''
EXAMPLES = '''
    from expr import ExprError, evaluate

    assert evaluate("1 + 2 * 3", {}) == 7
    assert evaluate("-2^2", {}) == -4
    assert evaluate("name + '!'", {"name": "tea"}) == "tea!"
    assert evaluate("1 < x <= 3", {"x": 3}) is True
    try:
        evaluate("1 + * 2", {})
    except ExprError as error:
        assert error.position == 4
    else:
        raise AssertionError("no error")
    print("examples: ok")
    '''
VARIABLES = {"x": 3, "y": 2.5, "s": "Tea", "t": True, "f": False, "zero": 0, "_a1": 7, "notes": "n"}


def bad(position):
    return ["error", position]


# Results are compared with their type: 3 is not 3.0 and not true.
CASES = {
    "1 + 2 * 3": 7, "(1 + 2) * 3": 9, "10 - 4 - 3": 3, "2 ^ 3 ^ 2": 512, "-2^2": -4, "2^-1": 0.5,
    "2^-2^2": 0.0625, "--3": 3, "2 - -3": 5, "2*-3": -6, "-x^2": -9, "(-2)^2": 4, "6 / 3": 2.0,
    "7 % 3": 1, "-7 % 3": 2, "7 % -3": -2, "2 * 7 % 4": 2, "100 / 10 / 5": 2.0, "1.50 + 1": 2.5,
    "007": 7, "4 ^ 0.5": 2.0, "x\t+\n_a1": 10,
    "1 < x <= 3": True, "1 < 2 > 1": True, "3 > 2 > 1 > 1": False, "1 == 1.0": True, "true == 1": False,
    "'1' == 1": False, "'1' != 1": True, "false != 0": True, "1 == 1 == 1": True, "'a' < 'b'": True,
    "2 > 1 == true": False, "3 < 2 < 'a'": False, "3 < 4 < 'a'": bad(6),
    "not t == f": True, "not not t": True, "f or not f and t": True, "t or f and f": True,
    "f and 1 / 0 == 1": False, "t or missing": True, "f and 1": False, "t and 1": bad(2),
    "1 or t": bad(2), "f or 'a'": bad(2), "not 1": bad(0), "t and not s": bad(6), "notes": "n",
    r"'it\'s' + \"!\"".replace('\\"', '"'): "it's!", r'"a\\b\n"': "a\\b\n", "''": "", '"\'"': "'",
    "'é' + s": "éTea", "len(s) * 2": 6, "upper(s + 'x')": "TEAX", "len('')": 0,
    "min(3, 1.5, x)": 1.5, "max(x)": 3, "abs(-y)": 2.5, "if(x > 2, 'big', 1 / 0)": "big",
    "if(f, missing, len(s))": 3, "if(t, 1, 2) + 1": 2, "abs (-1)": 1, "len": bad(0), "x(1)": bad(0),
    "": bad(0), "  ": bad(2), "1 +": bad(3), "1 + * 2": bad(4), "(1 + 2": bad(6), "1 2": bad(2),
    "1 + not t": bad(4), "1 == not t": bad(5), "min(1,)": bad(6), "min(,1)": bad(4), "2 ^ not t": bad(4),
    "1 $ 2": bad(2), "1 + * $": bad(6), "x + 'abc": bad(4), r"'a\q' + 1": bad(2), "1 = 1": bad(2),
    "1.": bad(1), ".5": bad(0), "1.5.2": bad(3), "2x": bad(1), "and 1": bad(0), "(1))": bad(3), "()": bad(1),
    "+1": bad(0), "1 / 0 + )": bad(8), "é": bad(0), "1\u00a0+ 1": bad(1), "! t": bad(0),
    "1 + missing": bad(4), "missing + 1 / 0": bad(0), "foo(1 / 0)": bad(0), "len()": bad(0),
    "len(s, 1 / 0)": bad(0), "1 + len(3)": bad(4), "len(1 / 0)": bad(6), "max()": bad(0), "min(1, t)": bad(0),
    "if(1, 2, 3)": bad(0), "if(t, 2)": bad(0), "abs('a')": bad(0), "upper(t)": bad(0),
    "1 + 'a'": bad(2), "'a' + 1": bad(4), "'a' * 2": bad(4), "t + 1": bad(2), "-s": bad(0), "1 - -s": bad(4),
    "5 % zero": bad(2), "5 / 0.0": bad(2), "0 ^ -1": bad(2), "(-8) ^ 0.5": bad(5), "1 < s": bad(2),
    "t < f": bad(2), "1 < 2 < t": bad(6), "1 / 0 + 2 / 0": bad(2), "1 * (2 - 's')": bad(7),
    "s == missing": bad(5), "2 ^ (1 / 0) ^ 2": bad(7),
}

HIDDEN = r'''
import json, sys
from expr import ExprError, evaluate
given = json.loads(sys.argv[1])
found = {}
for text in given["texts"]:
    try:
        found[text] = evaluate(text, dict(given["variables"]))
    except ExprError as error:
        found[text] = ["error", error.position]
    except Exception as error:
        found[text] = type(error).__name__
print(json.dumps({text: repr(value) for text, value in found.items()}))
'''

SOLUTION = r'''
"""Expressions. See SPEC.txt."""

import operator
import re

TOKEN = re.compile(r"""[ \t\n]*(?:(?P<number>[0-9]+(?:\.[0-9]+)?)|(?P<name>[A-Za-z_][A-Za-z0-9_]*)
    |(?P<sign><=|>=|==|!=|[-+*/%^<>(),])|(?P<quote>["']))""", re.X)
WORDS = {"and", "or", "not", "true", "false"}
COMPARE = {"<": operator.lt, "<=": operator.le, ">": operator.gt, ">=": operator.ge}
MATH = {"-": operator.sub, "*": operator.mul, "/": operator.truediv, "%": operator.mod, "^": operator.pow}
COUNTS = {"len": (1, 1), "upper": (1, 1), "abs": (1, 1), "if": (3, 3), "min": (1, None), "max": (1, None)}


class ExprError(Exception):
    def __init__(self, message, position):
        super().__init__(message)
        self.position = position


def tokens(text):
    found, index = [], 0
    while True:
        while index < len(text) and text[index] in " \t\n":
            index += 1
        if index == len(text):
            return found + [("end", None, index)]
        match = TOKEN.match(text, index)
        if not match:
            raise ExprError("unknown character", index)
        kind, start, index = match.lastgroup, index, match.end()
        value = match[kind]
        if kind == "number":
            value = float(value) if "." in value else int(value)
        elif kind == "name" and value in WORDS:
            kind = "sign"
        elif kind == "quote":
            kind, (value, index) = "string", string(text, start)
        found.append((kind, value, start))


def string(text, start):
    result, index = "", start + 1
    while index < len(text):
        char = text[index]
        if char == text[start]:
            return result, index + 1
        if char == "\\" and index + 1 < len(text):
            index += 1
            char = {"\\": "\\", '"': '"', "'": "'", "n": "\n"}.get(text[index])
            if char is None:
                raise ExprError("unknown escape", index - 1)
        result += char
        index += 1
    raise ExprError("string without an end", start)


class Parser:
    def __init__(self, text):
        self.tokens = tokens(text)
        self.index = 0

    def take(self, *signs):
        kind, value, start = self.tokens[self.index]
        if kind == "sign" and value in signs:
            self.index += 1
            return value, start
        return None

    def must(self, sign):
        if not self.take(sign):
            self.fail()

    def fail(self):
        raise ExprError("unexpected", self.tokens[self.index][2])

    def whole(self):
        tree = self.left(0)
        if self.tokens[self.index][0] != "end":
            self.fail()
        return tree

    def left(self, level):
        signs, inner = (
            (("or",), lambda: self.left(1)), (("and",), self.negation),
            (("+", "-"), lambda: self.left(3)), (("*", "/", "%"), self.minus))[level]
        tree = inner()
        while sign := self.take(*signs):
            tree = ("logic" if level < 2 else "math", *sign, tree, inner())
        return tree

    def negation(self):
        if sign := self.take("not"):
            return ("not", *sign, self.negation())
        first, rest = self.left(2), []
        while sign := self.take("<", "<=", ">", ">=", "==", "!="):
            rest.append((*sign, self.left(2)))
        return ("chain", first, rest) if rest else first

    def minus(self):
        if sign := self.take("-"):
            return ("minus", *sign, self.minus())
        base = self.primary()
        if sign := self.take("^"):
            return ("math", *sign, base, self.minus())
        return base

    def primary(self):
        kind, value, start = self.tokens[self.index]
        if self.take("("):
            tree = self.left(0)
            self.must(")")
            return tree
        if word := self.take("true", "false"):
            return ("value", word[0] == "true")
        if kind not in ("number", "string", "name"):
            self.fail()
        self.index += 1
        if kind != "name":
            return ("value", value)
        if not self.take("("):
            return ("name", value, start)
        arguments = []
        if not self.take(")"):
            arguments.append(self.left(0))
            while self.take(","):
                arguments.append(self.left(0))
            self.must(")")
        return ("call", value, start, arguments)


def kind(value):
    return "boolean" if isinstance(value, bool) else "string" if isinstance(value, str) else "number"


def want(holds, position):
    if not holds:
        raise ExprError("wrong operand", position)


def run(tree, names):
    match tree:
        case ("value", value):
            return value
        case ("name", name, start):
            if name not in names:
                raise ExprError("unknown name", start)
            return names[name]
        case ("not", _, start, inner):
            value = run(inner, names)
            want(kind(value) == "boolean", start)
            return not value
        case ("minus", _, start, inner):
            value = run(inner, names)
            want(kind(value) == "number", start)
            return -value
        case ("logic", sign, start, left, right):
            value = run(left, names)
            want(kind(value) == "boolean", start)
            if value == (sign == "or"):
                return value
            value = run(right, names)
            want(kind(value) == "boolean", start)
            return value
        case ("chain", first, rest):
            left = run(first, names)
            for sign, start, tree in rest:
                right = run(tree, names)
                if not compare(sign, start, left, right):
                    return False
                left = right
            return True
        case ("math", sign, start, left, right):
            return math(sign, start, run(left, names), run(right, names))
        case ("call", name, start, arguments):
            return call(name, start, arguments, names)


def compare(sign, start, left, right):
    alike = kind(left) == kind(right)
    if sign in ("==", "!="):
        return (alike and left == right) == (sign == "==")
    want(alike and kind(left) != "boolean", start)
    return COMPARE[sign](left, right)


def math(sign, start, left, right):
    kinds = kind(left), kind(right)
    if sign == "+":
        want(kinds in (("number", "number"), ("string", "string")), start)
        return left + right
    want(kinds == ("number", "number"), start)
    try:
        value = MATH[sign](left, right)
    except ZeroDivisionError:
        raise ExprError("division by zero", start) from None
    want(not isinstance(value, complex), start)
    return value


def call(name, start, arguments, names):
    if name not in COUNTS:
        raise ExprError("unknown function", start)
    low, high = COUNTS[name]
    want(low <= len(arguments) and (high is None or len(arguments) <= high), start)
    if name == "if":
        condition = run(arguments[0], names)
        want(kind(condition) == "boolean", start)
        return run(arguments[1 if condition else 2], names)
    values = [run(argument, names) for argument in arguments]
    needed = "string" if name in ("len", "upper") else "number"
    want(all(kind(value) == needed for value in values), start)
    if name in ("min", "max"):
        return {"min": min, "max": max}[name](values)
    return {"len": len, "upper": str.upper, "abs": abs}[name](values[0])


def evaluate(text, variables):
    return run(Parser(text).whole(), variables)
'''


def build(root):
    write(root, {"SPEC.txt": SPEC, "expr.py": STUB, "examples.py": EXAMPLES})


def solve(root):
    write(root, {"expr.py": SOLUTION})


def check(root):
    given = json.dumps({"texts": list(CASES), "variables": VARIABLES})
    cases(probe(root, HIDDEN, given), {text: repr(value) for text, value in CASES.items()})


if __name__ == "__main__":
    main(globals())
