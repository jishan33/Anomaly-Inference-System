# Architecture
The Anomaly Inference System combines **GPU-backed transaction risk summaries through vLLM** with **anomaly detection through Triton Inference Server**. Both paths use shared FastAPI, Redis and worker infrastructure for asynchronous submission, tier-aware processing and result retrieval.

The tested deployment is hybrid: application services, Triton and monitoring run in local Kubernetes, while vLLM runs in a separate RunPod container on one NVIDIA RTX A5000. This project explores production serving patterns through controlled experiments; it is not a production service.

The architecture separates request handling, queue processing and model execution so each layer can be configured and observed independently.

## High-Level Architecture

```mermaid
flowchart TB
    C[Client]
    subgraph K[Local Kubernetes]
        A[FastAPI]
        R[Redis: queues, results and DLQ]
        W[VIP and shared workers]
        T[Triton: anomaly detection models]
    end
    subgraph G[RunPod GPU Pod]
        V[vLLM: Qwen2.5-1.5B-Instruct]
    end
    C -->|Submit job| A
    A -->|Enqueue and return job ID| R
    R -->|Fetch tier jobs| W
    W -->|Risk-summary request| V
    V -->|Generated summary| W
    W -->|Anomaly inference| T
    T -->|Prediction| W
    W -->|Store result by job ID| R
    C -->|Retrieve result by job ID| A
    A -->|Read stored result| R
```

The diagram shows logical service interactions, omitting ingress and provider-proxy hops. Triton and vLLM are separate serving paths; a risk-summary request calls vLLM directly rather than passing through Triton.

Prometheus collects application, serving and infrastructure metrics, and Grafana visualises them. Monitoring is separate from the request/result data path.

## Component Responsibilities

| Component | Responsibility |
|---|---|
| FastAPI | Validate requests, apply admission checks, enqueue jobs, return job IDs, expose result retrieval and health endpoints |
| Redis | Buffer tier queues, store completed results and retain dead-letter records |
| VIP and shared workers | Consume tier queues, form batches, check job eligibility, invoke the appropriate inference client, store results and emit metrics |
| vLLM | Load the language model, manage serving-side scheduling and execute GPU text generation |
| Triton | Load and execute anomaly detection models, manage model versions and perform dynamic batching |
| KEDA/HPA | Adjust Kubernetes worker replicas using configured scaling signals |
| Prometheus | Collect metrics from application, serving and infrastructure components |
| Grafana | Display latency, queue, reliability, serving and infrastructure dashboards |

Workers orchestrate inference; model weights are loaded by the serving engines. Durable job/result state belongs in Redis rather than worker-local storage, although workers hold in-flight batches in memory.

## Request Lifecycle

### Shared Submission and Retrieval

1. The client submits a request to FastAPI.
2. FastAPI validates the request and checks availability in the selected tier queue.
3. An accepted job receives an ID and is enqueued in Redis. The API returns the job ID without waiting for generation or prediction.
4. A worker collects jobs from its tier queue according to the adaptive batching policy and checks eligibility, including job expiry.
5. The worker prepares the input and calls the serving engine for that operation.
6. The serving engine returns predictions or generated summaries to the worker.
7. The worker associates outputs with their original job IDs and stores results in Redis.
8. The client retrieves the result through FastAPI using `/result/{job_id}`.

Result retrieval before completion depends on the endpoint's pending-result behaviour. Rejected submissions are not accepted jobs and do not enter the worker retry or dead-letter workflow.

### vLLM Risk-Summary Path

| Stage | Behaviour |
|---|---|
| Submit | A risk-summary request enters the asynchronous queueing path |
| Prepare | The worker constructs prompts from supplied transaction facts |
| Generate | The worker calls the RunPod vLLM chat-completion batch endpoint |
| Return | vLLM returns generated summaries to the worker |
| Persist | The worker stores each summary and its associated job details in Redis |
| Retrieve | FastAPI reads the stored result for the client's job ID |

The recorded serving model is **Qwen/Qwen2.5-1.5B-Instruct**, exposed as **`request-explainer`**, using BF16 on one NVIDIA RTX A5000. Worker requests use non-streaming responses. TTFT and ITL remain serving metrics; the client retrieves a completed summary rather than a live token stream.

The summary explains supplied facts. It is not itself a validated anomaly score. See [vLLM model serving](vllm-model-serving.md) for the prompt, request body and runtime configuration.

### Triton Anomaly-Detection Path

For anomaly detection, the worker resolves the target model/version, preprocesses features, invokes the Triton client and postprocesses the prediction before storing it in Redis.

The model repository includes transaction and volume anomaly detectors. Model registry aliases, canary routing and shadow validation belong to this anomaly-detection workflow; they are not claimed as features of the current vLLM extension.

## Worker Processing and Batching

VIP and shared/FREE workers provide tier-specific queue processing. Their responsibilities include queue consumption, adaptive batching, eligibility checks, inference orchestration, failure handling, result persistence and metrics collection.

Serving-specific preprocessing, calls and output handling are isolated in inference clients so the queue-processing layer does not own model loading or execution.

The platform has distinct batching layers:

| Layer | Unit of work | Purpose |
|---|---|---|
| Worker adaptive batching | Application jobs | Choose how many jobs to collect and how long to wait based on queue depth |
| vLLM continuous batching | Sequences and tokens | Schedule prompt processing and generation across active requests |
| Triton dynamic batching | Compatible model inference requests | Combine inference requests according to the model's batching configuration |

