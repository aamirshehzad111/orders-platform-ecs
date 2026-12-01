-- Reference only: the schema and sample data are applied by Django migrations
-- (orders/migrations/0001_initial.py and 0002_sample_data.py) via
-- `python manage.py migrate`. This file documents the resulting table.
CREATE TABLE IF NOT EXISTS orders (
  id            BIGINT AUTO_INCREMENT PRIMARY KEY,
  customer_name VARCHAR(100)   NOT NULL,
  product       VARCHAR(100)   NOT NULL,
  quantity      INT UNSIGNED   NOT NULL DEFAULT 1,
  total_amount  DECIMAL(10,2)  NOT NULL,
  status        VARCHAR(20)    NOT NULL DEFAULT 'pending',
  created_at    DATETIME(6)    NOT NULL
);

INSERT INTO orders (customer_name, product, quantity, total_amount, status, created_at) VALUES
  ('Alice Johnson', 'Mechanical Keyboard', 1,  89.99, 'shipped',   NOW(6)),
  ('Bob Smith',     'USB-C Hub',           2,  45.50, 'pending',   NOW(6)),
  ('Carol White',   '27-inch Monitor',     1, 229.00, 'delivered', NOW(6)),
  ('David Brown',   'Wireless Mouse',      3,  59.97, 'pending',   NOW(6));
