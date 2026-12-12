# Kibana Dashboards for K8s Logs

Four dashboards have been created in Kibana. To populate them with visualizations, use the Kibana UI:

## Dashboard URLs
- **Error Overview**: https://logs.nathanrahm.com/app/dashboards#/view/error-overview
- **HTTP Traffic**: https://logs.nathanrahm.com/app/dashboards#/view/http-traffic
- **Application Logs**: https://logs.nathanrahm.com/app/dashboards#/view/application-logs
- **LocalMovies**: https://logs.nathanrahm.com/app/dashboards#/view/localmovies

## Available Fields for Visualizations

Your Logstash pipeline extracts these useful fields:

### Kubernetes Context
- `k8s_namespace` - Kubernetes namespace
- `k8s_pod` - Pod name
- `k8s_container` - Container name
- `k8s_app` - Application label (from `app` or `app.kubernetes.io/name`)

### Log Levels
- `log_level` - Normalized: INFO, WARN, ERROR, FATAL, DEBUG, TRACE

### HTTP/Envoy Fields
- `http_method` - GET, POST, PUT, DELETE, etc.
- `http_path` - Request path
- `http_status` - HTTP status code
- `http_host` - Request host header

### Other
- `message` - Log message (cleaned)
- `logger` - Logger name (from JSON logs)
- `stack_trace` - Stack traces from JSON logs
- `parsed_log.*` - Raw parsed JSON fields

## Quick Setup Instructions

### 1. Error Overview Dashboard
Open the dashboard and add these panels:

**Metric: Error Count**
- Type: Lens Metric
- Query: `log_level: ERROR`
- Color: Red (#E7664C)

**Metric: Warning Count**
- Type: Lens Metric
- Query: `log_level: WARN`
- Color: Orange (#F5A700)

**Bar Chart: Errors Over Time by Namespace**
- Type: Lens XY (Bar Stacked)
- X-axis: @timestamp (Date Histogram)
- Split by: k8s_namespace (Top 10)
- Query: `log_level: ERROR OR log_level: WARN`

**Donut: Errors by Application**
- Type: Lens Pie (Donut)
- Slice by: k8s_app (Top 10)
- Query: `log_level: ERROR`

**Table: Error Rate by Namespace**
- Type: Lens Datatable
- Rows: k8s_namespace
- Columns: Count (filtered by ERROR), Count (filtered by WARN), Total

### 2. HTTP Traffic Dashboard

**Metrics Row**
- Total Requests (green): `http_status: *`
- 5xx Errors (red): `http_status >= 500`
- 4xx Errors (orange): `http_status >= 400 AND http_status < 500`
- 2xx Success (green): `http_status >= 200 AND http_status < 300`

**Area Chart: Request Rate Over Time**
- X-axis: @timestamp
- Split by: http_status (Top 10)
- Query: `http_status: *`

**Tables**
- Top Requested Paths: http_path by count
- Top Hosts: http_host by count
- Error Paths: http_path filtered by `http_status >= 400`

### 3. Application Logs Dashboard

**Area Chart: Log Volume by Namespace**
- X-axis: @timestamp
- Split by: k8s_namespace (Top 10)

**Bar Chart: Log Levels Over Time**
- X-axis: @timestamp
- Split by: log_level
- Query: `log_level: *`

**Donut: Top Applications**
- Slice by: k8s_app (Top 10)

**Table: Application Health Overview**
- Rows: k8s_app, k8s_namespace
- Columns: Errors (filtered), Warnings (filtered), Total

### 4. LocalMovies Dashboard

Pre-filtered with: `k8s_namespace: localmovies`

**Metrics Row**
- Total, Errors, Warnings, Info counts

**Components Chart**
- Donut by k8s_app

**Tables**
- Top Loggers: logger field
- Pods: k8s_pod with error/warning counts

**Line Chart: Subtitle Sync Jobs**
- Query: `message: *subtitle* OR message: *sync* OR k8s_app: subtitle-sync`

## Useful Discover Queries

```kuery
# All errors in last hour
log_level: ERROR

# LocalMovies errors
k8s_namespace: localmovies AND log_level: ERROR

# HTTP 5xx errors
http_status >= 500

# Envoy gateway logs
k8s_namespace: envoy-gateway-system

# Specific app
k8s_app: "localmovies"

# Stack traces
stack_trace: *

# Frigate detections
k8s_app: frigate AND message: *detected*
```
