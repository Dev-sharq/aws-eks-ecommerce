import os
import uuid

import boto3
from botocore.exceptions import BotoCoreError, ClientError
from flask import Flask, request

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 4096
catalog = {"mug": 1500, "tote": 2200, "notebook": 900}


@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/products")
def products():
    return {"currency": "USD", "pricesInCents": catalog}


@app.post("/orders")
def create_order():
    body = request.get_json()
    if not isinstance(body, dict):
        return {"error": "Expected an object"}, 400
    sku, qty = body.get("sku"), body.get("quantity")
    if not isinstance(sku, str) or sku not in catalog or type(qty) is not int or not 1 <= qty <= 20:
        return {"error": "Invalid product or quantity"}, 400
    order = {"orderId": str(uuid.uuid4()), "sku": sku, "quantity": qty,
             "totalCents": qty * catalog[sku], "currency": "USD"}
    try:
        table = boto3.resource("dynamodb").Table(os.environ["ORDERS_TABLE"])
        table.put_item(Item=order, ConditionExpression="attribute_not_exists(orderId)")
    except (BotoCoreError, ClientError):
        app.logger.exception("Order write failed")
        return {"error": "Order storage unavailable"}, 503
    return order, 201
