import os
import uuid

import boto3
from botocore.exceptions import BotoCoreError, ClientError
from flask import Flask, request, send_from_directory

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 4096
catalog = {
    sku: dict(name=name, category=category, seller=seller, cents=cents, icon=icon)
    for sku, name, category, seller, cents, icon in [
        ("mug", "Stoneware mug", "Home", "Clay House", 1500, "☕"),
        ("audio", "Studio headphones", "Electronics", "Wave Works", 7900, "🎧"),
        ("tote", "Canvas tote", "Accessories", "Thread Lane", 2200, "👜"),
        ("notebook", "Dotted notebook", "Stationery", "Paper Mill", 900, "📓"),
        ("watch", "Everyday watch", "Accessories", "Thread Lane", 4500, "⌚"),
        ("keyboard", "Compact keyboard", "Electronics", "Wave Works", 4900, "⌨️"),
    ]
}


@app.get("/")
def storefront():
    return send_from_directory(app.root_path, "index.html")


@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/products")
def products():
    return {"currency": "USD", "products": catalog,
            "pricesInCents": {key: item["cents"] for key, item in catalog.items()}}


@app.post("/orders")
def create_order():
    body = request.get_json()
    if not isinstance(body, dict):
        return {"error": "Expected an object"}, 400
    items = body.get("items", [body])
    if not isinstance(items, list) or not 1 <= len(items) <= len(catalog):
        return {"error": "Invalid cart"}, 400
    lines = {}
    for item in items:
        if not isinstance(item, dict):
            return {"error": "Invalid cart item"}, 400
        sku, qty = item.get("sku"), item.get("quantity")
        if (not isinstance(sku, str) or sku not in catalog or sku in lines
                or type(qty) is not int or not 1 <= qty <= 20):
            return {"error": "Invalid product or quantity"}, 400
        lines[sku] = {"sku": sku, "quantity": qty, "seller": catalog[sku]["seller"],
                      "subtotalCents": qty * catalog[sku]["cents"]}
    order = {"orderId": str(uuid.uuid4()), "items": list(lines.values()),
             "totalCents": sum(line["subtotalCents"] for line in lines.values()),
             "currency": "USD"}
    try:
        table = boto3.resource("dynamodb").Table(os.environ["ORDERS_TABLE"])
        table.put_item(Item=order, ConditionExpression="attribute_not_exists(orderId)")
    except (BotoCoreError, ClientError):
        app.logger.exception("Order write failed")
        return {"error": "Order storage unavailable"}, 503
    return order, 201
