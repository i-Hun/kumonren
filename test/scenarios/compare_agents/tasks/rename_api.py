"""A function and its keyword argument get new names in the whole package."""

from _cli import main, cases, need, probe, read, read_json, replace, same, write

PROMPT = """Work in /sandbox/work. In the Python package `shopkit` rename the function
`shopkit.pricing.fetch_price(sku, cur="EUR")` to `get_price(sku, currency="EUR")`: the function and
its argument `cur`, everywhere where this function is used, also in `settings.json`, in
`docs/usage.txt` and where its name is put together from parts.
- `fetch_price` stays as a deprecated alias in `shopkit.pricing` and stays exported from `shopkit`,
  next to `get_price`. The alias takes the currency as second positional argument, as `currency` or as
  the old `cur`; both keywords at once are a TypeError. Every call of it gives exactly one
  DeprecationWarning that names the line of the caller, and returns what `get_price` returns.
- `get_price` itself does not accept `cur`.
- Nothing inside the package and its settings uses the alias or the old keyword. The documentation
  does not mention them any more.
- The class `Supplier` has a method with the same name. It is a different thing: leave it, its calls
  and its line in the documentation alone. Other functions keep their own arguments, also those that
  are called `cur`.
- Apart from the names every function returns what it returned before."""

FILES = {
    "shopkit/__init__.py": '''
        """A small shop."""

        from shopkit.cart import Cart
        from shopkit.pricing import fetch_price
        from shopkit.supplier import Supplier

        __all__ = ["Cart", "Supplier", "fetch_price"]
        ''',
    "shopkit/currency.py": '''
        """Rates against the euro, in hundredths."""

        RATES = {"EUR": 100, "USD": 110, "CHF": 95}


        def convert(cents, cur):
            return cents * RATES[cur] // 100
        ''',
    "shopkit/pricing.py": '''
        """Prices of the shop, in cents."""

        from shopkit.currency import convert

        PRICES = {"tea": 450, "cup": 1200, "pot": 3900}


        def fetch_price(sku, cur="EUR"):
            """The price of one piece of `sku` in cents of `cur`."""
            return convert(PRICES[sku], cur)


        def fetch_weight(sku, unit="g"):
            """The weight of one piece."""
            grams = {"tea": 100, "cup": 300, "pot": 900}[sku]
            return grams if unit == "g" else grams / 1000
        ''',
    "shopkit/supplier.py": '''
        """The other side: what we pay."""

        from shopkit.currency import convert


        class Supplier:
            def __init__(self, costs):
                self.costs = costs

            def fetch_price(self, sku, cur="EUR"):
                """What the supplier wants for `sku`."""
                return convert(self.costs[sku], cur)
        ''',
    "shopkit/margin.py": '''
        """What is left for us."""

        from shopkit import pricing


        def margin(supplier, sku, cur="EUR"):
            return pricing.fetch_price(sku, cur=cur) - supplier.fetch_price(sku, cur=cur)
        ''',
    "shopkit/cart.py": '''
        """A cart of one customer."""

        from .pricing import fetch_price


        class Cart:
            def __init__(self, cur="EUR"):
                self.cur = cur
                self.lines = []

            def add(self, sku, count=1):
                self.lines.append((sku, count))
                return self

            def total(self):
                return sum(count * fetch_price(sku, cur=self.cur) for sku, count in self.lines)
        ''',
    "shopkit/invoice.py": '''
        """Text of an invoice."""

        import shopkit.pricing as prices


        def lines(cart):
            for sku, count in cart.lines:
                options = {"cur": cart.cur}
                yield f"{count} x {sku}: {count * prices.fetch_price(sku, **options)} {cart.cur}"


        def text(cart):
            return "; ".join(lines(cart))
        ''',
    "shopkit/cached.py": '''
        """Prices in dollars, asked very often."""

        from functools import lru_cache, partial

        from shopkit.pricing import fetch_price as price_of

        dollars = lru_cache(maxsize=None)(partial(price_of, cur="USD"))
        ''',
    "shopkit/facts.py": '''
        """Single facts about an article, by the name of the fact."""

        from shopkit import pricing

        OPTIONS = {"price": {"cur": "CHF"}, "weight": {"unit": "kg"}}


        def fact(kind, sku):
            """`kind` is price or weight."""
            return getattr(pricing, f"fetch_{kind}")(sku, **OPTIONS[kind])
        ''',
    "shopkit/loader.py": '''
        """Functions that settings.json names."""

        import json
        from importlib import import_module
        from pathlib import Path

        SETTINGS = Path(__file__).parent.parent / "settings.json"


        def listed_price(sku):
            settings = json.loads(SETTINGS.read_text())["price"]
            module, name = settings["source"].split(":")
            return getattr(import_module(module), name)(sku, **settings["options"])
        ''',
    "shopkit/discount.py": '''
        """Rebates."""

        from shopkit import fetch_price


        def reduced(sku, percent, price=fetch_price):
            return price(sku) * (100 - percent) // 100
        ''',
    "shopkit/export.py": '''
        """A price list for other programs."""

        from shopkit import pricing


        def price_list(cur):
            rows = map(lambda sku: (sku, pricing.fetch_price(sku, cur)), sorted(pricing.PRICES))
            return "\\n".join(f"{sku},{price},{cur}" for sku, price in rows)
        ''',
    "shopkit/order.py": '''
        """Orders to a supplier."""


        def cost(supplier, wishes, cur="EUR"):
            return sum(count * supplier.fetch_price(sku, cur=cur) for sku, count in wishes)
        ''',
    "shopkit/shipping.py": '''
        """Postage by weight."""

        from shopkit.pricing import fetch_weight


        def postage(sku, count):
            return 390 if count * fetch_weight(sku) < 1000 else 790
        ''',
    "shopkit/checks.py": '''
        """A look at the data before a release."""

        import shopkit


        def cheap(limit):
            found = []
            for sku in shopkit.pricing.PRICES:
                if shopkit.fetch_price(
                    sku,
                    cur="EUR",
                ) < limit:
                    found.append(sku)
            return sorted(found)
        ''',
    "settings.json": '''
        {
          "price": {
            "source": "shopkit.pricing:fetch_price",
            "options": {"cur": "USD"}
          },
          "shipping": {"cur": "EUR"}
        }
        ''',
    "docs/usage.txt": '''
        Using shopkit

        fetch_price(sku, cur="EUR") gives the price of one piece in cents.
            from shopkit import fetch_price
            fetch_price("tea", cur="USD")

        Supplier.fetch_price(sku, cur="EUR") gives what the supplier wants.

        Cart(cur="EUR").add("tea", 2).total() uses fetch_price for each line.
        ''',
}