The final vLLM experiment capped worker batches at **64 jobs**. This application cap is separate from vLLM's active-sequence limit and per-iteration token budget. A worker batch does not imply that all requests execute or complete in one GPU iteration.

Load-generator batch size is another distinct quantity: it controls submitted test load, not the worker batch or serving-engine batch.

## Tier Admission and Backpressure

VIP and FREE requests use separate queues with per-tier admission limits. A configured VIP/FREE processing ratio prioritises VIP jobs while allowing FREE jobs to continue progressing.

Admission checks reject new submissions when the selected tier’s queue reaches its configured limit. Job-expiry checks and retry limits prevent stale or repeatedly failing jobs from being retried indefinitely.

Both tiers share the same vLLM GPU endpoint. VIP prioritisation occurs in the application’s queue-processing policy; it does not reserve GPU capacity for VIP requests. Increasing worker replicas can reduce Redis queue wait, but may also increase contention at the shared serving endpoint.

## Failure Handling and Result Lifecycle
The platform uses request timeouts, retries, a Redis circuit breaker, job-expiry checks and a dead-letter queue. When workers catch processing exceptions, affected jobs are requeued or sent to the DLQ according to the retry policy.

Multiple worker replicas allow processing to continue when one fails, while Kubernetes restores worker capacity. Recovery of jobs already removed from Redis when a worker terminates abruptly is not currently implemented.

Job expiry and result retention serve different purposes:

| Mechanism | Purpose |
|---|---|
| Job TTL | Determine whether queued work is still eligible for processing |
| Dead-letter records | Preserve failed work and failure reasons for investigation |
| Result retention | Keep completed results retrievable for a limited period |

New completed results are stored with **24-hour retention**. This limits accumulation over time, but does not impose a hard memory bound during a large traffic burst.

A future recovery mechanism could track accepted jobs and completion state durably, then reconcile stale in-flight jobs and requeue eligible work. This follows a pattern I previously used with a backfiller and Snowflake. It would require idempotent processing or result handling because a timed-out or interrupted request may have completed inference before its result was recorded.

## Deployment and Scaling

| Location | Workloads |
|---|---|
| Local Kubernetes | FastAPI, Redis, VIP workers, shared workers, Triton, Prometheus and Grafana |
| RunPod | vLLM GPU server and GPU metrics exporter |

Kubernetes manifests and ConfigMaps manage application deployment and non-secret settings. Kubernetes Secrets provide private connection and scrape configuration; populated Secret files are excluded from Git.

Workers call the remote vLLM endpoint using the configured URL and credentials. After replacing a RunPod Pod, worker connection settings and Prometheus targets must match the new endpoint.

KEDA/HPA adjust worker replicas using configured queue-depth, latency and other workload signals. **Worker autoscaling does not add GPUs or scale the RunPod vLLM server.** The experiment used one GPU serving instance, with no demonstrated GPU failover.

The final experiment combined scheduler tuning, a worker batch cap of 64 and earlier scaling of VIP/shared workers from two to three replicas. Detailed thresholds and measurements belong in the [experiment results](vllm-experiment-results.md).

## Observability

| Layer | Key signals |
|---|---|
| API and admission | Submissions, acknowledgements, rejections and errors |
| Redis queues | Per-tier queue depth, queue wait and dead-letter activity |
| Workers | Batch size, replica count, processing latency, client errors and retries |
| Job completion | Per-tier job-processing latency and completion metrics |
| vLLM | Running/waiting requests, TTFT, ITL, TPOT, decode latency, token rates and KV-cache usage |
| GPU | GPU utilisation and used VRAM |
| Triton | Model inference, queueing and serving metrics |
| Kubernetes | Pod health, CPU/memory usage and scaling activity |

These signals locate delays across the full path. An empty vLLM queue does not establish low Redis queue wait, and high GPU utilisation does not establish that tier latency targets are met. VRAM allocation and active KV-cache usage are different measurements.
See [observability](observability.md) and [vLLM operations](vllm-operations.md).

## Engineering Trade-offs

| Decision | Benefit | Trade-off |
|---|---|---|
| Local Kubernetes plus a rented GPU | Reuses local application infrastructure while enabling GPU experiments | Adds a network dependency and separate deployment lifecycle |
| Asynchronous Redis processing | Decouples submission from inference and buffers accepted bursts | Adds queue wait and a separate result-retrieval step |
| Tier-specific workers sharing one GPU | Allows separate admission and worker-scaling policies | GPU contention can still couple tier latency |
| Adaptive worker batching | Groups jobs into serving calls | Large batches can increase latency and the number of jobs affected by one failed call |
| Independent worker scaling | Increases application processing concurrency | Can move congestion from Redis into the shared GPU server |
| Expiring Redis results | Limits retained result growth | Results become unavailable after expiry |

## Design Goals and Scope

The project focuses on observable, configurable serving infrastructure: separating API and model execution, identifying bottlenecks under load, applying backpressure, and evaluating changes against tier-specific latency targets.

Triton provides the anomaly-model serving and rollout path; vLLM provides GPU-backed text generation. Their shared application infrastructure supports reuse, while their model management, batching and serving configuration remain distinct.

The current evidence comes from synthetic traffic, local Kubernetes and a single remote GPU. It demonstrates the recorded deployment and experiments rather than general production availability or capacity guarantees.

## Related Documentation

- [Deployment](deployment.md)
- [Observability](observability.md)
- [Triton serving](triton-model-serving.md)
- [Model rollout](triton-model-rollout.md)
- [vLLM model serving](vllm-model-serving.md)
- [vLLM experiment results](vllm-experiment-results.md)
- [vLLM operations](vllm-operations.md)
