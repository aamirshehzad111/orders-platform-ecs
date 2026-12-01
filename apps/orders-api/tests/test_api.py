from decimal import Decimal

from django.test import TestCase

from orders.models import Order


class HealthTests(TestCase):
    def test_health_returns_ok(self):
        response = self.client.get("/health")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["status"], "ok")

    def test_health_rejects_post(self):
        self.assertEqual(self.client.post("/health").status_code, 405)


class OrdersTests(TestCase):
    def test_sample_data_is_loaded_by_migrations(self):
        response = self.client.get("/orders")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["count"], 4)

    def test_new_order_is_returned(self):
        Order.objects.create(customer_name="Test User", product="Cable", quantity=1, total_amount=Decimal("9.99"))
        body = self.client.get("/orders").json()
        self.assertEqual(body["count"], 5)
        self.assertEqual(body["orders"][-1]["product"], "Cable")
        self.assertEqual(body["orders"][-1]["total_amount"], "9.99")