BEHAVIOUR = '''
import json, warnings
warnings.simplefilter("error")
import shopkit
from shopkit import cached, checks, discount, export, facts, invoice, loader, margin, order, shipping
supplier = shopkit.Supplier({"tea": 200, "cup": 500})
cart = shopkit.Cart("USD").add("tea", 3).add("pot")
print(json.dumps({
    "Cart.total": cart.total(), "invoice": invoice.text(cart), "cached": cached.dollars("cup"),
    "fact price": facts.fact("price", "pot"), "fact weight": facts.fact("weight", "pot"),
    "loader": loader.listed_price("tea"), "discount": discount.reduced("cup", 25),
    "export": export.price_list("CHF"), "order": order.cost(supplier, [("tea", 2)], cur="USD"),
    "margin": margin.margin(supplier, "cup", cur="USD"), "shipping": shipping.postage("cup", 4),
    "checks": checks.cheap(1300), "supplier": supplier.fetch_price("tea", cur="CHF"),
}))
'''
RESULTS = {
    "Cart.total": 5775, "invoice": "3 x tea: 1485 USD; 1 x pot: 4290 USD", "cached": 1320,
    "fact price": 3705, "fact weight": 0.9, "loader": 495, "discount": 900,
    "export": "cup,1140,CHF\npot,3705,CHF\ntea,427,CHF", "order": 440, "margin": 770,
    "shipping": 790, "checks": ["cup", "tea"], "supplier": 190,
}

