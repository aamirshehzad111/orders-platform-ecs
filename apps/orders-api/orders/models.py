from django.db import models


class Order(models.Model):
    customer_name = models.CharField(max_length=100)
    product = models.CharField(max_length=100)
    quantity = models.PositiveIntegerField(default=1)
    total_amount = models.DecimalField(max_digits=10, decimal_places=2)
    status = models.CharField(max_length=20, default="pending")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "orders"
        ordering = ["id"]

    def to_dict(self):
        return {
            "id": self.id,
            "customer_name": self.customer_name,
            "product": self.product,
            "quantity": self.quantity,
            "total_amount": str(self.total_amount),
            "status": self.status,
            "created_at": self.created_at.isoformat(),
        }
