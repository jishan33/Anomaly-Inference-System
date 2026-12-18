# Observability

Prometheus and Grafana monitor the asynchronous inference pipeline across local Kubernetes and the RunPod GPU server. Dashboards connect API traffic, queueing, worker processing, serving latency and infrastructure health to help identify bottlenecks and evaluate scaling decisions.

## Monitoring Sources

| Source | Coverage |
|---|---|
| FastAPI and worker metrics | Requests, admission, queues, batching, clients and reliability |
| vLLM `/metrics` on RunPod | Running/waiting requests, TTFT, ITL, request latency, token throughput and cache behaviour |
| GPU metrics exporter on RunPod | GPU utilisation and VRAM usage |
| Triton metrics endpoint | Model requests, queue latency and inference execution |
| Kubernetes/container metrics and kube-state-metrics | Pod readiness, replicas, restarts, CPU and memory |

Prometheus scrapes each source independently; Grafana queries Prometheus. Verify scrape health before interpreting missing data.

## Application Metric Catalogue

The names, types and labels below match the supplied Python metric definitions. **C** = Counter, **H** = Histogram, **G** = Gauge. A dash means no labels are declared in the application; Prometheus may add scrape labels such as `job` and `instance`.

### API and Admission

| Metric | Type | Declared labels |
|---|---|---|
| `fastapi_request_count_total` | C | `method`, `endpoint`, `status` |
| `fastapi_request_latency_seconds` | H | `method`, `endpoint` |
| `app_errors_total` | C | `type`, `status`, `endpoint` |
| `load_shed_requests_total` | C | `tier`, `reason` |
| `transaction_volume_last_minute` | G | — |

### Queue, Worker and Batching

| Metric | Type | Declared labels |
|---|---|---|
| `inference_queue_depth` | G | `worker_role`, `tier`, `queue_name` |
| `queue_wait_latency_seconds` | H | `worker_role`, `tier`, `queue_name` |
| `queue_ingress_total` | C | `queue_name`, `tier`, `queue_type` |
| `processed_requests_total` | C | `tier`, `queue_type` |
| `job_processing_latency_seconds` | H | `tier`, `queue_name` |
| `worker_processing_latency_seconds` | H | `worker_role`, `tier`, `queue_name` |
| `current_batch_size` | G | `tier`, `queue_name` |
| `current_batch_timeout_seconds` | G | `tier`, `queue_name` |
| `worker_batch_size` | H | `worker_role`, `tier`, `queue_name`, `flush_reason` |
| `worker_batch_flush_total` | C | `worker_role`, `tier`, `queue_name`, `reason` |

The current-batch gauges describe the adaptive policy; `worker_batch_size` records actual batch sizes, and `worker_batch_flush_total` records flush reasons. Monitor worker capacity through Kubernetes Pod readiness and replica counts.

### vLLM Client

| Metric | Type | Declared labels |
|---|---|---|
| `vllm_client_requests_total` | C | — |
| `vllm_client_errors_total` | C | `error_type`, `status_code` |
| `vllm_client_batch_request_latency_seconds` | H | — |

These measure batch-call counts, failed batch calls and the timed risk-summary processing region. One batch call can contain multiple jobs, so batch calls/s and jobs/s are different quantities.

### Reliability

| Metric | Type | Declared labels |
|---|---|---|
| `redis_circuit_breaker_state` | G | `operation` |
| `retry_attempts_total` | C | `operation` |
| `redis_operation_failures_total` | C | `operation`, `queue_name` |
| `dlq_jobs_total` | C | `reason`, `source_queue` |
| `dlq_push_attempt_total` | C | `reason`, `source_queue` |
| `dlq_push_failure_total` | C | `reason`, `source_queue` |

Circuit-breaker values are **0 = CLOSED**, **1 = OPEN**, **2 = HALF_OPEN**. DLQ counters record events, not current Redis list length.

### Model Loading and Triton Client

| Metric | Type | Declared labels |
|---|---|---|
| `model_load_time_seconds` | H | `model_name`, `model_version`, `model_runtime` |
| `triton_client_errors_total` | C | `stage`, `error_type`, `tier`, `model_name`, `model_version`, `queue_name` |
| `worker_triton_request_latency_seconds` | H | `model_name`, `model_version`, `tier` |
| `worker_triton_serialization_seconds` | H | `model_name`, `model_version`, `tier` |
| `worker_triton_deserialization_seconds` | H | `model_name`, `model_version`, `tier` |

### Anomaly-Model Comparison

| Metric | Type | Declared labels |
|---|---|---|
| `prediction_agreement_total` | C | `model_name` |
| `prediction_disagreement_total` | C | `model_name` |
| `prediction_result_total` | C | `model_name`, `model_version`, `result` |
| `prediction_score` | H | `model_name`, `model_version` |
| `prediction_score_diff` | H | `model_name` |

These compare anomaly-model classifications and scores during rollout validation. They do not measure the factual quality of vLLM summaries.

## Serving and GPU Dashboards

| Layer | Key signals |
|---|---|
| vLLM scheduling | Running/waiting requests, tokens per iteration and preemptions |
| vLLM latency | TTFT, ITL, TPOT, prefill/decode latency and serving request latency |
| vLLM workload/cache | Prompt/output token rates, prefix-cache reuse and KV-cache usage |
| GPU | GPU utilisation and used VRAM |
| Triton | Request counts, queue duration and request/compute durations |

Use the exact metric names exported by the deployed serving runtime and GPU exporter. These are separate from the application-defined metrics above. VRAM usage and KV-cache usage describe different memory measurements.

## Measurement Notes

- **Latency boundaries:** API acknowledgement, queue wait, worker processing, client batch timing and serving latency cover different or overlapping stages. Check timer placement before treating a metric as time until result storage.
- **Histogram buckets:** queue wait, job processing, worker processing, Triton request latency and vLLM batch latency use `LATENCY_BUCKETS_SECONDS`, with finite boundaries from 0.005 to 120 seconds. Worker batch sizes use boundaries from 1 to 2,048 jobs. Other histograms use their own configured or default buckets.
- **Percentiles:** aggregate histogram buckets before calculating P95. Do not add stage P95 values or average per-worker P95 values.
- **Counters and gauges:** use counter rates/increases for activity over time. Interpret gauges using their update logic, especially when several replicas report the same shared queue.

## Related Documentation

- [vLLM experiment results](vllm-experiment-results.md)
- [vLLM operations and troubleshooting](vllm-operations.md)
