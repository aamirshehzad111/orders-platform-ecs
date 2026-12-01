from django.urls import path

from orders import views

urlpatterns = [
    path("health", views.health),
    path("orders", views.list_orders),
    path("orders/health", views.health),
]