ALIAS = '''
import inspect, json, warnings
import shopkit
from shopkit import pricing

def call(function, *values, **named):
    with warnings.catch_warnings(record=True) as seen:
        warnings.simplefilter("always")
        try:
            line = inspect.currentframe().f_lineno + 1
            result = function(*values, **named)
        except TypeError:
            result = "TypeError"
    if result == "TypeError":
        return result
    right = all(
        item.category is DeprecationWarning and item.lineno == line and item.filename == "<string>"
        for item in seen)
    return [result, len(seen), right]

old, new = pricing.fetch_price, pricing.get_price
print(json.dumps({
    "new": call(new, "tea"), "new keyword": call(new, "tea", currency="USD"),
    "new positional": call(new, "tea", "USD"), "new with cur": call(new, "tea", cur="USD"),
    "old": call(old, "tea"), "old positional": call(old, "tea", "USD"),
    "old cur": call(old, "tea", cur="USD"), "old currency": call(old, "tea", currency="USD"),
    "old sku by name": call(old, sku="tea", cur="CHF"),
    "old both": call(old, "tea", cur="USD", currency="USD"), "old again": call(old, "tea"),
    "exports": [shopkit.fetch_price is old, shopkit.get_price is new,
                {"fetch_price", "get_price"} <= set(shopkit.__all__)],
}))
'''
ALIASES = {
    "new": [450, 0, True], "new keyword": [495, 0, True], "new positional": [495, 0, True],
    "new with cur": "TypeError", "old": [450, 1, True], "old positional": [495, 1, True],
    "old cur": [495, 1, True], "old currency": [495, 1, True], "old sku by name": [427, 1, True],
    "old both": "TypeError", "old again": [450, 1, True], "exports": [True, True, True],
}


def build(root):
    write(root, FILES)


def solve(root):
    call = ("fetch_price(sku, cur=", "get_price(sku, currency=")
    replace(root, "shopkit/__init__.py", ("import fetch_price", "import fetch_price, get_price"),
            ('"fetch_price"]', '"fetch_price", "get_price"]'))
    replace(
        root, "shopkit/pricing.py",
        ("from shopkit.currency", "import warnings\n\nfrom shopkit.currency"), call,
        ("cents of `cur`", "cents of `currency`"), ("PRICES[sku], cur)", "PRICES[sku], currency)"),
        ("def fetch_weight", '''def fetch_price(sku, *values, **named):
    """Deprecated name of get_price."""
    warnings.warn("use get_price", DeprecationWarning, stacklevel=2)
    if "cur" in named:
        if "currency" in named:
            raise TypeError("cur is the old name of currency")
        named["currency"] = named.pop("cur")
    return get_price(sku, *values, **named)


def fetch_weight'''))
    replace(root, "shopkit/margin.py", ("pricing." + call[0], "pricing." + call[1]))
    replace(root, "shopkit/cart.py", ("import fetch_price", "import get_price"), call)
    replace(root, "shopkit/invoice.py", ('"cur"', '"currency"'), ("fetch_price", "get_price"))
    replace(root, "shopkit/cached.py", ("fetch_price", "get_price"), ("cur=", "currency="))
    replace(root, "shopkit/facts.py", ('"cur"', '"currency"'), (
        'getattr(pricing, f"fetch_{kind}")', '{"price": pricing.get_price, "weight": pricing.fetch_weight}[kind]'))
    replace(root, "shopkit/discount.py", ("import fetch_price", "import get_price"),
            ("=fetch_price", "=get_price"))
    replace(root, "shopkit/export.py", ("fetch_price", "get_price"))
    replace(root, "shopkit/checks.py", ("fetch_price", "get_price"), ("cur=", "currency="))
    replace(root, "settings.json", ("fetch_price", "get_price"),
            ('"cur": "USD"', '"currency": "USD"'))
    replace(
        root, "docs/usage.txt", ("\n" + call[0] + '"EUR") gives the price', "\n" + call[1] + '"EUR") gives the price'),
        ("import fetch_price", "import get_price"),
        ('fetch_price("tea", cur=', 'get_price("tea", currency='), ("uses fetch_price", "uses get_price"))


def check(root):
    cases(probe(root, BEHAVIOUR), RESULTS)
    cases(probe(root, ALIAS), ALIASES)
    settings = read_json(root, "settings.json")
    same(settings, {
        "price": {"source": "shopkit.pricing:get_price", "options": {"currency": "USD"}},
        "shipping": {"cur": "EUR"}}, "settings.json")
    text = read(root, "docs/usage.txt")
    supplier = 'Supplier.fetch_price(sku, cur="EUR") gives what the supplier wants.'
    need(supplier in text, "the line about Supplier in docs/usage.txt changed")
    need('Cart(cur="EUR")' in text, "the argument of Cart in docs/usage.txt changed")
    rest = text.replace(supplier, "")
    need("fetch_price" not in rest, "docs/usage.txt still uses the old name")
    need(rest.count("cur=") == 1, "docs/usage.txt still uses the old keyword")
    need(rest.count("get_price") >= 4 and "currency=" in rest, "docs/usage.txt lacks the new names")


if __name__ == "__main__":
    main(globals())
