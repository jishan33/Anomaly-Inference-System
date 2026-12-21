# Anomaly Inference System

**GPU-backed LLM serving with vLLM, Kubernetes workers and measurable latency improvements.**

An asynchronous inference platform that generates transaction risk summaries using **Qwen2.5-1.5B-Instruct**, served by **vLLM on an NVIDIA RTX A5000**. FastAPI accepts jobs, Redis separates submission from processing, and tier-specific workers batch requests and store generated results for retrieval.

The project explores how **LLM scheduler configuration, application batching and worker autoscaling interact under load**. It also includes a Triton-based anomaly detection serving path with model versioning, canary rollout and shadow validation.

[Watch the demo](https://www.youtube.com/watch?v=8limmO3j780) · [Demo slides](docs/vllm-demo.pdf) · [Experiment results](docs/vllm-experiment-results.md) · [Operations guide](docs/vllm-operations.md)

## Measured Results

Compared with the baseline, the final combined configuration reduced the **maximum observed rolling five-minute P95 job-processing latency**:

| Tier | Baseline | Final configuration | Reduction | Latency target |
|---|---:|---:|---:|---:|
| VIP | 13.20 s | **7.35 s** | **44.3%** | ≤10 s |
| FREE | 14.30 s | **9.48 s** | **33.7%** | ≤15 s |

The final configuration passed both latency targets in **five additional validation runs** at load-generator batch size 250. Zero job failures or submission rejections were observed during the documented tests.

These are synthetic-workload results from one RTX A5000, comparing the baseline and final configuration at the same load-generator batch-size setting. That setting is not requests per second; measured arrival rates varied between runs. The improvements reflect scheduler, batching and worker-scaling changes together. See the [experiment report](docs/vllm-experiment-results.md) for run-level measurements and limitations.

## What Changed—and Why

- **Tuned the vLLM scheduler:** reduced maximum active sequences from 256 to 128 and increased the iteration token budget from 2,048 to 4,096. Serving latency improved, but scheduler tuning alone passed only three of six additional validation runs.
- **Investigated application queueing:** VIP job latency could still miss its target even when vLLM had no waiting requests. This motivated tuning worker concurrency alongside the serving engine.
- **Capped adaptive worker batches at 64:** larger batches were associated with latency spikes and growing vLLM waiting requests.
- **Triggered worker scaling earlier:** VIP and shared workers scaled from two to three replicas using queue-depth and worker-latency signals. The combined configuration achieved the final results above.

**Key finding:** a healthy vLLM queue and high GPU utilisation do not, by themselves, establish acceptable end-to-end job latency. Application queues, worker concurrency and serving metrics must be evaluated together.

## Architecture

The tested deployment is hybrid: **FastAPI, Redis, workers and monitoring run in local Kubernetes; vLLM runs in a separate RunPod GPU container.** vLLM is not deployed in Kubernetes in this experiment.

```mermaid
flowchart TB
    C[Client]
    subgraph K[Local Kubernetes]
        A[FastAPI]
        Q[Redis tier queues]
        W[VIP and shared workers]
        R[Redis result storage]
        M[Prometheus and Grafana]
    end
    subgraph G[RunPod: NVIDIA RTX A5000]
        V[vLLM: Qwen2.5-1.5B-Instruct]
    end
    C -->|Submit job| A
    A -->|Enqueue| Q
    Q -->|Fetch batch| W
    W -->|Inference request| V
    V -->|Generated summaries| W
    W -->|Store results| R
    C -->|Retrieve by job ID| A
    A -->|Read result| R
    M -.->|Scrape metrics| A
    M -.->|Scrape metrics| W
    M -.->|Scrape serving and GPU metrics| G
```

Redis provides both queueing and result storage. Workers write the generated summaries; clients retrieve them through FastAPI using the job ID. New job results expire after **24 hours** to limit retained data growth.

## Engineering Trade-offs

| Decision | Benefit | Trade-off |
|---|---|---|
| Local Kubernetes with a remote RunPod GPU | Reuses local infrastructure while providing access to a rented NVIDIA GPU | Adds network latency and requires coordinating configuration, connectivity and monitoring across two environments |
| Asynchronous Redis queues | Decouples submission from inference and buffers bursts within admission limits | Adds queue-wait latency and requires clients to retrieve results separately by job ID |
| Adaptive worker batching with a cap of 64 | Groups jobs into inference calls while limiting the large batches associated with latency spikes in these tests | Smaller batches can increase call overhead; the cap is workload-specific and must be re-evaluated as traffic or token lengths change |
| Earlier worker autoscaling | Increases worker concurrency to drain application queues sooner | Uses more CPU and memory and can push congestion into vLLM if GPU serving has no remaining capacity |
| 24-hour result retention in Redis | Limits how long completed results consume memory | Results are unavailable after expiry; retention alone does not cap memory usage during a large traffic burst |

## Engineering Capabilities

| Area | Implementation |
|---|---|
| GPU LLM serving | vLLM, BF16 inference, continuous batching and scheduler tuning |
| Asynchronous processing | FastAPI submission, Redis queues, job-ID-based result retrieval |
| Tier-aware processing | Separate VIP and FREE queues, worker groups and admission limits |
| Worker batching | Adaptive application batches, capped at 64 in the final experiment |
| Autoscaling | KEDA/HPA with queue-depth worker-processing latency, and CPU usage signals |
| Failure handling | Request timeouts, retries, circuit breaker, job expiry and dead-letter queue |
| Result lifecycle | 24-hour Redis result retention |
| Observability | Application, serving and infrastructure metrics, including queue depth, job latency, TTFT, ITL, CPU/GPU utilisation, VRAM usage and KV-cache usage. See the [observability guide](docs/observability.md) for details |
| Operational workflow | Startup checks, smoke tests, troubleshooting and manual GPU shutdown. See the [operations guide](docs/vllm-operations.md) for details. |

Application worker batching and vLLM continuous batching operate at different layers: workers group jobs into calls, while vLLM schedules model execution across active sequences.

## Demo

[Watch the 6-minute 55-second walkthrough](https://www.youtube.com/watch?v=8limmO3j780) · [View the slides](docs/vllm-demo.pdf)

| Time | Demonstration |
|---|---|
| 0:00–1:00 | Service introduction and Kubernetes/RunPod health checks |
| 1:00–2:25 | Submit a synthetic job and retrieve its summary through FastAPI |
| 2:25–4:00 | Queue, serving-latency, GPU and VRAM dashboards |
| 4:00–4:20 | Request flow, result storage and retrieval |
| 4:20–5:50 | vLLM scheduler comparison |
| 5:50–6:55 | Worker autoscaling and batching comparison |

## Technology Stack

| Layer | Technologies                                                           |
|---|------------------------------------------------------------------------|
| Language and API | Python, FastAPI, Pydantic                                              |
| LLM serving | vLLM, Qwen2.5-1.5B-Instruct                                            |
| GPU infrastructure | RunPod, NVIDIA RTX A5000                                               |
| Queue and results | Redis                                                                  |
| Containers and orchestration | Docker, local Kubernetes                                               |
| Autoscaling | KEDA, Horizontal Pod Autoscaler                                        |
| Monitoring | Prometheus, Grafana, GPU metrics exporter, kube-state-metrics, cAdvisor |
| Networking | Kubernetes Services                                                    |
| Configuration | Kubernetes ConfigMaps and Secrets                                      |
| Anomaly detection | Triton Inference Server, scikit-learn IsolationForest                  |

## Run the Platform

The vLLM extension requires a running GPU endpoint, local Kubernetes, the repository's autoscaling dependencies and private connection/metrics configuration. Follow the [deployment guide](docs/deployment.md) and [vLLM operations guide](docs/vllm-operations.md) for setup.

### 1. Configure GPU Serving

Start the RunPod GPU Pod with the documented vLLM startup command. Verify server health and the `request-explainer` model, then configure worker credentials and Prometheus scrape targets. Keep populated Secret files out of Git.

### 2. Build and Deploy the Application

From the repository root, build the application image and apply the manifests after configuring the required Secrets and dependencies:

```bash
docker build -t anomaly-inference-system:latest .
kubectl apply -f k8s/
kubectl rollout restart deployment shared-worker vip-worker anomaly-inference-system

```

Ensure the image is available to your Kubernetes cluster. If deploying the Triton component, also build its image:

```bash
docker build -t triton:latest ./triton
```

### 3. Verify the Request Path

Open the FastAPI documentation at `http://localhost/docs` when using the documented local ingress setup. Submit a synthetic risk-summary job and retrieve its result by job ID before starting load tests.

### 4. Open Monitoring

Run these in separate terminals:

```bash
kubectl port-forward svc/prometheus-service 9090:9090
```

```bash
kubectl port-forward svc/grafana-service 3000:3000
```

- Prometheus: http://localhost:9090
- Grafana: http://localhost:3000

After testing, drain accepted work and **manually stop the RunPod GPU Pod** to avoid continued GPU charges. The GPU rate used for the experiment was **US$0.27/hour**.

## Additional Serving Path: Triton

The platform also serves IsolationForest anomaly detection models through the Triton Python backend. This path demonstrates dynamic batching, model versioning, canary rollout and shadow traffic validation. These capabilities are separate from the vLLM risk-summary experiments.

## Documentation

| Document | Contents |
|---|---|
| [vLLM model serving](docs/vllm-model-serving.md) | Hybrid architecture, model configuration and serving integration |
| [vLLM experiment results](docs/vllm-experiment-results.md) | Benchmark iterations, latency results and optimisation findings |
| [vLLM operations](docs/vllm-operations.md) | Startup, monitoring, troubleshooting, shutdown and demo outline |
| [Platform architecture](docs/architecture.md) | API, queue and worker design |
| [Deployment](docs/deployment.md) | Docker and Kubernetes setup |
| [Observability](docs/observability.md) | Metrics and monitoring |
| [Triton serving](docs/triton-model-serving.md) | Triton integration and dynamic batching |
| [Model rollout](docs/triton-model-rollout.md) | Versioning, canary and shadow traffic |


## Scope and Limitations

This is a portfolio engineering project tested with synthetic traffic, local Kubernetes and a single remote GPU. The benchmarks establish behaviour for the recorded workload and configuration, rather than general production capacity or availability guarantees.

The LLM explains supplied transaction facts. Performance validation is separate from factual-quality evaluation; a scored quality benchmark is not included in the recorded results.

## Project Background

The project began as a Triton-based anomaly detection platform, which gives the repository its name. It has since expanded to include GPU-backed risk summaries with vLLM, with a focus on inference performance, worker autoscaling and observability.
