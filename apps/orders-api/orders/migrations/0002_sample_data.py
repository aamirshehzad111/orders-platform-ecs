from decimal import Decimal

from django.db import migrations

SAMPLE_ORDERS = [
    ("Alice Johnson", "Mechanical Keyboard", 1, Decimal("89.99"), "shipped"),
    ("Bob Smith", "USB-C Hub", 2, Decimal("45.50"), "pending"),
    ("Carol White", "27-inch Monitor", 1, Decimal("229.00"), "delivered"),
    ("David Brown", "Wireless Mouse", 3, Decimal("59.97"), "pending"),
]


def load_sample_data(apps, schema_editor):
    Order = apps.get_model("orders", "Order")
    for customer, product, quantity, total, status in SAMPLE_ORDERS:
        Order.objects.create(
            customer_name=customer, product=product, quantity=quantity, total_amount=total, status=status
        )


def remove_sample_data(apps, schema_editor):
    Order = apps.get_model("orders", "Order")
    Order.objects.filter(customer_name__in=[o[0] for o in SAMPLE_ORDERS]).delete()


class Migration(migrations.Migration):
    dependencies = [("orders", "0001_initial")]
    operations = [migrations.RunPython(load_sample_data, remove_sample_data)]
