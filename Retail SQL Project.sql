-- 1. Deduplicate and clean customers
CREATE OR REPLACE VIEW stg_customers AS
WITH ranked_customers AS (
   SELECT
      customer_id,
      TRIM(full_name) AS full_name,
      LOWER(TRIM(email)) AS email,
      TRIM(city) AS city,
      signup_date,
      ROW_NUMBER() OVER (
         PARTITION BY customer_id
         ORDER BY signup_date ASC
      ) AS row_num
   FROM raw_customers
   WHERE customer_id IS NOT NULL
)
SELECT
   customer_id,
   full_name,
   email,
   city,
   signup_date
FROM ranked_customers
WHERE row_num = 1;

-- 2. Standardize order statuses and replace NULL discounts with 0
CREATE OR REPLACE VIEW stg_orders AS
SELECT
   order_id,
   customer_id,
   order_date,
   LOWER(TRIM(status)) AS status,
   COALESCE(discount, 0.00) AS discount_pct
FROM raw_orders
WHERE order_id IS NOT NULL;

CREATE OR REPLACE VIEW fct_orders_items AS 
SELECT
   oi.order_item_id,
   o.order_id,
   o.customer_id,
   o.order_date,
   o.status,
   p.product_id,
   p.product_name,
   p.category,
   oi.quantity,
   p.price,
   p.cost,
   o.discount_pct,
   ROUND(oi.quantity * p.price * (1 - o.discount_pct), 2) AS net_revenue,
   ROUND(oi.quantity * (p.price * (1 - o.discount_pct) - p.cost), 2) AS gross_profit
FROM raw_order_items oi
JOIN stg_orders o ON oi.order_id = o.order_id
JOIN raw_products p ON oi.product_id = p.product_id;


WITH monthly_sales AS (
   SELECT
      DATE_FORMAT(order_date, '%Y-%m-01') AS sales_month,
      COUNT(DISTINCT order_id) AS total_orders,
      SUM(net_revenue) AS net_revenue,
      SUM(gross_profit) AS gross_profits
   FROM fct_orders_items
   WHERE status = 'completed'
   GROUP BY 1
)
SELECT 
   sales_month,
   total_orders,
   net_revenue,
   gross_profits,
   LAG(net_revenue) OVER (ORDER BY sales_month) AS prev_month_revenue,
   ROUND(
      100.0 * (net_revenue - LAG(net_revenue) OVER (ORDER BY sales_month)) 
      / NULLIF(LAG(net_revenue) OVER (ORDER BY sales_month), 0),
      1
   ) AS mom_growth_pct
FROM monthly_sales
ORDER BY sales_month;

SELECT
   category,
   SUM(quantity) AS units_sold,
   SUM(net_revenue) AS category_revenue,
   SUM(gross_profit) AS category_profit,
   ROUND(
      100.00 * SUM(gross_profit) / NULLIF(SUM(net_revenue), 0),
      1
   ) AS profit_margin_pct,
   ROUND(
      100.00 * SUM(net_revenue) / NULLIF(SUM(SUM(net_revenue)) OVER (), 0),
      1
   ) AS share_of_total_revenue_pct
FROM fct_orders_items
WHERE status = 'completed'
GROUP BY category
ORDER BY category_profit DESC;

WITH customer_summary AS (
   SELECT
      c.customer_id,
      c.full_name,
      c.city,
      COUNT(DISTINCT f.order_id) AS completed_orders,
      SUM(f.net_revenue) AS lifetime_revenue,
      MIN(f.order_date) AS first_order_date,
      MAX(f.order_date) AS latest_order_date
   FROM stg_customers c
   JOIN fct_orders_items f ON c.customer_id = f.customer_id
   WHERE f.status = 'completed'
   GROUP BY c.customer_id, c.full_name, c.city
)
SELECT
   customer_id,
   full_name,
   city,
   completed_orders,
   CASE
      WHEN completed_orders > 1 THEN 'Repeat Buyer'
      ELSE 'One-time Buyer'
   END AS buyer_segment,
   lifetime_revenue,
   ROUND(lifetime_revenue / NULLIF(completed_orders, 0), 2) AS avg_order_value,
   first_order_date,
   latest_order_date
FROM customer_summary
ORDER BY lifetime_revenue DESC;

WITH product_perf AS (
   SELECT 
      category,
      product_name,
      SUM(quantity) AS units_sold,
      SUM(net_revenue) AS product_revenue,
      RANK() OVER (
         PARTITION BY category
         ORDER BY SUM(net_revenue) DESC
      ) AS category_rank
   FROM fct_orders_items
   WHERE status = 'completed'
   GROUP BY category, product_name
)
SELECT 
   category,
   product_name,
   units_sold,
   product_revenue,
   category_rank
FROM product_perf
WHERE category_rank = 1
ORDER BY product_revenue DESC;

WITH order_totals AS (
   SELECT 
      order_id,
      CASE
         WHEN discount_pct > 0 THEN 'Discount'
         ELSE 'Full Price'
      END AS pricing_type,
      SUM(quantity) AS items_in_order,
      SUM(net_revenue) AS order_revenue,
      SUM(gross_profit) AS order_profit
   FROM fct_orders_items
   WHERE status = 'completed'
   GROUP BY 1, 2
)
SELECT 
   pricing_type,
   COUNT(order_id) AS total_orders,
   SUM(items_in_order) AS total_items_sold,
   ROUND(AVG(items_in_order), 1) AS avg_items_per_order,
   SUM(order_revenue) AS total_revenue,
   ROUND(AVG(order_revenue), 2) AS avg_order_value,
   SUM(order_profit) AS total_profit,
   ROUND(100.0 * SUM(order_profit) / NULLIF(SUM(order_revenue), 0), 1) AS profit_margin_pct
FROM order_totals
GROUP BY pricing_type
ORDER BY total_revenue DESC;





    

     





