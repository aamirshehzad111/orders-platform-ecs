import logging

from django.db import DatabaseError
from django.http import JsonResponse
from django.views.decorators.http import require_GET

from orders.models import Order

logger = logging.getLogger(__name__)


@require_GET
def health(request):
    # Liveness/readiness: the process is up and serving. Kept independent of the
    # database so a DB blip doesn't make ECS replace every task.
    return JsonResponse({"status": "ok", "service": "orders-api"})


@require_GET
def list_orders(request):
    try:
        orders = [order.to_dict() for order in Order.objects.all()[:100]]
    except DatabaseError:
        logger.exception("Failed to query orders")
        return JsonResponse({"error": "database unavailable"}, status=503)
    logger.info("Returned %d orders", len(orders))
    return JsonResponse({"count": len(orders), "orders": orders})
