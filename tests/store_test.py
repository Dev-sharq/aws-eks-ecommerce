import unittest
from unittest.mock import patch

import store


class Marketplace(unittest.TestCase):
    def setUp(self):
        self.client = store.app.test_client()

    def test_routes(self):
        for path in ("/health", "/", "/products"):
            with self.client.get(path) as response:
                self.assertEqual(response.status_code, 200)
        self.assertIn(b"S-Mart", self.client.get("/").data)

    @patch("store.boto3.resource")
    def test_invalid_carts_cannot_write(self, aws):
        item = {"sku": "mug", "quantity": 1}
        for items in ([], [item, item], [{"sku": "tote", "quantity": True}],
                      [{"sku": "bad", "quantity": 5}]):
            self.assertEqual(self.client.post("/orders", json={"items": items}).status_code, 400)
        aws.assert_not_called()

    @patch.dict("os.environ", ORDERS_TABLE="commerce-orders")
    @patch("store.boto3.resource")
    def test_server_prices_and_conditional_write(self, aws):
        items = [{"sku": sku, "quantity": 1} for sku in ("tote", "mug")]
        result = self.client.post("/orders", json={"items": items, "totalCents": 1})
        self.assertEqual(result.status_code, 201)
        self.assertEqual(result.json["totalCents"], 3700)
        aws.return_value.Table.return_value.put_item.assert_called_once_with(
            Item=result.json, ConditionExpression="attribute_not_exists(orderId)")


unittest.main()
