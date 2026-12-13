## TOOL EXECUTION
# tags: is_tool, is_agentic
t1. Read the file at /data/config.json and extract the value of the 'timeout' field. Use the read_file tool.
t2. Write the string 'Hello, World!' to a file at /tmp/output.txt using the write_file tool.
t3. List all files in the /documents directory recursively using the list_directory tool.
t4. Make an HTTP GET request to https://api.example.com/users and return the response. Use the http_get tool.
t5. Send a POST request to https://api.example.com/data with the body {'name': 'test', 'value': 42} using the http_post tool.
# tags: is_tool, is_agentic, is_coding
t6. Execute the SQL query 'SELECT * FROM users WHERE active = 1' on the 'production' database using the execute_query tool.
t7. Transform the data [{'id': 1, 'name': 'a'}, {'id': 2, 'name': 'b'}] by extracting only the 'name' field using the transform_data tool.
t8. Read the configuration file at /etc/app/config.yaml, then write a modified version with 'debug: true' added using the read_file and write_file tools in sequence.
t9. Make an HTTP GET request to https://api.weather.gov/forecast with headers {'User-Agent': 'MyApp/1.0'} using the http_get tool.
t10. List the files in /projects/myapp/src, then read the main.py file using list_directory and read_file tools in sequence.
# tags: is_tool, is_agentic, is_coding
t11. Execute a query to count all records in the 'orders' table, then execute a query to get the total revenue using the execute_query tool twice.
# tags: is_tool, is_agentic, is_coding
t12. Transform the array of user data by filtering to only users with 'active: true' and mapping to their email addresses using the transform_data tool.
# tags: is_tool, is_agentic, is_coding
t13. Read the file /var/log/app.log, filter for lines containing 'ERROR', and write the filtered results to /tmp/errors.txt using read_file and write_file tools.
t14. Make an HTTP GET request to https://api.github.com/repos/user/repo/issues to fetch open issues, then use transform_data to extract issue titles.
# tags: is_tool, is_agentic, is_coding
t15. Execute a SQL query to find users who signed up in the last 30 days, then execute a second query to get their total order count using execute_query twice.
t16. Write JSON data {'status': 'completed', 'timestamp': '2024-01-15T10:30:00Z'} to a file at /tmp/status.json using the write_file tool.
# tags: is_tool, is_agentic, is_coding
t17. List files in /home/user/projects, then for each .py file found, read its first 10 lines using list_directory and read_file in a loop.
t18. Make an HTTP POST request to https://api.example.com/auth with body {'username': 'admin', 'password': 'secret'} to get an auth token.
# tags: is_tool, is_agentic, is_coding
t19. Transform the sales data [{'product': 'A', 'qty': 10}, {'product': 'B', 'qty': 5}] by calculating total quantity using transform_data.
t20. Read /etc/hosts file, extract all IP addresses, and write them to /tmp/ips.txt using read_file and write_file tools.
# tags: is_tool, is_agentic, is_coding
t21. Execute SQL query 'SELECT category, COUNT(*) FROM products GROUP BY category' on the 'inventory' database using execute_query.
t22. Make an HTTP GET request with query parameters to https://api.example.com/search?q=python&limit=10 using http_get.
t23. Read configuration from /app/settings.json, update the 'log_level' field to 'debug', and write back using read_file and write_file.
t24. List directory contents of /var/www/html, then read index.html if it exists using list_directory and read_file tools.
# tags: is_tool, is_agentic, is_coding
t25. Transform employee data [{'name': 'Alice', 'dept': 'Eng'}, {'name': 'Bob', 'dept': 'Sales'}] to group by department using transform_data.
t26. Make an HTTP POST request with custom headers {'Content-Type': 'application/json', 'Authorization': 'Bearer token'} to https://api.example.com/data.
# tags: is_tool, is_agentic, is_coding
t27. Execute SQL query to delete records older than 1 year from the 'logs' table using execute_query.
t28. Read /proc/meminfo file, extract the 'MemAvailable' value, and write it to /tmp/memory.txt using read_file and write_file.
# tags: is_tool, is_agentic, is_coding
t29. List all .csv files in /data/exports, then read each file and count rows using list_directory and read_file in sequence.
t30. Make an HTTP GET request to https://api.example.com/products, then transform the results to extract product names and prices.
# tags: is_tool, is_agentic, is_coding
t31. Execute SQL query to update user status to 'inactive' for users who haven't logged in 90 days using execute_query.
t32. Write a CSV file with headers 'id,name,email' and data rows to /tmp/users.csv using the write_file tool.
# tags: is_tool, is_agentic, is_coding
t33. Read /etc/passwd file, filter for users with UID >= 1000, and write the usernames to /tmp/regular_users.txt.
t34. Make an HTTP POST request to create a new resource with body {'title': 'New Task', 'priority': 'high'} using http_post.
# tags: is_tool, is_agentic, is_coding
t35. Transform timestamp data [{'ts': '2024-01-01'}, {'ts': '2024-01-02'}] to convert to Unix timestamps using transform_data.
# tags: is_tool, is_agentic, is_coding
t36. Execute SQL query to join users and orders tables, then calculate total spend per user using execute_query.
t37. Read /var/log/syslog, extract lines from the last hour, and write them to /tmp/recent_logs.txt using read_file and write_file.
t38. List files in /backup/daily, then delete files older than 7 days using list_directory and write_file to log deletions.
t39. Make an HTTP GET request to https://api.example.com/status, check if status is 'healthy', and write result to /tmp/health_check.txt.
# tags: is_tool, is_agentic, is_coding
t40. Transform nested data [{'user': {'name': 'Alice', 'age': 30}}, {'user': {'name': 'Bob', 'age': 25}}] to flatten user fields using transform_data.
# tags: is_tool, is_agentic, is_coding
t41. Make an HTTP GET request to https://api.example.com/users?page=1&limit=100, check if a 'next_page' field exists, and if so fetch the next page using http_get until all pages are retrieved. Return a combined list of all users.
t42. Read the file /config/database.yml, parse the YAML content, extract the host and port fields, and write a connection string to /tmp/db_connection.txt using read_file and write_file tools.
# tags: is_tool, is_agentic, is_coding
t43. Execute SQL query 'SELECT id, email FROM users WHERE last_login < NOW() - INTERVAL 30 DAY' on the 'app_db' database, then transform the result to extract emails only, then write the list to /tmp/inactive_emails.txt using execute_query, transform_data, and write_file.
t44. Make an HTTP POST request to https://hooks.example.com/webhook with body {'event': 'user_created', 'user_id': 42, 'timestamp': '2024-01-15T10:00:00Z'} and Content-Type: application/json header using http_post.
# tags: is_tool, is_agentic, is_coding
t45. List all .json files in /data/exports directory, read each one, validate that each contains a 'status' field with value 'complete', and write any invalid filenames to /tmp/invalid_exports.txt using list_directory, read_file, and write_file.
t46. Make an HTTP GET request to https://api.example.com/auth/refresh with Authorization header 'Bearer expired_token', handle the 401 response by making a POST to /auth/login with credentials, and use the new token in a subsequent GET request using http_get and http_post.
# tags: is_tool, is_agentic, is_coding
t47. Execute SQL query to create a backup table 'users_backup' from the 'users' table (CREATE TABLE users_backup AS SELECT * FROM users), then execute a count query on both tables to verify row counts match, using execute_query twice.
t48. Read /etc/nginx/nginx.conf, search for all 'server_name' directives, and write a list of discovered virtual host names to /tmp/vhosts.txt using read_file and write_file.
# tags: is_tool, is_agentic, is_coding
t49. Make an HTTP GET request to https://api.github.com/repos/owner/repo/commits?per_page=5, transform the response to extract commit SHA and message fields, and write the formatted output as a Markdown list to /tmp/recent_commits.md using http_get, transform_data, and write_file.
t50. Execute SQL query 'SELECT table_name, table_rows FROM information_schema.tables WHERE table_schema = "mydb"' to get table statistics, then write the results as a CSV to /tmp/table_stats.csv using execute_query and write_file.
# tags: is_tool, is_agentic, is_coding
t51. Read /var/log/nginx/access.log, parse lines to count HTTP status code frequencies, transform the data to sort by count descending, and write a summary report to /tmp/status_report.txt using read_file, transform_data, and write_file.
t52. Make an HTTP GET request to https://api.example.com/products, then make a second GET to https://api.example.com/inventory, then use transform_data to join products with their inventory counts, matching on product_id.
# tags: is_tool, is_agentic, is_coding
t53. Execute SQL queries to: 1) count total orders this month, 2) count orders by status (pending/shipped/delivered), and 3) calculate average order value. Write a summary report to /tmp/orders_summary.txt using execute_query three times and write_file.
t54. Read /app/config/feature_flags.json, toggle the value of 'beta_features' from false to true, and write the updated config back using read_file and write_file.
# tags: is_tool, is_agentic, is_coding
t55. Make an HTTP GET request to https://api.stripe.com/v1/charges?limit=10 with Authorization header 'Bearer sk_test_key', transform the response to extract charge IDs and amounts, and execute a SQL query to insert the records into a 'charges' table using http_get, transform_data, and execute_query.
t56. List all subdirectories in /data/users/, read the 'profile.json' file from each subdirectory, and write a combined manifest to /tmp/all_profiles.json using list_directory and read_file in a loop, then write_file.
# tags: is_tool, is_agentic, is_coding
t57. Execute SQL query to find the top 10 products by revenue ('SELECT product_id, SUM(quantity * price) as revenue FROM order_items GROUP BY product_id ORDER BY revenue DESC LIMIT 10'), then make an HTTP POST to https://api.example.com/analytics with the results using execute_query and http_post.
t58. Read /tmp/raw_data.csv, use transform_data to clean the data by removing rows where the 'email' field is empty and normalizing phone numbers to E.164 format, then write the cleaned data to /tmp/clean_data.csv.
# tags: is_tool, is_agentic, is_coding
t59. Make HTTP GET requests to three different endpoints (https://api.example.com/users, /products, /orders), transform each response to count total records, and write a combined count report to /tmp/record_counts.txt using http_get three times, transform_data, and write_file.
t60. Execute SQL 'SELECT user_id, COUNT(*) as login_count FROM login_events WHERE created_at > NOW() - INTERVAL 7 DAY GROUP BY user_id HAVING login_count > 50' to detect suspicious login patterns, then write the user IDs to /tmp/suspicious_users.txt using execute_query and write_file.
# tags: is_tool, is_agentic, is_coding
t61. Read /app/migrations/schema.sql, execute each SQL statement in the file against the 'staging' database to run a migration, logging success/failure for each statement to /tmp/migration_log.txt using read_file, execute_query, and write_file.
t62. Make an HTTP GET request to https://api.example.com/config with the If-None-Match header set to a cached ETag, check if response is 304 Not Modified, and only update /tmp/cached_config.json if new data was returned using http_get and write_file.
# tags: is_tool, is_agentic, is_coding
t63. Transform the sales data [{'region': 'North', 'q1': 100, 'q2': 120}, {'region': 'South', 'q1': 80, 'q2': 95}] to calculate growth rates and add a 'growth_pct' field, then write the enriched data to /tmp/sales_growth.json using transform_data and write_file.
t64. Make an HTTP POST request to https://api.sendgrid.com/v3/mail/send with body {'to': 'user@example.com', 'subject': 'Report Ready', 'content': 'Your monthly report is available.'} and Authorization header 'Bearer SG.key' using http_post.
# tags: is_tool, is_agentic, is_coding
t65. Execute SQL 'SELECT id FROM jobs WHERE status = "pending" AND created_at < NOW() - INTERVAL 1 HOUR' to find stalled jobs, then for each ID execute 'UPDATE jobs SET status = "failed" WHERE id = ?' using execute_query in a loop, then write count of updated rows to /tmp/stalled_jobs.txt.
t66. Read /etc/ssl/certs/server.pem certificate file, extract the expiration date, and if expiry is within 30 days write an alert to /tmp/cert_alerts.txt using read_file and write_file.
# tags: is_tool, is_agentic, is_coding
t67. Make an HTTP GET request to https://api.example.com/reports/monthly with Accept: text/csv header, transform the CSV response to calculate column totals, and write a summary to /tmp/monthly_totals.txt using http_get, transform_data, and write_file.
t68. List all files in /backups matching pattern *.tar.gz, read the most recent one's metadata, and write a backup status report including filename and size to /tmp/backup_status.txt using list_directory and write_file.
# tags: is_tool, is_agentic, is_coding
t69. Execute SQL query 'EXPLAIN SELECT * FROM orders JOIN users ON orders.user_id = users.id WHERE orders.status = "pending"' to get the query execution plan, transform the output to identify full table scans, and write optimization recommendations to /tmp/query_analysis.txt using execute_query, transform_data, and write_file.
t70. Make an HTTP GET request to https://api.example.com/health, check if the response contains '"status": "healthy"', and if not write an incident report to /tmp/health_incident.txt using http_get and write_file.
# tags: is_tool, is_agentic, is_coding
t71. Read /app/data/users.json containing a list of user records, use transform_data to deduplicate by email address (keeping the most recently updated record), and write the deduplicated list to /app/data/users_clean.json using read_file, transform_data, and write_file.
t72. Make an HTTP PUT request to https://api.example.com/users/42 with body {'status': 'inactive', 'updated_at': '2024-01-15T12:00:00Z'} and Content-Type: application/json to update a user record using http_post (with PUT method override header X-HTTP-Method-Override: PUT).
# tags: is_tool, is_agentic, is_coding
t73. Execute SQL query to generate a daily active users report for the past 7 days ('SELECT DATE(created_at) as date, COUNT(DISTINCT user_id) as dau FROM events GROUP BY DATE(created_at) ORDER BY date DESC LIMIT 7'), transform to calculate 7-day average, and write to /tmp/dau_report.txt.
t74. Read /var/log/app.log, use transform_data to group log entries by severity level (ERROR/WARN/INFO/DEBUG) and count each, then write a structured JSON summary to /tmp/log_stats.json using read_file, transform_data, and write_file.
# tags: is_tool, is_agentic, is_coding
t75. Make HTTP GET requests to https://api.example.com/services/auth/health, /api/health, /worker/health, and /scheduler/health, collect all responses, transform to identify any unhealthy services, and write a consolidated health dashboard to /tmp/services_health.txt.
t76. Read /app/config/routes.json, validate that each route definition has required fields ('path', 'handler', 'method'), write a report of missing fields to /tmp/routes_validation.txt using read_file, transform_data, and write_file.
# tags: is_tool, is_agentic, is_coding
t77. Execute SQL 'SELECT user_id, SUM(amount) as total_spend FROM purchases GROUP BY user_id ORDER BY total_spend DESC LIMIT 100' to get top spenders, transform the data to add a 'tier' field (gold/silver/bronze based on spend thresholds), and write the enriched data to /tmp/user_tiers.json.
t78. Make an HTTP POST request to https://api.example.com/batch with body containing an array of 50 user update operations, handle any 429 rate limit response by waiting and retrying with the Retry-After header value using http_post.
# tags: is_tool, is_agentic, is_coding
t79. Read /data/pipeline/input.jsonl (a newline-delimited JSON file), use transform_data to filter records where 'processing_status' is 'ready', execute a SQL INSERT for each filtered record into the 'processing_queue' table, and write the count of enqueued records to /tmp/enqueue_log.txt.
t80. List all files in /app/plugins/ directory, read each plugin's manifest.json file, validate the version field satisfies a minimum version requirement, and write a compatibility report to /tmp/plugin_compatibility.txt using list_directory, read_file, and write_file.
# tags: is_tool, is_agentic, is_coding
t81. Make an HTTP GET request to https://api.example.com/export?format=jsonl&dataset=users, stream the response body to /tmp/users_export.jsonl, then use transform_data to count total records and validate the export is complete by comparing against a count from a SQL query.
t82. Execute SQL 'SELECT schema_name, table_name, column_name, data_type FROM information_schema.columns WHERE table_schema NOT IN ("mysql", "sys", "information_schema")' to introspect the database schema, then write a structured schema documentation file to /tmp/schema_docs.md.
# tags: is_tool, is_agentic, is_coding
t83. Read /app/data/transactions.csv, use transform_data to calculate rolling 7-day totals for each merchant_id, identify merchants with unusual spikes (>3x their average), and write flagged transactions to /tmp/anomalies.json using read_file, transform_data, and write_file.
t84. Make an HTTP GET request to https://api.example.com/queue/status, extract 'queue_depth' from the response, and if depth exceeds 1000 make a POST request to https://api.example.com/queue/scale-up with body {'desired_workers': 5} using http_get and http_post.
# tags: is_tool, is_agentic, is_coding
t85. Execute SQL query to identify orphaned records ('SELECT o.id FROM orders o LEFT JOIN users u ON o.user_id = u.id WHERE u.id IS NULL'), then execute a DELETE statement to remove the orphaned orders, and write the deleted count to /tmp/cleanup_report.txt using execute_query twice and write_file.
t86. Read /secrets/api_keys.json, extract the keys for 'stripe' and 'sendgrid' services, then make HTTP GET requests to each service's validation endpoint to verify the keys are still active, writing the validation results to /tmp/key_validation.txt using read_file, http_get, and write_file.
# tags: is_tool, is_agentic, is_coding
t87. Make an HTTP GET request to https://api.example.com/users with Accept: application/json, use transform_data to reshape the response from a paginated format {'data': [...], 'meta': {'total': 500}} into a flat list, then execute SQL INSERT statements to populate a local 'users_cache' table using http_get, transform_data, and execute_query.
t88. List all directories in /app/tenants/, read the 'config.json' from each tenant directory, use transform_data to merge tenant configs with default settings from /app/config/defaults.json, and write merged configs back to each tenant directory using list_directory, read_file, transform_data, and write_file.
# tags: is_tool, is_agentic, is_coding
t89. Execute SQL 'SELECT date, metric_name, value FROM daily_metrics WHERE date = CURDATE() - INTERVAL 1 DAY', transform the flat rows into a nested structure grouped by metric_name, calculate day-over-day percentage changes using a second query for yesterday-1 data, and POST the comparison report to https://api.example.com/metrics/report.
t90. Read /app/queue/failed_jobs.json, use transform_data to group failed jobs by error_type and count occurrences, write a summary to /tmp/failure_summary.txt, and for any error_type with more than 10 failures make an HTTP POST to https://alerts.example.com/notify with the error details.
# tags: is_tool, is_agentic, is_coding
t91. Make an HTTP GET request to https://api.example.com/products/catalog, transform the nested category-product hierarchy into a flat list with breadcrumb paths, execute a SQL REPLACE INTO to upsert all products into a local 'product_catalog' table, and write the sync timestamp to /tmp/catalog_sync.txt.
t92. Read /app/data/raw_events.ndjson (newline-delimited JSON), use transform_data to filter events from the last 24 hours, aggregate by event_type and user_id, and execute SQL INSERT INTO analytics_rollup statements for each aggregated row using read_file, transform_data, and execute_query.
# tags: is_tool, is_agentic, is_coding
t93. Execute SQL to get the current database size ('SELECT SUM(data_length + index_length) / 1024 / 1024 as size_mb FROM information_schema.tables WHERE table_schema = "production"'), compare against threshold, and if over 10GB make an HTTP POST to https://ops.example.com/alerts/disk-usage with the current size using execute_query and http_post.
t94. Read /var/log/auth.log, use transform_data to extract and count failed SSH login attempts by IP address, identify IPs with more than 5 failures, and write a firewall rule script to /tmp/block_ips.sh using read_file, transform_data, and write_file.
# tags: is_tool, is_agentic, is_coding
t95. Make an HTTP GET request to https://api.example.com/invoices?status=overdue&days=30, transform the response to calculate total outstanding amount by customer_id, execute SQL to cross-reference with customer tiers from the 'customers' table, and write a prioritized collections list to /tmp/collections_queue.json.
t96. Read /app/config/ab_tests.json, select the active test configuration for experiment 'checkout_flow_v2', make an HTTP GET to https://api.example.com/experiments/{experiment_id}/results to fetch current metrics, transform the data to calculate conversion rate lift, and write the analysis to /tmp/ab_results.txt.
# tags: is_tool, is_agentic, is_coding
t97. Execute SQL queries to generate a complete audit trail: 1) get all admin actions from 'admin_events' table in last 7 days, 2) join with 'users' to get actor names, 3) join with 'resources' to get affected resource names. Transform the joined result to format as a human-readable audit log and write to /tmp/audit_report.txt.
t98. Make an HTTP GET request to https://api.example.com/feature-flags, use transform_data to filter flags where rollout_percentage < 100 and last_modified > 30 days ago, write stale partial rollout flags to /tmp/stale_flags.txt, and make HTTP PATCH requests to disable each stale flag using http_get, transform_data, write_file, and http_post.
# tags: is_tool, is_agentic, is_coding
t99. Read /data/ml/predictions.json containing model predictions with confidence scores, use transform_data to bin predictions by confidence range (0-0.5, 0.5-0.8, 0.8-1.0), execute SQL to join with actual outcomes from the 'ground_truth' table to calculate precision per bin, and write a calibration report to /tmp/model_calibration.txt.
t100. Make an HTTP GET request to https://api.example.com/deployments/current to get the active deployment version, compare against the version in /app/config/expected_version.txt, and if they differ write a mismatch alert to /tmp/deployment_mismatch.txt and make a POST to https://ops.example.com/alerts/version-mismatch using http_get, read_file, write_file, and http_post.
